part of '../avatcado.dart';

/// The result of a completed API request, including negative registry checks.
final class ApiResponse<T, M extends ApiModel> {
  const ApiResponse._(this.data, this.meta, this.status, this.rateLimit);
  final T data;
  final M meta;
  final int status;
  final RateLimit rateLimit;
}

/// A future source status remains accessible through [ApiModel.toJson].
enum SourceStatus { live, cached, unavailable, degraded, fallback, unknown }

SourceStatus _source(Object? value) {
  final status = _text(value);
  return SourceStatus.values.asNameMap()[status] ?? SourceStatus.unknown;
}

void _checkSource(
  SourceStatus? status,
  bool? cached,
  bool? stale,
  DateTime? cachedAt, {
  bool eori = false,
  bool historical = false,
}) {
  if (stale == true && cached == false ||
      cached == false && cachedAt != null ||
      !historical && cached == true && cachedAt == null) {
    _malformed();
  }
  final inconsistent = switch (status) {
    SourceStatus.live => cached == true || stale == true || cachedAt != null,
    SourceStatus.cached => cached == false || stale == true,
    SourceStatus.unavailable => cached == false,
    SourceStatus.fallback =>
      eori || cached == true || stale == true || cachedAt != null,
    SourceStatus.degraded => eori || cached == false,
    SourceStatus.unknown || null => false,
  };
  if (inconsistent) _malformed();
}

/// Registered information, which can be absent even for a valid number.
final class Company extends ApiModel {
  Company._(super.j)
    : name = _string(j['name']),
      address = _optional(j, 'address', _string),
      super._();

  final String name;
  final String? address;
}

/// A completed VAT or Australian GST check.
final class VatValidation extends ApiModel {
  VatValidation._(super.j, [String? number])
    : valid = _flag(j['valid']),
      vatNumber = _string(j['vat_number']),
      countryCode = _country(j['country_code']),
      company = _nullable(j, 'company', (value) => Company._(_object(value))),
      requestedAt = _date(j['requested_at']),
      consultationNumber = _optional(j, 'consultation_number', _string),
      super._() {
    _checkRegistration(vatNumber, countryCode, number);
  }

  final bool valid;
  final String vatNumber;
  final String countryCode;
  final Company? company;
  final DateTime requestedAt;
  final String? consultationNumber;
}

/// A completed customs registration check.
final class EoriValidation extends ApiModel {
  EoriValidation._(super.j, [String? number])
    : valid = _flag(j['valid']),
      eoriNumber = _string(j['eori_number']),
      countryCode = _country(j['country_code']),
      company = _nullable(j, 'company', (value) => Company._(_object(value))),
      requestedAt = _date(j['requested_at']),
      super._() {
    _checkRegistration(eoriNumber, countryCode, number);
  }

  final bool valid;
  final String eoriNumber;
  final String countryCode;
  final Company? company;
  final DateTime requestedAt;
}

/// VAT source details, freshness, trace and duration.
final class VatMeta extends ApiModel {
  VatMeta._(super.j)
    : requestId = _text(j['request_id']),
      source = _text(j['source']),
      sourceStatus = _source(j['source_status']),
      cached = _flag(j['cached']),
      stale = _flag(j['stale']),
      cachedAt = _optional(j, 'cached_at', _date),
      mode = _optional(j, 'mode', _mode),
      requestDuration = _duration(j['request_duration_ms']),
      super._() {
    _checkSource(sourceStatus, cached, stale, cachedAt);
  }

  final String requestId;
  final String source;
  final SourceStatus sourceStatus;
  final bool cached;
  final bool stale;
  final DateTime? cachedAt;
  final String? mode;
  final Duration requestDuration;
}

/// EORI source details, freshness, trace and duration.
final class EoriMeta extends ApiModel {
  EoriMeta._(super.j)
    : requestId = _text(j['request_id']),
      source = _text(j['source']),
      sourceStatus = _source(j['source_status']),
      cached = _flag(j['cached']),
      stale = _flag(j['stale']),
      cachedAt = _optional(j, 'cached_at', _date),
      mode = _optional(j, 'mode', _mode),
      requestDuration = _duration(j['request_duration_ms']),
      super._() {
    _checkSource(sourceStatus, cached, stale, cachedAt, eori: true);
  }

  final String requestId;
  final String source;
  final SourceStatus sourceStatus;
  final bool cached;
  final bool stale;
  final DateTime? cachedAt;
  final String? mode;
  final Duration requestDuration;
}

/// HTTP trace for queued jobs, rate details and webhook settings.
final class RequestMeta extends ApiModel {
  RequestMeta._(super.j) : requestId = _text(j['request_id']), super._();

  final String requestId;
}

/// An additional rate in percentage points.
final class OtherRate extends ApiModel {
  OtherRate._(super.j)
    : rate = _amount(j['rate']),
      type = _text(j['type']),
      super._();

  final num rate;
  final String type;
}

/// VAT rates for one country, in percentage points.
final class VatRates extends ApiModel {
  VatRates._(super.j, [String? expected])
    : countryCode = _country(j['country_code']),
      countryName = _text(j['country_name']),
      currency = _string(j['currency']),
      standardRate = _amount(j['standard_rate']),
      otherRates = _items(j['other_rates'], OtherRate._),
      updatedAt = _date(j['updated_at']),
      super._() {
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
        expected != null && expected != countryCode) {
      _malformed();
    }
  }

  final String countryCode;
  final String countryName;
  final String currency;
  final num standardRate;
  final List<OtherRate> otherRates;
  final DateTime updatedAt;
}

/// HTTP trace and total country count.
final class RatesMeta extends ApiModel {
  RatesMeta._(super.j)
    : requestId = _text(j['request_id']),
      count = _count(j['count']),
      super._();

  final String requestId;
  final int count;
}
