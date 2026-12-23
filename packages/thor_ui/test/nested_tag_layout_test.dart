// A tag around an element that keeps its own (`<a><img></a>`) takes the
// place the element takes alone, and the element fills it.
@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:thor_ui/testing.dart';
import 'package:thor_ui/thor_ui.dart';

/// The CSS of the generated classes of the first [tag] whose own markup
/// contains [mark], every rule in one line.
String _css(String html, String tag, [String mark = '']) {
  final open = RegExp(
    '<$tag [^>]*>',
  ).allMatches(html).map((m) => m[0]!).firstWhere((t) => t.contains(mark));
  final classes = RegExp('class="([^"]*)"').firstMatch(open)![1]!;
  return [
    for (final name in classes.split(' '))
      for (final rule in RegExp(
        '\\.${RegExp.escape(name)}\\s*\\{([^}]*)\\}',
      ).allMatches(html))
        rule[1],
  ].join('; ').replaceAll(RegExp(r'\s+'), ' ');
}

Future<String> _page(Widget body) => renderDocument(ThorApp(child: body));

Widget _link(Widget child) => Link(href: const RouteUrl('/x'), child: child);

const _photo = Image.network('/i.png', semanticLabel: 'x', width: 80);
const _cover = Image.network(
  '/i.png',
  semanticLabel: 'x',
  width: double.infinity,
  height: double.infinity,
  fit: BoxFit.cover,
);

void main() {
  setUpAll(() => initializeThorTests(compactHtml: false));

  test('in a Stack the link shares the cell of its siblings', () async {
    final html = await _page(
      Stack(children: [const Text('under'), _link(_photo)]),
    );
    expect(_css(html, 'a'), contains('grid-area: 1 / 1'));
    expect(_css(html, 'a'), contains('position: relative'));
    expect(_css(html, 'img'), isNot(contains('grid-area')));
  });

  test('a fractional alignment moves the link', () async {
    final html = await _page(
      Stack(alignment: const Alignment(.5, .5), children: [_link(_photo)]),
    );
    expect(_css(html, 'a'), contains('left: 75%'));
    expect(_css(html, 'a'), contains('translate: -75% -75%'));
    expect(_css(html, 'img'), isNot(contains('translate')));
  });

  test('Positioned places the link, not the picture inside it', () async {
    final html = await _page(
      Stack(children: [Positioned(left: 30, top: 20, child: _link(_photo))]),
    );
    final link = _css(html, 'a');
    expect(link, contains('position: absolute'));
    expect(link, contains('left: 30px'));
    // As big as the picture, not as its offsets let it.
    expect(link, contains('height: fit-content'));
    expect(_css(html, 'img'), isNot(contains('position')));
  });

  test('Expanded grows the link and the picture fills it', () async {
    final html = await _page(Row(children: [Expanded(child: _link(_cover))]));
    expect(_css(html, 'a'), matches(RegExp('flex: 1 1 0')));
    final picture = _css(html, 'img');
    expect(picture, contains('flex: 1 1 auto'));
    expect(picture, contains('align-self: stretch'));
    expect(picture, contains('object-fit: cover'));
  });

  test('Center centers the link', () async {
    final html = await _page(Center(child: _link(_photo)));
    expect(_css(html, 'a'), contains('align-self: center'));
    expect(_css(html, 'img'), isNot(contains('align-self: center')));
  });

  test('an infinite size is the parent\'s, not the picture\'s', () async {
    final html = await _page(Column(children: [_link(_cover)]));
    expect(_css(html, 'a'), contains('width: 100%'));
    expect(_css(html, 'img'), isNot(contains('width: 100%')));
  });

  test('a picture without a fit keeps its ratio in a taller box', () async {
    final html = await _page(SizedBox(height: 300, child: _link(_photo)));
    expect(_css(html, 'img'), contains('align-self: start'));
  });

  test('a Padding stays part of the link (its tap target)', () async {
    final html = await _page(
      Column(
        children: [
          _link(
            const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.settings, size: 24),
            ),
          ),
        ],
      ),
    );
    final link = _css(html, 'a');
    expect(link, contains('padding: 12px'));
    // 24 of icon plus the padding.
    expect(link, contains('box-sizing: content-box'));
    expect(link, contains('width: 24px'));
    expect(_css(html, 'svg'), isNot(contains('margin')));
  });

  test('a size per breakpoint goes to the link too', () async {
    final html = await _page(
      _link(
        Styled(
          style: const StyleProps(
            width: 80,
          ).when(medium: const StyleProps(width: 160)),
          child: const Image.network('/i.png', semanticLabel: 'x'),
        ),
      ),
    );
    final link = _css(html, 'a');
    expect(link, contains('width: 80px'));
    expect(link, contains('width: 160px'));
    expect(_css(html, 'img'), isNot(contains('160px')));
  });

  test('a list item around a button: the same', () async {
    final html = await _page(
      Row(
        children: [
          Expanded(
            child: Semantics(
              role: SemanticsRole.listItem,
              child: FilledButton(onPressed: () {}, child: const Text('Go')),
            ),
          ),
        ],
      ),
    );
    expect(_css(html, 'li'), matches(RegExp('flex: 1 1 0')));
    expect(_css(html, 'button'), contains('flex: 1 1 auto'));
  });

  test('Positioned.fill stretches a button in a list item', () async {
    final html = await _page(
      Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              role: SemanticsRole.listItem,
              child: FilledButton(onPressed: () {}, child: const Text('Go')),
            ),
          ),
        ],
      ),
    );
    expect(_css(html, 'li'), contains('position: absolute'));
    expect(_css(html, 'li'), isNot(contains('fit-content')));
  });

  test('the ratio of a GridView cell is the link\'s', () async {
    final html = await _page(
      GridView.count(crossAxisCount: 2, children: [_link(_cover)]),
    );
    expect(_css(html, 'a'), contains('aspect-ratio: 1'));
    expect(_css(html, 'img'), isNot(contains('aspect-ratio')));
  });

  test('without a ThorApp the box has its styles inline', () async {
    final html = await renderHtml(Center(child: _link(_photo)));
    final link = RegExp('<a [^>]*>').firstMatch(html)![0]!;
    expect(link, contains('align-self: center'));
    expect(link, contains('width: 80px'));
  });
}
