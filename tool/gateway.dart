import 'dart:convert';
import 'dart:io';

import 'package:avatcado/avatcado.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../test/support/scenarios.dart';

Future<void> _check() async {
  final origin = Platform.environment['AVATCADO_BASE_URL'] ?? '';
  final port = RegExp(r'^http://127\.0\.0\.1:([1-9]\d{0,4})$')
      .firstMatch(origin)?[1];
  require(port != null && int.parse(port) <= 65535);
  final fixture =
      jsonDecode(File('contract.json').readAsStringSync()) as JsonMap;
  final samples = (fixture['cases'] as List<Object?>).cast<JsonMap>();
  require(
    fixture['version'] == 1 &&
        samples.length == 53 &&
        samples.map((e) => e['id']).toSet().length == 53,
  );
  const budget = Duration(minutes: 5);
  final api = Avatcado(
    apiKey: fixtureKey,
    baseUrl: origin,
    timeout: budget,
    totalTimeout: budget,
  );
  final client = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');
  try {
    await Future.wait(samples.map((e) => exercise(api, e)), eagerError: true);
    final request = http.Request('GET', Uri.parse('$origin/__sdk/callbacks'))
      ..followRedirects = false
      ..headers['authorization'] = 'Bearer $fixtureKey';
    final response = await client.send(request).timeout(budget);
    require(response.statusCode == 200);
    final raw = <int>[];
    await for (final part in response.stream.timeout(budget)) {
      require(raw.length + part.length <= 2 * 1024 * 1024);
      raw.addAll(part);
    }
    final actual = (jsonDecode(utf8.decode(raw)) as List<Object?>)
        .cast<JsonMap>();
    final expected = callbacks(samples);
    require(expected.length == 5 && jsonEncode(expected) == jsonEncode(actual));
    for (final item in actual) {
      verifyEvent(item, fixture['webhook_secret'] as String);
    }
  } finally {
    api.close();
    client.close();
  }
}

Future<void> main() async {
  try {
    await _check();
    stdout.writeln('Dart gateway checks passed');
  } catch (_) {
    stderr.writeln('Dart gateway checks failed');
    exitCode = 1;
  }
}
