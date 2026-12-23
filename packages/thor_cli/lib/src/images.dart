/// Responsive images at build time: `web/images/**` → WebP
/// variants per width, content-hashed, next to the original, plus the
/// manifest (`build/images.json`) the renderer reads to write `srcset`,
/// `sizes` and the intrinsic `width`/`height` of `Image.asset`.
///
/// Never in the browser and never per request: the build encodes once
/// (cached in `.dart_tool/thor/images/`); `thor dev` only measures, so a
/// page has the same sizes in dev and in release, without the encoding.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:thor_engine/fingerprint.dart' show contentHash;
import 'package:thor_server/image_bytes.dart';
import 'package:thor_server/thor_server.dart'
    show
        ImageEntry,
        ImageManifest,
        ImageVariant,
        RemoteImages,
        imageManifestPath;
import 'package:yaml/yaml.dart';

import 'errors.dart';
import 'run.dart';
import 'workspace.dart';

export 'package:thor_server/image_bytes.dart';

/// The folder of `web/` whose images the build processes.
const imagesDir = 'images';

/// Extensions the build measures; all but `.gif` also get variants (an
/// animated GIF, WebP or APNG would lose its frames; a JPEG with a turned EXIF
/// orientation keeps only its original).
const _raster = {'.jpg', '.jpeg', '.png', '.webp', '.gif'};

/// What the pubspec asks for:
///
/// ```yaml
/// thor:
///   images:
///     widths: [640, 1280, 1920]   # the variants' widths, px
///     quality: 80                 # WebP quality, 1–100
///     formats: [webp, avif]       # AVIF too (needs ImageMagick with AVIF)
///     avif_quality: 50            # AVIF quality, 1–100
///     remote: [cdn.example.com]   # sites whose pictures the server resizes
/// ```
///
/// Declared, a missing encoder fails the build (THOR-B010, THOR-B013 for
/// AVIF); left out, the defaults apply and a missing encoder is a warning
/// (sizes only).
class ImagesConfig {
  /// The config.
  const ImagesConfig({
    this.widths = defaultWidths,
    this.quality = 80,
    this.avif = false,
    this.avifQuality = 50,
    this.remote = const [],
    this.declared = false,
  });

  /// Widths when the pubspec names none.
  static const defaultWidths = [640, 1280, 1920];

  /// The variants' widths, ascending (an image narrower than one gets its
  /// own width instead: never upscaled).
  final List<int> widths;

  /// WebP quality.
  final int quality;

  /// AVIF quality (`-quality` of ImageMagick): 50 looks like WebP at 80
  /// and weighs about half.
  final int avifQuality;

  /// Whether AVIF variants are made too (`formats: [webp, avif]`).
  final bool avif;

  /// The origins (`https://cdn.example.com`) whose pictures the app's server
  /// resizes as they are asked for: `Image.network` of one gets a `srcset`.
  final List<String> remote;

  /// What a server app's manifest says of [remote], or `null` with none.
  RemoteImages? get remoteImages => remote.isEmpty
      ? null
      : RemoteImages(origins: remote, widths: widths, quality: quality);

  /// Whether the pubspec has a `thor.images` section.
  final bool declared;

  /// The config of [project]'s pubspec.
  factory ImagesConfig.of(Project project) {
    final pubspec = loadYaml(
      File(project.path('pubspec.yaml')).readAsStringSync(),
    );
    final thor = pubspec is YamlMap ? pubspec['thor'] : null;
    final images = thor is YamlMap ? thor['images'] : null;
    if (images == null) return const ImagesConfig();
    ThorException bad(String what) =>
        ThorException('thor.images in pubspec.yaml: $what');
    if (images is! YamlMap) {
      throw bad('must be a map (widths, quality, formats)');
    }
    for (final key in images.keys) {
      if (!const {
        'widths',
        'quality',
        'formats',
        'avif_quality',
        'remote',
      }.contains(key)) {
        throw bad(
          'unknown key "$key" (widths, quality, formats, avif_quality, '
          'remote)',
        );
      }
    }
    final formats = images['formats'] ?? const ['webp'];
    if (formats is! List ||
        !formats.contains('webp') ||
        formats.any((f) => f != 'webp' && f != 'avif')) {
      throw bad('formats must list webp, and may add avif');
    }
    final rawWidths = images['widths'] ?? defaultWidths;
    if (rawWidths is! List ||
        rawWidths.isEmpty ||
        rawWidths.any((w) => w is! int || w < 16 || w > 8192)) {
      throw bad('widths must be a list of px between 16 and 8192');
    }
    final quality = images['quality'] ?? 80;
    if (quality is! int || quality < 1 || quality > 100) {
      throw bad('quality must be an integer from 1 to 100');
    }
    final avifQuality = images['avif_quality'] ?? 50;
    if (avifQuality is! int || avifQuality < 1 || avifQuality > 100) {
      throw bad('avif_quality must be an integer from 1 to 100');
    }
    final rawRemote = images['remote'] ?? const <Object?>[];
    if (rawRemote is! List) {
      throw bad('remote must be a list of hosts, like [cdn.example.com]');
    }
    final remote = <String>{};
    for (final site in rawRemote) {
      final origin = site is String ? RemoteImages.originOf(site) : null;
      if (origin == null) {
        throw bad(
          'remote: "$site" is not a host (cdn.example.com) or an origin '
          '(http://localhost:9000): no path, no wildcard',
        );
      }
      remote.add(origin);
    }
    return ImagesConfig(
      widths: ({for (final w in rawWidths) w as int}.toList()..sort()),
      quality: quality,
      avif: formats.contains('avif'),
      avifQuality: avifQuality,
      remote: remote.toList(),
      declared: true,
    );
  }
}

/// Runs an encoder: `(executable, args)` → throws on failure.
typedef Encode = Future<void> Function(String executable, List<String> args);

Future<void> _run(String executable, List<String> args) async {
  final r = await Process.run(executable, args);
  if (r.exitCode != 0) {
    throw ThorException(
      '$executable ${args.join(' ')} failed (${r.exitCode})\n${r.stderr}',
    );
  }
}

/// The path of [tool] on `PATH`, or `null`.
String? findTool(String tool) {
  final r = Process.runSync('which', [tool]);
  final out = (r.stdout as String).trim();
  return r.exitCode == 0 && out.isNotEmpty ? out : null;
}

/// An ImageMagick on `PATH` that writes AVIF (`magick -list format` says
/// so), or `null`. ImageMagick, not `avifenc`: it resizes too.
String? findAvifEncoder() {
  final magick = findTool('magick');
  if (magick == null) return null;
  final r = Process.runSync(magick, ['-list', 'format']);
  if (r.exitCode != 0) return null;
  final writes = RegExp(r'^\s*AVIF\*?\s+\S+\s+r?w', multiLine: true);
  return writes.hasMatch(r.stdout as String) ? magick : null;
}

/// The build's image step.
class ImagePipeline {
  /// A pipeline for [project] with [config]; [cwebp] and [magick] are the
  /// encoders' paths (`null`: none installed), [encode] how they run.
  ImagePipeline(
    this.project, {
    ImagesConfig? config,
    String? cwebp,
    String? magick,
    bool findEncoder = true,
    Encode? encode,
  }) : config = config ?? ImagesConfig.of(project),
       cwebp = cwebp ?? (findEncoder ? findTool('cwebp') : null),
       _magick = magick,
       _findEncoder = findEncoder,
       _encode = encode ?? _run;

  /// The project.
  final Project project;

  /// What its pubspec asks for.
  final ImagesConfig config;

  /// The WebP encoder, or `null`.
  final String? cwebp;

  final String? _magick;
  final bool _findEncoder;

  /// The AVIF encoder (an ImageMagick that writes AVIF), or `null`; looked
  /// up only when the config asks for AVIF.
  late final String? magick =
      _magick ?? (_findEncoder && config.avif ? findAvifEncoder() : null);

  final Encode _encode;

  /// The images of `web/images/`, site-relative (`images/hero.jpg`).
  List<String> sources() {
    final dir = Directory(project.path(p.join('web', imagesDir)));
    if (!dir.existsSync()) return const [];
    return [
      for (final f in dir.listSync(recursive: true).whereType<File>())
        if (_raster.contains(p.extension(f.path).toLowerCase()))
          p.posix.joinAll(
            p.split(p.relative(f.path, from: project.path('web'))),
          ),
    ]..sort();
  }

  /// Every image measured, no variants: what `thor dev` serves, so a page
  /// has the same `width`/`height` as in release.
  ImageManifest measure() => ImageManifest({
    for (final name in sources()) name: _entry(name, _size(name)),
  });

  /// Measures every image and writes its WebP variants into [siteDir]
  /// (`build/site` or `build/public`), next to where `web/` is copied.
  Future<ImageManifest> build(String siteDir) async {
    final names = sources();
    if (names.isEmpty) return ImageManifest.empty;
    final encoder = cwebp;
    if (encoder == null) {
      final message = thorError(
        'THOR-B010',
        'no cwebp on PATH: install libwebp (brew install webp, '
            'apt install webp) for the image variants',
      );
      if (config.declared) throw ThorException(message);
      Say.warn('$message; only their sizes this time.');
      return measure();
    }
    final avifEncoder = config.avif ? magick : null;
    if (config.avif && avifEncoder == null) {
      throw ThorException(
        thorError(
          'THOR-B013',
          'thor.images.formats asks for avif and no ImageMagick on PATH '
              'writes AVIF (brew install imagemagick, apt install '
              'imagemagick libheif1)',
        ),
      );
    }
    final cache = Directory(project.path('.dart_tool/thor/images'))
      ..createSync(recursive: true);
    final images = <String, ImageEntry>{};
    for (final name in names) {
      final size = _size(name);
      final source = File(project.path(p.join('web', name)));
      final raw = source.readAsBytesSync();
      if (p.extension(name).toLowerCase() == '.gif' ||
          // web: cwebp ignores EXIF orientation and drops it, so a
          // rotated JPEG would come out sideways; the original (which the
          // browser rotates) is the only honest source.
          jpegOrientation(raw) > 1 ||
          // web: cwebp rejects an animated WebP and keeps one frame of an
          // APNG; both stay as they are.
          isAnimatedImage(raw)) {
        images[name] = _entry(name, size);
        continue;
      }
      final original = raw.length;
      final input = contentHash(raw);
      final variants = <ImageVariant>[];
      for (final width in _targets(size.width)) {
        final cached = File(
          p.join(cache.path, '$input-$width-q${config.quality}.webp'),
        );
        if (!cached.existsSync()) {
          final tmp = File('${cached.path}.tmp');
          await _encode(encoder, [
            '-quiet',
            '-mt',
            '-q',
            '${config.quality}',
            if (width < size.width) ...['-resize', '$width', '0'],
            source.path,
            '-o',
            tmp.path,
          ]);
          tmp.renameSync(cached.path);
        }
        final bytes = cached.readAsBytesSync();
        // At the image's own width, a WebP no smaller than the original
        // (a flat PNG) is dropped: the original is the better file.
        if (width == size.width && bytes.length >= original) continue;
        // Named by what it is made from (the source and the parameters),
        // not by the encoder's bytes: the same HTML on every machine,
        // whatever its cwebp version, and a new name when the source or
        // the parameters change.
        final stem = p.posix.withoutExtension(name);
        final key = contentHash(
          utf8.encode('$input|$width|q${config.quality}|webp'),
        );
        final src = '$stem-$width.$key.webp';
        final out = File(p.join(siteDir, src));
        out.parent.createSync(recursive: true);
        out.writeAsBytesSync(bytes);
        variants.add(ImageVariant(width: width, type: 'image/webp', src: src));
      }
      if (avifEncoder != null) {
        variants.addAll(
          await _avif(avifEncoder, siteDir, name, source, input, size, {
            for (final v in variants)
              v.width: File(p.join(siteDir, v.src)).lengthSync(),
          }, original),
        );
      }
      images[name] = _entry(name, size, variants);
    }
    return ImageManifest(images);
  }

  /// The AVIF variants of [name]: the same widths as its WebP ones, each
  /// kept only when smaller than the WebP of that width ([webp], width →
  /// its size) or, without one, than the original.
  Future<List<ImageVariant>> _avif(
    String encoder,
    String siteDir,
    String name,
    File source,
    String input,
    ImageSize size,
    Map<int, int> webp,
    int original,
  ) async {
    final cache = project.path('.dart_tool/thor/images');
    final out = <ImageVariant>[];
    for (final width in _targets(size.width)) {
      final cached = File(
        p.join(cache, '$input-$width-q${config.avifQuality}.avif'),
      );
      if (!cached.existsSync()) {
        final tmp = '${cached.path}.tmp';
        await _encode(encoder, [
          source.path,
          if (width < size.width) ...['-resize', '${width}x'],
          '-quality',
          '${config.avifQuality}',
          'avif:$tmp',
        ]);
        File(tmp).renameSync(cached.path);
      }
      final bytes = cached.readAsBytesSync();
      if (bytes.length >= (webp[width] ?? original)) continue;
      final stem = p.posix.withoutExtension(name);
      final key = contentHash(
        utf8.encode('$input|$width|q${config.avifQuality}|avif'),
      );
      final src = '$stem-$width.$key.avif';
      File(p.join(siteDir, src))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      out.add(ImageVariant(width: width, type: 'image/avif', src: src));
    }
    return out;
  }

  /// The widths to make for an image [width] px wide: the configured ones
  /// below it, plus its own width (never upscaled).
  List<int> _targets(int width) => {
    for (final w in config.widths)
      if (w < width) w,
    width,
  }.toList()..sort();

  ImageSize _size(String name) {
    final file = File(project.path(p.join('web', name)));
    final size = readImageSize(file.readAsBytesSync());
    if (size == null) {
      throw ThorException(
        thorError(
          'THOR-B011',
          'web/$name is not a PNG, JPEG, WebP or GIF the build can read '
              '(cut short, or another format with that extension)',
        ),
      );
    }
    return size;
  }

  static ImageEntry _entry(
    String name,
    ImageSize size, [
    List<ImageVariant> variants = const [],
  ]) => ImageEntry(
    width: size.width,
    height: size.height,
    src: name,
    variants: variants,
  );
}

/// Writes [manifest] to [path] (sorted JSON: same images, same bytes).
void writeImageManifest(ImageManifest manifest, String path) {
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
    );
}

/// Where a build leaves an app's manifest.
String buildManifestPath(Project project) => project.path(imageManifestPath);

/// Where `thor dev` leaves the measured manifest.
String devManifestPath(Project project) =>
    project.path('.dart_tool/thor/images.json');
