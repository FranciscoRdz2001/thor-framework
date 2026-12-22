// `thor parity` without a browser: which thing is which, and what counts as
// a goal, from measured pages written by hand.
@TestOn('vm')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:thor_cli/src/parity/align.dart';
import 'package:thor_cli/src/parity/chrome.dart' show ChromeStuck;
import 'package:thor_cli/src/parity/goals.dart';
import 'package:thor_cli/src/parity/session.dart';
import 'package:thor_cli/src/parity/snapshot.dart';
import 'package:thor_cli/src/run.dart' show ThorException;

/// An element: `[x, y, width, height]` and what it declares.
Map<String, Object?> box(
  int parent,
  List<num> rect, {
  String tag = 'div',
  List<num> padding = const [0, 0, 0, 0],
  List<num> margin = const [0, 0, 0, 0],
  List<num>? gap,
  String background = '',
  num radius = 0,
}) => {
  'p': parent,
  'tag': tag,
  'cls': '',
  'r': rect,
  'pad': padding,
  'mar': margin,
  'gap': ?gap,
  'bw': const [0, 0, 0, 0],
  'bc': '',
  'bg': background,
  if (background.isNotEmpty) 'paint': true,
  'rad': radius,
  'sh': '',
};

/// A text whose glyphs fill its line box.
Map<String, Object?> text(
  String text,
  int element,
  List<num> rect, {
  num size = 16,
  String color = '#000000',
  String kind = 'text',
}) => {
  'k': kind,
  't': text,
  'e': element,
  'r': rect,
  'n': 1,
  if (kind == 'text')
    's': {
      'fontSize': size,
      'lineHeight': rect[3],
      'fontWeight': 400,
      'fontFamily': 'Inter',
      'color': color,
      'letterSpacing': 0,
      'textTransform': 'none',
      'textDecoration': 'none',
      'fontStyle': 'normal',
    },
};

PageSnapshot page(
  List<Map<String, Object?>> elements,
  List<Map<String, Object?>> anchors,
) => PageSnapshot.fromJson({
  'width': 400,
  'height': 1000,
  'overflowX': false,
  'anchors': anchors,
  'els': elements,
});

/// A title, a text [gap] below it, and one more 10 under that.
PageSnapshot column(num gap, {String color = '#000000'}) => page(
  [
    box(-1, [0, 0, 400, 1000], tag: 'body'),
    box(0, [0, 0, 400, 20], margin: [0, 0, gap, 0]),
    box(0, [0, 20 + gap, 400, 20], margin: [0, 0, 10, 0]),
    box(0, [0, 50 + gap, 400, 20]),
  ],
  [
    text('Title', 1, [0, 0, 60, 20]),
    text('First line', 2, [0, 20 + gap, 90, 20], color: color),
    text('Second line', 3, [0, 50 + gap, 90, 20], color: color),
  ],
);

List<String> goalsOf(PageSnapshot original, PageSnapshot thor) => [
  for (final g in GoalReport.of([(original: original, thor: thor)]).goals)
    '${g.property}: ${g.expected} -> ${g.actual} x${g.count}',
];

void main() {
  group('alignAnchors', () {
    List<PageAnchor> anchors(List<String> texts) => [
      for (final t in texts)
        PageAnchor.fromJson(
          text(
            t.startsWith('<') ? '' : t,
            0,
            [0, 0, 10, 10],
            kind: t.startsWith('<') ? t.substring(1) : 'text',
          ),
        ),
    ];
    List<(int, int)> align(List<String> a, List<String> b) => [
      for (final p in alignAnchors(anchors(a), anchors(b)))
        (p.original, p.thor),
    ];

    test('a repeated text goes with its neighbours', () {
      expect(align(['A', 'Buy', 'B', 'Buy'], ['Buy', 'B', 'Buy']), [
        (1, 0),
        (2, 1),
        (3, 2),
      ]);
    });

    test('an edited text is the same text; another one is not', () {
      expect(
        align(
          ['Top', 'Free for all your team', 'End'],
          ['Top', 'Free for all the team', 'End'],
        ),
        [(0, 0), (1, 1), (2, 2)],
      );
      expect(align(['Top', 'Prices', 'End'], ['Top', 'Contact', 'End']), [
        (0, 0),
        (2, 2),
      ]);
    });

    test('pictures pair between texts, an svg with an img', () {
      expect(align(['<icon', 'A', '<icon', 'B'], ['A', '<image', 'B']), [
        (1, 0),
        (2, 1),
        (3, 2),
      ]);
    });
  });

  group('goals', () {
    test('a page equal to itself has none', () {
      expect(goalsOf(column(16), column(16)), isEmpty);
    });

    test('a distance is told once, not for all it pushes down', () {
      expect(goalsOf(column(16), column(24)), ['gap above: 16 -> 24 x1']);
    });

    test('says what adds up to a distance', () {
      final goal = GoalReport.of([
        (original: column(16), thor: column(24)),
      ]).goals.single;
      expect(goal.originalWhy, startsWith('margin-bottom 16 div'));
      expect(goal.thorWhy, 'margin-bottom 24 div');
      expect(goal.derived, isFalse);
    });

    test('the same difference in many places is one goal', () {
      expect(goalsOf(column(16), column(16, color: '#ff0000')), [
        'color: #000000 -> #ff0000 x2',
      ]);
    });

    test('a box: its paint, and its padding once', () {
      PageSnapshot card(num pad, {num radius = 8}) => page(
        [
          box(-1, [0, 0, 400, 1000], tag: 'body'),
          box(
            0,
            [0, 0, 400, 20 + 2 * pad],
            padding: [pad, 0, pad, 0],
            background: '#ffffff',
            radius: radius,
          ),
          box(0, [0, 50 + 2 * pad, 400, 20]),
        ],
        [
          text('Inside', 1, [0, pad, 60, 20]),
          text('Below', 2, [0, 50 + 2 * pad, 60, 20]),
        ],
      );
      expect(goalsOf(card(12), card(12, radius: 2)), ['radius: 8 -> 2 x1']);
      expect(
        goalsOf(card(12), card(20)),
        unorderedEquals([
          'inset top: 12 -> 20 x1',
          'inset bottom: 12 -> 20 x1',
        ]),
      );
    });

    test('what is not there, and what should not be', () {
      final original = column(16);
      final thor = page(
        [
          box(-1, [0, 0, 400, 1000], tag: 'body'),
          box(0, [0, 0, 400, 20]),
        ],
        [
          text('Title', 1, [0, 0, 60, 20]),
        ],
      );
      expect(goalsOf(original, thor), ['missing: text -> nothing x2']);
      expect(goalsOf(thor, original), ['extra: nothing -> text x2']);
    });
  });

  test('a look says how much differs, and in which bands', () {
    ParityLook look(num percent, List<num> heights) =>
        ParityLook.fromJson(390, {
          'percent': percent,
          'y': 700,
          'heights': heights,
          'bands': [
            {'y': 0, 'percent': 0},
            {'y': 700, 'percent': percent},
          ],
        }, picture: '/x.png');
    expect(
      look(1.5, [1400, 1390]).toText(),
      '  390 px: 1.5 % of the pixels differ, height 1400, is 1390\n'
      '    bands from y  700: 1.5 %\n'
      '    original | thor, from y 700: /x.png',
    );
    expect(look(0, [1400, 1400]).toText(), isNot(contains('bands')));
  });

  group('one look at a time', () {
    test('in order, also after one that fails', () async {
      final turns = Turns();
      final seen = <String>[];
      Future<int> work(int i) async {
        seen.add('start $i');
        await Future<void>.delayed(Duration(milliseconds: 10 - 3 * i));
        seen.add('end $i');
        if (i == 0) throw StateError('no');
        return i;
      }

      final all = [for (var i = 0; i < 3; i++) turns.run(() => work(i))];
      await expectLater(all[0], throwsStateError);
      expect(await Future.wait(all.skip(1)), [1, 2]);
      expect(seen, [
        for (var i = 0; i < 3; i++) ...['start $i', 'end $i'],
      ]);
    });

    test('a stuck browser is replaced once; other errors are not', () async {
      var tries = 0;
      var renewed = 0;
      Future<String> run(Object? Function(int) fail) {
        tries = renewed = 0;
        return retryStuck(() async {
          final error = fail(++tries);
          if (error != null) throw error;
          return 'ok';
        }, renew: () async => renewed++);
      }

      expect(await run((n) => n == 1 ? ChromeStuck('x') : null), 'ok');
      expect((tries, renewed), (2, 1));
      await expectLater(
        run((_) => ChromeStuck('x')),
        throwsA(isA<ChromeStuck>()),
      );
      expect((tries, renewed), (2, 1));
      await expectLater(run((_) => ThorException('x')), throwsA(anything));
      expect((tries, renewed), (1, 0));
    });
  });

  group('spec', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('thor_parity_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('reads what it wrote; an edited original is refused', () {
      final spec = ParitySpec(
        dir,
      )..write('/a/b', column(16), [1, 2], url: 'https://x.test', browser: 'c');
      expect(spec.widths('/a/b'), [400]);
      expect(spec.read('/a/b', 400).anchors, hasLength(3));
      expect(spec.screenshot('/a/b', 400), [1, 2]);
      final file = File(p.join(dir.path, 'a__b', '400.json'));
      file.writeAsStringSync(
        file.readAsStringSync().replaceFirst('Title', 'Tittle'),
      );
      expect(() => spec.read('/a/b', 400), throwsA(isA<ThorException>()));
      expect(() => spec.widths('/c'), throwsA(isA<ThorException>()));
    });

    test('a width that was not captured says which ones were', () {
      final spec = ParitySpec(dir)
        ..write('/a', column(16), [1], url: 'https://x.test', browser: 'c');
      expect(() => spec.check('/a', 400), returnsNormally);
      expect(
        () => spec.read('/a', 820),
        throwsA(
          isA<ThorException>().having(
            (e) => e.message,
            'message',
            allOf(contains('at 820 px, only at 400'), contains('--widths 820')),
          ),
        ),
      );
    });
  });
}
