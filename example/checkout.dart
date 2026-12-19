// Run the checkout app and server over loopback with synthetic registry answers.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';
import 'package:http/http.dart' as http;

import 'app.dart';
import 'backend.dart';

Future<void> main() async {
  final transport = MockTransport([
    MockTransport.vat('DE111111111', true),
    MockTransport.vat('DE000000000', false),
    MockTransport.failure(422, 'invalid_vat_format'),
    MockTransport.failure(503, 'upstream_unavailable'),
  ]);
  final api = Avatcado(apiKey: 'avat_test_sdk_fixture', httpClient: transport);
  final random = Random.secure();
  final carts = <String, String>{};
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = server
      .asyncMap((request) => handleCheckout(request, api, carts))
      .listen(null);
  final app = http.Client();
  try {
    final endpoint = Uri.http('127.0.0.1:${server.port}', '/cart/verify');
    for (final number in [
      'DE111111111',
      'DE000000000',
      'DE123',
      'DE999999999',
    ]) {
      final session = base64Url.encode(
        List.generate(24, (_) => random.nextInt(256)),
      );
      carts['Bearer $session'] = number;
      final decision = await checkCheckout(app, endpoint, session);
      print(decision.name);
    }
    transport.assertSatisfied();
  } finally {
    app.close();
    await server.close(force: true);
    await requests.cancel();
    api.close();
    transport.close();
  }
}
