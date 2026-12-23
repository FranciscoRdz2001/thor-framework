@TestOn('vm && !windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:thor_server/thor_server.dart';

/// A server as `thor build` leaves it: the manifest names the sites, and
/// `cwebp` is on `PATH` (here, a script that writes a fixed answer).
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('thor_remote_app_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> start({required bool encoder, required String origin}) async {
    final manifest = File('${dir.path}/images.json')
      ..writeAsStringSync(
        jsonEncode(
          ImageManifest(
            const {},
            remote: RemoteImages(origins: [origin], widths: const [320]),
          ).toJson(),
        ),
      );
    if (encoder) {
      final script = File('${dir.path}/cwebp')
        ..writeAsStringSync(
          '#!/bin/sh\nfor out; do :; done\nprintf WEBP > "\$out"\n',
        );
      Process.runSync('chmod', ['+x', script.path]);
    }
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final server = await Process.start(
      Platform.resolvedExecutable,
      ['run', 'test/fixtures/setup_server.dart', '$port'],
      environment: {
        'THOR_IMAGES': manifest.path,
        'THOR_IMAGE_CACHE': '${dir.path}/kept',
        'PATH': '${dir.path}:/usr/bin:/bin',
      },
    );
    addTearDown(() async {
      server.kill();
      await server.exitCode;
    });
    final ready = Completer<void>();
    server.stdout.transform(utf8.decoder).listen((line) {
      if (line.contains('thor: http') && !ready.isCompleted) ready.complete();
    });
    server.stderr.transform(utf8.decoder).listen((_) {});
    await ready.future.timeout(const Duration(seconds: 60));
    return port;
  }

  Future<HttpClientResponse> get(int port, String path) async {
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.get('127.0.0.1', port, path);
    request.followRedirects = false;
    return request.close();
  }

  Future<String> site() async {
    // A 640×320 PNG header, padded.
    final png = [
      ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13],
      ...'IHDR'.codeUnits,
      ...[0, 0, 2, 128, 0, 0, 1, 64],
      ...List.filled(500, 0),
    ];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) => (r.response..add(png)).close());
    return 'http://127.0.0.1:${server.port}';
  }

  test('answers the pictures its manifest names, and only those', () async {
    final origin = await site();
    final port = await start(encoder: true, origin: origin);
    final picture = await get(port, RemoteImages.urlFor('$origin/a.png', 320));
    expect(picture.statusCode, 200);
    expect('${picture.headers.contentType}', 'image/webp');
    expect(await picture.transform(utf8.decoder).join(), 'WEBP');
    expect(Directory('${dir.path}/kept').listSync(), hasLength(1));

    final other = await get(
      port,
      RemoteImages.urlFor('https://other.example/a.png', 320),
    );
    expect(other.statusCode, 404);
    await other.drain<void>();
  });

  test('without cwebp the route is the app’s, like any other', () async {
    if (File('/usr/bin/cwebp').existsSync()) return markTestSkipped('has one');
    final origin = await site();
    final port = await start(encoder: false, origin: origin);
    final r = await get(port, RemoteImages.urlFor('$origin/a.png', 320));
    expect('${r.headers.contentType}', isNot(contains('image/')));
    await r.drain<void>();
  });
}
