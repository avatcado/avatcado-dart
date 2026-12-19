// Distributed app code. Only an authenticated checkout session leaves the app.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

enum CheckoutDecision {
  verified,
  negative,
  editNumber,
  tryLater,
  reviewSource,
  checkAccount,
}

/// The shop controls this endpoint. Never accept it from a deep link or form.
Future<CheckoutDecision> checkCheckout(
  http.Client client,
  Uri endpoint,
  String session,
) async {
  final local =
      endpoint.scheme == 'http' &&
      endpoint.host == '127.0.0.1' &&
      endpoint.hasPort;
  if ((!local && endpoint.scheme != 'https') ||
      endpoint.userInfo.isNotEmpty ||
      endpoint.host.isEmpty ||
      endpoint.path != '/cart/verify' ||
      endpoint.hasQuery ||
      endpoint.hasFragment ||
      !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(session)) {
    throw StateError('Invalid checkout configuration');
  }
  final abort = Completer<void>();
  final timer = Timer(const Duration(seconds: 15), abort.complete);
  try {
    final request =
        http.AbortableRequest('POST', endpoint, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers['authorization'] = 'Bearer $session';
    final response = await client.send(request);
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      throw StateError('Checkout is unavailable');
    }
    final bytes = <int>[];
    await for (final part in response.stream) {
      if (bytes.length + part.length > 512) {
        throw StateError('Invalid checkout response');
      }
      bytes.addAll(part);
    }
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, Object?> || body.length != 1) {
      throw StateError('Invalid checkout response');
    }
    for (final value in CheckoutDecision.values) {
      if (body['decision'] == value.name) return value;
    }
    throw StateError('Invalid checkout response');
  } on Exception {
    throw StateError('Checkout is unavailable');
  } finally {
    timer.cancel();
  }
}
