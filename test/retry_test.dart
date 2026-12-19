import 'dart:async';
import 'dart:convert';

import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/scenarios.dart';

const _number = 'DE111111111';
const _burst =
    '{"error":{"code":"burst_limit_exceeded","message":"Wait"},"meta":{"request_id":"trace"}}';
const _accepted =
    '{"data":{"request_id":"00000000-0000-4000-8000-000000000001","status":"pending","vat_number":"DE111111111"},"meta":{"request_id":"trace"}}';

Future<AvatcadoException> _error(Future<Object> call) async {
  try {
    await call;
    fail('Unexpected success');
  } on AvatcadoException catch (error) {
    return error;
  }
}

final class _Incomplete extends http.BaseClient {
  _Incomplete(this.status, this.mode);
  final int status;
  final String mode;
  int calls = 0;
  bool cancelled = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls++;
    final raw = utf8.encode(status == 202 ? _accepted : _burst);
    Stream<List<int>> body() async* {
      try {
        yield raw;
        if (mode == 'partial') throw http.ClientException(fixtureKey);
        if (mode == 'stall') {
          await (request as http.Abortable).abortTrigger;
          throw http.RequestAbortedException(request.url);
        }
      } finally {
        cancelled = true;
      }
    }

    return http.StreamedResponse(
      body(),
      status,
      contentLength: raw.length + 1,
      headers: {
        'retry-after': '0',
        'x-request-id': 'server',
        'x-burst-limit': '22',
      },
    );
  }
}

void main() {
  test('ambiguous errors never authorize another write', () async {
    for (final body in [
      _burst.replaceFirst('{', '{"data":null,'),
      _burst.replaceFirst('{', '{"Data":{},'),
      _burst.replaceFirst('"code":', r'"c\u006fde":"other","code":'),
      _burst.replaceFirst('"code":', '"Code":"other","code":'),
      _burst.replaceFirst('"trace"', '"  "'),
      _burst.replaceFirst('"Wait"', '""'),
    ]) {
      final mock = MockTransport([
        http.Response(body, 429, headers: {'retry-after': '0'}),
      ]);
      final api = Avatcado(apiKey: fixtureKey, httpClient: mock, maxRetries: 1);
      addTearDown(api.close);
      final failure = await _error(api.vat.submit(_number));
      expect(failure.kind, ErrorKind.rateLimited);
      expect(failure.retryable, isFalse);
      mock.assertSatisfied();
    }
  });

  test('an unusable retry header disables automatic retries', () async {
    for (final value in [
      '0, 0',
      '0,120',
      '',
      '-0',
      '+0',
      'Thu, 15 Jan 2026 12:00:00 GMT,0',
      'Tue, 31 Feb 2026 12:00:00 GMT',
      'not a date',
    ]) {
      final mock = MockTransport([
        http.Response(_burst, 429, headers: {'retry-after': value}),
      ]);
      final api = Avatcado(apiKey: fixtureKey, httpClient: mock, maxRetries: 1);
      addTearDown(api.close);
      final failure = await _error(api.vat.submit(_number));
      expect(failure.kind, ErrorKind.rateLimited);
      expect(failure.retryable, isFalse);
      mock.assertSatisfied();
    }
    final success = MockTransport([
      http.Response(
        _burst,
        429,
        headers: {'retry-after': 'Thu, 15 Jan 2015 12:00:00 GMT'},
      ),
      http.Response(_accepted, 202),
    ]);
    final api = Avatcado(
      apiKey: fixtureKey,
      httpClient: success,
      maxRetries: 1,
    );
    addTearDown(api.close);
    expect((await api.vat.submit(_number)).status, 202);
    success.assertSatisfied();
  });

  test(
    'preserve terminal statuses when response streams fail or stall',
    () async {
      for (final mode in ['partial', 'stall', 'short']) {
        for (final status in [401, 429, 202]) {
          final stream = _Incomplete(status, mode);
          final api = Avatcado(
            apiKey: fixtureKey,
            httpClient: stream,
            maxRetries: 1,
            timeout: const Duration(milliseconds: 90),
          );
          addTearDown(api.close);
          final failure = await _error(
            status == 401 ? api.vat.validate(_number) : api.vat.submit(_number),
          );
          expect(failure.kind, switch (status) {
            401 => ErrorKind.unauthorized,
            429 => ErrorKind.rateLimited,
            _ =>
              mode == 'stall' ? ErrorKind.timeout : ErrorKind.invalidResponse,
          });
          expect(failure.retryable, isFalse);
          expect(failure.info, isNull);
          expect(failure.status, status);
          expect(failure.requestId, 'server');
          expect(failure.rateLimit.burstLimit, 22);
          await Future<void>.delayed(Duration.zero);
          expect(stream.calls, 1);
          expect(stream.cancelled, isTrue);
        }
      }
    },
  );

  test('observer failures cannot displace a completed operation', () async {
    for (final asyncObserver in [true, false]) {
      final mock = MockTransport([
        http.Response(_accepted, 202),
        http.Response(_burst, 429),
      ]);
      Never problem(Attempt _) => throw StateError('unavailable telemetry');
      final api = Avatcado(
        apiKey: fixtureKey,
        httpClient: mock,
        onAttempt: asyncObserver ? (event) async => problem(event) : problem,
      );
      addTearDown(api.close);
      expect((await api.vat.submit(_number)).status, 202);
      expect(
        (await _error(api.vat.submit(_number))).kind,
        ErrorKind.rateLimited,
      );
      mock.assertSatisfied();
    }
  });

  test('observer codes and service links exclude untrusted values', () async {
    for (final code in [
      fixtureKey,
      'vtly_live_example',
      'whsec_private',
      'a' * 81,
      'Bad code',
      'invalid_request',
    ]) {
      final attempts = <Attempt>[];
      final mock = MockTransport([
        http.Response(
          jsonEncode({
            'error': {
              'code': code,
              'message': 'message',
              'docs_url': 'https://docs.avatcado.com/errors/other',
              'upgrade_url': 'https://avatcado.com/dashboard/billing?x=1',
            },
            'meta': {'request_id': 'trace'},
          }),
          400,
        ),
      ]);
      final api = Avatcado(
        apiKey: fixtureKey,
        httpClient: mock,
        onAttempt: attempts.add,
      );
      addTearDown(api.close);
      final failure = await _error(api.vat.submit(_number));
      expect(failure.code, code == 'invalid_request' ? code : 'unknown_error');
      expect(attempts.single.code, failure.code);
      expect(failure.info?.docsUrl, isNull);
      expect(failure.info?.upgradeUrl, isNull);
      mock.assertSatisfied();
    }
    for (final host in ['www.avatcado.com', 'avatcado.com']) {
      const docs = 'https://docs.avatcado.com/errors/invalid_request';
      final billing = 'https://$host/dashboard/billing';
      final mock = MockTransport([
        http.Response(
          jsonEncode({
            'error': {
              'code': 'invalid_request',
              'message': 'message',
              'docs_url': docs,
              'upgrade_url': billing,
            },
            'meta': {'request_id': 'trace'},
          }),
          400,
        ),
      ]);
      final api = Avatcado(apiKey: fixtureKey, httpClient: mock);
      addTearDown(api.close);
      final failure = await _error(api.vat.submit(_number));
      expect(failure.info?.docsUrl, docs);
      expect(failure.info?.upgradeUrl, billing);
    }
  });
}
