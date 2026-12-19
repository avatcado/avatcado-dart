part of '../avatcado.dart';

/// HTTP trace and processing time for the entire synchronous batch.
final class BatchMeta extends ApiModel {
  BatchMeta._(super.j)
    : requestId = _text(j['request_id']),
      requestDuration = _duration(j['request_duration_ms']),
      mode = _optional(j, 'mode', _mode),
      super._();

  final String requestId;
  final Duration requestDuration;
  final String? mode;
}

/// Historical callbacks can omit some or all registry metadata.
final class ItemMeta extends ApiModel {
  ItemMeta._(super.j)
    : source = _optional(j, 'source', _text),
      sourceStatus = _optional(j, 'source_status', _source),
      cached = _optional(j, 'cached', _flag),
      stale = _optional(j, 'stale', _flag),
      cachedAt = _optional(j, 'cached_at', _date),
      super._() {
    _checkSource(sourceStatus, cached, stale, cachedAt, historical: true);
  }

  final String? source;
  final SourceStatus? sourceStatus;
  final bool? cached;
  final bool? stale;
  final DateTime? cachedAt;
}

/// A rejected or failed validation. Its message can include sensitive data.
final class ItemError extends ApiModel {
  ItemError._(super.j)
    : code = _code(j['code']),
      message = _text(j['message']),
      vatNumber = _optional(j, 'vat_number', _string),
      super._();

  final String code;
  final String message;
  final String? vatNumber;
}

/// The submitted value associated with an item failure.
final class FailedMeta extends ApiModel {
  FailedMeta._(super.j) : vatNumber = _string(j['vat_number']), super._();

  final String vatNumber;
}

/// A completed check or an individual failure in a batch.
sealed class BatchItem extends ApiModel {
  BatchItem._(super.json) : super._();
  static BatchItem _read(JsonMap j) {
    final hasData = j['data'] != null;
    final hasError = j['error'] != null;
    if (hasData == hasError) _malformed();
    _exclude(j, hasData ? 'error' : 'data');
    return hasData ? CheckedItem._(j) : FailedItem._(j);
  }
}

List<BatchItem> _batchItems(Object? value) => _items(value, BatchItem._read);

/// A completed validation, including a possible negative answer.
final class CheckedItem extends BatchItem {
  CheckedItem._(super.j)
    : data = VatValidation._(_object(j['data'])),
      meta = ItemMeta._(_object(j['meta'])),
      super._();

  final VatValidation data;
  final ItemMeta meta;
}

/// This item could not be checked.
final class FailedItem extends BatchItem {
  FailedItem._(super.j)
    : error = ItemError._(_object(j['error'])),
      meta = FailedMeta._(_object(j['meta'])),
      super._() {
    if (error.vatNumber != null && error.vatNumber != meta.vatNumber) {
      _malformed();
    }
  }

  final ItemError error;
  final FailedMeta meta;
}

/// The success count includes negative determinations.
final class BatchSummary extends ApiModel {
  BatchSummary._(super.j)
    : total = _count(j['total']),
      succeeded = _count(j['succeeded']),
      failed = _count(j['failed']),
      super._();

  final int total;
  final int succeeded;
  final int failed;

  void _check(List<BatchItem> results) {
    final checks = results.whereType<CheckedItem>().length;
    if (total == 0 ||
        total != results.length ||
        succeeded != checks ||
        failed != total - checks) {
      _malformed();
    }
  }
}

/// One outcome per submitted value, in order.
final class VatBatch extends ApiModel {
  VatBatch._(super.j, List<String> input)
    : results = _batchItems(j['results']),
      summary = BatchSummary._(_object(j['summary'])),
      super._() {
    summary._check(results);
    if (results.length != input.length) _malformed();
    for (final (index, item) in results.indexed) {
      final number = switch (item) {
        CheckedItem() => item.data.vatNumber,
        FailedItem() => item.meta.vatNumber,
      };
      if (number != _vatNumber(input[index])) _malformed();
      if (item is! CheckedItem) continue;
      final meta = item.meta;
      _checkSource(meta.sourceStatus, meta.cached, meta.stale, meta.cachedAt);
      if (meta.source == null ||
          meta.sourceStatus == null ||
          meta.cached == null ||
          meta.stale == null) {
        _malformed();
      }
    }
  }

  final List<BatchItem> results;
  final BatchSummary summary;
}

/// The queued job ID is distinct from the HTTP request trace.
final class Submission extends ApiModel {
  Submission._(super.j, String number)
    : requestId = _uuid(j['request_id']),
      status = _string(j['status']),
      vatNumber = _string(j['vat_number']),
      super._() {
    if (status != 'pending' || vatNumber != _vatNumber(number)) _malformed();
  }

  final String requestId;
  final String status;
  final String vatNumber;
}

/// Rejected at submission time. No callback follows for this item.
final class RejectedItem extends ApiModel {
  RejectedItem._(super.j)
    : vatNumber = _string(j['vat_number']),
      error = ItemError._(_object(j['error'])),
      super._();

  final String vatNumber;
  final ItemError error;
}

/// An all-rejected submission has a null batch ID and no callback.
final class BatchSubmission extends ApiModel {
  BatchSubmission._(super.j, List<String> input)
    : batchId = _nullable(j, 'batch_id', _uuid),
      status = _string(j['status']),
      total = _count(j['total']),
      accepted = _count(j['accepted']),
      rejected = _items(j['rejected'], RejectedItem._),
      super._() {
    if (total != input.length ||
        status != (accepted == 0 ? 'completed' : 'pending') ||
        total - accepted != rejected.length ||
        (batchId == null) != (accepted == 0)) {
      _malformed();
    }
    var next = 0;
    for (final entry in rejected) {
      final index = input.indexOf(entry.vatNumber, next);
      if (index < 0) _malformed();
      next = index + 1;
    }
  }

  final String? batchId;
  final String status;
  final int total;
  final int accepted;
  final List<RejectedItem> rejected;
}
