import 'dart:convert';

import 'package:avatcado/avatcado.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const _key = 'avat_test_sdk_fixture';
const _number = 'DE000000000';

void main() {
  test(
    'completed negative retains registry metadata and redacts identifiers',
    () async {
      final mock = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://api.avatcado.com/v1/validate?vat_number=$_number',
        );
        expect(request.method, 'GET');
        expect(request.headers['authorization'], 'Bearer $_key');
        expect(request.headers['x-request-id'], 'trace');
        return http.Response(
          jsonEncode({
            'data': {
              'valid': false,
              'vat_number': _number,
              'country_code': 'DE',
              'company': null,
              'requested_at': '2026-01-15T12:00:00.000Z',
              'future_field': true,
            },
            'meta': {
              'request_id': 'trace',
              'source': 'test',
              'mode': 'test',
              'source_status': 'live',
              'cached': false,
              'stale': false,
              'request_duration_ms': 2,
            },
          }),
          200,
        );
      });
      final api = Avatcado(apiKey: _key, httpClient: mock);
      addTearDown(api.close);
      addTearDown(mock.close);
      final answer = await api.vat.validate(_number, requestId: 'trace');
      expect(answer.data.valid, isFalse);
      expect(answer.data.consultationNumber, isNull);
      expect(answer.data.company, isNull);
      expect(answer.data.toJson()['future_field'], true);
      expect(answer.meta.sourceStatus, SourceStatus.live);
      expect(answer.meta.requestDuration, const Duration(milliseconds: 2));
      expect(
        '$api $answer ${answer.data} ${answer.meta}',
        isNot(contains(_number)),
      );
      expect('$api', isNot(contains(_key)));
    },
  );

  test('format errors and registry outages stay distinct', () async {
    for (final (status, code, kind) in [
      (422, 'invalid_vat_format', ErrorKind.invalidInput),
      (503, 'upstream_unavailable', ErrorKind.unavailable),
    ]) {
      final mock = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {'code': code, 'message': _key, 'vat_number': _number},
            'meta': {'request_id': 'private'},
          }),
          status,
        ),
      );
      final api = Avatcado(apiKey: _key, httpClient: mock);
      addTearDown(api.close);
      addTearDown(mock.close);
      try {
        await api.vat.validate(_number);
        fail('Expected rejection');
      } on AvatcadoException catch (error) {
        expect(error.kind, kind);
        expect(error.code, code);
        expect(error.status, status);
        expect(error.requestId, 'private');
        expect(error.info?.vatNumber, _number);
        for (final sensitive in [_key, _number, 'private']) {
          expect('$error ${error.info}', isNot(contains(sensitive)));
        }
      }
    }
  });
}
