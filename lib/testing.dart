/// Independent, deterministic mock clients for offline application tests.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

/// FIFO HTTP responses. The mock never stores the requests it receives.
final class MockTransport extends http.BaseClient {
  MockTransport(Iterable<http.Response> replies)
    : _replies = List.unmodifiable(replies);
  final List<http.Response> _replies;
  int _calls = 0;
  bool _closed = false;

  int get callCount => _calls;
  bool get isSatisfied => _calls == _replies.length;
  bool get isClosed => _closed;

  /// Throws a [StateError] on extra attempts or unused responses.
  void assertSatisfied() {
    if (!isSatisfied) throw StateError('Unexpected number of HTTP attempts');
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final index = _calls++;
    if (_closed || index >= _replies.length) {
      throw http.ClientException('Unexpected mock request');
    }
    final reply = _replies[index];
    return http.StreamedResponse(
      Stream.value(reply.bodyBytes),
      reply.statusCode,
      headers: reply.headers,
      contentLength: reply.bodyBytes.length,
    );
  }

  /// Queue a completed VAT check with no company or consultation number.
  static http.Response vat(String number, bool valid) => http.Response.bytes(
    utf8.encode(
      jsonEncode({
        'data': {
          'valid': valid,
          'vat_number': number,
          'country_code': number.length < 2 ? number : number.substring(0, 2),
          'company': null,
          'requested_at': '2026-01-15T12:00:00.000Z',
        },
        'meta': {
          'request_id': 'offline-check',
          'request_duration_ms': 0,
          'source': 'test',
          'source_status': 'live',
          'cached': false,
          'stale': false,
          'mode': 'test',
        },
      }),
    ),
    200,
    headers: {'content-type': 'application/json'},
  );

  /// Queue an API rejection, optionally with quota headers.
  static http.Response failure(
    int status,
    String code, {
    Map<String, String> headers = const {},
  }) => http.Response.bytes(
    utf8.encode(
      jsonEncode({
        'error': {'code': code, 'message': 'Offline test'},
        'meta': {'request_id': 'offline-error'},
      }),
    ),
    status,
    headers: {'content-type': 'application/json', ...headers},
  );

  @override
  void close() => _closed = true;
}
