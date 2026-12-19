part of '../avatcado.dart';

/// Local, transport, service and callback failure classes.
enum ErrorKind {
  invalidArgument,
  invalidInput,
  unauthorized,
  forbidden,
  notFound,
  rateLimited,
  unavailable,
  network,
  timeout,
  cancelled,
  closed,
  invalidResponse,
  invalidWebhook,
  other,
}

/// Optional quota, burst and backoff values from the response headers.
final class RateLimit {
  const RateLimit._({
    this.limit,
    this.remaining,
    this.reset,
    this.burstLimit,
    this.burstRemaining,
    this.retryAfter,
    this._invalidDelay = false,
  });

  final bool _invalidDelay;
  final int? limit;
  final int? remaining;
  final DateTime? reset;
  final int? burstLimit;
  final int? burstRemaining;
  final Duration? retryAfter;

  factory RateLimit._read(Map<String, String> headers) {
    final h = headers.map((key, value) => MapEntry(key.toLowerCase(), value));
    int? count(String name) {
      final text = h[name];
      return text != null && RegExp(r'^\d+$').hasMatch(text)
          ? int.tryParse(text)
          : null;
    }

    Duration? delay() {
      final text = h['retry-after'];
      if (text == null) return null;
      final seconds = count('retry-after');
      if (seconds != null) {
        return Duration(seconds: min(seconds, 9223372036854));
      }
      try {
        final date = HttpDate.parse(text);
        if (HttpDate.format(date) != text) return null;
        final d = date.difference(DateTime.now().toUtc());
        return d.isNegative ? Duration.zero : d;
      } on HttpException {
        return null;
      } on FormatException {
        return null;
      }
    }

    DateTime? reset;
    try {
      if (h['x-ratelimit-reset'] != null) reset = _date(h['x-ratelimit-reset']);
    } on FormatException {
      reset = null;
    }
    final retryAfter = delay();
    return RateLimit._(
      limit: count('x-ratelimit-limit'),
      remaining: count('x-ratelimit-remaining'),
      reset: reset,
      burstLimit: count('x-burst-limit'),
      burstRemaining: count('x-burst-remaining'),
      retryAfter: retryAfter,
      invalidDelay: h.containsKey('retry-after') && retryAfter == null,
    );
  }
}

/// An input field and the server's validation message.
final class FieldIssue extends ApiModel {
  FieldIssue._(super.j)
    : field = _string(j['field']),
      message = _string(j['message']),
      super._();

  final String field;
  final String message;
}

String _code(Object? value) {
  final code = _text(value);
  if (!RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(code) ||
      code.startsWith('avat_') ||
      code.startsWith('vtly_') ||
      code.startsWith('whsec_')) {
    _malformed();
  }
  return code;
}

String? _documentation(JsonMap object) {
  final url = object['docs_url'];
  return url is String &&
          url == 'https://docs.avatcado.com/errors/${object['code']}'
      ? url
      : null;
}

String? _billing(Object? value) =>
    value is String &&
        const {
          'https://www.avatcado.com/dashboard/billing',
          'https://avatcado.com/dashboard/billing',
        }.contains(value)
    ? value
    : null;

/// Structured rejection details. Keep messages, URLs and identifiers private.
final class ErrorInfo extends ApiModel {
  ErrorInfo._(super.j)
    : code = _code(j['code']),
      message = _text(j['message']),
      docsUrl = _documentation(j),
      vatNumber = _optional(j, 'vat_number', _string),
      requesterVatNumber = _optional(j, 'requester_vat_number', _string),
      eoriNumber = _optional(j, 'eori_number', _string),
      details = _optional(j, 'details', (value) => _items(value, FieldIssue._)),
      plan = _optional(j, 'plan', _string),
      limit = _optional(j, 'limit', _count),
      resetsAt = _optional(j, 'resets_at', _date),
      upgradeUrl = _billing(j['upgrade_url']),
      super._();

  final String code;
  final String message;
  final String? docsUrl;
  final String? vatNumber;
  final String? requesterVatNumber;
  final String? eoriNumber;
  final List<FieldIssue>? details;
  final String? plan;
  final int? limit;
  final DateTime? resetsAt;
  final String? upgradeUrl;
}

/// A typed SDK failure. Its string representation omits private details.
final class AvatcadoException implements Exception {
  AvatcadoException._(
    this.kind, {
    String? code,
    this.status,
    this.requestId,
    this.validationId,
    this.info,
    this.retryable = false,
    this.rateLimit = const RateLimit._(),
  }) : code = code ?? kind.name;
  final ErrorKind kind;
  final String code;
  final int? status;
  final String? requestId;
  final String? validationId;
  final ErrorInfo? info;
  final bool retryable;
  final RateLimit rateLimit;

  factory AvatcadoException._http(
    int status,
    List<int> bytes,
    RateLimit limits,
    String trace,
    bool read,
  ) {
    final kind = switch (status) {
      400 || 422 => ErrorKind.invalidInput,
      401 => ErrorKind.unauthorized,
      403 => ErrorKind.forbidden,
      404 => ErrorKind.notFound,
      429 => ErrorKind.rateLimited,
      >= 500 && <= 599 => ErrorKind.unavailable,
      _ => ErrorKind.other,
    };
    ErrorInfo? info;
    String? validationId;
    var requestId = trace;
    try {
      final j = _decode(bytes);
      _exclude(j, 'data');
      final meta = _object(j['meta']);
      final details = ErrorInfo._(_object(j['error']));
      requestId = _text(meta['request_id']);
      validationId = _optional(meta, 'validation_id', _string);
      info = details;
    } on FormatException {
      // Keep the HTTP category and the trace for unstructured gateway errors.
    }
    return AvatcadoException._(
      kind,
      status: status,
      requestId: requestId,
      validationId: validationId,
      info: info,
      code: info?.code ?? 'unknown_error',
      rateLimit: limits,
      retryable:
          !limits._invalidDelay &&
          (read && status >= 502 && status <= 504 ||
              status == 429 && info?.code == 'burst_limit_exceeded'),
    );
  }
  @override
  String toString() =>
      'AvatcadoException(${kind.name}${status == null ? "" : ", HTTP $status"})';
}

Never _invalid() => throw AvatcadoException._(ErrorKind.invalidArgument);
