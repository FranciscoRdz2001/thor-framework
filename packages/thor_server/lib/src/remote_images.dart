import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;

import '../image_bytes.dart';
import '../image_manifest.dart';
import 'dev.dart';
import 'handler.dart';
import 'http_client.dart';
import 'http_types.dart';

/// Runs the WebP encoder: throws when it fails or outlives its time.
typedef EncodeWebp = Future<void> Function(String encoder, List<String> args);

/// The `cwebp` of this machine, or `null`. Looked up in `PATH` by hand: a
/// container without a shell has no `which` either.
String? findWebpEncoder() {
  final path = Platform.environment['PATH'] ?? '';
  final name = Platform.isWindows ? 'cwebp.exe' : 'cwebp';
  for (final dir in path.split(Platform.isWindows ? ';' : ':')) {
    if (dir.isEmpty) continue;
    final file = '$dir${Platform.pathSeparator}$name';
    if (File(file).existsSync()) return file;
  }
  return null;
}

/// Answers [RemoteImages.path]: the pictures of the sites the app names, as
/// WebP at the widths it names, each made once and kept on disk (every
/// isolate and the next start of the server find it there).
///
/// Whatever goes wrong (the site is down, the encoder fails, too many at
/// once), and for a picture that is better as it is (animated, turned by its
/// EXIF, already smaller), the answer is a redirect to the original: a page
/// never loses a picture because of this.
class RemoteImageServer {
  /// Serves [config] with [encoder] (`cwebp`), keeping the files in [cache].
  RemoteImageServer(
    this.config, {
    required this.encoder,
    required this.cache,
    ThorHttpClient? client,
    EncodeWebp? encode,
    int? encoders,
    this.maxWaiting = 48,
    this.maxCacheBytes = 512 << 20,
    this.freshFor = const Duration(days: 1),
    DateTime Function() now = DateTime.now,
  }) : _client =
           client ??
           // No redirects: only the sites the app names are ever asked.
           ThorHttpClient(
             maxRedirects: 0,
             maxResponseBytes: 12 << 20,
             maxConnectionsPerHost: 8,
           ),
       _encode = encode ?? _run,
       _now = now,
       // One isolate per core, up to 4: together they leave the machine
       // cores for the pages.
       _free = encoders ?? math.max(1, Platform.numberOfProcessors ~/ 4);

  /// The one of this process, or `null` when its manifest asks for none or
  /// there is no encoder or no folder to write in.
  static RemoteImageServer? of(ImageManifest manifest) {
    final config = manifest.remote;
    final encoder = config == null ? null : findWebpEncoder();
    if (config == null || encoder == null) return null;
    final cache = _cacheDir();
    return cache == null
        ? null
        : RemoteImageServer(config, encoder: encoder, cache: cache);
  }

  /// `THOR_IMAGE_CACHE`, else a folder beside the build (`thor dev`: beside
  /// its other files), else a private one of this process.
  static Directory? _cacheDir() {
    final named = Platform.environment['THOR_IMAGE_CACHE'];
    final wanted = named != null && named.isNotEmpty
        ? named
        : ThorDev.enabled
        ? '.dart_tool/thor/remote_images'
        : 'build/remote_images';
    try {
      return Directory(wanted)..createSync(recursive: true);
    } on FileSystemException {
      try {
        return Directory.systemTemp.createTempSync('thor_images_');
      } on FileSystemException catch (e) {
        stderr.writeln('[thor] no folder for the remote images: $e');
        return null;
      }
    }
  }

  /// What it may fetch and make.
  final RemoteImages config;

  /// The `cwebp` it runs.
  final String encoder;

  /// Where the pictures are kept.
  final Directory cache;

  /// How many pictures may be on their way at once; one more gets the
  /// original.
  final int maxWaiting;

  /// The most the folder holds; above it, the oldest files leave.
  final int maxCacheBytes;

  /// How long a picture is served without asking its site again. After that
  /// it is still served while a new one is made.
  final Duration freshFor;

  final ThorHttpClient _client;
  final EncodeWebp _encode;
  final DateTime Function() _now;

  /// The pictures this isolate is making, by file.
  final _making = <String, Future<bool>>{};
  int _free;
  final _queue = <Completer<void>>[];
  int _written = 0;

  /// More pixels than this are not decoded (a small file may say it is
  /// enormous).
  static const _maxPixels = 50000000;

  /// The answer to `GET` [uri].
  Future<ThorResponse> respond(Uri uri, {String? ifNoneMatch}) async {
    final String? src;
    final int? width;
    try {
      src = uri.queryParameters['src'];
      width = int.tryParse(uri.queryParameters['w'] ?? '');
    } on FormatException {
      return _notFound();
    }
    if (src == null ||
        width == null ||
        !config.widths.contains(width) ||
        !config.allows(src)) {
      return _notFound();
    }
    final file = _fileOf(src, width);
    var stat = file.statSync();
    if (stat.type == FileSystemEntityType.notFound) {
      if (!await _make(src, width, file)) return _original(src, keep: false);
      stat = file.statSync();
    } else if (_now().difference(stat.modified) > freshFor) {
      unawaited(_make(src, width, file));
    }
    // An empty file: the original is the better one.
    if (stat.size <= 0) return _original(src, keep: true);
    final etag =
        '"${stat.modified.millisecondsSinceEpoch.toRadixString(36)}-'
        '${stat.size.toRadixString(36)}"';
    final headers = {
      HttpHeader.contentType: 'image/webp',
      HttpHeader.cacheControl: _public,
      HttpHeader.etag: etag,
      _nosniff: 'nosniff',
    };
    if (ifNoneMatch != null && matchIfNoneMatch(ifNoneMatch, etag) != null) {
      return ThorResponse(304, headers: headers);
    }
    try {
      return ThorResponse(
        200,
        headers: headers,
        body: await file.readAsBytes(),
      );
    } on FileSystemException {
      // Cleaned up since the look above.
      return _original(src, keep: false);
    }
  }

  static const _nosniff = HttpHeader('x-content-type-options');
  static const _public = 'public, max-age=86400, stale-while-revalidate=604800';

  static ThorResponse _notFound() => ThorResponse(
    404,
    headers: const {
      HttpHeader.contentType: 'text/plain; charset=utf-8',
      HttpHeader.cacheControl: 'no-store',
    },
    body: utf8.encode('Not Found'),
  );

  /// To the original; [keep]: it will be the answer tomorrow too.
  static ThorResponse _original(String src, {required bool keep}) =>
      ThorResponse(
        302,
        headers: {
          HttpHeader.location: '${Uri.parse(src)}',
          HttpHeader.cacheControl: keep ? _public : 'no-store',
        },
      );

  // The whole hash: the name decides which picture is served.
  File _fileOf(String src, int width) {
    final key = sha256.convert(
      utf8.encode('$width|q${config.quality}|webp|$src'),
    );
    return File('${cache.path}${Platform.pathSeparator}$key.webp');
  }

  /// Makes [file]; `false` when it could not. Requests for the same picture
  /// share the work.
  Future<bool> _make(String src, int width, File file) {
    final making = _making[file.path];
    if (making != null) return making;
    if (_making.length >= maxWaiting) return Future.value(false);
    final made = _fetchAndEncode(src, width, file);
    _making[file.path] = made;
    return made.whenComplete(() {
      _making.remove(file.path);
    });
  }

  Future<bool> _fetchAndEncode(String src, int width, File file) async {
    final stem = '${file.path}.$pid.${_now().microsecondsSinceEpoch}';
    final input = File('$stem.in.tmp'), output = File('$stem.out.tmp');
    try {
      final bytes = (await _client.get(Uri.parse(src))).ensureOk().bytes;
      final size = readImageSize(bytes);
      final keepsOriginal =
          size == null ||
          size.width * size.height > _maxPixels ||
          // web: cwebp keeps one frame of an animation and drops the EXIF
          // orientation; a GIF is one of the two or tiny.
          bytes[0] == 0x47 ||
          isAnimatedImage(bytes) ||
          jpegOrientation(bytes) > 1;
      if (!keepsOriginal) {
        await input.writeAsBytes(bytes);
        await _slot();
        try {
          await _encode(encoder, [
            '-quiet',
            '-q',
            '${config.quality}',
            if (width < size.width) ...['-resize', '$width', '0'],
            input.path,
            '-o',
            output.path,
          ]);
        } finally {
          _release();
        }
      }
      if (keepsOriginal || output.lengthSync() >= bytes.length) {
        await output.writeAsBytes(const []);
      }
      // In one step: another isolate never reads half a picture.
      await output.rename(file.path);
      if (++_written % 64 == 0) await _sweep();
      return true;
    } on Object catch (e) {
      // Whatever another site sends, the visitor gets the original; and no one
      // waits for the renewal of an old picture, so nothing may escape it.
      stderr.writeln(
        // No query string in the logs: a signed URL carries its key there.
        '[thor] image ${ThorDev.terminalSafe(src.split('?').first, 200)}: '
        '${ThorDev.terminalSafe('$e', 300)}',
      );
      return false;
    } finally {
      for (final tmp in [input, output]) {
        if (tmp.existsSync()) tmp.deleteSync();
      }
    }
  }

  Future<void> _slot() async {
    if (_free > 0) {
      _free--;
      return;
    }
    final turn = Completer<void>();
    _queue.add(turn);
    await turn.future;
  }

  void _release() => _queue.isEmpty ? _free++ : _queue.removeAt(0).complete();

  /// Keeps the folder under [maxCacheBytes]: the oldest files leave, and the
  /// leftovers of a server that was stopped halfway.
  Future<void> _sweep() async {
    final files = <(File, FileStat)>[];
    var total = 0;
    await for (final entity in cache.list()) {
      if (entity is! File) continue;
      final stat = entity.statSync();
      final leftover =
          entity.path.endsWith('.tmp') &&
          _now().difference(stat.modified) > const Duration(hours: 1);
      if (leftover) {
        await _delete(entity);
      } else if (entity.path.endsWith('.webp')) {
        files.add((entity, stat));
        total += stat.size;
      }
    }
    if (total <= maxCacheBytes) return;
    files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    for (final (file, stat) in files) {
      if (total <= maxCacheBytes * 3 ~/ 4) break;
      await _delete(file);
      total -= stat.size;
    }
  }

  // Another isolate may have deleted it first.
  static Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      return;
    }
  }

  static Future<void> _run(String encoder, List<String> args) async {
    final process = await Process.start(encoder, args);
    final errors = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    unawaited(process.stdout.drain<void>());
    final code = await process.exitCode.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    if (code != 0) {
      throw ProcessException(encoder, args, (await errors).trim(), code);
    }
  }
}
