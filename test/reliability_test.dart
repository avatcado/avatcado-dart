import 'dart:async';
import 'dart:convert';

import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const _key = 'avat_test_sdk_fixture';
const _number = 'DE111111111';
Matcher rejection(ErrorKind kind) =>
    throwsA(isA<AvatcadoException>().having((e) => e.kind, 'kind', kind));

final class Probe extends http.BaseClient {
  final started = Completer<void>();
  final aborted = Completer<void>();
  int closes = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final abort = (request as http.Abortable).abortTrigger!;
    started.complete();
    await abort;
    aborted.complete();
    throw http.RequestAbortedException(request.url);
  }

  @override
  void close() => closes++;
}

void main() {
  test(
    'cancel and close stop the active attempt without closing borrowed clients',
    () async {
      for (final closing in [false, true]) {
        final client = Probe();
        final api = Avatcado(apiKey: _key, httpClient: client, maxRetries: 2);
        final token = CancelToken();
        final result = api.vat.validate(_number, cancelToken: token);
        final stopped = expectLater(
          result,
          rejection(closing ? ErrorKind.closed : ErrorKind.cancelled),
        );
        await client.started.future;
        if (closing) {
          api.close();
        } else {
          token.cancel();
          token.cancel();
        }
        await stopped;
        await client.aborted.future.timeout(const Duration(seconds: 1));
        api.close();
        api.close();
        await expectLater(api.rates.list(), rejection(ErrorKind.closed));
        expect(client.closes, 0);
        client.close();
      }
    },
  );

  test('total budget aborts transport', () async {
    final client = Probe();
    final api = Avatcado(
      apiKey: _key,
      httpClient: client,
      timeout: const Duration(seconds: 8),
      totalTimeout: const Duration(milliseconds: 35),
    );
    addTearDown(api.close);
    await expectLater(api.vat.validate(_number), rejection(ErrorKind.timeout));
    await client.aborted.future.timeout(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(seconds: 3)));

  test('cancellation interrupts retry delays', () async {
    final first = Completer<void>();
    final token = CancelToken();
    final mock = MockTransport([
      MockTransport.failure(
        429,
        'burst_limit_exceeded',
        headers: {'retry-after': '5'},
      ),
    ]);
    final api = Avatcado(
      apiKey: _key,
      httpClient: mock,
      maxRetries: 1,
      onAttempt: (event) {
        expect(event.willRetry, isTrue);
        first.complete();
      },
    );
    addTearDown(api.close);
    final outcome = expectLater(
      api.vat.submit(_number, cancelToken: token),
      rejection(ErrorKind.cancelled),
    );
    await first.future;
    token.cancel();
    await outcome;
    mock.assertSatisfied();
  }, timeout: const Timeout(Duration(seconds: 2)));

  test('eligible retries share a trace and honor retry-after limits', () async {
    final mock = MockTransport([
      MockTransport.failure(
        503,
        'upstream_unavailable',
        headers: {'retry-after': '0'},
      ),
      MockTransport.vat(_number, true),
      MockTransport.failure(
        429,
        'burst_limit_exceeded',
        headers: {
          'retry-after': '60',
          'x-burst-limit': '20',
          'x-burst-remaining': '0',
        },
      ),
    ]);
    final attempts = <Attempt>[];
    final api = Avatcado(
      apiKey: _key,
      httpClient: mock,
      maxRetries: 2,
      onAttempt: attempts.add,
    );
    addTearDown(api.close);
    expect((await api.vat.validate(_number)).data.valid, isTrue);
    expect(attempts.map((e) => e.requestId).toSet(), hasLength(1));
    expect(attempts.map((e) => e.willRetry), [true, false]);
    try {
      await api.webhooks.test();
      fail('Expected rate limit');
    } on AvatcadoException catch (error) {
      expect(error.rateLimit.retryAfter, const Duration(minutes: 1));
      expect(error.rateLimit.burstLimit, 20);
      expect(error.rateLimit.burstRemaining, 0);
    }
    mock.assertSatisfied();
    expect(attempts.join(), isNot(contains(_number)));
  });

  test('explicit refusal is retryable but uncertain writes are not', () async {
    final mock = MockTransport([
      MockTransport.failure(
        429,
        'burst_limit_exceeded',
        headers: {'retry-after': '0'},
      ),
      MockTransport.failure(
        503,
        'upstream_unavailable',
        headers: {'retry-after': '0'},
      ),
      MockTransport.failure(
        503,
        'upstream_unavailable',
        headers: {'retry-after': '0'},
      ),
      MockTransport.failure(
        503,
        'upstream_unavailable',
        headers: {'retry-after': '0'},
      ),
      MockTransport.failure(
        429,
        'quota_exceeded',
        headers: {'retry-after': '0'},
      ),
    ]);
    final api = Avatcado(apiKey: _key, httpClient: mock, maxRetries: 2);
    addTearDown(api.close);
    await expectLater(
      api.vat.submit(_number),
      rejection(ErrorKind.unavailable),
    );
    expect(mock.callCount, 2);
    await expectLater(
      api.webhooks.replay('11111111-2222-4333-8444-555555555555'),
      rejection(ErrorKind.unavailable),
    );
    await expectLater(api.webhooks.test(), rejection(ErrorKind.unavailable));
    await expectLater(
      api.vat.validate(_number),
      rejection(ErrorKind.rateLimited),
    );
    mock.assertSatisfied();
  });

  test('malformed success is never a negative check', () async {
    final source =
        jsonDecode(MockTransport.vat(_number, false).body) as JsonMap;
    final data = source['data'] as JsonMap;
    for (final body in [
      'not JSON',
      '{}',
      for (final fields in [
        {...data}..remove('company'),
        {...data, 'valid': 'false'},
        {...data, 'requested_at': '2026-02-31T12:00:00Z'},
        {
          ...data,
          'company': {'name': 123},
        },
      ])
        jsonEncode({...source, 'data': fields}),
      'a' * (2 * 1024 * 1024 + 1),
    ]) {
      final mock = MockTransport([http.Response(body, 200)]);
      final api = Avatcado(apiKey: _key, httpClient: mock, maxRetries: 1);
      addTearDown(api.close);
      await expectLater(
        api.vat.validate(_number),
        rejection(ErrorKind.invalidResponse),
      );
      mock.assertSatisfied();
    }
  });

  test(
    'network errors are redacted and ambiguous writes never repeat',
    () async {
      var calls = 0;
      final mock = MockClient((_) async {
        calls++;
        throw http.ClientException('$_key $_number');
      });
      final api = Avatcado(apiKey: _key, httpClient: mock, maxRetries: 3);
      addTearDown(api.close);
      try {
        await api.vat.submit(_number);
        fail('Expected transport failure');
      } on AvatcadoException catch (error) {
        expect(error.kind, ErrorKind.network);
        expect(error.retryable, isFalse);
        expect(error.requestId, isNotEmpty);
        expect('$error', isNot(contains(_number)));
        expect('$error', isNot(contains(_key)));
      }
      expect(calls, 1);
    },
  );

  test('invalid configuration and local inputs stop before dispatch', () async {
    final mock = MockTransport([]);
    for (final url in [
      'https://example.test',
      'http://127.0.0.1:0',
      'http://127.0.0.1:443/path',
      'http://api.avatcado.com',
      '',
    ]) {
      expect(
        () => Avatcado(apiKey: _key, baseUrl: url, httpClient: mock),
        rejection(ErrorKind.invalidArgument),
      );
    }
    final api = Avatcado(apiKey: _key, httpClient: mock);
    addTearDown(api.close);
    await expectLater(
      api.rates.get('../'),
      rejection(ErrorKind.invalidArgument),
    );
    await expectLater(
      api.vat.validateBatch([]),
      rejection(ErrorKind.invalidArgument),
    );
    await expectLater(
      api.vat.submitBatch(List.filled(1001, _number)),
      rejection(ErrorKind.invalidArgument),
    );
    await expectLater(
      api.webhooks.getDelivery('bad'),
      rejection(ErrorKind.invalidArgument),
    );
    await expectLater(
      api.webhooks.listDeliveries(limit: 51),
      rejection(ErrorKind.invalidArgument),
    );
    await expectLater(
      api.rates.list(requestId: 'bad\ntrace'),
      rejection(ErrorKind.invalidArgument),
    );
    await expectLater(
      api.rates.list(cancelToken: CancelToken()..cancel()),
      rejection(ErrorKind.cancelled),
    );
    mock.assertSatisfied();
  });
}
