import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../parity/session.dart';
import '../run.dart';
import '../workspace.dart';
import 'capture.dart' show paritySpec;
import 'render.dart' show parseWidths;

/// `thor look`: the original `thor capture` froze and the Thor route side by
/// side, with the share of pixels that differ at each width.
class LookCommand extends Command<int> {
  /// The command.
  LookCommand() {
    argParser
      ..addOption(
        'app',
        abbr: 'a',
        help: 'The project (a folder or a name); default: the current one.',
      )
      ..addOption('widths', help: 'Window widths; default: the captured ones.')
      ..addOption(
        'y',
        help:
            'Where the pictured band starts; default: the one that differs '
            'the most.',
      )
      ..addOption('spec', help: 'Where originals are kept; default: parity/.')
      ..addOption('url', help: 'The server; default: the running thor dev.')
      ..addFlag('json', negatable: false, help: 'The result as JSON.');
  }

  @override
  String get name => 'look';

  @override
  String get description =>
      'The original (thor capture) and a route side by side, and how many '
      'pixels differ.';

  @override
  String get invocation => 'thor look <route> [<route>…]';

  @override
  Future<int> run() async {
    final args = argResults!;
    if (args.rest.isEmpty) usageException('Which route?');
    final app = Project.find(args['app'] as String?);
    if (app == null) {
      throw ThorException(
        'Not inside a thor project: run it in one or pass --app <project>.',
      );
    }
    final from = args['y'] as String?;
    final y = from == null ? null : int.tryParse(from);
    if (from != null && (y == null || y < 0)) {
      usageException('--y is a number.');
    }
    final widths = args['widths'] as String?;
    final session = ParitySession(
      paritySpec(args['spec'] as String?, args['app'] as String?),
    );
    try {
      for (final route in args.rest) {
        final looks = await session.look(
          app,
          route,
          widths: widths == null ? null : parseWidths(widths),
          base: args['url'] as String?,
          y: y,
        );
        stdout.writeln(
          args['json'] as bool
              ? jsonEncode({
                  'route': route,
                  'looks': [for (final l in looks) l.toJson()],
                })
              : [route, for (final l in looks) l.toText()].join('\n'),
        );
      }
    } finally {
      await session.close();
    }
    return 0;
  }
}
