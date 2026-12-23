import 'package:thor_style/thor_style.dart';

import 'style_registry.dart';

/// The style of an element that keeps its tag (an image, an icon, a
/// control) inside a wrapper's tag (`<a><img></a>`), split in two: the
/// `box` is what the parent lays out, the wrapper's tag; the `inner`
/// element fills it.
///
/// `// web:` Flutter's `Link` adds no box. Here the `<a>` is one, and it is
/// the parent's direct child: the parent's rules (a `Stack`'s cell, a flex,
/// the auto margins of a `Center`), the offsets of a `Positioned` and the
/// sizes only work on it. Together they take the place the element takes
/// alone.
///
/// The margins of a `Padding` become the box's padding: the same place, and
/// they stay part of the link (a small icon with a padding keeps its tap
/// target).
///
/// [tagCss] are the wrapper's own defaults, under the rest. [attributes] are
/// the element's: an icon's size is in its `width` and `height`.
/// [ratioOfParent]: the `aspect-ratio` is the parent's (a `GridView`'s
/// cell), not the element's own.
(ElementStyle box, ElementStyle inner) splitNestedStyle(
  ElementStyle style, {
  required String tag,
  Map<String, String> attributes = const {},
  CssDeclarations tagCss = const {},
  bool ratioOfParent = false,
}) {
  final inputs = (
    tag,
    _length(attributes['width']),
    _length(attributes['height']),
    ratioOfParent,
  );
  if (tagCss.isNotEmpty) return _split(style, inputs, tagCss);
  final known = _splits[style] ??= {};
  return known[inputs] ??= _split(style, inputs, const {});
}

final _splits = Expando<Map<_Inputs, _Split>>('splitNestedStyle');

typedef _Inputs = (String tag, String? width, String? height, bool ratio);

typedef _Split = (ElementStyle box, ElementStyle inner);

/// A size attribute as CSS: `24` is 24 pixels.
String? _length(String? attribute) => attribute == null
    ? null
    : double.tryParse(attribute) == null
    ? attribute
    : '${attribute}px';

_Split _split(ElementStyle style, _Inputs inputs, CssDeclarations tagCss) {
  final (tag, width, height, ratioOfParent) = inputs;
  bool places(String key) =>
      _placement.contains(key) || (ratioOfParent && key == 'aspect-ratio');
  final moved = [
    for (final c in style.conditions)
      if (_onTheElement(c)) c,
  ];
  // Auto margins position the box; a padding can't be negative either.
  final asPadding = [
    style.css,
    for (final c in moved) c.css,
  ].every(_marginsFitInside);
  CssDeclarations box(CssDeclarations css) => {
    for (final MapEntry(:key, :value) in css.entries)
      if (key == 'display')
        key: value == 'none' ? value : 'inline-flex'
      else if (_isMargin(key))
        asPadding ? key.replaceFirst('margin', 'padding') : key: value
      else if (places(key))
        key: value,
  };
  CssDeclarations inner(CssDeclarations css) => {
    for (final e in css.entries)
      if (!_isMargin(e.key) && !places(e.key)) e.key: e.value,
  };
  final own = style.css;
  // Out of the flow, a picture with no size keeps its own; a plain box
  // would be as big as its offsets let it.
  final position = own['position'];
  final auto =
      tag != 'a' &&
          tag != 'button' &&
          (position == 'absolute' || position == 'fixed')
      ? 'fit-content'
      : null;
  String? size(String key, String? attribute) {
    final value = own[key] ?? attribute ?? 'auto';
    return value == 'auto' ? auto : value;
  }

  // A picture without a `fit` is not stretched out of its ratio by a box
  // bigger than itself.
  bool isAuto(String key) => (own[key] ?? 'auto') == 'auto';
  final keepsRatio =
      tag == 'img' &&
      ![
        own,
        for (final c in moved) c.css,
      ].any((css) => css.containsKey('object-fit'));
  final keepsHeight = keepsRatio && isAuto('height');
  final keepsWidth = keepsRatio && isAuto('width') && !keepsHeight;
  final outerCss = {
    ...box(own),
    'width': ?size('width', width),
    'height': ?size('height', height),
  };
  final outerConditions = [
    for (final c in moved)
      if (box(c.css) case final css when css.isNotEmpty)
        ConditionalCss(c.when, css),
  ];
  final padded = [
    outerCss,
    for (final c in outerConditions) c.css,
  ].any((css) => css.keys.any((k) => k.startsWith('padding')));
  return (
    ElementStyle(
      Map.unmodifiable({
        'display': 'inline-flex',
        ...tagCss,
        // The sizes are the element's, without its margins.
        if (padded) 'box-sizing': 'content-box',
        ...outerCss,
      }),
      List.unmodifiable(outerConditions),
      style.layer,
    ),
    ElementStyle(
      Map.unmodifiable({
        ...inner(own),
        // Over the size attributes, which would hold it back.
        'width': 'auto',
        'height': 'auto',
        'flex': keepsWidth ? '0 1 auto' : '1 1 auto',
        'align-self': keepsHeight ? 'start' : 'stretch',
        if (keepsHeight) 'max-height': '100%',
        'min-width': '0',
        'min-height': '0',
      }),
      List.unmodifiable([
        for (final c in style.conditions)
          if (!_onTheElement(c))
            c
          else if (inner(c.css) case final css when css.isNotEmpty)
            ConditionalCss(c.when, css),
      ]),
      style.layer,
    ),
  );
}

/// Whether [c] styles the element itself (a breakpoint, a hover), not its
/// children, a pseudo-element or a state its own attributes hold.
bool _onTheElement(ConditionalCss c) {
  if (c.when.isDescendant) return false;
  final when = c.when.toString();
  return !when.contains('::') && !when.contains('[');
}

bool _isMargin(String key) => key == 'margin' || key.startsWith('margin-');

bool _marginsFitInside(CssDeclarations css) => css.entries.every(
  (e) =>
      !_isMargin(e.key) ||
      !(e.value.contains('auto') ||
          e.value.contains('var(') ||
          RegExp(r'(^|\s)-').hasMatch(e.value)),
);

/// Where an element goes and how big it is.
const _placement = {
  'position',
  'inset',
  'inset-inline',
  'inset-inline-start',
  'inset-inline-end',
  'inset-block',
  'inset-block-start',
  'inset-block-end',
  'left',
  'top',
  'right',
  'bottom',
  'translate',
  'z-index',
  'order',
  'flex',
  'flex-grow',
  'flex-shrink',
  'flex-basis',
  'align-self',
  'justify-self',
  'place-self',
  'grid-area',
  'grid-row',
  'grid-row-start',
  'grid-row-end',
  'grid-column',
  'grid-column-start',
  'grid-column-end',
  'width',
  'min-width',
  'max-width',
  'height',
  'min-height',
  'max-height',
};
