import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../parity/session.dart';
import '../run.dart';
import '../workspace.dart';
import 'capture.dart' show paritySpec;
import 'render.dart' show parseWidths;

/// `thor parity`: what a Thor route still lacks to be the page `thor
/// capture` froze, as open goals with the wanted value, the one there is and
/// the code to edit.
class ParityCommand extends Command<int> {
  /// The command.
  ParityCommand() {
    argParser
      ..addOption(
        'app',
        abbr: 'a',
        help: 'The project (a folder or a name); default: the current one.',
      )
      ..addOption('widths', help: 'Window widths; default: the captured ones.')
      ..addOption('spec', help: 'Where originals are kept; default: parity/.')
      ..addOption('url', help: 'The server; default: the running thor dev.')
      ..addOption('limit', defaultsTo: '25', help: 'How many goals to print.')
      ..addFlag('pixels', negatable: false, help: 'Compare screenshots too.')
      ..addFlag(
        'gate',
        negatable: false,
        help: 'Exit 1 while a goal is open (for a check, not for each save).',
      )
      ..addFlag('json', negatable: false, help: 'The result as JSON.');
  }

  @override
  String get name => 'parity';

  @override
  String get description =>
      'What a route still lacks to be its original (thor capture).';

  @override
  String get invocation => 'thor parity <route> [<route>…]';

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
    final limit = int.tryParse(args['limit'] as String);
    if (limit == null) usageException('--limit is a number.');
    final widths = args['widths'] as String?;
    final session = ParitySession(
      paritySpec(args['spec'] as String?, args['app'] as String?),
    );
    var open = 0;
    try {
      for (final route in args.rest) {
        final result = await session.check(
          app,
          route,
          widths: widths == null ? null : parseWidths(widths),
          base: args['url'] as String?,
          pixels: args['pixels'] as bool,
        );
        open += result.report.goals.length;
        stdout.writeln(
          args['json'] as bool
              ? jsonEncode(result.toJson(limit: limit))
              : result.toText(limit: limit),
        );
      }
    } finally {
      await session.close();
    }
    return args['gate'] as bool && open > 0 ? 1 : 0;
  }
}
