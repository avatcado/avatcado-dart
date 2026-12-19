import 'dart:convert';
import 'dart:io';

import 'package:avatcado/avatcado.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'support/scenarios.dart';

const _secret = 'synthetic-receiver';
const _timestamp = 1768478400;
final _clock = DateTime.fromMillisecondsSinceEpoch(
  _timestamp * 1000,
  isUtc: true,
);
final _body = utf8.encode(
  ' {"event":"test", "data":{"message":"café"}, "created_at":"2026-01-15T12:00:00Z"}\n',
);

Map<String, String> _signed(
  List<int> body, {
  int timestamp = _timestamp,
  String family = 'Avatcado',
}) {
  final mac = Hmac(sha256, utf8.encode(_secret));
  final digest = mac.convert([...ascii.encode('$timestamp.'), ...body]);
  return {
    'X-$family-Timestamp': '$timestamp',
    'X-$family-Signature': 'sha256=$digest',
  };
}

void main() {
  final verifier = WebhookVerifier(_secret);
  final invalid = throwsA(
    isA<AvatcadoException>().having(
      (e) => e.kind,
      'kind',
      ErrorKind.invalidWebhook,
    ),
  );
  test('raw bytes, both header families and inclusive clock limits', () {
    for (final family in ['Avatcado', 'Vatly']) {
      for (final offset in [-300, 0, 300]) {
        final h = _signed(
          _body,
          family: family,
          timestamp: _timestamp + offset,
        );
        final event = verifier.verify(_body, h, now: _clock) as WebhookTest;
        expect(event.data.message, 'café');
        expect(event.jobId, isNull);
      }
    }
    expect(
      () => WebhookVerifier(_secret, tolerance: const Duration(seconds: 301)),
      throwsA(isA<AvatcadoException>()),
    );
    expect(
      () => WebhookVerifier(
        _secret,
        tolerance: Duration.zero,
      ).verify(_body, _signed(_body, timestamp: _timestamp + 1), now: _clock),
      invalid,
    );
  });
  test(
    'duplicate partial stale malformed and mismatched signatures fail closed',
    () {
      final fields = _signed(_body);
      for (final headers in [
        <String, String>{},
        {...fields, 'x-avatcado-signature': 'bad'},
        {...fields}..remove('X-Avatcado-Timestamp'),
        {...fields, 'X-Avatcado-Timestamp': 'not a time'},
        {
          ..._signed(_body, family: 'Vatly'),
          'x-avatcado-signature': fields['X-Avatcado-Signature']!,
        },
        _signed(_body, timestamp: _timestamp - 301),
        _signed(_body, timestamp: _timestamp + 301),
      ]) {
        expect(() => verifier.verify(_body, headers, now: _clock), invalid);
      }
      expect(
        () => verifier.verifyHeaders(_body, [
          ...fields.entries,
          ...fields.entries,
        ], now: _clock),
        invalid,
      );
      expect(
        () => verifier.verify([..._body, 32], fields, now: _clock),
        invalid,
      );
      expect(
        () => WebhookVerifier('other').verify(_body, fields, now: _clock),
        invalid,
      );
      for (final bytes in [
        utf8.encode('{'),
        [255],
        [-1],
        [300],
      ]) {
        expect(
          () => verifier.verify(
            bytes,
            bytes.first < 0 || bytes.first > 255 ? fields : _signed(bytes),
            now: _clock,
          ),
          invalid,
        );
      }
      expect('$verifier', isNot(contains(_secret)));
    },
  );
  test('authenticated historical and unknown events retain immutable data', () {
    final data = {
      'valid': true,
      'vat_number': 'DE111111111',
      'country_code': 'DE',
      'company': null,
      'requested_at': '2026-01-15T12:00:00Z',
    };
    WebhookEvent read(String event, JsonMap details) {
      final body = utf8.encode(
        jsonEncode({
          'event': event,
          'data': details,
          'created_at': '2026-01-15T12:00:00Z',
        }),
      );
      return verifier.verify(body, _signed(body), now: _clock);
    }

    final payload = {
      'batch_id': '00000000-0000-4000-8000-000000000008',
      'results': [
        {'data': data, 'meta': <String, Object?>{}},
      ],
      'summary': {'total': 1, 'succeeded': 1, 'failed': 0},
    };
    final event = read('batch.completed', payload) as BatchCompleted;
    expect(event.jobId, '00000000-0000-4000-8000-000000000008');
    final item = event.data.results.single as CheckedItem;
    expect(item.meta.sourceStatus, isNull);
    expect(item.data.valid, isTrue);
    expect(() => event.data.results.clear(), throwsUnsupportedError);
    expect(
      () => read('batch.completed', {
        ...payload,
        'summary': {'total': 1, 'succeeded': 0, 'failed': 1},
      }),
      invalid,
    );
    final unknown = read('future', {'example': 'private'}) as UnknownEvent;
    expect(unknown.jobId, isNull);
    expect(unknown.toJson()['data'], {'example': 'private'});
    expect(
      () => (unknown.toJson()['data'] as JsonMap).clear(),
      throwsUnsupportedError,
    );
    expect('$unknown', isNot(contains('private')));
  });

  test(
    'completion failure and mixed batch have typed outcomes and signed ids',
    () {
      final fixture = jsonDecode(
        File('tests/fixtures/contract-v1.json').readAsStringSync(),
      ) as JsonMap;
      final samples = (fixture['cases'] as List<Object?>).cast<JsonMap>();
      final live = WebhookVerifier(fixture['webhook_secret'] as String);
      for (final sample in callbacks(samples)) {
        final headers = (sample['headers'] as JsonMap).cast<String, String>();
        final event = live.verify(
          utf8.encode(sample['body'] as String),
          headers,
          now: _clock,
        );
        switch (event) {
          case ValidationCompleted():
            expect(event.jobId, event.meta.requestId);
            expect(event.data.vatNumber, isNotEmpty);
          case ValidationFailed():
            expect(event.jobId, event.meta.requestId);
            expect(event.error.code, isNotEmpty);
          case BatchCompleted():
            expect(event.jobId, event.data.batchId);
            expect(event.data.results.whereType<FailedItem>(), isNotEmpty);
            expect(event.data.results.whereType<CheckedItem>(), isNotEmpty);
          case WebhookTest():
            expect(event.jobId, isNull);
          case UnknownEvent():
            fail('Unexpected event');
        }
      }
    },
  );
}
