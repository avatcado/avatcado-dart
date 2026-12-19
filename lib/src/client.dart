part of '../avatcado.dart';

const _origin = 'https://api.avatcado.com';
const _maxBytes = 2 * 1024 * 1024;
final _visible = RegExp(r'^[!-~]+$');
final _local = RegExp(r'^http://127\.0\.0\.1:([1-9]\d{0,4})$');

/// Signal cancellation to active requests and backoff waits.
///
/// A cancelled token stays cancelled. Pass one token to multiple related
/// requests to stop them together.
final class CancelToken {
  bool _cancelled = false;
  final _listeners = <void Function()>{};

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in _listeners.toList()) {
      listener();
    }
    _listeners.clear();
  }
}

/// One attempt. Use the bounded operation and status for metrics.
final class Attempt {
  const Attempt._(
    this.operation,
    this.number,
    this.requestId,
    this.elapsed,
    this.status,
    this.code,
    this.willRetry,
  );
  final String operation;
  final int number;
  final String requestId;
  final Duration elapsed;
  final int? status;
  final String? code;
  final bool willRetry;
}

// Headers can arrive before cancellation or a truncated body. Keep terminal
// HTTP failures authoritative, but never trust a partial error envelope.
final class _Exchange {
  _Exchange(this.trace, this.read);
  String trace;
  final bool read;
  int? status;
  RateLimit limits = const RateLimit._();

  AvatcadoException failure(ErrorKind kind) {
    final received = status;
    if (received != null && received >= 400 && received <= 599) {
      return AvatcadoException._http(received, const [], limits, trace, read);
    }
    return AvatcadoException._(
      kind,
      requestId: trace,
      status: received,
      rateLimit: limits,
      retryable:
          read &&
          !limits._invalidDelay &&
          (kind == ErrorKind.timeout || kind == ErrorKind.network),
    );
  }

  AvatcadoException timeout() => failure(ErrorKind.timeout);
}

/// Server-side client. Reuse an instance for concurrent calls and [close] it
/// on shutdown. An injected HTTP client remains owned by the caller.
final class Avatcado {
  /// Only the production origin and an explicit loopback port are accepted.
  /// Supply a trusted client that honors [http.AbortableRequest] and performs
  /// no automatic retries or redirects.
  Avatcado({
    required String apiKey,
    String baseUrl = _origin,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 10),
    this.totalTimeout = const Duration(seconds: 30),
    this.maxRetries = 0,
    this.maxRetryDelay = const Duration(seconds: 5),
    this.onAttempt,
  }) : _key = apiKey,
       _base = baseUrl,
       _owned = httpClient == null {
    final port = _local.firstMatch(baseUrl)?[1];
    bool valid(Duration d) => d > Duration.zero && d <= const Duration(days: 1);
    if (apiKey.length > 4096 ||
        !_visible.hasMatch(apiKey) ||
        (baseUrl != _origin && (port == null || int.parse(port) > 65535)) ||
        !valid(timeout) ||
        !valid(totalTimeout) ||
        maxRetries < 0 ||
        maxRetries > 10 ||
        maxRetryDelay.isNegative) {
      _invalid();
    }
    _http =
        httpClient ??
        IOClient(
          HttpClient()
            ..connectionTimeout = timeout
            ..findProxy = (_) => 'DIRECT',
        );
  }
  final String _key;
  final String _base;
  final bool _owned;
  late final http.Client _http;
  final _closed = CancelToken();
  final _random = Random.secure();

  /// Per-attempt timeout, bounded by [totalTimeout].
  final Duration timeout;

  /// Total budget for the operation, including retries and delays.
  final Duration totalTimeout;

  /// Additional attempts for eligible failures only, from zero through ten.
  final int maxRetries;

  /// Decline a retry when the required wait exceeds this threshold.
  final Duration maxRetryDelay;

  /// Synchronous observer. Keep this callback fast and avoid untrusted data.
  final void Function(Attempt)? onAttempt;

  late final vat = Vat._(this);
  late final eori = Eori._(this);
  late final rates = Rates._(this);
  late final webhooks = Webhooks._(this);

  /// Stop pending operations. Safe to call more than once.
  void close() {
    if (_closed.isCancelled) return;
    _closed.cancel();
    if (_owned) _http.close();
  }

  String _trace() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  Future<ApiResponse<T, M>> _call<T, M extends ApiModel>(
    String operation,
    String method,
    String path,
    T Function(Object?) data,
    M Function(JsonMap) meta, {
    JsonMap args = const {},
    int expected = 200,
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    final trace = requestId ?? _trace();
    if (trace.length > 128 || !_visible.hasMatch(trace)) _invalid();
    final read = method == 'GET';
    final clock = Stopwatch()..start();
    final query = read && args.isNotEmpty
        ? '?${args.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value.toString()).replaceAll('+', '%20')}').join('&')}'
        : '';
    final url = Uri.parse('$_base$path$query');
    final body = read || args.isEmpty ? null : utf8.encode(jsonEncode(args));
    for (var attempt = 1; ; attempt++) {
      final exchange = _Exchange(trace, read);
      final start = clock.elapsed;
      final remaining = totalTimeout - start;
      if (remaining <= Duration.zero) throw exchange.timeout();
      final budget = remaining < timeout ? remaining : timeout;
      ApiResponse<T, M>? answer;
      AvatcadoException? failure;
      try {
        answer = await _guard<ApiResponse<T, M>>(
          trace,
          cancelToken,
          (abort) => _exchange(
            method,
            url,
            body,
            exchange,
            expected,
            data,
            meta,
            abort,
          ),
          budget: budget,
          timeoutError: exchange.timeout,
        );
      } on AvatcadoException catch (error) {
        failure = error;
      }
      final elapsed = clock.elapsed - start;
      if (elapsed >= budget &&
          failure?.kind != ErrorKind.cancelled &&
          failure?.kind != ErrorKind.closed) {
        failure = exchange.timeout();
      }
      Duration? delay;
      if (failure != null && failure.retryable && attempt <= maxRetries) {
        final wait =
            failure.rateLimit.retryAfter ??
            Duration(
              milliseconds:
                  1 + _random.nextInt(min(8000, 500 << (attempt - 1))),
            );
        if (wait <= maxRetryDelay && wait < totalTimeout - clock.elapsed) {
          delay = wait;
        }
      }
      final observer = onAttempt;
      if (observer != null) {
        final event = Attempt._(
          operation,
          attempt,
          trace,
          elapsed,
          failure?.status ?? answer?.status,
          failure?.code,
          delay != null,
        );
        // Metrics must not change the result of an accepted operation.
        Future<void>.sync(() => observer(event)).ignore();
      }
      if (failure == null) return answer!;
      if (delay == null || delay >= totalTimeout - clock.elapsed) throw failure;
      Timer? timer;
      try {
        await _guard<void>(trace, cancelToken, (_) {
          final done = Completer<void>();
          timer = Timer(delay!, done.complete);
          return done.future;
        });
      } finally {
        timer?.cancel();
      }
    }
  }

  Future<T> _guard<T>(
    String trace,
    CancelToken? token,
    Future<T> Function(Future<void>) run, {
    Duration? budget,
    AvatcadoException Function()? timeoutError,
  }) async {
    AvatcadoException stopped() => AvatcadoException._(
      _closed.isCancelled ? ErrorKind.closed : ErrorKind.cancelled,
      requestId: trace,
    );
    if (_closed.isCancelled || token?.isCancelled == true) throw stopped();
    final trigger = Completer<void>();
    final interrupted = Completer<T>();
    void stop(AvatcadoException reason) {
      if (interrupted.isCompleted) return;
      interrupted.completeError(reason);
      trigger.complete();
    }

    void cancel() => stop(stopped());
    _closed._listeners.add(cancel);
    token?._listeners.add(cancel);
    final timer = budget == null
        ? null
        : Timer(budget, () => stop(timeoutError!()));
    try {
      return await Future.any([
        interrupted.future,
        Future.sync(() => run(trigger.future)),
      ]);
    } finally {
      timer?.cancel();
      _closed._listeners.remove(cancel);
      token?._listeners.remove(cancel);
    }
  }

  Future<ApiResponse<T, M>> _exchange<T, M extends ApiModel>(
    String method,
    Uri url,
    List<int>? payload,
    _Exchange exchange,
    int expected,
    T Function(Object?) data,
    M Function(JsonMap) meta,
    Future<void> abort,
  ) async {
    final request = http.AbortableRequest(method, url, abortTrigger: abort)
      ..followRedirects = false
      ..headers.addAll({
        'accept': 'application/json',
        'authorization': 'Bearer $_key',
        'user-agent': 'avatcado-dart/0.1.0',
        'x-request-id': exchange.trace,
      });
    if (payload != null) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = payload;
    }
    Never invalid() => throw exchange.failure(ErrorKind.invalidResponse);
    late final http.StreamedResponse response;
    final bytes = BytesBuilder(copy: false);
    try {
      response = await _http.send(request);
      exchange.status = response.statusCode;
      exchange.trace = response.headers['x-request-id'] ?? exchange.trace;
      exchange.limits = RateLimit._read(response.headers);
      if ((response.contentLength ?? 0) > _maxBytes) {
        await response.stream.listen(null).cancel();
        invalid();
      }
      await for (final part in response.stream) {
        if (part.length > _maxBytes - bytes.length) invalid();
        bytes.add(part);
      }
      // IOClient decompresses gzip streams. Content-Length then refers to
      // compressed bytes and the native HTTP parser checks framing instead.
      final length = response.contentLength;
      final encoding = response.headers['content-encoding']?.toLowerCase();
      if (length != null &&
          (encoding == null || encoding == 'identity') &&
          bytes.length != length) {
        invalid();
      }
    } on AvatcadoException {
      rethrow;
    } on TimeoutException {
      throw exchange.timeout();
    } on http.RequestAbortedException {
      throw AvatcadoException._(ErrorKind.cancelled, requestId: exchange.trace);
    } catch (_) {
      throw exchange.failure(
        exchange.status == null ? ErrorKind.network : ErrorKind.invalidResponse,
      );
    }
    final raw = bytes.takeBytes();
    final limits = exchange.limits;
    final status = response.statusCode;
    if (status >= 400 && status <= 599) {
      throw AvatcadoException._http(
        status,
        raw,
        limits,
        exchange.trace,
        exchange.read,
      );
    }
    if (status != expected) invalid();
    try {
      final j = _decode(raw);
      _exclude(j, 'error');
      final decoded = data(j['data']);
      final metadata = meta(_object(j['meta']));
      if (decoded is List<VatRates> &&
          metadata is RatesMeta &&
          (decoded.length != metadata.count ||
              decoded.map((row) => row.countryCode).toSet().length !=
                  metadata.count)) {
        invalid();
      }
      return ApiResponse._(decoded, metadata, status, limits);
    } on FormatException {
      invalid();
    }
  }
}
