/// What is left to do for the Thor page to be the original: open goals,
/// each with the value that is wanted, the one there is, what makes each of
/// them, and the app code to edit. Measured facts only, no advice.
///
/// A difference high on the page moves everything below it. Goals are
/// *relative* (the gap to the thing above, the inset in its box) so each
/// cause is told once, where it is, and not again by what it pushed.
library;

import 'dart:math' as math;

import 'align.dart';
import 'snapshot.dart';

/// Where a goal shows.
class GoalPlace {
  /// A place.
  const GoalPlace({
    required this.label,
    this.widget,
    this.source,
    this.at,
    this.original,
    this.literal,
  });

  /// The text there (or `icon`, `image "alt"`).
  final String label;

  /// The Thor widget of its element.
  final String? widget;

  /// `file:line:column` of the build that wrote it.
  final String? source;

  /// Its place in that build.
  final String? at;

  /// The original's element (`p.mb-4`).
  final String? original;

  /// `file:line` of the text in the app's code, when only one line has it.
  final String? literal;

  /// As JSON.
  Map<String, Object?> toJson() => {
    'label': label,
    'widget': ?widget,
    'source': ?source,
    'at': ?at,
    'original': ?original,
    'literal': ?literal,
  };
}

/// One thing that differs, with every place it shows.
class Goal {
  /// A goal.
  Goal({
    required this.property,
    required this.expected,
    required this.actual,
    required this.weight,
    this.originalWhy = '',
    this.thorWhy = '',
    this.derived = false,
  });

  /// `lineHeight`, `gap above`, `inset top`, `background`, `missing`…
  final String property;

  /// The original's value.
  final String expected;

  /// Thor's.
  final String actual;

  /// How much it shows, in pixels, for one place.
  final double weight;

  /// What adds up to [expected] in the original.
  final String originalWhy;

  /// What adds up to [actual] in Thor.
  final String thorWhy;

  /// Both sides declare the same: another goal (a height, an alignment)
  /// moves this one.
  final bool derived;

  /// Where it shows.
  final places = <GoalPlace>[];

  /// The widths it shows at.
  final widths = <int>{};

  /// How many places, at every width.
  var count = 0;

  /// What closing it is worth.
  double get value => weight * count * (derived ? 0.1 : 1);

  /// What makes two goals the same one.
  String get key => '$property|$expected|$actual|$thorWhy|$derived';

  /// As JSON.
  Map<String, Object?> toJson() => {
    'property': property,
    'expected': expected,
    'actual': actual,
    'count': count,
    'widths': widths.toList(),
    'value': double.parse(value.toStringAsFixed(1)),
    if (originalWhy.isNotEmpty) 'originalWhy': originalWhy,
    if (thorWhy.isNotEmpty) 'thorWhy': thorWhy,
    if (derived) 'derived': true,
    'places': [for (final p in places) p.toJson()],
  };
}

/// The goals of one page.
class GoalReport {
  /// The goals of [pages] (original and Thor at each width), the ones worth
  /// the most first.
  factory GoalReport.of(
    List<({PageSnapshot original, PageSnapshot thor})> pages, {
    String? Function(String text)? locate,
  }) {
    final goals = <String, Goal>{};
    var anchors = 0;
    var matched = 0;
    for (final page in pages) {
      final run = _Comparison(page.original, page.thor, goals, locate)..run();
      anchors += page.original.anchors.length;
      matched += run.pairs.length;
    }
    final sorted = goals.values.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return GoalReport._(sorted, anchors, matched);
  }

  GoalReport._(this.goals, this.anchors, this.matched);

  /// The open goals.
  final List<Goal> goals;

  /// How many things the original shows.
  final int anchors;

  /// How many of them were found in the Thor page.
  final int matched;

  /// The goals' values together: 0 is done.
  double get drift => goals.fold(0, (sum, g) => sum + g.value);
}

class _Comparison {
  _Comparison(this.o, this.t, this.goals, this.locate)
    : pairs = alignAnchors(o.anchors, t.anchors);

  final PageSnapshot o;
  final PageSnapshot t;
  final Map<String, Goal> goals;
  final String? Function(String text)? locate;
  final List<AnchorPair> pairs;

  /// Pixels that don't count: rounding of fractions of a pixel.
  static const _slack = 1.0;

  /// Paired painted boxes, and how far their insides start and end from
  /// their edges compared with the original's (positive: Thor has more).
  final _boxes = <int, int>{};
  final _topInset = <int, double>{};
  final _bottomInset = <int, double>{};

  void run() {
    _presence();
    _typography();
    _sizes();
    _paint();
    _verticalGaps();
    _horizontal();
    if (t.overflowX && !o.overflowX) {
      _add('page overflow', 'none', 'scrolls sideways', 60);
    }
  }

  PageAnchor _a(AnchorPair p) => o.anchors[p.original];
  PageAnchor _b(AnchorPair p) => t.anchors[p.thor];

  void _add(
    String property,
    String expected,
    String actual,
    double weight, {
    PageAnchor? original,
    PageAnchor? thor,
    int? originalElement,
    int? thorElement,
    String originalWhy = '',
    String thorWhy = '',
    bool derived = false,
  }) {
    final made = Goal(
      property: property,
      expected: expected,
      actual: actual,
      weight: weight,
      originalWhy: originalWhy,
      thorWhy: thorWhy,
      derived: derived,
    );
    final goal = goals.putIfAbsent(made.key, () => made);
    goal
      ..count += 1
      ..widths.add(o.width);
    final e = thorElement ?? thor?.element;
    final element = e == null ? null : t.elements[e];
    final oe = originalElement ?? original?.element;
    final text = (thor ?? original)?.text ?? '';
    final place = GoalPlace(
      literal: text.isEmpty ? null : locate?.call(text),
      label: _label(original ?? thor),
      widget: element?.widget,
      source: element?.source,
      at: element?.at,
      original: oe == null ? null : _name(o.elements[oe]),
    );
    if (goal.places.length < 4 &&
        !goal.places.any(
          (p) => p.label == place.label && p.source == place.source,
        )) {
      goal.places.add(place);
    }
  }

  static String _label(PageAnchor? a) {
    if (a == null) return '';
    final text = a.text.length > 60 ? '${a.text.substring(0, 57)}…' : a.text;
    if (a.kind == 'text') return '"$text"';
    return text.isEmpty ? a.kind : '${a.kind} "$text"';
  }

  /// `h2.mb-6.font-bold` for the original, `Column home_page.dart:22` for
  /// Thor.
  static String _name(PageElement e) {
    if (e.widget case final widget?) {
      final file = RegExp(r'([^/]+\.dart:\d+):\d+$').firstMatch(e.source ?? '');
      return file == null ? widget : '$widget ${file[1]}';
    }
    final classes = e.classes
        .split(RegExp(r'\s+'))
        .where((c) => c.isNotEmpty && !c.startsWith('svelte-'))
        .take(8);
    return [e.tag, ...classes].join('.');
  }

  void _presence() {
    final mine = {for (final p in pairs) p.original};
    final his = {for (final p in pairs) p.thor};
    for (final (i, a) in o.anchors.indexed) {
      if (mine.contains(i)) continue;
      _add(
        'missing',
        a.kind,
        'nothing',
        a.kind == 'text' ? 40 : 15,
        original: a,
      );
    }
    for (final (i, b) in t.anchors.indexed) {
      if (his.contains(i)) continue;
      _add('extra', 'nothing', b.kind, b.kind == 'text' ? 40 : 15, thor: b);
    }
    for (final p in pairs) {
      final (a, b) = (_a(p), _b(p));
      if (a.kind != 'text') continue;
      if (_letters(a.text) != _letters(b.text)) {
        _add('text', '"${a.text}"', '"${b.text}"', 30, original: a, thor: b);
      }
    }
  }

  /// Spaces around a line break are not seen: `<br>` is one in a page and
  /// a `\n` or a new block in the other.
  static String _letters(String text) => normalText(text).replaceAll(' ', '');

  static String _shown(PageAnchor a) => switch (a.style['textTransform']) {
    'uppercase' => a.text.toUpperCase(),
    'lowercase' => a.text.toLowerCase(),
    _ => a.text,
  };

  void _typography() {
    for (final p in pairs) {
      final (a, b) = (_a(p), _b(p));
      if (a.kind != 'text' || b.kind != 'text') continue;
      void differs(String property, double weight, {String unit = ''}) {
        final (x, y) = (a.style[property], b.style[property]);
        if (x == y) return;
        _add(property, '$x$unit', '$y$unit', weight, original: a, thor: b);
      }

      double n(PageAnchor a, String property) =>
          (a.style[property] as num?)?.toDouble() ?? 0;

      final size = (n(a, 'fontSize') - n(b, 'fontSize')).abs();
      if (size > 0.1) differs('fontSize', 4 + size * a.lines, unit: 'px');
      final (lh, lt) = (n(a, 'lineHeight'), n(b, 'lineHeight'));
      if (lh > 0 && lt > 0 && (lh - lt).abs() > 0.3) {
        differs(
          'lineHeight',
          math.max(1, (lh - lt).abs() * a.lines),
          unit: 'px',
        );
      } else if ((lh == 0) != (lt == 0) && a.lines == 1 && b.lines == 1) {
        // `normal`: as tall as the glyphs.
        final (x, y) = (lh == 0 ? a.rect.h : lh, lt == 0 ? b.rect.h : lt);
        if ((x - y).abs() > _slack) {
          _add(
            'lineHeight',
            lh == 0 ? 'normal (${_px(x)})' : _px(x),
            lt == 0 ? 'normal (${_px(y)})' : _px(y),
            (x - y).abs(),
            original: a,
            thor: b,
          );
        }
      }
      differs('fontWeight', 6);
      differs('fontFamily', 12);
      if (!_sameColor('${a.style['color']}', '${b.style['color']}')) {
        differs('color', 6);
      }
      if ((n(a, 'letterSpacing') - n(b, 'letterSpacing')).abs() > 0.05) {
        differs('letterSpacing', 3, unit: 'px');
      }
      differs('textDecoration', 4);
      differs('fontStyle', 5);
      if (_shown(a) != _shown(b) &&
          _shown(a).toLowerCase() == _shown(b).toLowerCase()) {
        _add('case', _shown(a), _shown(b), 6, original: a, thor: b);
      }
      if (a.lines != b.lines) {
        _add(
          'lines',
          '${a.lines} (box ${_px(_blockWidth(o, a))} wide)',
          '${b.lines} (box ${_px(_blockWidth(t, b))} wide)',
          10 + 8.0 * (a.lines - b.lines).abs(),
          original: a,
          thor: b,
        );
      }
    }
  }

  static double _blockWidth(PageSnapshot page, PageAnchor a) {
    for (final i in page.chain(a.element)) {
      final e = page.elements[i];
      if (e.rect.w >= a.rect.w && e.tag != 'span' && e.tag != 'a') {
        return e.rect.w - e.padding[1] - e.padding[3];
      }
    }
    return a.rect.w;
  }

  void _sizes() {
    for (final p in pairs) {
      final (a, b) = (_a(p), _b(p));
      if (a.kind == 'text') continue;
      final off = math.max(
        (a.rect.w - b.rect.w).abs(),
        (a.rect.h - b.rect.h).abs(),
      );
      if (off <= _slack) continue;
      String size(PageAnchor a) => '${_px(a.rect.w)} x ${_px(a.rect.h)}';
      _add('size', size(a), size(b), math.min(off, 200), original: a, thor: b);
    }
  }

  // --- painted boxes ---

  List<int> _paintedAbove(PageSnapshot page, PageAnchor a) => [
    for (final i in page.chain(a.element))
      if (page.elements[i].painted && page.elements[i].tag != 'body') i,
  ];

  static double _similar(PageElement a, PageElement b) {
    var score = 0.0;
    if (_sameColor(a.background, b.background)) score += 2;
    if (a.hasImage == b.hasImage) score += 0.5;
    if (_border(a) == _border(b)) score += 1;
    if ((a.seenRadius - b.seenRadius).abs() <= 1) score += 1;
    if ((a.rect.w - b.rect.w).abs() < 0.1 * a.rect.w) score += 1.5;
    if ((a.rect.h - b.rect.h).abs() < 0.2 * a.rect.h) score += 1;
    return score;
  }

  static bool _border(PageElement e) =>
      e.border.any((w) => w > 0) && e.borderColor.isNotEmpty;

  /// The painted boxes that are the same one: the boxes around each pair of
  /// anchors, in order, and among all the anchors the most voted.
  void _pairBoxes() {
    final votes = <int, Map<int, double>>{};
    for (final p in pairs) {
      final a = _paintedAbove(o, _a(p));
      final b = _paintedAbove(t, _b(p));
      final best = List.generate(
        a.length + 1,
        (_) => List.filled(b.length + 1, 0.0),
      );
      double score(int i, int j) {
        final s = _similar(o.elements[a[i]], t.elements[b[j]]);
        return s < 3 ? -1 : s;
      }

      for (var i = a.length - 1; i >= 0; i--) {
        for (var j = b.length - 1; j >= 0; j--) {
          best[i][j] = [
            best[i + 1][j],
            best[i][j + 1],
            best[i + 1][j + 1] + score(i, j),
          ].reduce(math.max);
        }
      }
      var (i, j) = (0, 0);
      while (i < a.length && j < b.length) {
        final s = score(i, j);
        if (s > 0 && best[i][j] == best[i + 1][j + 1] + s) {
          (votes[a[i]] ??= {}).update(b[j], (v) => v + s, ifAbsent: () => s);
          i++;
          j++;
        } else if (best[i + 1][j] >= best[i][j + 1]) {
          i++;
        } else {
          j++;
        }
      }
    }
    final taken = <int>{};
    for (final MapEntry(:key, :value) in votes.entries) {
      final ranked = value.entries.toList()
        ..sort((x, y) => y.value.compareTo(x.value));
      for (final e in ranked) {
        if (taken.add(e.key)) {
          _boxes[key] = e.key;
          break;
        }
      }
    }
  }

  void _paint() {
    _pairBoxes();
    final inside = <int, List<AnchorPair>>{};
    final thorPainted = <int, AnchorPair>{};
    for (final p in pairs) {
      for (final i in _paintedAbove(o, _a(p))) {
        (inside[i] ??= []).add(p);
      }
      for (final i in _paintedAbove(t, _b(p))) {
        thorPainted.putIfAbsent(i, () => p);
      }
    }
    // Inner boxes first: an outer one repeats what its inner one says.
    final order = inside.keys.toList()..sort((x, y) => y.compareTo(x));
    for (final i in order) {
      final a = o.elements[i];
      final within = inside[i]!;
      final first = _a(within.first);
      final j = _boxes[i];
      if (j == null) {
        // The page's own paint is not a box of the page.
        if (a.rect.h > 0.9 * o.height) continue;
        _add(
          'missing box',
          _describe(a),
          'nothing',
          12,
          original: first,
          originalElement: i,
          thor: _b(within.first),
        );
        continue;
      }
      final b = t.elements[j];
      void differs(String property, String x, String y, double weight) {
        if (x == y) return;
        _add(
          property,
          x.isEmpty ? 'none' : x,
          y.isEmpty ? 'none' : y,
          weight,
          original: first,
          originalElement: i,
          thorElement: j,
        );
      }

      if (!_sameColor(a.background, b.background)) {
        differs('background', a.background, b.background, 10);
      }
      if (a.hasImage != b.hasImage) {
        differs('background image', '${a.hasImage}', '${b.hasImage}', 10);
      }
      if (_border(a) || _border(b)) {
        String widths(PageElement e) => _border(e)
            ? '${e.border.map(_px).toSet().join(' ')} ${e.borderColor}'
            : '';
        if (a.border.join() != b.border.join() ||
            !_sameColor(a.borderColor, b.borderColor)) {
          differs('border', widths(a), widths(b), 5);
        }
      }
      if ((a.seenRadius - b.seenRadius).abs() > _slack) {
        differs('radius', _px(a.seenRadius), _px(b.seenRadius), 4);
      }
      differs('shadow', a.shadow, b.shadow, 4);
      if ((a.rect.w - b.rect.w).abs() > _slack) {
        differs(
          'width',
          _px(a.rect.w),
          _px(b.rect.w),
          math.min((a.rect.w - b.rect.w).abs(), 200),
        );
      }
      _insets(i, j, within);
    }
    for (final MapEntry(key: j, value: p) in thorPainted.entries) {
      final b = t.elements[j];
      if (_boxes.containsValue(j) || b.rect.h > 0.9 * t.height) continue;
      _add(
        'extra box',
        'nothing',
        _describe(b),
        12,
        original: _a(p),
        thorElement: j,
      );
    }
  }

  static String _describe(PageElement e) => [
    if (e.background.isNotEmpty) 'background ${e.background}',
    if (e.hasImage) 'background image',
    if (_border(e))
      'border ${e.border.map(_px).toSet().join(' ')} ${e.borderColor}',
    if (e.seenRadius > 0) 'radius ${_px(e.seenRadius)}',
    if (e.shadow.isNotEmpty) 'shadow ${e.shadow}',
  ].join(', ');

  /// How far the insides of box [i] start and end from its edges.
  void _insets(int i, int j, List<AnchorPair> within) {
    final (a, b) = (o.elements[i], t.elements[j]);
    double least(double Function(AnchorPair) of) =>
        within.map(of).reduce(math.min);
    double most(double Function(AnchorPair) of) =>
        within.map(of).reduce(math.max);
    final top = (
      least((p) => _a(p).top) - a.rect.y,
      least((p) => _b(p).top) - b.rect.y,
    );
    final bottom = (
      a.rect.y + a.rect.h - most((p) => _a(p).bottom),
      b.rect.y + b.rect.h - most((p) => _b(p).bottom),
    );
    _topInset[i] = top.$2 - top.$1;
    _bottomInset[i] = bottom.$2 - bottom.$1;
    // What an inner box already told.
    double told(Map<int, double> insets) {
      for (final p in within) {
        for (final k in _paintedAbove(o, _a(p)).takeWhile((k) => k != i)) {
          if (insets[k] case final inner?
              when inner.abs() > _slack && _boxes[k] != null) {
            return inner;
          }
        }
      }
      return 0;
    }

    void inset(String side, (double, double) v, double inner) {
      final off = v.$2 - v.$1;
      if (off.abs() <= _slack || (off - inner).abs() <= _slack) return;
      _add(
        'inset $side',
        _px(v.$1),
        _px(v.$2),
        math.min(off.abs(), 200),
        original: _a(side == 'top' ? within.first : within.last),
        originalElement: i,
        thorElement: j,
      );
    }

    inset('top', top, told(_topInset));
    inset('bottom', bottom, told(_bottomInset));
    final left = (
      least((p) => _a(p).rect.x) - a.rect.x,
      least((p) => _b(p).rect.x) - b.rect.x,
    );
    // Centered content moves with its width: only its center tells.
    final center = (
      (least((p) => _a(p).rect.x) + most((p) => _a(p).right)) / 2 -
          a.rect.x -
          a.rect.w / 2,
      (least((p) => _b(p).rect.x) + most((p) => _b(p).right)) / 2 -
          b.rect.x -
          b.rect.w / 2,
    );
    if ((center.$1 - center.$2).abs() > _slack) inset('left', left, 0);
  }

  // --- distances ---

  int _ancestor(PageSnapshot page, int a, int b) {
    final above = page.chain(a).toSet();
    return page.chain(b).firstWhere(above.contains, orElse: () => 0);
  }

  /// What declares the space between [a] and [b] (one after the other on the
  /// [vertical] axis or not): paddings, borders, margins and gaps on the way
  /// from one to the other through what holds both.
  ({String text, List<double> values}) _why(
    PageSnapshot page,
    PageAnchor a,
    PageAnchor b, {
    required bool vertical,
  }) {
    final top = _ancestor(page, a.element, b.element);
    final (before, after) = vertical ? (0, 2) : (3, 1);
    final parts = <String>[];
    final values = <double>[];
    void part(String name, double value, PageElement e) {
      if (value.abs() < 0.5) return;
      parts.add('$name ${_px(value)} ${_name(e)}');
      values.add(value);
    }

    final (start, end) = vertical ? ('top', 'bottom') : ('left', 'right');
    for (final i in page.chain(a.element).takeWhile((i) => i != top)) {
      final e = page.elements[i];
      part('padding-$end', e.padding[after], e);
      part('margin-$end', e.margin[after], e);
    }
    final holder = page.elements[top];
    if (holder.gap.isNotEmpty) {
      part('gap', holder.gap[vertical ? 0 : 1], holder);
    }
    final down = page.chain(b.element).takeWhile((i) => i != top).toList();
    for (final i in down.reversed) {
      final e = page.elements[i];
      part('margin-$start', e.margin[before], e);
      part('padding-$start', e.padding[before], e);
    }
    values.sort();
    return (text: parts.join(' + '), values: values);
  }

  static bool _same(List<double> a, List<double> b) =>
      a.length == b.length &&
      [
        for (var i = 0; i < a.length; i++) (a[i] - b[i]).abs() < 0.6,
      ].every((x) => x);

  void _verticalGaps() {
    for (final p in pairs) {
      final (b, bt) = (_a(p), _b(p));
      AnchorPair? above;
      for (final q in pairs) {
        final a = _a(q);
        if (identical(a, b) || a.bottom > b.top + _slack) continue;
        if (a.right <= b.rect.x || a.rect.x >= b.right) continue;
        if (above == null || a.bottom > _a(above).bottom) above = q;
      }
      if (above == null) {
        final off = bt.top - b.top;
        if (off.abs() > _slack && !_told(off, null, p)) {
          _add(
            'top',
            _px(b.top),
            _px(bt.top),
            math.min(off.abs(), 200),
            original: b,
            thor: bt,
          );
        }
        continue;
      }
      final (a, at) = (_a(above), _b(above));
      final (gap, thorGap) = (b.top - a.bottom, bt.top - at.bottom);
      final off = thorGap - gap;
      if (off.abs() <= _slack || _told(off, above, p)) continue;
      final why = _why(o, a, b, vertical: true);
      final thorWhy = _why(t, at, bt, vertical: true);
      _add(
        'gap above',
        _px(gap),
        _px(thorGap),
        math.min(off.abs(), 200),
        original: b,
        thor: bt,
        originalWhy: '${why.text} (from ${_label(a)})',
        thorWhy: thorWhy.text,
        derived: _same(why.values, thorWhy.values),
      );
    }
  }

  /// Whether the insets of the boxes between [a] and [b] already tell [off].
  bool _told(double off, AnchorPair? a, AnchorPair b) {
    final around = a == null ? <int>[] : _paintedAbove(o, _a(a));
    final inner = _paintedAbove(o, _a(b));
    // The outermost box that holds one and not the other counts them all.
    double outer(List<int> chain, List<int> other, Map<int, double> insets) {
      var value = 0.0;
      for (final i in chain) {
        if (other.contains(i)) break;
        value = insets[i] ?? value;
      }
      return value;
    }

    final told =
        outer(inner, around, _topInset) + outer(around, inner, _bottomInset);
    return told.abs() > _slack && (off - told).abs() <= _slack;
  }

  void _horizontal() {
    for (final p in pairs) {
      final (b, bt) = (_a(p), _b(p));
      AnchorPair? before;
      for (final q in pairs) {
        final a = _a(q);
        if (identical(a, b) || a.right > b.rect.x + _slack) continue;
        final over =
            math.min(a.rect.y + a.rect.h, b.rect.y + b.rect.h) -
            math.max(a.rect.y, b.rect.y);
        if (over < 0.3 * math.min(a.rect.h, b.rect.h)) continue;
        if (before == null || a.right > _a(before).right) before = q;
      }
      if (before == null) {
        final off = bt.rect.x - b.rect.x;
        final center = off + (bt.rect.w - b.rect.w) / 2;
        final right = bt.right - b.right;
        if (off.abs() <= _slack ||
            center.abs() <= _slack ||
            right.abs() <= _slack) {
          continue;
        }
        _add(
          'x',
          _px(b.rect.x),
          _px(bt.rect.x),
          math.min(off.abs(), 200),
          original: b,
          thor: bt,
        );
        continue;
      }
      final (a, at) = (_a(before), _b(before));
      final (gap, thorGap) = (b.rect.x - a.right, bt.rect.x - at.right);
      final off = thorGap - gap;
      // Both where they were: the text between them is only wider.
      if (off.abs() <= _slack || (bt.rect.x - b.rect.x).abs() <= _slack) {
        continue;
      }
      final why = _why(o, a, b, vertical: false);
      final thorWhy = _why(t, at, bt, vertical: false);
      _add(
        'gap before',
        _px(gap),
        _px(thorGap),
        math.min(off.abs(), 200),
        original: b,
        thor: bt,
        originalWhy: '${why.text} (from ${_label(a)})',
        thorWhy: thorWhy.text,
        derived: _same(why.values, thorWhy.values),
      );
    }
  }
}

/// Whether two `#rrggbb[aa]` look the same: the same color written in
/// `oklch()` and in hex is a few levels off.
bool _sameColor(String a, String b) {
  if (a == b) return true;
  if (!a.startsWith('#') || a.length != b.length) return false;
  for (var i = 1; i < a.length; i += 2) {
    final x = int.tryParse(a.substring(i, i + 2), radix: 16);
    final y = int.tryParse(b.substring(i, i + 2), radix: 16);
    if (x == null || y == null || (x - y).abs() > 6) return false;
  }
  return true;
}

/// `16`, `16.5`: pixels without a needless decimal.
String _px(double v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? '${r.toInt()}' : '$r';
}
