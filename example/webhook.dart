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
