import 'dart:convert';
import 'dart:io';

import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/app.dart';
import '../example/backend.dart';

void main() {
  test('the app sends only its checkout session to the backend', () async {
    final requests = <http.Request>[];
    final app = MockClient((request) async {
      requests.add(request);
      return http.Response('{"decision":"verified"}', 200);
    });
    final decision = await checkCheckout(
      app,
      Uri.https('shop.example', '/cart/verify'),
      'synthetic-session',
    );
    expect(decision, CheckoutDecision.verified);
    expect(requests.single.method, 'POST');
    expect(requests.single.followRedirects, isFalse);
    expect(
      requests.single.headers['authorization'],
      'Bearer synthetic-session',
    );
    expect(requests.single.body, isEmpty);
    expect(
      File('example/app.dart').readAsStringSync(),
      isNot(contains('avatcado')),
    );
    app.close();
  });

  test(
    'the backend returns only bounded outcomes after source checks',
    () async {
      final payload =
          jsonDecode(MockTransport.vat('DE111111111', true).body) as JsonMap;
      final transport = MockTransport([
        MockTransport.vat('DE111111111', true),
        MockTransport.vat('DE000000000', false),
        MockTransport.failure(422, 'invalid_vat_format'),
        MockTransport.failure(503, 'upstream_unavailable'),
        http.Response(
          jsonEncode({
            ...payload,
            'meta': {
              ...payload['meta'] as JsonMap,
              'source_status': 'unavailable',
              'cached': true,
              'cached_at': '2026-01-15T12:00:00Z',
              'stale': true,
            },
          }),
          200,
        ),
      ]);
      final api = Avatcado(
        apiKey: 'avat_test_sdk_fixture',
        httpClient: transport,
      );
      addTearDown(api.close);
      for (final (number, expected) in [
        ('DE111111111', CheckoutDecision.verified),
        ('DE000000000', CheckoutDecision.negative),
        ('DE123', CheckoutDecision.editNumber),
        ('DE999999999', CheckoutDecision.tryLater),
        ('DE111111111', CheckoutDecision.reviewSource),
      ]) {
        expect(await review(api, number), expected);
      }
      transport.assertSatisfied();
      transport.close();
    },
  );

  test('unsafe app origins and unrecognized replies are rejected', () async {
    final app = MockClient(
      (_) async =>
          http.Response('{"decision":"verified","company":"unexpected"}', 200),
    );
    for (final url in [
      'http://example.test/cart/verify',
      'https://shop.example/cart/verify',
    ]) {
      await expectLater(
        checkCheckout(app, Uri.parse(url), 'test'),
        throwsA(isA<StateError>()),
      );
    }
    app.close();
  });
}
