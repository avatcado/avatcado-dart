part of '../avatcado.dart';

String _endpoint(Object? value) {
  final url = _text(value);
  final parsed = Uri.tryParse(url);
  if (parsed == null ||
      parsed.scheme != 'https' ||
      parsed.host.isEmpty ||
      parsed.userInfo.isNotEmpty ||
      parsed.hasFragment ||
      parsed.port < 1 ||
      parsed.port > 65535 ||
      RegExp(r'[\s\\]').hasMatch(url)) {
    _malformed();
  }
  return url;
}

void _checkAttempt(bool success, int? status) {
  if (status == null
      ? success
      : status < 100 ||
            status > 599 ||
            success != (status >= 200 && status < 300)) {
    _malformed();
  }
}

/// Account-wide settings. Protect the signing secret in a backend secret store.
final class WebhookConfig extends ApiModel {
  WebhookConfig._(super.j)
    : url = _endpoint(j['url']),
      signingSecret = _text(j['signing_secret']),
      enabled = _flag(j['enabled']),
      createdAt = _date(j['created_at']),
      super._();

  final String url;
  final String signingSecret;
  final bool enabled;
  final DateTime createdAt;
}

/// Whether the account endpoint was removed.
final class DeletedWebhook extends ApiModel {
  DeletedWebhook._(super.j) : deleted = _flag(j['deleted']), super._() {
    if (!deleted) _malformed();
  }

  final bool deleted;
}

/// Check the recipient outcome even with HTTP 200 from the API.
final class WebhookAttempt extends ApiModel {
  WebhookAttempt._(super.j)
    : success = _flag(j['success']),
      statusCode = _nullable(j, 'status_code', _count),
      duration = _duration(j['duration_ms']),
      super._() {
    _checkAttempt(success, statusCode);
  }

  final bool success;
  final int? statusCode;
  final Duration duration;
}

/// Metadata for a single delivery attempt.
base class DeliverySummary extends ApiModel {
  DeliverySummary._(super.j)
    : id = _uuid(j['id']),
      eventType = _text(j['event_type']),
      url = _endpoint(j['url']),
      success = _flag(j['success']),
      responseStatus = _nullable(j, 'response_status', _count),
      duration = _nullable(j, 'duration_ms', _duration),
      attemptNumber = _count(j['attempt_number']),
      createdAt = _date(j['created_at']),
      super._() {
    _checkAttempt(success, responseStatus);
    if (attemptNumber < 1) _malformed();
  }

  final String id;
  final String eventType;
  final String url;
  final bool success;
  final int? responseStatus;
  final Duration? duration;
  final int attemptNumber;
  final DateTime createdAt;
}

/// Newest first, with continuation by delivery UUID.
final class DeliveryPage extends ApiModel {
  DeliveryPage._(super.j, String? cursor, int limit)
    : deliveries = _items(j['deliveries'], DeliverySummary._),
      hasMore = _flag(j['has_more']),
      super._() {
    final ids = deliveries.map((item) => item.id.toLowerCase()).toSet();
    if (hasMore && ids.isEmpty ||
        ids.length != deliveries.length ||
        ids.length > limit ||
        ids.contains(cursor?.toLowerCase())) {
      _malformed();
    }
  }

  final List<DeliverySummary> deliveries;
  final bool hasMore;
  String? get nextCursor =>
      hasMore && deliveries.isNotEmpty ? deliveries.last.id : null;
}

/// Sensitive historical exchange. Never log the body or request headers.
final class WebhookDelivery extends DeliverySummary {
  WebhookDelivery._(super.j, String expected)
    : requestHeaders = _stringMap(j['request_headers']),
      requestPayload = _object(j['request_payload']),
      responseBody = _nullable(j, 'response_body', _string),
      super._() {
    if (id.toLowerCase() != expected.toLowerCase()) _malformed();
  }

  final Map<String, String> requestHeaders;
  final JsonMap requestPayload;
  final String? responseBody;
}

/// Source metadata and signed job identifier.
final class ValidationEventMeta extends ApiModel {
  ValidationEventMeta._(super.j)
    : requestId = _uuid(j['request_id']),
      source = _text(j['source']),
      sourceStatus = _source(j['source_status']),
      cached = _flag(j['cached']),
      stale = _flag(j['stale']),
      cachedAt = _optional(j, 'cached_at', _date),
      super._() {
    _checkSource(sourceStatus, cached, stale, cachedAt);
  }

  final String requestId;
  final String source;
  final SourceStatus sourceStatus;
  final bool cached;
  final bool stale;
  final DateTime? cachedAt;
}

/// The submitted value and optional requester for a failed check.
final class ValidationFailure extends ApiModel {
  ValidationFailure._(super.j)
    : vatNumber = _string(j['vat_number']),
      requesterVatNumber = _optional(j, 'requester_vat_number', _string),
      super._();

  final String vatNumber;
  final String? requesterVatNumber;
}

/// The signed job ID and individual outcomes.
final class BatchEvent extends ApiModel {
  BatchEvent._(super.j)
    : batchId = _uuid(j['batch_id']),
      results = _batchItems(j['results']),
      summary = BatchSummary._(_object(j['summary'])),
      super._() {
    summary._check(results);
  }

  final String batchId;
  final List<BatchItem> results;
  final BatchSummary summary;
}

/// Message sent to confirm that the endpoint works.
final class TestEvent extends ApiModel {
  TestEvent._(super.j) : message = _text(j['message']), super._();

  final String message;
}

/// An authenticated event. Only [WebhookVerifier] creates instances.
sealed class WebhookEvent extends ApiModel {
  WebhookEvent._(super.j)
    : event = _text(j['event']),
      createdAt = _date(j['created_at']),
      super._();
  final String event;
  final DateTime createdAt;

  /// Use this signed value and the account to deduplicate delivery attempts.
  String? get jobId => switch (this) {
    ValidationCompleted(:final meta) => meta.requestId,
    ValidationFailed(:final meta) => meta.requestId,
    BatchCompleted(:final data) => data.batchId,
    _ => null,
  };

  static WebhookEvent _read(JsonMap j) => switch (_string(j['event'])) {
    'validation.completed' => ValidationCompleted._(j),
    'validation.failed' => ValidationFailed._(j),
    'batch.completed' => BatchCompleted._(j),
    'test' => WebhookTest._(j),
    _ => UnknownEvent._(j),
  };
}

/// An authenticated positive or negative validation.
final class ValidationCompleted extends WebhookEvent {
  ValidationCompleted._(super.j)
    : data = VatValidation._(_object(j['data'])),
      meta = ValidationEventMeta._(_object(j['meta'])),
      super._() {
    _exclude(_json, 'error');
  }

  final VatValidation data;
  final ValidationEventMeta meta;
}

/// The signed check failed, with a specific error.
final class ValidationFailed extends WebhookEvent {
  ValidationFailed._(super.j)
    : data = ValidationFailure._(_object(j['data'])),
      meta = RequestMeta._(_object(j['meta'])),
      error = ItemError._(_object(j['error'])),
      super._() {
    _uuid(meta.requestId);
    if (error.vatNumber != null && error.vatNumber != data.vatNumber) {
      _malformed();
    }
  }

  final ValidationFailure data;
  final RequestMeta meta;
  final ItemError error;
}

/// All accepted items in this batch have finished.
final class BatchCompleted extends WebhookEvent {
  BatchCompleted._(super.j)
    : data = BatchEvent._(_object(j['data'])),
      super._() {
    _exclude(_json, 'error');
  }

  final BatchEvent data;
}

/// A test delivery without a validation job.
final class WebhookTest extends WebhookEvent {
  WebhookTest._(super.j) : data = TestEvent._(_object(j['data'])), super._();

  final TestEvent data;
}

/// A future authenticated event. Ignore it until your service supports it.
final class UnknownEvent extends WebhookEvent {
  UnknownEvent._(super.json) : super._();
}

/// Validates the exact request bytes with HMAC-SHA256 before decoding any data.
final class WebhookVerifier {
  WebhookVerifier(
    String signingSecret, {
    this.tolerance = const Duration(minutes: 5),
  }) : _mac = Hmac(sha256, utf8.encode(signingSecret)) {
    if (signingSecret.trim().isEmpty ||
        tolerance.isNegative ||
        tolerance > const Duration(minutes: 5)) {
      _invalid();
    }
  }
  final Hmac _mac;
  final Duration tolerance;

  /// Supply the original bytes and headers. Override [now] only in tests.
  WebhookEvent verify(
    List<int> body,
    Map<String, String> headers, {
    DateTime? now,
  }) => verifyHeaders(body, headers.entries, now: now);

  /// Use raw header entries when the server preserves duplicates.
  WebhookEvent verifyHeaders(
    List<int> body,
    Iterable<MapEntry<String, String>> headers, {
    DateTime? now,
  }) {
    Never invalid() => throw AvatcadoException._(ErrorKind.invalidWebhook);
    if (body.length > _maxBytes || body.any((n) => n < 0 || n > 255)) invalid();
    final selected = <String, String>{};
    for (final entry in headers) {
      final name = entry.key.toLowerCase();
      if (!const {
        'x-avatcado-timestamp',
        'x-avatcado-signature',
        'x-vatly-timestamp',
        'x-vatly-signature',
      }.contains(name)) {
        continue;
      }
      if (selected.containsKey(name)) invalid();
      selected[name] = entry.value;
    }
    final prefix = selected.keys.any((key) => key.startsWith('x-avatcado-'))
        ? 'x-avatcado'
        : 'x-vatly';
    final timestamp = selected['$prefix-timestamp'];
    final signature = selected['$prefix-signature'];
    if (timestamp == null ||
        signature == null ||
        !RegExp(r'^sha256=[a-fA-F0-9]{64}$').hasMatch(signature)) {
      invalid();
    }
    final clock = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final seconds = int.tryParse(timestamp);
    if (seconds == null ||
        seconds < 0 ||
        seconds.toString() != timestamp ||
        (clock - seconds).abs() > tolerance.inSeconds) {
      invalid();
    }
    final digest = Digest([
      for (var index = 7; index < signature.length; index += 2)
        int.parse(signature.substring(index, index + 2), radix: 16),
    ]);
    final expected = _mac.convert([...ascii.encode('$timestamp.'), ...body]);
    if (expected != digest) invalid();
    try {
      return WebhookEvent._read(_decode(body));
    } on FormatException {
      invalid();
    }
  }
}
