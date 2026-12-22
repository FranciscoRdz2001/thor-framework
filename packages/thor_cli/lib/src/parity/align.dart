/// Which anchor of the Thor page is which of the original's. The two DOMs
/// differ (Thor folds wrappers into their child), so elements are never
/// paired by structure: only what is seen is, in reading order.
library;

import 'snapshot.dart';

/// Two anchors that are the same thing.
typedef AnchorPair = ({int original, int thor});

/// The pairs of [original] and [thor], in order: equal texts first (the
/// longest common sequence), then, between those, texts that changed a
/// little, and last what has no text (icons, images, fields) by its order.
List<AnchorPair> alignAnchors(
  List<PageAnchor> original,
  List<PageAnchor> thor,
) {
  String key(PageAnchor a) => a.text.isEmpty ? '' : normalText(a.text);
  final a = [for (final x in original) key(x)];
  final b = [for (final x in thor) key(x)];
  final pairs = _common(
    0,
    a.length,
    0,
    b.length,
    (i, j) => a[i].isNotEmpty && a[i] == b[j],
  );
  _between(pairs, a.length, b.length, (i0, i1, j0, j1) {
    return _common(
      i0,
      i1,
      j0,
      j1,
      (i, j) =>
          a[i].isNotEmpty &&
          b[j].isNotEmpty &&
          original[i].kind == thor[j].kind &&
          _alike(a[i], b[j]),
    );
  });
  _between(pairs, a.length, b.length, (i0, i1, j0, j1) {
    return _common(
      i0,
      i1,
      j0,
      j1,
      (i, j) =>
          original[i].kind != 'text' &&
          _family(original[i].kind) == _family(thor[j].kind),
    );
  });
  return pairs;
}

/// [text] as it is compared: case and spaces don't tell two texts apart.
String normalText(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

// An `<svg>` in one page may be an `<img>` in the other.
String _family(String kind) =>
    kind == 'icon' || kind == 'image' ? 'picture' : kind;

/// Fills the holes between [pairs] with what [find] pairs in each.
void _between(
  List<AnchorPair> pairs,
  int n,
  int m,
  List<AnchorPair> Function(int i0, int i1, int j0, int j1) find,
) {
  final found = <AnchorPair>[];
  var i = 0;
  var j = 0;
  for (final pair in [...pairs, (original: n, thor: m)]) {
    if (pair.original > i && pair.thor > j) {
      found.addAll(find(i, pair.original, j, pair.thor));
    }
    i = pair.original + 1;
    j = pair.thor + 1;
  }
  pairs
    ..addAll(found)
    ..sort((x, y) => x.original.compareTo(y.original));
}

/// The longest common sequence of `[i0, i1)` and `[j0, j1)` under [same].
List<AnchorPair> _common(
  int i0,
  int i1,
  int j0,
  int j1,
  bool Function(int i, int j) same,
) {
  final n = i1 - i0;
  final m = j1 - j0;
  final length = List.generate(n + 1, (_) => List.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      final skip = length[i + 1][j] > length[i][j + 1]
          ? length[i + 1][j]
          : length[i][j + 1];
      final take = same(i0 + i, j0 + j) ? length[i + 1][j + 1] + 1 : 0;
      length[i][j] = take > skip ? take : skip;
    }
  }
  final out = <AnchorPair>[];
  var i = 0;
  var j = 0;
  while (i < n && j < m) {
    if (same(i0 + i, j0 + j) && length[i][j] == length[i + 1][j + 1] + 1) {
      out.add((original: i0 + i, thor: j0 + j));
      i++;
      j++;
    } else if (length[i + 1][j] >= length[i][j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  return out;
}

/// Whether two texts are one that was edited: one holds the other, or they
/// share most of their words.
bool _alike(String a, String b) {
  final (short, long) = a.length < b.length ? (a, b) : (b, a);
  if (short.length >= 4 && long.contains(short)) return true;
  final x = a.split(' ').toSet();
  final y = b.split(' ').toSet();
  return 2 * x.intersection(y).length / (x.length + y.length) >= 0.6;
}
