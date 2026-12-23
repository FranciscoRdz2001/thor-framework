// A Stack paints its children in order and `StackFit.expand` keeps them
// inside it, as in Flutter.
@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:thor_ui/testing.dart';
import 'package:thor_ui/thor_ui.dart';

/// The CSS of the element with [id], from its generated classes.
Future<String> _cssOf(String id, Widget body) async {
  final html = await renderDocument(ThorApp(child: body));
  final tag = RegExp('<[a-z0-9]+[^>]*id="$id"[^>]*>').firstMatch(html);
  expect(tag, isNotNull, reason: html);
  final classes = RegExp('class="([^"]*)"').firstMatch(tag!.group(0)!);
  return [
    for (final name in classes!.group(1)!.split(' '))
      for (final rule in RegExp(
        '\\.${RegExp.escape(name)}\\s*\\{([^}]*)\\}',
      ).allMatches(html))
        rule.group(1),
  ].join(';').replaceAll(RegExp(r'\s+'), ' ');
}

Widget _named(String id, Widget child) =>
    ElementAttributes(HtmlAttributes(id: id), child: child);

void main() {
  setUpAll(() => initializeThorTests(compactHtml: false));

  const background = Positioned.fill(child: ColoredBox(color: Colors.red));

  test('a child after a Positioned one is painted over it', () async {
    final css = await _cssOf(
      'label',
      Stack(
        children: [
          background,
          _named(
            'label',
            const Padding(padding: EdgeInsets.all(8), child: Text('Hi')),
          ),
        ],
      ),
    );
    expect(css, contains('position: relative'));
  });

  test('so is a component that builds a plain child', () async {
    final css = await _cssOf(
      'label',
      const Stack(children: [background, _Label()]),
    );
    expect(css, contains('position: relative'));
  });

  test('a child before the Positioned one stays as it was', () async {
    final css = await _cssOf(
      'label',
      Stack(children: [_named('label', const Text('Hi')), background]),
    );
    expect(css, isNot(contains('position:')));
  });

  test('a child that sets its own position keeps it', () async {
    final css = await _cssOf(
      'label',
      Stack(
        children: [
          background,
          _named(
            'label',
            Styled(
              style: StyleProps(position: BoxPosition.absolute(top: 4.px)),
              child: const Text('Hi'),
            ),
          ),
        ],
      ),
    );
    expect(css, contains('position: absolute'));
    expect(css, isNot(contains('position: relative')));
  });

  test('a fractional alignment and the paint order go together', () async {
    final css = await _cssOf(
      'label',
      Stack(
        alignment: const Alignment(.5, -.5),
        children: [background, _named('label', const Text('Hi'))],
      ),
    );
    expect(css, contains('position: relative'));
    expect(css, contains('left: 75%'));
  });

  // The browser places them when they open (`dialog:modal` is fixed): a
  // `position` of the page would replace that.
  final panels = <String, Widget>{
    'AlertDialog': const AlertDialog(id: 'panel', title: Text('Hi')),
    'Dialog': const Dialog(id: 'panel', child: Text('Hi')),
    'ModalBottomSheet': const ModalBottomSheet(id: 'panel', child: Text('Hi')),
    'Drawer': const Drawer(id: 'panel', child: Text('Hi')),
    'Popover': const Popover(
      id: 'panel',
      trigger: TextButton(child: Text('Open')),
      child: Text('Hi'),
    ),
  };
  for (final MapEntry(key: name, value: panel) in panels.entries) {
    test('a $name in a Stack is placed by the browser', () async {
      final css = await _cssOf('panel', Stack(children: [background, panel]));
      expect(css, isNot(contains('position: relative')));
    });
  }

  test('an IndexedStack shows one child: nothing to order', () async {
    final css = await _cssOf(
      'label',
      IndexedStack(
        children: [const Text('A'), _named('label', const Text('B'))],
      ),
    );
    expect(css, isNot(contains('position:')));
  });

  for (final (name, stack) in [
    (
      'Stack',
      const Stack(
        fit: StackFit.expand,
        children: [Image.network('/tall.png', semanticLabel: '')],
      ),
    ),
    (
      'IndexedStack',
      const IndexedStack(
        sizing: StackFit.expand,
        children: [Image.network('/tall.png', semanticLabel: '')],
      ),
    ),
  ]) {
    test('$name: StackFit.expand is the size of its children', () async {
      final css = await _cssOf('box', _named('box', stack));
      // An automatic row would grow to the tallest child.
      expect(css, contains('grid-template-rows: minmax(0, 1fr)'));
      expect(css, contains('grid-template-columns: minmax(0, 1fr)'));
    });
  }

  test('a loose Stack still takes the size of its children', () async {
    final css = await _cssOf(
      'box',
      _named('box', const Stack(children: [Text('Hi')])),
    );
    expect(css, isNot(contains('grid-template')));
  });
}

class _Label extends StatelessWidget {
  const _Label();

  @override
  Widget build(BuildContext context) => _named('label', const Text('Hi'));
}
