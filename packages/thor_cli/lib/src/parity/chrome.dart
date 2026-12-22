/// A Chrome that stays open between looks, driven over the DevTools
/// protocol with `dart:io` alone (no Node, no Playwright): opening a browser
/// costs more than everything else a comparison does.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../run.dart' show ThorException;

/// Chrome stopped answering: this one is of no more use, another one may be.
class ChromeStuck extends ThorException {
  /// An error saying what it didn't do.
  ChromeStuck(super.message);
}

/// One headless Chrome with its own empty profile.
class Chrome {
  Chrome._(this._process, this._socket, this._profile) {
    _socket.listen(
      (data) => _receive(jsonDecode(data as String) as Map<String, Object?>),
      onDone: _lost,
    );
  }

  final Process _process;
  final WebSocket _socket;
  final Directory _profile;
  final _waiting = <int, Completer<Map<String, Object?>>>{};
  final _events =
      StreamController<
        ({String session, String method, Map<String, Object?> params})
      >.broadcast();
  var _next = 0;
  var _closed = false;

  /// Whether it can no longer be used.
  bool get isClosed => _closed;

  /// Where a Chrome or Chromium is: `THOR_CHROME`, or the usual places.
  static String? find() {
    final candidates = [
      ?Platform.environment['THOR_CHROME'],
      '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
      '/Applications/Chromium.app/Contents/MacOS/Chromium',
      '/usr/bin/google-chrome',
      '/usr/bin/google-chrome-stable',
      '/usr/bin/chromium',
      '/usr/bin/chromium-browser',
      r'C:\Program Files\Google\Chrome\Application\chrome.exe',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  /// Starts one.
  static Future<Chrome> launch() async {
    final path = find();
    if (path == null) {
      throw ThorException(
        'No Chrome found: install it, or set THOR_CHROME to its executable.',
      );
    }
    final profile = Directory.systemTemp.createTempSync('thor-chrome-');
    final process = await Process.start(path, [
      '--headless=new',
      '--remote-debugging-port=0',
      '--user-data-dir=${profile.path}',
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-extensions',
      '--disable-background-networking',
      '--disable-component-update',
      '--disable-sync',
      // Several tabs are measured at once: a tab behind another one still
      // draws its frames.
      '--disable-backgrounding-occluded-windows',
      '--disable-renderer-backgrounding',
      '--disable-background-timer-throttling',
      '--hide-scrollbars',
      '--mute-audio',
      '--force-color-profile=srgb',
      'about:blank',
    ]);
    unawaited(process.stdout.drain<void>());
    final address = Completer<String>();
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final url = RegExp(
            r'DevTools listening on (ws://\S+)',
          ).firstMatch(line)?[1];
          if (url != null && !address.isCompleted) address.complete(url);
        });
    try {
      final url = await address.future.timeout(const Duration(seconds: 20));
      return Chrome._(process, await WebSocket.connect(url), profile);
    } on Object {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
      _delete(profile);
      throw ThorException('Chrome did not start ($path).');
    }
  }

  /// A new tab, [width] wide.
  Future<ChromeTab> tab(int width, {List<String> blocked = const []}) async {
    final target = await send('Target.createTarget', {
      'url': 'about:blank',
      // Its own window: a tab behind another one gets no frames.
      'newWindow': true,
    });
    final attached = await send('Target.attachToTarget', {
      'targetId': target['targetId'],
      'flatten': true,
    });
    final tab = ChromeTab._(this, '${attached['sessionId']}');
    await Future.wait([
      tab.send('Page.enable'),
      tab.send('Runtime.enable'),
      tab.send('Network.enable'),
      tab.send('Emulation.setFocusEmulationEnabled', {'enabled': true}),
      tab.send('Emulation.setEmulatedMedia', {
        'features': [
          {'name': 'prefers-reduced-motion', 'value': 'reduce'},
          {'name': 'prefers-color-scheme', 'value': 'light'},
        ],
      }),
      if (blocked.isNotEmpty)
        tab.send('Network.setBlockedURLs', {'urls': blocked}),
    ]);
    await tab.resize(width);
    return tab;
  }

  /// Sends [method] and answers its result.
  Future<Map<String, Object?>> send(
    String method, [
    Map<String, Object?> params = const {},
    String? session,
  ]) {
    if (_closed) throw ChromeStuck('Chrome went away.');
    final id = ++_next;
    final done = _waiting[id] = Completer();
    _socket.add(
      jsonEncode({
        'id': id,
        'method': method,
        'params': params,
        'sessionId': ?session,
      }),
    );
    return done.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _waiting.remove(id);
        throw ChromeStuck('Chrome did not answer $method in 20 s.');
      },
    );
  }

  void _receive(Map<String, Object?> message) {
    final id = message['id'];
    if (id is int) {
      final done = _waiting.remove(id);
      if (message['error'] case final Map<String, Object?> error) {
        done?.completeError(ThorException('Chrome: ${error['message']}'));
      } else {
        done?.complete(message['result']! as Map<String, Object?>);
      }
      return;
    }
    _events.add((
      session: '${message['sessionId'] ?? ''}',
      method: '${message['method']}',
      params: (message['params'] as Map<String, Object?>?) ?? const {},
    ));
  }

  void _lost() {
    _closed = true;
    for (final done in _waiting.values) {
      done.completeError(ChromeStuck('Chrome went away.'));
    }
    _waiting.clear();
  }

  /// Closes it and deletes its profile.
  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      _socket.add(jsonEncode({'id': ++_next, 'method': 'Browser.close'}));
    }
    await _process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        return _process.exitCode;
      },
    );
    await _socket.close().catchError((Object _) {});
    await _events.close();
    _delete(_profile);
  }

  static void _delete(Directory profile) {
    // Only the folder made above, never another path.
    if (!p.basename(profile.path).startsWith('thor-chrome-')) return;
    try {
      profile.deleteSync(recursive: true);
    } on FileSystemException {
      // Chrome may still be writing it: the system's temp cleaner gets it.
    }
  }
}

/// A tab of a [Chrome].
class ChromeTab {
  ChromeTab._(this._chrome, this._session);

  final Chrome _chrome;
  final String _session;

  /// The window's width, as last asked for.
  int get width => _width;
  int _width = 0;

  /// Sends [method] to this tab.
  Future<Map<String, Object?>> send(
    String method, [
    Map<String, Object?> params = const {},
  ]) => _chrome.send(method, params, _session);

  /// Makes the window [width] wide.
  Future<void> resize(int width, {int height = 900}) {
    _width = width;
    return send('Emulation.setDeviceMetricsOverride', {
      'width': width,
      'height': height,
      'deviceScaleFactor': 1,
      'mobile': width < 600,
    });
  }

  /// Opens [url] and waits for its `load`.
  Future<void> open(String url) async {
    final loaded = _chrome._events.stream
        .firstWhere(
          (e) => e.session == _session && e.method == 'Page.loadEventFired',
        )
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () => throw ChromeStuck('$url did not load in 30 s.'),
        );
    // Awaited below; a failed navigation throws first.
    unawaited(loaded.then((_) {}, onError: (_) {}));
    final result = await send('Page.navigate', {'url': url});
    if (result['errorText'] case final String error) {
      throw ThorException('$url: $error');
    }
    await loaded;
  }

  /// Runs [expression] (it may be a promise) and answers its JSON value.
  Future<Object?> eval(String expression) async {
    final result = await send('Runtime.evaluate', {
      'expression': expression,
      'awaitPromise': true,
      'returnByValue': true,
    });
    if (result['exceptionDetails'] case final Map<String, Object?> details) {
      final exception = details['exception'] as Map<String, Object?>?;
      throw ThorException(
        'In the page: ${exception?['description'] ?? details['text']}',
      );
    }
    return (result['result']! as Map<String, Object?>)['value'];
  }

  /// The whole page as a PNG.
  Future<List<int>> screenshot() async {
    final metrics = await send('Page.getLayoutMetrics');
    final size = metrics['cssContentSize']! as Map<String, Object?>;
    final width = (await eval('innerWidth'))! as num;
    final shot = await send('Page.captureScreenshot', {
      'format': 'png',
      'captureBeyondViewport': true,
      'clip': {
        'x': 0,
        'y': 0,
        'width': width,
        // Chromium's limit for one capture.
        'height': (size['height']! as num).clamp(1, 16384),
        'scale': 1,
      },
    });
    return base64Decode('${shot['data']}');
  }

  /// Closes it.
  Future<void> close() async {
    await send(
      'Page.close',
    ).catchError((Object _) => const <String, Object?>{});
  }
}
