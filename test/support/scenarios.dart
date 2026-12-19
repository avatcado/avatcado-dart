import 'dart:convert';

import 'package:avatcado/avatcado.dart';

const fixtureKey = 'avat_test_sdk_fixture';

void require(bool condition) {
  if (!condition) throw StateError('Unexpected SDK result');
}

List<JsonMap> callbacks(Iterable<JsonMap> samples) => [
  for (final item in samples)
    if (item['callbacks'] case final List<Object?> list)
      ...list.cast<JsonMap>(),
];

bool _equal(Object? a, Object? b) {
  if (a is JsonMap && b is JsonMap) {
    return a.length == b.length &&
        a.entries.every(
          (e) => b.containsKey(e.key) && _equal(e.value, b[e.key]),
        );
  }
  if (a is List<Object?> && b is List<Object?>) {
    return a.length == b.length &&
        a.indexed.every((e) => _equal(e.$2, b[e.$1]));
  }
  return a == b;
}

void _limits(RateLimit limits, JsonMap response) {
  final headers = (response['headers'] as JsonMap).cast<String, String>();
  int? value(String name) =>
      headers[name] == null ? null : int.parse(headers[name]!);
  require(limits.limit == value('x-ratelimit-limit'));
  require(limits.remaining == value('x-ratelimit-remaining'));
  require(limits.burstLimit == value('x-burst-limit'));
  require(limits.burstRemaining == value('x-burst-remaining'));
  require(limits.retryAfter?.inSeconds == value('retry-after'));
  final reset = headers['x-ratelimit-reset'];
  require(limits.reset == (reset == null ? null : DateTime.parse(reset)));
}

Future<void> exercise(Avatcado api, JsonMap sample) async {
  final request = sample['request'] as JsonMap;
  final uri = Uri.parse(request['path'] as String);
  final id = (request['headers'] as JsonMap)['x-request-id'] as String;
  final input = <String, Object?>{
    ...?request['body'] as JsonMap?,
    ...uri.queryParameters,
  };
  String text(String name) => input[name]! as String;
  bool? flag(String name) =>
      input[name] == null ? null : bool.parse(input[name].toString());
  List<String> numbers() =>
      (input['vat_numbers'] as List<Object?>).cast<String>();
  final requester = input['requester_vat_number'] as String?;
  final cache = flag('cache');
  final fallback = flag('fallback');
  final response = sample['response'] as JsonMap;
  final body = response['body'] as JsonMap;
  try {
    final ApiResponse<Object, ApiModel> result = switch (sample['operation']) {
      'validateVatNumber' => await api.vat.validate(
        text('vat_number'),
        requesterVatNumber: requester,
        cache: cache,
        fallback: fallback,
        requestId: id,
      ),
      'batchValidateVatNumbers' => await api.vat.validateBatch(
        numbers(),
        requesterVatNumber: requester,
        cache: cache,
        fallback: fallback,
        requestId: id,
      ),
      'asyncValidateVatNumber' => await api.vat.submit(
        text('vat_number'),
        requesterVatNumber: requester,
        cache: cache,
        fallback: fallback,
        requestId: id,
      ),
      'asyncBatchValidateVatNumbers' => await api.vat.submitBatch(
        numbers(),
        requesterVatNumber: requester,
        cache: cache,
        fallback: fallback,
        requestId: id,
      ),
      'validateEoriNumber' => await api.eori.validate(
        text('eori_number'),
        cache: cache,
        requestId: id,
      ),
      'listVatRates' => await api.rates.list(requestId: id),
      'getVatRateByCountry' => await api.rates.get(
        uri.pathSegments[2],
        requestId: id,
      ),
      'getWebhookConfig' => await api.webhooks.getConfig(requestId: id),
      'putWebhookConfig' => await api.webhooks.putConfig(
        text('url'),
        enabled: flag('enabled'),
        requestId: id,
      ),
      'deleteWebhookConfig' => await api.webhooks.deleteConfig(requestId: id),
      'testWebhook' => await api.webhooks.test(requestId: id),
      'listWebhookDeliveries' => await api.webhooks.listDeliveries(
        limit: int.tryParse(input['limit'].toString()),
        cursor: input['cursor'] as String?,
        status: input['status'] == null
            ? null
            : DeliveryStatus.values.byName(text('status')),
        requestId: id,
      ),
      'getWebhookDelivery' => await api.webhooks.getDelivery(
        uri.pathSegments[3],
        requestId: id,
      ),
      'replayWebhookDelivery' => await api.webhooks.replay(
        uri.pathSegments[3],
        requestId: id,
      ),
      _ => throw StateError('Unknown operation'),
    };
    require(result.status == response['status']);
    require(_equal(jsonDecode(jsonEncode(result.data)), body['data']));
    require(_equal(result.meta.toJson(), body['meta']));
    _limits(result.rateLimit, response);
  } on AvatcadoException catch (error) {
    require(error.status == response['status']);
    require(
      error.kind ==
          switch (error.status) {
            400 || 422 => ErrorKind.invalidInput,
            401 => ErrorKind.unauthorized,
            403 => ErrorKind.forbidden,
            404 => ErrorKind.notFound,
            429 => ErrorKind.rateLimited,
            503 => ErrorKind.unavailable,
            _ => throw StateError('Unexpected status'),
          },
    );
    require(error.requestId == (body['meta'] as JsonMap)['request_id']);
    require(error.code == (body['error'] as JsonMap)['code']);
    require(_equal(error.info?.toJson(), body['error']));
    _limits(error.rateLimit, response);
  }
}

void verifyEvent(JsonMap sample, String secret) {
  final headers = (sample['headers'] as JsonMap).cast<String, String>();
  final raw = utf8.encode(sample['body'] as String);
  final now = DateTime.fromMillisecondsSinceEpoch(
    int.parse(headers['x-avatcado-timestamp']!) * 1000,
    isUtc: true,
  );
  final verifier = WebhookVerifier(secret);
  final event = verifier.verify(raw, headers, now: now);
  require(_equal(event.toJson(), jsonDecode(sample['body'] as String)));
  for (final (bytes, clock) in [
    ([...raw, 32], now),
    (raw, now.add(const Duration(seconds: 301))),
  ]) {
    try {
      verifier.verify(bytes, headers, now: clock);
      throw StateError('Callback should have been rejected');
    } on AvatcadoException catch (error) {
      require(error.kind == ErrorKind.invalidWebhook);
    }
  }
}
