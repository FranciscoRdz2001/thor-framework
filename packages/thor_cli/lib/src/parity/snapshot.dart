/// What a page shows at one width, as the probe measured it: plain data,
/// the same for the original and for Thor.
library;

/// A box: left, top, width and height, in page pixels.
typedef Box = ({double x, double y, double w, double h});

/// A page at one width.
class PageSnapshot {
  /// Reads the probe's JSON.
  PageSnapshot.fromJson(this.json)
    : width = (json['width']! as num).toInt(),
      height = (json['height']! as num).toInt(),
      overflowX = json['overflowX'] == true,
      anchors = [
        for (final a in json['anchors']! as List)
          PageAnchor.fromJson((a as Map).cast<String, Object?>()),
      ],
      elements = [
        for (final e in json['els']! as List)
          PageElement.fromJson((e as Map).cast<String, Object?>()),
      ];

  /// As it was read.
  final Map<String, Object?> json;

  /// The window's width.
  final int width;

  /// The page's height.
  final int height;

  /// Whether it scrolls sideways.
  final bool overflowX;

  /// What it shows, in document order.
  final List<PageAnchor> anchors;

  /// The elements around the anchors; a parent comes before its children.
  final List<PageElement> elements;

  /// The elements from [index] up to the body.
  Iterable<int> chain(int index) sync* {
    for (var i = index; i >= 0; i = elements[i].parent) {
      yield i;
    }
  }
}

/// Something the eye finds on the page: a text block, an image, an icon, a
/// field or a painted empty box (a divider, a dot).
class PageAnchor {
  /// Reads the probe's JSON.
  PageAnchor.fromJson(Map<String, Object?> json)
    : kind = '${json['k']}',
      text = '${json['t'] ?? ''}',
      element = (json['e']! as num).toInt(),
      rect = _box(json['r']),
      lines = (json['n'] as num?)?.toInt() ?? 1,
      style = ((json['s'] as Map?) ?? const {}).cast<String, Object?>();

  /// `text`, `image`, `icon`, `box`, `input`…
  final String kind;

  /// Its text, or its name (an image's `alt`).
  final String text;

  /// Its element in [PageSnapshot.elements].
  final int element;

  /// Where it is: a text's glyph boxes, not its element's box.
  final Box rect;

  /// How many lines a text takes.
  final int lines;

  /// A text's typography.
  final Map<String, Object?> style;

  double get _lineHeight => (style['lineHeight'] as num?)?.toDouble() ?? 0;

  /// The space of the line box above (and below) the glyphs, which the
  /// layout counts and [rect] doesn't.
  double get leading {
    if (kind != 'text' || _lineHeight == 0) return 0;
    final glyphs = lines == 1 ? rect.h : rect.h - (lines - 1) * _lineHeight;
    return (_lineHeight - glyphs) / 2;
  }

  /// Where its line boxes start.
  double get top => rect.y - leading;

  /// Where its line boxes end.
  double get bottom => rect.y + rect.h + leading;

  /// Its right edge.
  double get right => rect.x + rect.w;
}

/// An element of the page.
class PageElement {
  /// Reads the probe's JSON.
  PageElement.fromJson(Map<String, Object?> json)
    : parent = (json['p']! as num).toInt(),
      tag = '${json['tag']}',
      classes = '${json['cls'] ?? ''}',
      widget = json['w'] as String?,
      source = json['src'] as String?,
      at = json['at'] as String?,
      rect = _box(json['r']),
      direction = json['dir'] as String?,
      gap = _numbers(json['gap']),
      padding = _numbers(json['pad']),
      margin = _numbers(json['mar']),
      painted = json['paint'] == true,
      background = '${json['bg'] ?? ''}',
      hasImage = json['img'] == 1,
      border = _numbers(json['bw']),
      borderColor = '${json['bc'] ?? ''}',
      radius = (json['rad'] as num?)?.toDouble() ?? 0,
      shadow = '${json['sh'] ?? ''}';

  /// Its parent's index, or -1.
  final int parent;

  /// Its tag.
  final String tag;

  /// Its `class`.
  final String classes;

  /// The Thor widget that wrote it.
  final String? widget;

  /// The app code whose `build` wrote it (`file:line:column`).
  final String? source;

  /// Its place in that build (`data-thor-at`).
  final String? at;

  /// Its border box.
  final Box rect;

  /// `row`, `column`, `grid`… for a flex or a grid.
  final String? direction;

  /// Its row and column gaps (empty when it is not a flex or a grid).
  final List<double> gap;

  /// Top, right, bottom, left.
  final List<double> padding;

  /// Top, right, bottom, left.
  final List<double> margin;

  /// Whether it draws something of its own.
  final bool painted;

  /// Its color (`#rrggbb`, with `aa` when translucent), or empty.
  final String background;

  /// Whether it has a background image or gradient.
  final bool hasImage;

  /// Its border's widths: top, right, bottom, left.
  final List<double> border;

  /// Its border's color.
  final String borderColor;

  /// Its top left radius.
  final double radius;

  /// Its shadows, with resolved colors.
  final String shadow;

  /// [radius] as seen: a pill is a pill at 999 or at 9999.
  double get seenRadius {
    final half = (rect.w < rect.h ? rect.w : rect.h) / 2;
    return radius > half ? half : radius;
  }
}

Box _box(Object? json) {
  final n = _numbers(json);
  return (x: n[0], y: n[1], w: n[2], h: n[3]);
}

List<double> _numbers(Object? json) => [
  for (final n in (json as List?) ?? const []) (n as num).toDouble(),
];
