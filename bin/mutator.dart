// CLI entrypoint for the `mutator` executable.

import 'dart:async';
import 'dart:io';

import 'package:mutator_dart/src/cli/cli_runner.dart';

Future<void> main(List<String> arguments) async {
  final environment = CliEnvironment.process();
  final code = await runCli(arguments, environment: environment);
  try {
    await stdout.flush();
  } on Object {
    // The stdout reader may have closed its pipe early.
  }
  try {
    await stderr.flush();
  } on Object {
    // The stderr reader may have closed its pipe early.
  }
  exit(code);
}
