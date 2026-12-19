import 'dart:convert';
import 'dart:io';

import 'package:avatcado/avatcado.dart';

import 'app.dart';

/// Server policy for an already authenticated shopper's stored cart.
Future<CheckoutDecision> review(Avatcado api, String number) async {
  try {
    final answer = await api.vat.validate(number);
    final source = answer.meta.sourceStatus;
    if (answer.meta.stale ||
        !(source == SourceStatus.live || source == SourceStatus.cached)) {
      return CheckoutDecision.reviewSource;
    }
    return answer.data.valid
        ? CheckoutDecision.verified
        : CheckoutDecision.negative;
  } on AvatcadoException catch (error) {
    return switch (error.kind) {
      ErrorKind.invalidInput => CheckoutDecision.editNumber,
      ErrorKind.network ||
      ErrorKind.timeout ||
      ErrorKind.unavailable ||
      ErrorKind.rateLimited => CheckoutDecision.tryLater,
      _ => CheckoutDecision.checkAccount,
    };
  }
}

/// Minimal loopback endpoint. The app cannot submit a destination, key or tax number.
Future<void> handleCheckout(
  HttpRequest request,
  Avatcado api,
  Map<String, String> carts,
) async {
  final response = request.response;
  response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
  try {
    if (request.method != 'POST' ||
        request.uri.toString() != '/cart/verify' ||
        request.contentLength != 0) {
      response.statusCode = 400;
      return;
    }
    final auth = request.headers[HttpHeaders.authorizationHeader];
    final number = auth != null && auth.length == 1
        ? carts.remove(auth.single)
        : null;
    if (number == null) {
      response.statusCode = 401;
      return;
    }
    final decision = await review(api, number);
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode({'decision': decision.name}));
  } finally {
    await response.close();
  }
}
