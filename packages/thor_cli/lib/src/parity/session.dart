/// Captures originals and compares Thor pages with them, with one browser
/// that stays open: the spec (what the original shows, frozen) is on disk,
/// and each look at the Thor page says what is still different.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../dev/dev_runs.dart';
import '../run.dart' show ThorException;
import '../workspace.dart';
import 'chrome.dart';
import 'goals.dart';
import 'probe.dart';
import 'snapshot.dart';

/// Hosts that only count visits: a capture is not one.
const _trackers = [
  '*googletagmanager.com*',
  '*google-analytics.com*',
  '*analytics.google.com*',
  '*doubleclick.net*',
  '*connect.facebook.net*',
  '*facebook.com/tr*',
  '*clarity.ms*',
  '*hotjar.com*',
  '*posthog.com*',
  '*tiktok.com*',
];

/// The frozen originals of a site: a folder with one folder per route.
class ParitySpec {
  /// The spec in [dir].
  ParitySpec(this.dir);

  /// Its folder.
  final Directory dir;

  /// The folder of [route] (`/` is `index`).
  Directory of(String route) {
    final name = Uri.parse(route).path.replaceAll(RegExp(r'^/+|/+$'), '');
    return Directory(
      p.join(dir.path, name.isEmpty ? 'index' : name.replaceAll('/', '__')),
    );
  }

  /// Writes the original of [route] at the width of [snapshot].
  void write(
    String route,
    PageSnapshot snapshot,
    List<int> png, {
    required String url,
    required String browser,
  }) {
    final folder = of(route)..createSync(recursive: true);
    final page = jsonEncode(snapshot.json);
    final base = p.join(folder.path, '${snapshot.width}');
    File('$base.png').writeAsBytesSync(png);
    File('$base.json').writeAsStringSync(
      jsonEncode({
        'route': route,
        'url': url,
        'browser': browser,
        'capturedAt': DateTime.now().toUtc().toIso8601String(),
        'check': _check(page),
        'page': page,
      }),
    );
  }

  /// The widths [route] was captured at.
  List<int> widths(String route) {
    final folder = of(route);
    if (!folder.existsSync()) {
      throw ThorException(
        'No original of $route in ${dir.path}: capture it first '
        '(thor capture <url>).',
      );
    }
    return [
      for (final f in folder.listSync())
        if (RegExp(r'^\d+\.json$').hasMatch(p.basename(f.path)))
          int.parse(p.basenameWithoutExtension(f.path)),
    ]..sort();
  }

  /// Throws unless [route] was captured at [width].
  void check(String route, int width) {
    final captured = widths(route);
    if (captured.contains(width)) return;
    throw ThorException(
      '$route was not captured at $width px, only at ${captured.join(', ')}. '
      'Capture it there too: thor capture <url> --widths $width',
    );
  }

  /// The original of [route] at [width].
  PageSnapshot read(String route, int width) {
    check(route, width);
    final file = File(p.join(of(route).path, '$width.json'));
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final page = json['page']! as String;
    if (json['check'] != _check(page)) {
      throw ThorException(
        '${file.path} was edited after its capture: the original is not '
        'changed to match the page. Capture it again.',
      );
    }
    return PageSnapshot.fromJson(jsonDecode(page) as Map<String, Object?>);
  }

  /// The screenshot of [route] at [width].
  List<int> screenshot(String route, int width) =>
      File(p.join(of(route).path, '$width.png')).readAsBytesSync();

  /// FNV-1a: tells an edit by mistake, not a forged one.
  static String _check(String text) {
    var hash = 0xcbf29ce484222325;
    for (final unit in text.codeUnits) {
      hash = (hash ^ unit) * 0x100000001b3;
    }
    return hash.toRadixString(16);
  }
}

/// One width inside each range that common breakpoints (640, 768, 1024 and
/// 1280) leave: a rule that was not ported shows in one of them.
const captureWidths = [390, 700, 820, 1100, 1440];

/// The original and the Thor page at one width.
class ParityLook {
  /// Reads what [comparePixelsScript] answers.
  ParityLook.fromJson(
    this.width,
    Map<String, Object?> json, {
    required this.picture,
  }) : percent = (json['percent']! as num).toDouble(),
       y = (json['y']! as num).toInt(),
       originalHeight = ((json['heights']! as List)[0] as num).toInt(),
       thorHeight = ((json['heights']! as List)[1] as num).toInt(),
       bands = [
         for (final b in json['bands']! as List)
           (
             y: ((b as Map)['y'] as num).toInt(),
             percent: (b['percent'] as num).toDouble(),
           ),
       ];

  /// The window's width.
  final int width;

  /// The share of the page's pixels that differ.
  final double percent;

  /// Where the pictured band starts.
  final int y;

  /// The original's height.
  final int originalHeight;

  /// The Thor page's height.
  final int thorHeight;

  /// The share of each band.
  final List<({int y, double percent})> bands;

  /// The PNG: the original on the left, Thor on the right.
  final String picture;

  /// As JSON.
  Map<String, Object?> toJson() => {
    'width': width,
    'percent': percent,
    'heights': {'original': originalHeight, 'thor': thorHeight},
    'bands': [
      for (final b in bands) {'y': b.y, 'percent': b.percent},
    ],
    'y': y,
    'picture': picture,
  };

  /// As a person or an agent reads it: only the bands that differ.
  String toText() {
    final off = [
      for (final b in bands)
        if (b.percent > 0) '${b.y}: ${b.percent} %',
    ];
    final height = originalHeight == thorHeight
        ? '$thorHeight'
        : '$originalHeight, is $thorHeight';
    return [
      '  $width px: $percent % of the pixels differ, height $height',
      if (off.isNotEmpty) '    bands from y  ${off.join('  ')}',
      '    original | thor, from y $y: $picture',
    ].join('\n');
  }
}

/// What a look at one route found.
class ParityResult {
  /// A result.
  ParityResult({
    required this.route,
    required this.widths,
    required this.report,
    required this.elapsedMs,
    required this.waitedMs,
    this.pixels = const {},
  });

  /// The route.
  final String route;

  /// The widths compared.
  final List<int> widths;

  /// The goals.
  final GoalReport report;

  /// The whole look, waiting for `thor dev` included.
  final int elapsedMs;

  /// How much of it was waiting for `thor dev` to apply the last save.
  final int waitedMs;

  /// The share of different pixels at each width, when asked for.
  final Map<int, double> pixels;

  /// As JSON, with the first [limit] goals.
  Map<String, Object?> toJson({int limit = 25}) => {
    'route': route,
    'widths': widths,
    'open': report.goals.length,
    'drift': report.drift.round(),
    'matched': '${report.matched}/${report.anchors}',
    'elapsedMs': elapsedMs,
    'waitedMs': waitedMs,
    if (pixels.isNotEmpty)
      'pixels': {for (final e in pixels.entries) '${e.key}': e.value},
    'goals': [for (final g in report.goals.take(limit)) g.toJson()],
  };

  /// As a person or an agent reads it, with the first [limit] goals.
  String toText({int limit = 25}) {
    final out = StringBuffer()
      ..writeln(
        '$route at ${widths.join(', ')}: ${report.goals.length} open goals, '
        'drift ${report.drift.round()}, matched '
        '${report.matched}/${report.anchors}, $elapsedMs ms',
      );
    for (final e in pixels.entries) {
      out.writeln('pixels that differ at ${e.key}: ${e.value} %');
    }
    // The ones another goal moves close with it: only counted.
    final own = report.goals.where((g) => !g.derived).toList();
    final moved = report.goals.length - own.length;
    for (final (i, g) in own.take(limit).indexed) {
      out
        ..writeln()
        ..writeln(
          '${i + 1}. ${g.property}: want ${g.expected}, is ${g.actual}'
          '  [x${g.count} at ${g.widths.join(', ')}; ${g.value.round()}]',
        );
      if (g.originalWhy.isNotEmpty) {
        out.writeln('   original: ${g.originalWhy}');
      }
      if (g.thorWhy.isNotEmpty) out.writeln('   thor:     ${g.thorWhy}');
      for (final place in g.places) {
        final code = [
          ?place.widget,
          if (place.source case final s?) _short(s),
          if (place.at case final at?) 'at $at',
        ].join(' ');
        out.writeln(
          '   - ${place.label}  $code'
          '${place.literal == null ? '' : '  text in ${place.literal}'}'
          '${place.original == null ? '' : '  <= ${place.original}'}',
        );
      }
    }
    if (own.length > limit) {
      out.writeln('\n… and ${own.length - limit} smaller goals.');
    }
    if (moved > 0) {
      out.writeln('\n$moved more distances are off only because of the above.');
    }
    return '$out';
  }

  static String _short(String source) {
    final at = source.lastIndexOf('/lib/');
    final path = at < 0 ? source : source.substring(at + 1);
    return path.replaceFirst(RegExp(r':\d+$'), '');
  }
}

/// Runs what it is given one at a time, in order.
class Turns {
  Future<void> _last = Future.value();

  /// Runs [work] when everything asked for before has ended (well or not).
  Future<T> run<T>(Future<T> Function() work) {
    final result = _last.then((_) => work());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }
}

/// Runs [work]; if the browser got stuck, [renew]s it and tries once more.
Future<T> retryStuck<T>(
  Future<T> Function() work, {
  required Future<void> Function() renew,
}) async {
  try {
    return await work();
  } on ChromeStuck {
    await renew();
    return work();
  }
}

/// One browser, the originals and the app's `thor dev`.
class ParitySession {
  /// A session with the originals in [spec].
  ParitySession(this.spec);

  /// The originals.
  final ParitySpec spec;

  // Futures: the widths are measured at once, and the second one to ask
  // must wait for the browser (and the tab) of the first, not open another.
  Future<Chrome>? _chrome;
  final _tabs = <int, Future<ChromeTab>>{};
  Future<ChromeTab>? _judge;

  // The tabs are reused: two looks at once would measure each other's page.
  final _turns = Turns();

  Future<T> _alone<T>(Future<T> Function() work) =>
      _turns.run(() => retryStuck(work, renew: _quit));

  Future<Chrome> _browser() async {
    if (_chrome case final open?) {
      final chrome = await open;
      if (!chrome.isClosed) return chrome;
      if (identical(_chrome, open)) await _quit();
    }
    return _chrome ??= Chrome.launch();
  }

  /// Closes the browser, after what it is doing.
  Future<void> close() => _turns.run(_quit);

  Future<void> _quit() async {
    final chrome = _chrome;
    _chrome = null;
    _judge = null;
    _tabs.clear();
    await (await chrome)?.close();
  }

  /// Freezes what [url] shows at [widths] as the original of [route] (its
  /// own path by default).
  Future<List<PageSnapshot>> capture(
    String url, {
    String? route,
    List<int> widths = captureWidths,
  }) => _alone(() => _capture(url, route: route, widths: widths));

  Future<List<PageSnapshot>> _capture(
    String url, {
    required String? route,
    required List<int> widths,
  }) async {
    final chrome = await _browser();
    final version = await chrome.send('Browser.getVersion');
    final uri = Uri.parse(url);
    final name = route ?? (uri.path.isEmpty ? '/' : uri.path);
    return Future.wait([
      for (final width in widths)
        () async {
          final tab = await chrome.tab(width, blocked: _trackers);
          try {
            await tab.open(url);
            final snapshot = await _measure(tab);
            spec.write(
              name,
              snapshot,
              await tab.screenshot(),
              url: url,
              browser: '${version['product']}',
            );
            return snapshot;
          } finally {
            await tab.close();
          }
        }(),
    ]);
  }

  /// Compares [route] of [app]'s `thor dev` (or of the server at [base])
  /// with its original.
  Future<ParityResult> check(
    Project app,
    String route, {
    List<int>? widths,
    String? base,
    bool pixels = false,
  }) => _alone(
    () => _check(app, route, widths: widths, base: base, pixels: pixels),
  );

  Future<ParityResult> _check(
    Project app,
    String route, {
    required List<int>? widths,
    required String? base,
    required bool pixels,
  }) async {
    final clock = Stopwatch()..start();
    final server = base ?? devUrl(app);
    await waitForLastSave(app, server);
    final waited = clock.elapsedMilliseconds;
    final sizes = widths ?? spec.widths(route);
    final index = SourceIndex(app);
    final looks = await Future.wait([
      for (final width in sizes)
        () async {
          final original = spec.read(route, width);
          final tab = await _tab(width);
          await tab.open('$server$route');
          final thor = await _measure(tab);
          final share = pixels
              ? (await _comparePixels(route, width))['percent']! as num
              : null;
          return (original: original, thor: thor, share: share);
        }(),
    ]);
    return ParityResult(
      route: route,
      widths: sizes,
      report: GoalReport.of([
        for (final l in looks) (original: l.original, thor: l.thor),
      ], locate: index.find),
      elapsedMs: clock.elapsedMilliseconds,
      waitedMs: waited,
      pixels: {
        for (final (i, l) in looks.indexed)
          if (l.share case final share?) sizes[i]: share.toDouble(),
      },
    );
  }

  /// The original of [route] and the Thor page side by side at each of
  /// [widths] (every captured one by default): the band that differs the
  /// most, or the one at [y].
  Future<List<ParityLook>> look(
    Project app,
    String route, {
    List<int>? widths,
    String? base,
    int? y,
  }) => _alone(() async {
    final sizes = widths ?? spec.widths(route);
    for (final width in sizes) {
      spec.check(route, width);
    }
    final server = base ?? devUrl(app);
    await waitForLastSave(app, server);
    final name = p.basename(spec.of(route).path);
    return Future.wait([
      for (final width in sizes)
        () async {
          final tab = await _tab(width);
          await tab.open('$server$route');
          await tab.eval(settleScript);
          final found = await _comparePixels(route, width, picture: y);
          final file = File(
            p.join(
              app.dir,
              '.dart_tool',
              'thor',
              'look',
              '$name-$width-${found['y']}.png',
            ),
          )..parent.createSync(recursive: true);
          file.writeAsBytesSync(base64Decode(found['image']! as String));
          return ParityLook.fromJson(width, found, picture: file.path);
        }(),
    ]);
  });

  /// Compares the page open at [width] with the screenshot of [route].
  Future<Map<String, Object?>> _comparePixels(
    String route,
    int width, {
    int? picture,
  }) async {
    final tab = await _tab(width);
    final thor = base64Encode(await tab.screenshot());
    final original = base64Encode(spec.screenshot(route, width));
    final chrome = await _browser();
    final judge = await (_judge ??= chrome.tab(800));
    final result = await judge.eval(
      comparePixelsScript(original, thor, picture: picture),
    );
    return (result! as Map).cast<String, Object?>();
  }

  Future<ChromeTab> _tab(int width) async {
    final chrome = await _browser();
    return _tabs[width] ??= chrome.tab(width);
  }

  static Future<PageSnapshot> _measure(ChromeTab tab) async {
    await tab.eval(settleScript);
    return PageSnapshot.fromJson({
      ...((await tab.eval(probeScript))! as Map).cast<String, Object?>(),
      // On a phone, a page that overflows reports a wider window.
      'width': tab.width,
    });
  }
}

/// The address of the `thor dev` of [app] that is running.
String devUrl(Project app) {
  final runs = liveDevRuns(Directory(p.join(app.dir, '.dart_tool', 'thor')));
  for (final run in runs) {
    if (run.port case final port?) return 'http://localhost:$port';
  }
  throw ThorException(
    'thor dev is not running for ${app.name}: start it (it applies each save '
    'in milliseconds, and this looks at what it serves).',
  );
}

/// Waits until the `thor dev` at [server] serves the last file saved in
/// [app]; an app that doesn't compile is an error with its message.
Future<void> waitForLastSave(
  Project app,
  String server, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final (saved, file) = lastSave(app);
  final client = HttpClient();
  final clock = Stopwatch()..start();
  try {
    while (true) {
      final request = await client.getUrl(Uri.parse('$server/__thor/status'));
      final response = await request.close();
      final body = await utf8.decodeStream(response);
      // Not `thor dev` (a release build): nothing to wait for.
      if (response.statusCode != HttpStatus.ok) return;
      final status = jsonDecode(body) as Map<String, Object?>;
      final applied = status['applied'] as int?;
      if (applied == null || applied >= saved) {
        if (status['state'] == 'failed') {
          throw ThorException('The app is broken: ${status['failure']}');
        }
        if (status['state'] == 'ready') return;
      }
      if (clock.elapsed > timeout) {
        throw ThorException(
          'thor dev did not apply $file in ${timeout.inSeconds} s.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
  } finally {
    client.close(force: true);
  }
}

/// When the last file `thor dev` watches in [app] was saved (milliseconds
/// since the epoch), and which.
(int, String) lastSave(Project app) {
  var last = 0;
  var name = '';
  for (final folder in ['lib', 'bin', 'web']) {
    final dir = Directory(p.join(app.dir, folder));
    if (!dir.existsSync()) continue;
    for (final f in dir.listSync(recursive: true)) {
      if (f is! File) continue;
      final base = p.basename(f.path);
      // What `thor dev` writes itself, or doesn't watch.
      if (base.startsWith('.') ||
          base.startsWith('engine.dart.js') ||
          base.endsWith('.thor.dart') ||
          (folder != 'web' && !base.endsWith('.dart'))) {
        continue;
      }
      final at = f.lastModifiedSync().millisecondsSinceEpoch;
      if (at > last) (last, name) = (at, p.relative(f.path, from: app.dir));
    }
  }
  return (last, name);
}

/// Finds a text of the page in the app's code.
class SourceIndex {
  /// The code of [app]'s `lib/`.
  SourceIndex(Project app) {
    final lib = Directory(p.join(app.dir, 'lib'));
    if (!lib.existsSync()) return;
    for (final f in lib.listSync(recursive: true)) {
      if (f is File && f.path.endsWith('.dart')) {
        _files[p.relative(f.path, from: app.dir)] = f.readAsStringSync();
      }
    }
  }

  final _files = <String, String>{};

  /// `lib/home.dart:12` if one place alone has [text] (or how it starts: a
  /// long literal is split in lines).
  String? find(String text) {
    final needle = text.substring(0, math.min(text.length, 32)).trim();
    if (needle.length < 3) return null;
    String? found;
    for (final MapEntry(key: file, value: source) in _files.entries) {
      var at = source.indexOf(needle);
      while (at >= 0) {
        if (found != null) return null;
        found = '$file:${'\n'.allMatches(source.substring(0, at)).length + 1}';
        at = source.indexOf(needle, at + 1);
      }
    }
    return found;
  }
}
