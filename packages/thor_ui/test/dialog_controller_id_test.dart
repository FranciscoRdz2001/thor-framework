// `DialogTrigger(controller:)` opens the panel built with the same
// controller, whichever widget it is.
@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:thor_ui/testing.dart';
import 'package:thor_ui/thor_ui.dart';

class _Shop extends ThorState {
  final panel = DialogController();
}

void main() {
  initializeThorTests(compactHtml: false);
  setUpAll(
    () => ThorState.register({
      _Shop: ThorStateType(
        'Shop',
        (state) => [ThorMember.controller('panel', (state as _Shop).panel)],
      ),
    }),
  );

  final panels = <String, Widget Function(DialogController)>{
    'AlertDialog': (c) =>
        AlertDialog(controller: c, title: const Text('Panel')),
    'Dialog': (c) => Dialog(controller: c, child: const Text('Panel')),
    'ModalBottomSheet': (c) =>
        ModalBottomSheet(controller: c, child: const Text('Panel')),
    'Drawer': (c) => Drawer(controller: c, child: const Text('Panel')),
  };

  for (final MapEntry(key: name, value: build) in panels.entries) {
    test('a trigger with its controller opens a $name', () async {
      final shop = _Shop();
      final html = await renderDocument(
        ThorApp(
          child: Column(
            children: [
              DialogTrigger(
                controller: shop.panel,
                child: const TextButton(child: Text('Open')),
              ),
              build(shop.panel),
            ],
          ),
        ),
      );
      final target = RegExp('commandfor="([^"]+)"').firstMatch(html)?.group(1);
      final id = RegExp('<dialog[^>]* id="([^"]+)"').firstMatch(html)?.group(1);
      expect(id, isNotNull, reason: html);
      expect(target, id);
    });
  }
}
