import 'dart:io';

import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';

Future<void> main(List<String> args) async {
  final online = args.length == 1 && args.single == '--test';
  if (args.isNotEmpty && !online) {
    throw StateError('Expected --test or no arguments');
  }
  final key = online
      ? Platform.environment['AVATCADO_TEST_KEY']
      : 'avat_test_sdk_fixture';
  if (key == null || !key.startsWith('avat_test_')) {
    throw StateError('Set a test key');
  }
  final mock = online
      ? null
      : MockTransport([MockTransport.vat('DE111111111', true)]);
  final api = Avatcado(apiKey: key, httpClient: mock);
  try {
    final answer = await api.vat.validate('DE111111111');
    print(answer.data.valid ? 'valid' : 'negative');
    mock?.assertSatisfied();
  } on AvatcadoException catch (error) {
    print(switch (error.kind) {
      ErrorKind.invalidInput => 'correct the format',
      ErrorKind.unavailable ||
      ErrorKind.timeout ||
      ErrorKind.network => 'try later',
      _ => 'check the account',
    });
  } finally {
    api.close();
    mock?.close();
  }
}
