/// The image manifest: the contract between the build, which makes each
/// image's variants, and the renderer, which writes `srcset`, `sizes` and
/// the intrinsic `width`/`height` of `Image.asset`.
///
/// ```json
/// {"version": 1, "images": {
///   "images/hero.jpg": {"width": 2400, "height": 1600, "src": "images/hero-1280.3f9a1c2e.webp",
///     "variants": [{"width": 640, "type": "image/webp", "src": "images/hero-640.0b1d2e3f.webp"},
///                  {"width": 1280, "type": "image/webp", "src": "images/hero-1280.3f9a1c2e.webp"}]}}}
/// ```
///
/// Keys are the names an app passes to `Image.asset` (site-relative, no
/// leading slash). `src` is the fallback the `<img>` keeps; `variants`
/// are sorted by type then width. A manifest with no variants (`thor dev`,
/// or a build without an encoder) still gives the sizes, so the page never
/// shifts while an image loads.
///
/// A server app that resizes the pictures of other sites also has `remote`
/// ([RemoteImages]):
///
/// ```json
/// {"version": 1, "images": {}, "remote": {
///   "origins": ["https://cdn.example.com"], "widths": [640, 1280], "quality": 80}}
/// ```
///
/// No `dart:io` here: the widget that reads it also compiles for the
/// browser. Loading it from a file is `loadImageManifest` of
/// `package:thor_server/thor_server.dart`.
library;

/// Every image a build knows, by the name `Image.asset` uses.
class ImageManifest {
  /// A manifest with [images], and the pictures of other sites the server
  /// resizes ([remote]).
  const ImageManifest(this.images, {this.remote});

  /// No images: `Image.asset` renders what the app wrote.
  static const empty = ImageManifest({});

  /// Name → its entry.
  final Map<String, ImageEntry> images;

  /// The other sites whose pictures the app's server resizes
  /// (`thor.images.remote`), or `null`.
  final RemoteImages? remote;

  /// The same images with another [remote].
  ImageManifest withRemote(RemoteImages? remote) =>
      ImageManifest(images, remote: remote);

  /// The entry of [name] (with or without a leading `/`), or `null`.
  ImageEntry? operator [](String name) =>
      images[name.startsWith('/') ? name.substring(1) : name];

  /// Whether it knows no image, here or on another site.
  bool get isEmpty => images.isEmpty && remote == null;

  /// Reads the JSON the build writes. A shape it doesn't know throws a
  /// [FormatException] naming the entry.
  factory ImageManifest.fromJson(Object? json) {
    if (json is! Map || json['version'] != 1 || json['images'] is! Map) {
      throw const FormatException(
        'not an image manifest (expected {"version": 1, "images": {...}})',
      );
    }
    return ImageManifest({
      for (final MapEntry(:key, :value) in (json['images'] as Map).entries)
        key as String: ImageEntry._fromJson(key, value),
    }, remote: RemoteImages._fromJson(json['remote']));
  }

  /// The JSON the build writes (keys sorted, so a rebuild of the same
  /// images writes the same bytes).
  Map<String, Object?> toJson() => {
    'version': 1,
    'images': {
      for (final name in images.keys.toList()..sort())
        name: images[name]!.toJson(),
    },
    'remote': ?remote?.toJson(),
  };
}

/// One image: its intrinsic size and the files the build made from it.
class ImageEntry {
  /// An image [width]×[height] px whose fallback is [src].
  const ImageEntry({
    required this.width,
    required this.height,
    required this.src,
    this.variants = const [],
  });

  /// Intrinsic width, px.
  final int width;

  /// Intrinsic height, px.
  final int height;

  /// The file the `<img>` keeps in `src` (site-relative).
  final String src;

  /// The same picture at other widths or formats.
  final List<ImageVariant> variants;

  /// The media types of [variants], in order (`image/avif` first when the
  /// build made it: the `<source>` the browser tries first).
  List<String> get types {
    final all = {for (final v in variants) v.type}.toList();
    int rank(String t) => t == 'image/avif' ? 0 : 1;
    return all..sort((a, b) => rank(a).compareTo(rank(b)));
  }

  /// The variants of [type], narrowest first.
  List<ImageVariant> ofType(String type) => [
    for (final v in variants)
      if (v.type == type) v,
  ]..sort((a, b) => a.width.compareTo(b.width));

  static ImageEntry _fromJson(String name, Object? json) {
    FormatException bad(String what) =>
        FormatException('image manifest: "$name" $what');
    if (json is! Map) throw bad('is not an object');
    final width = json['width'];
    final height = json['height'];
    final src = json['src'];
    if (width is! int || width <= 0 || height is! int || height <= 0) {
      throw bad('needs a positive integer width and height');
    }
    if (src is! String || src.isEmpty) throw bad('needs a src');
    final raw = json['variants'] ?? const <Object?>[];
    if (raw is! List) throw bad('has variants that are not a list');
    return ImageEntry(
      width: width,
      height: height,
      src: src,
      variants: [for (final v in raw) ImageVariant._fromJson(name, v)],
    );
  }

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'width': width,
    'height': height,
    'src': src,
    if (variants.isNotEmpty) 'variants': [for (final v in variants) v.toJson()],
  };
}

/// A file the build made from an image: [width] px wide, of [type].
class ImageVariant {
  /// A variant at [src].
  const ImageVariant({
    required this.width,
    required this.type,
    required this.src,
  });

  /// Its width, px (its height keeps the image's ratio).
  final int width;

  /// Its media type (`image/webp`, `image/avif`, `image/jpeg`…).
  final String type;

  /// Where it is (site-relative, content-hashed).
  final String src;

  static ImageVariant _fromJson(String name, Object? json) {
    if (json is! Map ||
        json['width'] is! int ||
        (json['width'] as int) <= 0 ||
        json['type'] is! String ||
        json['src'] is! String) {
      throw FormatException(
        'image manifest: "$name" has a variant without width, type and src',
      );
    }
    return ImageVariant(
      width: json['width'] as int,
      type: json['type'] as String,
      src: json['src'] as String,
    );
  }

  /// Its JSON.
  Map<String, Object?> toJson() => {'width': width, 'type': type, 'src': src};
}

/// The pictures of other sites the app's server resizes: an `Image.network`
/// from one of [origins] gets a `srcset` of URLs of the app, and the server
/// fetches the original once, makes the WebP of the width asked for and
/// keeps it.
///
/// It comes from the pubspec (`thor.images.remote`) through the manifest, so
/// what the page writes and what the server answers are always the same.
class RemoteImages {
  /// The pictures of [origins] at [widths], as WebP of [quality].
  const RemoteImages({
    required this.origins,
    required this.widths,
    this.quality = 80,
  });

  /// Where the server answers them.
  static const path = '/_thor/image';

  /// The sites, as `https://cdn.example.com`: nothing else is ever fetched.
  final List<String> origins;

  /// The widths it makes, px, ascending. A picture narrower than one is
  /// never enlarged.
  final List<int> widths;

  /// WebP quality, 1–100.
  final int quality;

  /// The origin [site] names: a host (`cdn.example.com`, https) or an origin
  /// (`http://localhost:9000`). `null` when it is anything more.
  static String? originOf(String site) {
    final uri = Uri.tryParse(site.contains('://') ? site : 'https://$site');
    if (uri == null ||
        !(uri.isScheme('https') || uri.isScheme('http')) ||
        !_host.hasMatch(uri.host) ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return uri.origin;
  }

  static final _host = RegExp(r'^[a-z0-9.\-]+$|^[0-9a-f:]+$');

  /// Whether the server resizes the picture at [url]: it is on one of
  /// [origins], and not an SVG or a GIF (they stay as they are).
  bool allows(String url) {
    if (!url.startsWith('http')) return false;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.isScheme('https') || uri.isScheme('http')) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    final file = uri.path.toLowerCase();
    return !file.endsWith('.svg') &&
        !file.endsWith('.gif') &&
        origins.contains(uri.origin);
  }

  /// Width → URL of the picture at [url], for a `srcset`; empty when the
  /// server doesn't resize it. Drawn at most [slot] px wide, only the widths
  /// a screen can use: up to the first that fills it at three pixels per px.
  Map<int, String> variantsOf(String url, {double slot = double.infinity}) {
    if (!allows(url)) return const {};
    final variants = <int, String>{};
    for (final width in widths) {
      variants[width] = urlFor(url, width);
      if (width >= slot * 3) break;
    }
    return variants;
  }

  /// The app's URL of the picture at [url], [width] px wide.
  static String urlFor(String url, int width) =>
      // `:` and `/` are legal in a query, and there are many per page.
      '$path?w=$width&src=${Uri.encodeQueryComponent(url).replaceAll('%3A', ':').replaceAll('%2F', '/')}';

  static RemoteImages? _fromJson(Object? json) {
    if (json == null) return null;
    if (json case {
      'origins': final List<Object?> origins,
      'widths': final List<Object?> widths,
      'quality': final int quality,
    } when origins.every((o) => o is String) && widths.every((w) => w is int)) {
      return RemoteImages(
        origins: origins.cast(),
        widths: widths.cast(),
        quality: quality,
      );
    }
    throw const FormatException(
      'image manifest: "remote" needs origins, widths and quality',
    );
  }

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'origins': origins,
    'widths': widths,
    'quality': quality,
  };
}
