import 'dart:async';
import 'dart:io';

import 'package:avatcado/avatcado.dart';

Future<void> main() async {
  final base = Platform.environment['AVATCADO_BASE_URL']!;
  if (!RegExp(r'^http://127\.0\.0\.1:[1-9]\d{0,4}$').hasMatch(base)) {
    throw StateError('Loopback required');
  }
  final api = Avatcado(
    apiKey: 'avat_test_sdk_fixture',
    baseUrl: base,
    maxRetries: 1,
  );
  try {
    final token = CancelToken();
    final timer = Timer(const Duration(milliseconds: 500), token.cancel);
    try {
      await api.vat.validate(
        'DE111111111',
        requestId: 'cancel',
        cancelToken: token,
      );
      throw StateError('Expected cancellation');
    } on AvatcadoException catch (error) {
      if (error.kind != ErrorKind.cancelled) rethrow;
    } finally {
      timer.cancel();
    }
    try {
      await api.vat.validate('DE111111111', requestId: 'redirect');
      throw StateError('Unexpected redirect');
    } on AvatcadoException catch (error) {
      if (error.kind != ErrorKind.invalidResponse) rethrow;
    }
    for (final (trace, status, kind) in [
      ('short-401', 401, ErrorKind.unauthorized),
      ('short-429', 429, ErrorKind.rateLimited),
      ('short-202', 202, ErrorKind.invalidResponse),
      ('duplicate-429', 429, ErrorKind.rateLimited),
    ]) {
      try {
        if (status == 401) {
          await api.vat.validate('DE111111111', requestId: trace);
        } else {
          await api.vat.submit('DE111111111', requestId: trace);
        }
        throw StateError('Unexpected incomplete result');
      } on AvatcadoException catch (error) {
        if (error.kind != kind || error.status != status || error.retryable) {
          throw StateError('Unexpected failure classification for $trace');
        }
      }
    }
    stdout.writeln('Dart transport checks passed');
  } finally {
    api.close();
  }
}
