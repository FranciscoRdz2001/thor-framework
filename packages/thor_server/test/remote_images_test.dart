import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:thor_server/image_bytes.dart';
import 'package:thor_server/src/remote_images.dart';
import 'package:thor_server/thor_server.dart';

/// A PNG header of [width]×[height], padded to [length] bytes: enough for
/// the size, never decoded here.
Uint8List _png(int width, int height, {int length = 1000}) {
  final data = ByteData(length);
  const head = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13];
  for (final (i, b) in [...head, ...'IHDR'.codeUnits].indexed) {
    data.setUint8(i, b);
  }
  data
    ..setUint32(16, width)
    ..setUint32(20, height);
  return data.buffer.asUint8List();
}

void main() {
  late Directory cache;
  late HttpServer site;
  late String origin;
  late Map<String, Object> pictures; // path → bytes, or a status
  late List<String> asked;
  late List<List<String>> encoded;
  late DateTime now;
  Completer<void>? gate;

  setUp(() async {
    cache = Directory.systemTemp.createTempSync('thor_remote_');
    site = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${site.port}';
    pictures = {'/a.png': _png(1000, 500)};
    asked = [];
    encoded = [];
    now = DateTime.now();
    gate = null;
    site.listen((request) async {
      asked.add('${request.uri}');
      await gate?.future;
      switch (pictures[request.uri.path]) {
        case final List<int> bytes:
          request.response.add(bytes);
        case final int status when status >= 300 && status < 400:
          request.response
            ..statusCode = status
            ..headers.set('location', '$origin/a.png');
        case final int status:
          request.response.statusCode = status;
        default:
          request.response.statusCode = 404;
      }
      await request.response.close();
    });
  });
  tearDown(() async {
    await site.close(force: true);
    cache.deleteSync(recursive: true);
  });

  RemoteImageServer images({
    int encodedSize = 100,
    int maxWaiting = 48,
    int maxCacheBytes = 1 << 20,
    bool fails = false,
    bool breaks = false,
  }) => RemoteImageServer(
    RemoteImages(origins: [origin], widths: const [320, 640, 1280]),
    encoder: 'cwebp',
    cache: cache,
    encoders: 2,
    maxWaiting: maxWaiting,
    maxCacheBytes: maxCacheBytes,
    now: () => now,
    encode: (_, args) async {
      if (fails) throw const ProcessException('cwebp', [], 'broken', 1);
      if (breaks) throw RangeError('a bug');
      encoded.add(args);
      File(args.last).writeAsBytesSync(List.filled(encodedSize, 7));
    },
  );

  Uri url(String path, int width) =>
      Uri.parse(RemoteImages.urlFor('$origin$path', width));
  List<String> kept() => [
    for (final f in cache.listSync()) f.uri.pathSegments.last,
  ];

  test('makes a picture once, at the width asked for', () async {
    final server = images();
    final first = await server.respond(url('/a.png', 320));
    expect(first.status, 200);
    expect(first.headers[HttpHeader.contentType], 'image/webp');
    expect(first.headers[HttpHeader.cacheControl], startsWith('public'));
    expect(first.body, hasLength(100));
    expect(encoded.single, containsAllInOrder(['-resize', '320', '0']));

    await server.respond(url('/a.png', 320));
    // Another isolate, or the next start: the file is there.
    await images().respond(url('/a.png', 320));
    expect(asked, hasLength(1));
    expect(encoded, hasLength(1));
    expect(kept(), hasLength(1), reason: 'no temporary file is left');
  });

  test('never enlarges', () async {
    await images().respond(url('/a.png', 1280));
    expect(encoded.single, isNot(contains('-resize')));
  });

  test('a browser that has it gets a 304', () async {
    final server = images();
    final tag = (await server.respond(
      url('/a.png', 320),
    )).headers[HttpHeader.etag]!;
    final again = await server.respond(url('/a.png', 320), ifNoneMatch: tag);
    expect(again.status, 304);
    expect(again.body, isEmpty);
  });

  test('visitors at the same time share the work', () async {
    gate = Completer();
    final server = images();
    final all = Future.wait([
      for (var i = 0; i < 5; i++) server.respond(url('/a.png', 320)),
    ]);
    gate!.complete();
    expect((await all).map((r) => r.status), everyElement(200));
    expect(asked, hasLength(1));
  });

  group('answers with the original', () {
    Future<void> expectOriginal(
      ThorResponse r,
      String path, {
      required bool kept,
    }) async {
      expect(r.status, 302);
      expect(r.headers[HttpHeader.location], '$origin$path');
      expect(
        r.headers[HttpHeader.cacheControl],
        kept ? startsWith('public') : 'no-store',
      );
    }

    test('when its site fails, and asks again later', () async {
      pictures['/b.png'] = 503;
      final server = images();
      await expectOriginal(
        await server.respond(url('/b.png', 320)),
        '/b.png',
        kept: false,
      );
      pictures['/b.png'] = _png(900, 900);
      expect((await server.respond(url('/b.png', 320))).status, 200);
    });

    test('when the encoder fails', () async {
      await expectOriginal(
        await images(fails: true).respond(url('/a.png', 320)),
        '/a.png',
        kept: false,
      );
      expect(kept(), isEmpty);
    });

    test('when a bug stops it, also while renewing an old one', () async {
      expect((await images().respond(url('/a.png', 320))).status, 200);
      final broken = images(breaks: true);
      expect((await broken.respond(url('/a.png', 640))).status, 302);
      now = now.add(const Duration(days: 2));
      expect((await broken.respond(url('/a.png', 320))).status, 200);
      await pumpEventQueue(times: 200);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(asked, hasLength(3));
      expect(kept(), hasLength(1));
    });

    test('when it is the smaller file, and remembers it', () async {
      final server = images(encodedSize: 1000);
      for (var i = 0; i < 2; i++) {
        await expectOriginal(
          await server.respond(url('/a.png', 320)),
          '/a.png',
          kept: true,
        );
      }
      expect(asked, hasLength(1));
    });

    test('when it is not a picture it can turn into WebP', () async {
      pictures['/page.png'] = '<html></html>'.codeUnits;
      pictures['/moves.png'] = 'GIF89a\x40\x01\x40\x01\x00\x00'.codeUnits;
      pictures['/bomb.png'] = _png(60000, 60000);
      final server = images();
      for (final path in ['/page.png', '/moves.png', '/bomb.png']) {
        await expectOriginal(
          await server.respond(url(path, 320)),
          path,
          kept: true,
        );
      }
      expect(encoded, isEmpty);
    });

    test('when too many are on their way', () async {
      gate = Completer();
      pictures['/b.png'] = _png(900, 900);
      final server = images(maxWaiting: 1);
      final first = server.respond(url('/a.png', 320));
      await expectOriginal(
        await server.respond(url('/b.png', 320)),
        '/b.png',
        kept: false,
      );
      gate!.complete();
      expect((await first).status, 200);
    });

    test('when its site redirects: nothing else is fetched', () async {
      pictures['/moved.png'] = 302;
      await expectOriginal(
        await images().respond(url('/moved.png', 320)),
        '/moved.png',
        kept: false,
      );
      expect(asked, ['/moved.png']);
    });
  });

  test('another site, another width or a broken URL is a 404', () async {
    final server = images();
    for (final uri in [
      RemoteImages.urlFor('https://other.example/a.png', 320),
      RemoteImages.urlFor('http://127.0.0.1:1/a.png', 320),
      RemoteImages.urlFor('$origin@evil.example/a.png', 320),
      RemoteImages.urlFor('$origin/a.png', 321),
      RemoteImages.urlFor('file:///etc/passwd', 320),
      '${RemoteImages.path}?w=320',
      '${RemoteImages.path}?src=$origin/a.png',
      '${RemoteImages.path}?w=320&src=%FF',
      RemoteImages.path,
    ]) {
      final r = await server.respond(Uri.parse(uri));
      expect(r.status, 404, reason: uri);
      expect(r.headers[HttpHeader.cacheControl], 'no-store');
    }
    expect(asked, isEmpty);
  });

  test('an old picture is served while a new one is made', () async {
    final server = images();
    await server.respond(url('/a.png', 320));
    now = now.add(const Duration(days: 2));
    gate = Completer();
    expect((await server.respond(url('/a.png', 320))).status, 200);
    gate!.complete();
    while (encoded.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(asked, hasLength(2));
  });

  test('the folder stays under its limit', () async {
    final server = images(encodedSize: 900, maxCacheBytes: 20000);
    for (var i = 0; i < 64; i++) {
      pictures['/$i.png'] = _png(900, 900);
      await server.respond(url('/$i.png', 320));
    }
    expect(kept().length * 900, lessThanOrEqualTo(20000));
    expect(kept(), isNotEmpty);
  });

  test('with the real encoder: a smaller WebP of that width', () async {
    final encoder = findWebpEncoder();
    if (encoder == null) return markTestSkipped('no cwebp on PATH');
    final bytes = _gradient(800, 400);
    pictures['/real.png'] = bytes;
    final server = RemoteImageServer(
      RemoteImages(origins: [origin], widths: const [320]),
      encoder: encoder,
      cache: cache,
    );
    final r = await server.respond(url('/real.png', 320));
    expect(r.status, 200);
    expect(r.body.length, lessThan(bytes.length));
    expect(readImageSize(Uint8List.fromList(r.body))?.width, 320);
  });

  group('RemoteImages', () {
    test('names a site by its host or its origin, and nothing more', () {
      expect(
        RemoteImages.originOf('cdn.example.com'),
        'https://cdn.example.com',
      );
      expect(
        RemoteImages.originOf('CDN.Example.com'),
        'https://cdn.example.com',
      );
      expect(
        RemoteImages.originOf('http://localhost:9000'),
        'http://localhost:9000',
      );
      for (final bad in [
        '*.example.com',
        'example.com/photos',
        'https://a@example.com',
        'ftp://example.com',
        'example.com?x=1',
        '',
        '*',
      ]) {
        expect(RemoteImages.originOf(bad), isNull, reason: bad);
      }
    });

    test('its URL gives back the same picture, whatever its name', () {
      for (final src in [
        'https://cdn.example.com/a b,c.jpg?x=1&y=2#z',
        'https://cdn.example.com/ñandú%20+1.png',
        "https://cdn.example.com/it's;\"x\".png",
      ]) {
        final made = RemoteImages.urlFor(src, 640);
        expect(Uri.parse(made).queryParameters['src'], src);
        expect(made, isNot(matches(RegExp('[ ,;"\'<>]'))));
      }
    });

    test('goes and comes back in the manifest', () {
      const remote = RemoteImages(
        origins: ['https://cdn.example.com'],
        widths: [320, 640],
        quality: 70,
      );
      final json = const ImageManifest({}, remote: remote).toJson();
      final read = ImageManifest.fromJson(json);
      expect(read.isEmpty, isFalse);
      expect(read.remote!.toJson(), remote.toJson());
      expect(const ImageManifest({}).toJson(), isNot(contains('remote')));
      expect(
        () => ImageManifest.fromJson({...json, 'remote': 'all'}),
        throwsFormatException,
      );
    });
  });
}

/// A real PNG with a gradient.
Uint8List _gradient(int width, int height) {
  final raw = BytesBuilder();
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    for (var x = 0; x < width; x++) {
      raw.add([x * 255 ~/ width, y * 255 ~/ height, (x ^ y) & 0xFF]);
    }
  }
  final out = BytesBuilder()
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    var crc = 0xFFFFFFFF;
    for (final b in body) {
      crc ^= b;
      for (var k = 0; k < 8; k++) {
        crc = crc.isOdd ? 0xEDB88320 ^ (crc >> 1) : crc >> 1;
      }
    }
    out
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(body)
      ..add((ByteData(4)..setUint32(0, crc ^ 0xFFFFFFFF)).buffer.asUint8List());
  }

  chunk('IHDR', [
    ...(ByteData(8)
          ..setUint32(0, width)
          ..setUint32(4, height))
        .buffer
        .asUint8List(),
    8, 2, 0, 0, 0, //
  ]);
  chunk('IDAT', ZLibEncoder().convert(raw.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}
