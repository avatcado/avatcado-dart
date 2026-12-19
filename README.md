# Avatcado for Dart

<img src="https://www.avatcado.com/logo-512.png" width="64" height="64" alt="" />

[![CI](https://github.com/avatcado/avatcado-dart/actions/workflows/ci.yml/badge.svg)](https://github.com/avatcado/avatcado-dart/actions/workflows/ci.yml)
![Dart 3.13](https://img.shields.io/badge/Dart-3.13%2B-126544)
[![MIT](https://img.shields.io/badge/license-MIT-126544)](https://github.com/avatcado/avatcado-dart/blob/main/LICENSE)

Validate VAT, Australian GST and EORI numbers, look up VAT rates, submit checks and verify signed webhooks with [Avatcado](https://www.avatcado.com). Each call returns a typed Future. The client supports injected HTTP clients, cancellation and offline testing.

[API guide](https://docs.avatcado.com) · [Test numbers](https://docs.avatcado.com/test-mode) · [Checkout app](https://github.com/avatcado/avatcado-dart/blob/main/example/checkout.dart) · [Compatibility](https://github.com/avatcado/avatcado-dart/blob/main/COMPATIBILITY.md)

**Use this SDK on your backend.** Keep API keys, webhook secrets and registry responses out of distributed mobile and web apps. The [shop example](https://github.com/avatcado/avatcado-dart/blob/main/example/app.dart) sends only a shop session to the backend and receives a checkout decision.

## Install

Dart 3.13 or newer is required. Version 0.1.0 is a release candidate pending publication to pub.dev. From a checkout, run `dart pub get` and `dart run example/avatcado_example.dart`. Once released, add the package in your backend project.

```sh
dart pub add avatcado
```

### First check, offline

```dart
import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';

Future<void> main() async {
  final mock = MockTransport([MockTransport.vat('DE111111111', true)]);
  final api = Avatcado(apiKey: 'avat_test_sdk_fixture', httpClient: mock);
  try {
    final answer = await api.vat.validate('DE111111111');
    print(answer.data.valid ? 'valid' : 'negative');
    mock.assertSatisfied();
  } finally {
    api.close();
    mock.close();
  }
}
```

The mock serves a queue of replies and records only the attempt count. Use `assertSatisfied()` to detect a missing call or an extra retry. A separate mock per test keeps parallel runs isolated.

### Test your backend

[Create a free account](https://www.avatcado.com/sign-up), generate an `avat_test_` key and supply it through `AVATCADO_TEST_KEY` on the server. The following command opts in to one synthetic API check.

```sh
dart run example/avatcado_example.dart --test
```

The example reads the key explicitly. Use `Avatcado(apiKey: key)` in your backend and reuse the instance across requests. Call `api.close()` when the server shuts down. When injecting a `package:http` client, close it separately after all users are done.

## Handle checkout decisions

A completed negative check is a normal result. Invalid input needs correction. A registry outage should leave the decision pending.

```dart
import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';

Future<String> check(Avatcado api, String number) async {
  try {
    final reply = await api.vat.validate(number);
    final source = reply.meta.sourceStatus;
    if (reply.meta.stale ||
        !(source == SourceStatus.live || source == SourceStatus.cached)) {
      return 'reviewSource';
    }
    return reply.data.valid ? 'verified' : 'negative';
  } on AvatcadoException catch (error) {
    return switch (error.kind) {
      ErrorKind.invalidInput => 'editNumber',
      ErrorKind.unavailable || ErrorKind.network || ErrorKind.timeout ||
      ErrorKind.rateLimited => 'tryLater',
      _ => 'checkAccount',
    };
  }
}

Future<void> main() async {
  final mock = MockTransport([
    MockTransport.vat('DE000000000', false),
    MockTransport.failure(422, 'invalid_vat_format'),
    MockTransport.failure(503, 'upstream_unavailable'),
  ]);
  final api = Avatcado(apiKey: 'avat_test_sdk_fixture', httpClient: mock);
  try {
    for (final number in ['DE000000000', 'DE123', 'DE999999999']) {
      print(await check(api, number));
    }
    mock.assertSatisfied();
  } finally {
    api.close();
    mock.close();
  }
}
```

Run `dart run example/checkout.dart` to try the complete app and server over loopback. It uses synthetic registry responses and needs no credentials.

| Test value | Expected answer |
| --- | --- |
| `DE111111111` | Completed, valid |
| `DE000000000` | Completed, negative |
| `DE123` | Invalid format |
| `DE999999999` | Registry unavailable |
| `DE666666666` and `DE777777777` | Short burst or monthly quota exceeded |

## API at a glance

| Area | Methods |
| --- | --- |
| VAT and Australian GST | `api.vat.validate`, `validateBatch` |
| Async | `api.vat.submit`, `submitBatch` |
| EORI | `api.eori.validate` |
| VAT rates | `api.rates.list`, `get` |
| Webhook configuration | `api.webhooks.getConfig`, `putConfig`, `deleteConfig`, `test` |
| Delivery history | `api.webhooks.listDeliveries`, `getDelivery`, `replay` |

Each successful `ApiResponse` contains `data`, typed `meta`, HTTP `status` and `rateLimit`. Inspect `error.kind` for control flow and `error.code` for precise causes. `error.status` is absent for local failures. `error.info` can include untrusted text and submitted identifiers.

Omit `cache` and `fallback` for server defaults. Supplying `requesterVatNumber` changes both defaults to off. Explicit `true` and `false` values work independently. Distinguish stale answers, national fallback, cached results and fresh VIES consultations. A consultation number is optional and appears only if returned.

A synchronous batch accepts one through fifty numbers and preserves order and duplicates. Match `CheckedItem` and `FailedItem` individually. For queued jobs, store `data.requestId` or `data.batchId` separately from the HTTP `meta.requestId`. Handle `data.rejected` immediately. An all-rejected batch has no job ID and sends no callback.

## Verify signed callbacks

Use `WebhookVerifier(secret).verify(body, headers)` with the original bytes. Preserve duplicate headers using `verifyHeaders` or reject duplicates at your HTTP boundary. Use the current clock in production. This self-contained example supplies a fixed clock for a synthetic event.

```dart
import 'dart:convert';

import 'package:avatcado/avatcado.dart';

void main() {
  final body = utf8.encode(
    '{"event":"test","data":{"message":"Webhook configuration is working correctly."},"created_at":"2026-01-15T12:00:00.000Z"}',
  );
  final headers = {
    'X-Avatcado-Timestamp': '1768478400',
    'X-Avatcado-Signature': 'sha256=25955277675a31f3d359c15a46157919663796bc6ecb9acfd5355fc7414bd920',
  };
  final verifier = WebhookVerifier('synthetic-webhook-key-v1');
  // Use the real clock in production by omitting the now argument.
  final event = verifier.verify(
    body,
    headers,
    now: DateTime.utc(2026, 1, 15, 12),
  );
  print(switch (event) {
    ValidationCompleted() => 'validation completed',
    ValidationFailed() => 'validation failed',
    BatchCompleted() => 'batch completed',
    WebhookTest() => 'test delivery',
    UnknownEvent() => 'unsupported event',
  });
}
```

Verify the signed body before acting. Record the account and `event.jobId` atomically with the event. A replay may have a different delivery ID. Ignore unsupported events and acknowledge duplicates without repeating side effects.

**Test and live keys share the account webhook configuration.** Delivery tests and replays may contact a real recipient. Queued work requires a live key, an eligible account and an enabled webhook. The API rejects test keys for async requests.

## Reliability

Pass a `CancelToken` through the named `cancelToken` parameter and call `cancel()` to stop an active request or a retry wait. Closing the SDK stops pending operations. The defaults are ten seconds per attempt and thirty seconds for the entire call. Use `timeout`, `totalTimeout`, `maxRetries` and `maxRetryDelay` to adjust them.

Automatic retries default to zero. Reads can retry network errors, timeouts, 502, 503 or 504. Writes can retry an explicit `429 burst_limit_exceeded` refusal before dispatch. Invalid or repeated `Retry-After` values stop automatic retries. An uncertain submission, delivery or replay can still take effect after a timeout.

Use `requestId` for opaque traces and `onAttempt` for bounded metrics. Keep identifiers, URLs, credentials, signatures and customer data out of diagnostics. See the [integration guide](https://github.com/avatcado/avatcado-dart/blob/main/docs/api.md) for metadata, time budgets and webhook behavior.

Maintained by Remco de Jongh. [MIT license](https://github.com/avatcado/avatcado-dart/blob/main/LICENSE).
