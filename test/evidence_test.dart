import 'dart:convert';
import 'dart:io';

import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/scenarios.dart';

const _number = 'DE111111111';
const _delivery = '00000000-0000-4000-8000-000000000001';
final _fixture = jsonDecode(
  File('tests/fixtures/contract-v1.json').readAsStringSync(),
) as JsonMap;

JsonMap _case(String id) => (_fixture['cases'] as List<Object?>)
    .cast<JsonMap>()
    .singleWhere((s) => s['id'] == id);

JsonMap _body(String id) =>
    jsonDecode(jsonEncode((_case(id)['response'] as JsonMap)['body']))
        as JsonMap;

JsonMap _data(JsonMap reply) => reply['data'] as JsonMap;
JsonMap _meta(JsonMap reply) => reply['meta'] as JsonMap;

Avatcado _api(Object body, [int status = 200]) {
  final mock = MockTransport([
    http.Response.bytes(
      utf8.encode(body is String ? body : jsonEncode(body)),
      status,
    ),
  ]);
  final api = Avatcado(apiKey: fixtureKey, httpClient: mock);
  addTearDown(() {
    api.close();
    mock.close();
    mock.assertSatisfied();
  });
  return api;
}

Matcher _rejected(ErrorKind kind) =>
    throwsA(isA<AvatcadoException>().having((e) => e.kind, 'kind', kind));

WebhookEvent _read(Object object) {
  final body = utf8.encode(object is String ? object : jsonEncode(object));
  const secret = 'offline-test';
  const timestamp = 1768478400;
  final digest = Hmac(
    sha256,
    utf8.encode(secret),
  ).convert([...ascii.encode('$timestamp.'), ...body]);
  return WebhookVerifier(secret).verify(body, {
    'x-avatcado-timestamp': '$timestamp',
    'x-avatcado-signature': 'sha256=$digest',
  }, now: DateTime.utc(2026, 1, 15, 12));
}

JsonMap _event(String id) =>
    jsonDecode(callbacks([_case(id)]).single['body'] as String) as JsonMap;

void main() {
  final invalid = _rejected(ErrorKind.invalidResponse);
  final unsigned = _rejected(ErrorKind.invalidWebhook);
  test('registry metadata must describe a possible source', () async {
    for (final fields in <JsonMap>[
      {'source': ' '},
      {'source_status': ''},
      {'request_id': ''},
      {'mode': 'live'},
      {'cached': true},
      {'stale': true},
      {'cached_at': '2026-01-15T12:00:00Z'},
      {'source_status': 'unavailable'},
      {'source_status': 'cached'},
      {'source_status': 'degraded'},
      {
        'source_status': 'live',
        'cached': true,
        'cached_at': '2026-01-15T12:00:00Z',
      },
      {
        'source_status': 'cached',
        'cached': true,
        'stale': true,
        'cached_at': '2026-01-15T12:00:00Z',
      },
      {
        'source_status': 'fallback',
        'cached': true,
        'cached_at': '2026-01-15T12:00:00Z',
      },
    ]) {
      final reply = _body('valid');
      _meta(reply).addAll(fields);
      await expectLater(_api(reply).vat.validate(_number), invalid);
    }
    for (final status in ['degraded', 'fallback']) {
      final reply = _body('eori-eu');
      _meta(reply)['source_status'] = status;
      await expectLater(_api(reply).eori.validate('NL111111111'), invalid);
    }
    final reply = _body('valid');
    _meta(reply).addAll({
      'source_status': 'future',
      'extra': {'field': 1},
    });
    final accepted = await _api(reply).vat.validate(_number);
    expect(accepted.meta.sourceStatus, SourceStatus.unknown);
    expect(accepted.meta.toJson(), _meta(reply));
    expect(
      () => (accepted.meta.toJson()['extra'] as JsonMap).clear(),
      throwsUnsupportedError,
    );
  });

  test(
    'match normalized customer identity without changing submitted values',
    () async {
      for (final (raw, id) in [
        ('de 111.111-111', 'valid'),
        ('CHE 222.222.225 TVA', 'not-registered'),
        ('LI222222225', 'not-registered'),
        ('abn 51824753556', 'gst'),
      ]) {
        await _api(_body(id)).vat.validate(raw);
      }
      final eori = _body('eori-eu');
      _data(eori).addAll({'eori_number': 'GR111111111', 'country_code': 'GR'});
      await _api(eori).eori.validate('el 111111111');
      await expectLater(
        _api(_body('valid')).vat.validate('DE000000000'),
        invalid,
      );
      await expectLater(
        _api(_body('eori-eu')).eori.validate('NL000000000'),
        invalid,
      );
      final wrongCountry = _body('valid');
      _data(wrongCountry)['country_code'] = 'FR';
      await expectLater(_api(wrongCountry).vat.validate(_number), invalid);
      await expectLater(_api(_body('rate')).rates.get('DE'), invalid);
    },
  );

  test('refuse mixed success envelopes and duplicate JSON values', () async {
    final valid = _body('valid');
    for (final name in ['Error', 'error']) {
      await expectLater(
        _api({...valid, name: null}).vat.validate(_number),
        invalid,
      );
    }
    final duplicate = jsonEncode(valid)
        .replaceFirst('"valid":true', r'"val\u0069d":false,"valid":true');
    await expectLater(_api(duplicate).vat.validate(_number), invalid);
    final event = jsonEncode(_event('async'))
        .replaceFirst('"valid":true', '"valid":false,"valid":true');
    expect(() => _read(event), unsigned);
  });

  test('batch results correspond to every submitted item in order', () async {
    const input = [_number, 'DE000000000', 'DE999999999', _number];
    await expectLater(
      _api(_body('batch-mixed')).vat.validateBatch(input.take(3)),
      invalid,
    );
    await expectLater(
      _api(_body('batch-mixed')).vat.validateBatch(input.reversed),
      invalid,
    );
    for (final mutate in <void Function(List<JsonMap>)>[
      (rows) => _meta(rows.first)['cached'] = true,
      (rows) => _meta(rows.first)['source'] = '',
      (rows) => (rows[2]['error'] as JsonMap)['vat_number'] = _number,
      (rows) => rows.first['error'] = null,
    ]) {
      final reply = _body('batch-mixed');
      mutate((_data(reply)['results'] as List<Object?>).cast<JsonMap>());
      await expectLater(_api(reply).vat.validateBatch(input), invalid);
    }
  });

  test(
    'queued acknowledgements require coherent statuses totals and IDs',
    () async {
      for (final fields in <JsonMap>[
        {'request_id': ''},
        {'request_id': 'job'},
        {'status': 'completed'},
        {'vat_number': 'DE999999999'},
      ]) {
        final reply = _body('async');
        _data(reply).addAll(fields);
        await expectLater(_api(reply, 202).vat.submit(_number), invalid);
      }
      const input = ['FR11111111111', 'DE123', 'DE999999999'];
      for (final fields in <JsonMap>[
        {'batch_id': 'job'},
        {'status': 'completed'},
        {'total': 4, 'accepted': 3},
      ]) {
        final reply = _body('async-batch');
        _data(reply).addAll(fields);
        await expectLater(_api(reply, 202).vat.submitBatch(input), invalid);
      }
      final rejected = _body('async-rejected');
      _data(rejected)['status'] = 'pending';
      await expectLater(
        _api(rejected, 202).vat.submitBatch(['DE123']),
        invalid,
      );
      await expectLater(
        _api(_body('async-rejected'), 202).vat.submitBatch(['DE999']),
        invalid,
      );
    },
  );

  test(
    'rates and webhook receipts cannot contradict the requested action',
    () async {
      final rates = _body('rates');
      _meta(rates)['count'] = 999;
      await expectLater(_api(rates).rates.list(), invalid);
      for (final fields in <JsonMap>[
        {'standard_rate': -1},
        {'currency': 'EU'},
        {'country_name': ' '},
      ]) {
        final reply = _body('rate');
        _data(reply).addAll(fields);
        await expectLater(_api(reply).rates.get('nl'), invalid);
      }
      for (final fields in <JsonMap>[
        {'signing_secret': ' '},
        {'url': 'http://example.test/'},
        {'url': 'https://user@example.test/'},
        {'url': 'https:///missing'},
        {'url': 'https://example.test/#secret'},
      ]) {
        final reply = _body('hooks-read');
        _data(reply).addAll(fields);
        await expectLater(_api(reply).webhooks.getConfig(), invalid);
      }
      final deleted = _body('hooks-delete');
      _data(deleted)['deleted'] = false;
      await expectLater(_api(deleted).webhooks.deleteConfig(), invalid);
      for (final fields in <JsonMap>[
        {'status_code': null},
        {'status_code': 500},
        {'status_code': 800},
        {'success': false},
      ]) {
        final reply = _body('hooks-test');
        _data(reply).addAll(fields);
        await expectLater(_api(reply).webhooks.test(), invalid);
      }
      final failure = _body('hooks-test');
      _data(failure).addAll({'success': false, 'status_code': null});
      expect((await _api(failure).webhooks.test()).data.success, isFalse);
    },
  );

  test('delivery pages and detail identify an actual attempt', () async {
    for (final fields in <JsonMap>[
      {'id': 'job'},
      {'id': '00000000-0000-4000-8000-000000000002'},
      {'event_type': ''},
      {'attempt_number': 0},
      {'response_status': 503},
    ]) {
      final reply = _body('delivery');
      _data(reply).addAll(fields);
      await expectLater(_api(reply).webhooks.getDelivery(_delivery), invalid);
    }
    final page = _body('deliveries-cursor');
    _data(page)['has_more'] = true;
    await expectLater(_api(page).webhooks.listDeliveries(), invalid);
    final loop = _body('deliveries');
    _data(loop)['has_more'] = true;
    await expectLater(
      _api(loop).webhooks.listDeliveries(cursor: _delivery),
      invalid,
    );
  });

  test(
    'authenticated payloads still require signed IDs and valid evidence',
    () {
      for (final id in ['async', 'async-failed']) {
        final event = _event(id);
        _meta(event)['request_id'] = 'job';
        expect(() => _read(event), unsigned);
      }
      final conflict = _event('async-failed');
      (conflict['error'] as JsonMap)['vat_number'] = _number;
      expect(() => _read(conflict), unsigned);
      final batch = _event('async-batch');
      _data(batch)['batch_id'] = '';
      expect(() => _read(batch), unsigned);
      final mixed = _event('async');
      mixed['error'] = {'code': 'unavailable', 'message': 'invalid'};
      expect(() => _read(mixed), unsigned);
      final stale = _event('async');
      _meta(stale)['stale'] = true;
      expect(() => _read(stale), unsigned);
      final empty = _event('hooks-test');
      _data(empty)['message'] = ' ';
      expect(() => _read(empty), unsigned);
      final unknown = _event('hooks-test');
      unknown['event'] = '';
      expect(() => _read(unknown), unsigned);
      expect(() => WebhookVerifier('  '), _rejected(ErrorKind.invalidArgument));
    },
  );
}
