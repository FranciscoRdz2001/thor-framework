import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../parity/session.dart';
import '../run.dart';
import '../workspace.dart';
import 'render.dart' show parseWidths;

/// `thor capture`: freezes what a page that exists shows (its texts, sizes,
/// colors, distances and screenshot), for `thor parity` to compare with.
class CaptureCommand extends Command<int> {
  /// The command.
  CaptureCommand() {
    argParser
      ..addOption(
        'app',
        abbr: 'a',
        help: 'The project (a folder or a name); default: the current one.',
      )
      ..addOption(
        'route',
        help: 'The Thor route; default: the path of the URL.',
      )
      ..addOption(
        'widths',
        defaultsTo: captureWidths.join(','),
        help: 'Window widths: one in each range between breakpoints.',
      )
      ..addOption('spec', help: 'Where originals are kept; default: parity/.');
  }

  @override
  String get name => 'capture';

  @override
  String get description =>
      'Freeze what a page shows today, as the original of a route.';

  @override
  String get invocation => 'thor capture <url> [<url>…]';

  @override
  Future<int> run() async {
    final args = argResults!;
    if (args.rest.isEmpty) usageException('Which page? Pass its URL.');
    final route = args['route'] as String?;
    if (route != null && args.rest.length > 1) {
      usageException('--route names one page: pass one URL with it.');
    }
    final session = ParitySession(
      paritySpec(args['spec'] as String?, args['app'] as String?),
    );
    try {
      for (final url in args.rest) {
        final pages = await session.capture(
          url,
          route: route,
          widths: parseWidths(args['widths'] as String),
        );
        Say.ok(
          '$url: ${[for (final s in pages) '${s.anchors.length} things at ${s.width} px'].join(', ')}',
        );
      }
    } finally {
      await session.close();
    }
    return 0;
  }
}

/// The originals in [folder], or in `parity/` of the project.
ParitySpec paritySpec(String? folder, String? app) {
  if (folder != null) return ParitySpec(Directory(p.absolute(folder)));
  final project = Project.find(app);
  if (project == null) {
    throw ThorException(
      'Not inside a thor project: run it in one, or pass --app or --spec.',
    );
  }
  return ParitySpec(Directory(p.join(project.dir, 'parity')));
}
