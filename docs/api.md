# Dart integration guide

Create one `Avatcado(apiKey: key)` in a backend process and share it across asynchronous requests. Read the key from your service's secret store. The client never reads it from the environment. The default origin is `https://api.avatcado.com`. The only other accepted origin is an explicit `http://127.0.0.1:PORT` for isolated tests.

Each method returns a `Future<ApiResponse<T, M>>` with `data`, typed `meta`, HTTP `status` and `rateLimit`. Use `await` inside a `try` block and catch `AvatcadoException`. Dates are UTC `DateTime` values. Durations use `Duration`. Decoded models expose `toJson()` for an immutable view of the complete JSON object, including future fields. These objects may contain private data.

## Server and app boundaries

The [checkout example](../example/checkout.dart) starts a loopback server and runs an independent client. The [app](../example/app.dart) depends only on Dart and `package:http`. It sends a one-time checkout session to the shop and accepts only known decision values. The [backend](../example/backend.dart) checks the session, looks up the cart, performs the validation and returns a small JSON result without forwarding tax IDs, API keys, raw provider errors or company details.

In a deployed shop, use your authenticated server session and an HTTPS endpoint controlled by your application. Authorize the cart and rate-limit attempts before validating. Avoid accepting an arbitrary API path, callback URL or API key from the shopper. Decide how to handle stale, fallback and unavailable sources according to your shop's policy. Keep credentials and full registry responses off the device.

## Validation and rates

| Call | Data | Metadata |
| --- | --- | --- |
| `api.vat.validate(number)` | `VatValidation` | `VatMeta` |
| `api.vat.validateBatch(numbers)` | `VatBatch` | `BatchMeta` |
| `api.vat.submit(number)` | `Submission` | `RequestMeta` |
| `api.vat.submitBatch(numbers)` | `BatchSubmission` | `RequestMeta` |
| `api.eori.validate(number)` | `EoriValidation` | `EoriMeta` |
| `api.rates.list()` | `List<VatRates>` | `RatesMeta` |
| `api.rates.get(country)` | `VatRates` | `RequestMeta` |

Use `api.vat.validate` for VAT and Australian GST. All four VAT calls accept the named arguments `requesterVatNumber`, `cache` and `fallback`. An omitted or null flag delegates the choice to the server. Supplying a requester changes both defaults to off. Explicit `true` and `false` values work independently. EORI allows the cache flag alone. Pass a two-letter country code to `api.rates.get`. Rates use `num` in percentage points, so `21` represents 21 percent.

A completed check can have `valid == false`. A valid number can lack company information or an address. Inspect `source`, `sourceStatus`, `cached`, `stale` and `cachedAt` together. A cached answer may be stale during an outage. A national fallback cannot establish a fresh VIES consultation. For a consultation, supply the requester and disable both caching and fallback. Keep `consultationNumber` only when returned. A future status maps to `SourceStatus.unknown`. The original string remains in `meta.toJson()`. In checkout, route unknown or degraded evidence to review. A response for another normalized registration or country, contradictory cache information and incomplete batches raise `ErrorKind.invalidResponse`. Input normalization is used only to check responses. The service receives the original input.

Synchronous batches accept 1 through 50 numbers. They preserve order and duplicates. Switch on `CheckedItem` and `FailedItem` for each result. The success count includes completed negative checks. Failed items include `ItemError` and `FailedMeta` with the submitted value.

Async validation requires an enabled webhook and an eligible live account. HTTP 202 acknowledges the submission. Match `Submission.requestId` with the signed callback's `meta.requestId`. For a batch, match `BatchSubmission.batchId`. Keep the HTTP response trace separate. Async batches accept up to 200 submissions on Pro and 1,000 on Business. Process `rejected` entries immediately. A null batch ID means no work was accepted and no callback follows. See [async validation](https://docs.avatcado.com/async-validation).

## Account webhooks

All methods below live under `api.webhooks` and return `RequestMeta` alongside data. Account settings apply to both test and live keys. Confirm the recipient before sending a test delivery or replay.

| Call | Data | Behavior |
| --- | --- | --- |
| `getConfig()` | `WebhookConfig` | Contains the signing secret. Keep it private. |
| `putConfig(url)` | `WebhookConfig` | Supply `enabled: false` to disable delivery. Omitting the flag enables delivery even on an update. |
| `deleteConfig()` | `DeletedWebhook` | Removes the configuration and secret. History remains. |
| `test()` | `WebhookAttempt` | Check `success` and the receiver's optional `statusCode` even on HTTP 200. |
| `listDeliveries()` | `DeliveryPage` | Newest first. Set `limit` from 1 through 50. The default is 20. |
| `getDelivery(id)` | `WebhookDelivery` | Sensitive historical payload, headers and response body. |
| `replay(id)` | `WebhookAttempt` | Sends a saved event to the current endpoint. |

Use `DeliveryStatus.failed` or `DeliveryStatus.success` as the `status` filter. Keep the same filter while passing `page.data.nextCursor` to the next call's `cursor` parameter. Stop when the cursor is null. Delivery IDs are UUIDs.

Supply the original bytes and signature headers to [the signed callback verifier](../README.md#verify-signed-callbacks). It authenticates the timestamp, a dot and the raw body with HMAC-SHA256 before decoding JSON. Use a complete `X-Avatcado-Timestamp` and `X-Avatcado-Signature` pair. Legacy `X-Vatly-` names are accepted when current names are absent. Use `verifyHeaders` to preserve duplicate occurrences. Duplicate signing headers fail verification. The timestamp tolerance defaults to five minutes in either direction and can be reduced.

Select the action from the signed event. The separate event header is unsigned. Failed validations carry a typed `ItemError`. Batch callbacks can have partial historical metadata. Persist the account and signed `jobId` atomically with the event before acknowledging it. A replay may change the delivery ID. Acknowledge duplicate jobs without applying the same effects again. Test events have no job. Ignore unrecognized event types until supported. See [webhook delivery](https://docs.avatcado.com/webhooks).

## Errors and timing

Switch on `error.kind` first. Additional information is available from `code`, `status`, `requestId`, `validationId`, `rateLimit` and `info`. Local failures have no HTTP status. Server messages, submitted values, URLs and field issues are untrusted and may contain private data. `docsUrl` and `upgradeUrl` expose only recognized Avatcado destinations. Treat the full JSON object as private even when these properties are null. A partial HTTP error preserves the status and available rate limits without using incomplete error details.

| `ErrorKind` | Application response |
| --- | --- |
| `invalidArgument` | Fix the local arguments or client configuration. |
| `invalidInput` | Correct submitted values or account settings. Inspect the API code. |
| `unauthorized`, `forbidden` | Check credentials, key mode, plan and permissions. |
| `notFound` | Check the requested resource or webhook configuration. |
| `rateLimited` | Distinguish a burst refusal from a monthly quota limit. |
| `unavailable`, `network`, `timeout` | Keep the outcome pending or ask for a later attempt. |
| `cancelled`, `closed` | The caller cancelled the request or closed the SDK. |
| `invalidResponse` | Reject malformed success bodies, unexpected statuses and oversized responses. |
| `invalidWebhook` | Reject the event without processing it. |
| `other` | Fail safely and investigate using protected diagnostics. |

`RateLimit` includes optional monthly limits, remaining quota, reset time, burst counters and `retryAfter`. A test validation may omit every field. Automatic retries default to zero. Set `maxRetries` from zero through ten. Network errors, timeouts and 502, 503 or 504 on reads can retry. Writes can retry an explicit `429 burst_limit_exceeded` refusal. An uncertain submission, delivery or replay can still take effect after a timeout.

The default deadlines are ten seconds per attempt and thirty seconds for the whole call. Set positive durations up to one day with `timeout` and `totalTimeout`. Retry waits use `Retry-After` when present and exponential backoff with jitter otherwise. The SDK accepts one delay in seconds or a canonical HTTP date. A malformed or repeated value prevents a retry. The SDK declines a retry if the wait exceeds `maxRetryDelay` or the remaining budget. A write requires a complete and unambiguous burst refusal before it can retry. A shared `CancelToken` can stop several operations together. Cancelling a token interrupts pending HTTP and backoff waits. Create a fresh token for a new group.

## Transport and tracing

Set `requestId` to supply 1 through 128 visible ASCII bytes. Otherwise the SDK generates an opaque ID shared across all attempts. A synchronous `onAttempt` observer receives the operation name, attempt number, elapsed time, HTTP status, API code, retry decision and outgoing trace. Keep the observer short and use bounded metric labels such as the operation and status. Exclude identifiers, untrusted strings and payloads from logs. A throwing observer cannot replace the operation result. The SDK does not wait for asynchronous observers.

The built-in client uses `IOClient` with redirects and proxy selection disabled. The response and webhook limits are 2 MiB. To supply an alternate transport, pass a trusted `http.Client` with no automatic retries or redirects. It should honor `AbortableRequest.abortTrigger` and release the network exchange when cancelled. The SDK stops waiting at the deadline even if a custom client ignores cancellation.

Call `api.close()` at shutdown. It stops pending operations and releases the default HTTP client. An injected client remains the caller's responsibility. In tests, use `MockTransport` with a sequence of replies and call `assertSatisfied()` at the end. See the [offline example](../README.md#first-check-offline).
