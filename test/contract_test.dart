import 'dart:convert';
import 'dart:io';

import 'package:avatcado/avatcado.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/scenarios.dart';

void main() {
  final fixture = jsonDecode(
    File('tests/fixtures/contract-v1.json').readAsStringSync(),
  ) as JsonMap;
  final cases = (fixture['cases'] as List<Object?>).cast<JsonMap>();
  test('complete operation and callback inventory', () {
    expect(fixture['version'], 1);
    expect(cases.map((c) => c['id']), [
      'valid',
      'missing-details',
      'invalid',
      'malformed',
      'unavailable',
      'gst',
      'not-registered',
      'requester',
      'stale',
      'stale-requester',
      'stale-accepted',
      'fallback',
      'fallback-free',
      'fallback-requester',
      'fallback-disabled',
      'fallback-accepted',
      'burst',
      'quota',
      'quota-business',
      'auth',
      'eori-eu',
      'eori-uk',
      'eori-missing-details',
      'eori-invalid',
      'eori-malformed',
      'eori-unavailable',
      'rates',
      'rate',
      'unknown-rate',
      'batch-mixed',
      'batch-flags',
      'batch-free',
      'async-test',
      'async-batch-test',
      'async-unconfigured',
      'hooks-free',
      'hooks-missing',
      'hooks-disabled',
      'hooks-no-test',
      'hooks-default',
      'hooks-read',
      'hooks-test',
      'deliveries',
      'deliveries-cursor',
      'delivery',
      'delivery-other-account',
      'replay',
      'async',
      'async-failed',
      'async-batch',
      'async-rejected',
      'hooks-delete',
      'hooks-deleted',
    ]);
    expect(cases.map((c) => c['operation']).toSet(), hasLength(14));
    expect(callbacks(cases), hasLength(5));
  });
  for (final sample in cases) {
    test('contract ${sample['id']}', () async {
      final expected = sample['request'] as JsonMap;
      final response = sample['response'] as JsonMap;
      final received = <http.Request>[];
      final client = MockClient((req) async {
        received.add(req);
        return http.Response.bytes(
          utf8.encode(jsonEncode(response['body'])),
          response['status'] as int,
          headers: (response['headers'] as JsonMap).cast<String, String>(),
        );
      });
      final api = Avatcado(apiKey: fixtureKey, httpClient: client);
      addTearDown(api.close);
      addTearDown(client.close);
      await exercise(api, sample);
      final req = received.single;
      expect(req.method, expected['method']);
      expect(req.url.toString(), 'https://api.avatcado.com${expected['path']}');
      expect(req.headers['authorization'], 'Bearer $fixtureKey');
      expect(req.headers['user-agent'], startsWith('avatcado-dart/'));
      for (final entry in (expected['headers'] as JsonMap).entries) {
        expect(req.headers[entry.key], entry.value);
      }
      expect(req.followRedirects, isFalse);
      if (expected.containsKey('body')) {
        expect(jsonDecode(req.body), expected['body']);
        expect(req.headers['content-type'], startsWith('application/json'));
      } else {
        expect(req.bodyBytes, isEmpty);
      }
      for (final event in callbacks([sample])) {
        verifyEvent(event, fixture['webhook_secret'] as String);
      }
    });
  }
}
