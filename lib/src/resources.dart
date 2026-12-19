part of '../avatcado.dart';

/// VAT and Australian GST checks, including batch and queued jobs.
///
/// Omitting cache and fallback delegates both to the server. Supplying
/// a requester changes both defaults to off. Explicit values are independent.
final class Vat {
  const Vat._(this._api);
  final Avatcado _api;
  List<String> _bounded(Iterable<String> input, int max) {
    final list = input.take(max + 1).toList(growable: false);
    if (list.isEmpty || list.length > max) _invalid();
    return list;
  }

  /// Check one VAT or Australian GST number. A negative answer is a completed check.
  Future<ApiResponse<VatValidation, VatMeta>> validate(
    String number, {
    String? requesterVatNumber,
    bool? cache,
    bool? fallback,
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    return _api._call(
      'validateVatNumber',
      'GET',
      '/v1/validate',
      (value) => VatValidation._(_object(value), _vatNumber(number)),
      VatMeta._,
      args: {
        'vat_number': number,
        'requester_vat_number': ?requesterVatNumber,
        'cache': ?cache,
        'fallback': ?fallback,
      },
      requestId: requestId,
      cancelToken: cancelToken,
    );
  }

  /// Check one through fifty numbers, preserving order and duplicates.
  Future<ApiResponse<VatBatch, BatchMeta>> validateBatch(
    Iterable<String> numbers, {
    String? requesterVatNumber,
    bool? cache,
    bool? fallback,
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    final values = _bounded(numbers, 50);
    return _api._call(
      'batchValidateVatNumbers',
      'POST',
      '/v1/validate/batch',
      (value) => VatBatch._(_object(value), values),
      BatchMeta._,
      args: {
        'vat_numbers': values,
        'requester_vat_number': ?requesterVatNumber,
        'cache': ?cache,
        'fallback': ?fallback,
      },
      requestId: requestId,
      cancelToken: cancelToken,
    );
  }

  /// Queue a check for the configured webhook. Requires an eligible live key.
  Future<ApiResponse<Submission, RequestMeta>> submit(
    String number, {
    String? requesterVatNumber,
    bool? cache,
    bool? fallback,
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    return _api._call(
      'asyncValidateVatNumber',
      'POST',
      '/v1/validate/async',
      (value) => Submission._(_object(value), number),
      RequestMeta._,
      args: {
        'vat_number': number,
        'requester_vat_number': ?requesterVatNumber,
        'cache': ?cache,
        'fallback': ?fallback,
      },
      expected: 202,
      requestId: requestId,
      cancelToken: cancelToken,
    );
  }

  /// Queue up to 1,000 items subject to plan limits. Inspect rejections immediately.
  Future<ApiResponse<BatchSubmission, RequestMeta>> submitBatch(
    Iterable<String> numbers, {
    String? requesterVatNumber,
    bool? cache,
    bool? fallback,
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    final values = _bounded(numbers, 1000);
    return _api._call(
      'asyncBatchValidateVatNumbers',
      'POST',
      '/v1/validate/async/batch',
      (value) => BatchSubmission._(_object(value), values),
      RequestMeta._,
      args: {
        'vat_numbers': values,
        'requester_vat_number': ?requesterVatNumber,
        'cache': ?cache,
        'fallback': ?fallback,
      },
      expected: 202,
      requestId: requestId,
      cancelToken: cancelToken,
    );
  }
}

/// Customs registration checks.
final class Eori {
  const Eori._(this._api);
  final Avatcado _api;

  /// Validate a customs registration. Only caching is configurable here.
  Future<ApiResponse<EoriValidation, EoriMeta>> validate(
    String number, {
    bool? cache,
    String? requestId,
    CancelToken? cancelToken,
  }) => _api._call(
    'validateEoriNumber',
    'GET',
    '/v1/eori/validate',
    (value) => EoriValidation._(_object(value), _eoriNumber(number)),
    EoriMeta._,
    args: {'eori_number': number, 'cache': ?cache},
    requestId: requestId,
    cancelToken: cancelToken,
  );
}

/// Country-specific VAT rate tables.
final class Rates {
  const Rates._(this._api);
  final Avatcado _api;

  /// Retrieve all available countries and the total count.
  Future<ApiResponse<List<VatRates>, RatesMeta>> list({
    String? requestId,
    CancelToken? cancelToken,
  }) => _api._call(
    'listVatRates',
    'GET',
    '/v1/rates',
    (value) => _items(value, VatRates._),
    RatesMeta._,
    requestId: requestId,
    cancelToken: cancelToken,
  );

  /// Get one rate table by two-letter country code.
  Future<ApiResponse<VatRates, RequestMeta>> get(
    String country, {
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    if (!RegExp(r'^[A-Za-z]{2}$').hasMatch(country)) _invalid();
    return _api._call(
      'getVatRateByCountry',
      'GET',
      '/v1/rates/${country.toUpperCase()}',
      (value) => VatRates._(_object(value), country.toUpperCase()),
      RequestMeta._,
      requestId: requestId,
      cancelToken: cancelToken,
    );
  }
}

/// Delivery filter for [Webhooks.listDeliveries].
enum DeliveryStatus { success, failed }

/// Account-wide webhook configuration and delivery history.
///
/// Changes with a test key also affect the live destination.
final class Webhooks {
  const Webhooks._(this._api);
  final Avatcado _api;
  static const _path = '/v1/webhooks';
  static final _id = RegExp(
    r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$',
  );

  /// Get the endpoint and its private signing secret.
  Future<ApiResponse<WebhookConfig, RequestMeta>> getConfig({
    String? requestId,
    CancelToken? cancelToken,
  }) => _api._call(
    'getWebhookConfig',
    'GET',
    '$_path/config',
    (v) => WebhookConfig._(_object(v)),
    RequestMeta._,
    requestId: requestId,
    cancelToken: cancelToken,
  );

  /// Omit [enabled] to enable delivery, including on an update.
  Future<ApiResponse<WebhookConfig, RequestMeta>> putConfig(
    String url, {
    bool? enabled,
    String? requestId,
    CancelToken? cancelToken,
  }) => _api._call(
    'putWebhookConfig',
    'PUT',
    '$_path/config',
    (v) => WebhookConfig._(_object(v)),
    RequestMeta._,
    args: {'url': url, 'enabled': ?enabled},
    requestId: requestId,
    cancelToken: cancelToken,
  );

  /// Remove the account endpoint and secret while retaining delivery history.
  Future<ApiResponse<DeletedWebhook, RequestMeta>> deleteConfig({
    String? requestId,
    CancelToken? cancelToken,
  }) => _api._call(
    'deleteWebhookConfig',
    'DELETE',
    '$_path/config',
    (v) => DeletedWebhook._(_object(v)),
    RequestMeta._,
    requestId: requestId,
    cancelToken: cancelToken,
  );

  /// Send a real test delivery. Inspect [WebhookAttempt.success] after HTTP 200.
  Future<ApiResponse<WebhookAttempt, RequestMeta>> test({
    String? requestId,
    CancelToken? cancelToken,
  }) => _api._call(
    'testWebhook',
    'POST',
    '$_path/test',
    (v) => WebhookAttempt._(_object(v)),
    RequestMeta._,
    requestId: requestId,
    cancelToken: cancelToken,
  );

  /// Fetch newest deliveries first. Keep the same filter with each next cursor.
  Future<ApiResponse<DeliveryPage, RequestMeta>> listDeliveries({
    int? limit,
    String? cursor,
    DeliveryStatus? status,
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    if (limit != null && (limit < 1 || limit > 50) ||
        cursor != null && !_id.hasMatch(cursor)) {
      _invalid();
    }
    return _api._call(
      'listWebhookDeliveries',
      'GET',
      '$_path/deliveries',
      (v) => DeliveryPage._(_object(v), cursor, limit ?? 20),
      RequestMeta._,
      args: {'limit': ?limit, 'cursor': ?cursor, 'status': ?status?.name},
      requestId: requestId,
      cancelToken: cancelToken,
    );
  }

  /// Retrieve an exchange with sensitive request headers, payload and reply.
  Future<ApiResponse<WebhookDelivery, RequestMeta>> getDelivery(
    String id, {
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    if (!_id.hasMatch(id)) _invalid();
    return _api._call(
      'getWebhookDelivery',
      'GET',
      '$_path/deliveries/$id',
      (v) => WebhookDelivery._(_object(v), id),
      RequestMeta._,
      requestId: requestId,
      cancelToken: cancelToken,
    );
  }

  /// Resend a saved event to the current account endpoint.
  Future<ApiResponse<WebhookAttempt, RequestMeta>> replay(
    String id, {
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    if (!_id.hasMatch(id)) _invalid();
    return _api._call(
      'replayWebhookDelivery',
      'POST',
      '$_path/deliveries/$id/replay',
      (v) => WebhookAttempt._(_object(v)),
      RequestMeta._,
      requestId: requestId,
      cancelToken: cancelToken,
    );
  }
}
