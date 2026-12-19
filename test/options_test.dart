import 'dart:convert';

import 'package:avatcado/avatcado.dart';
import 'package:avatcado/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test('omitted and explicit flags survive every VAT method', () async {
    for (final cache in [null, true, false]) {
      for (final fallback in [null, true, false]) {
        final sent = <http.Request>[];
        final mock = MockClient((request) async {
          sent.add(request);
          return MockTransport.failure(429, 'quota_exceeded');
        });
        final api = Avatcado(apiKey: 'avat_test_sdk_fixture', httpClient: mock);
        const requester = 'NL111111111B01';
        const number = 'DE +&=';
        final options = {
          'requester_vat_number': requester,
          'cache': ?cache,
          'fallback': ?fallback,
        };
        try {
          for (final request in [
            () => api.vat.validate(
              number,
              requesterVatNumber: requester,
              cache: cache,
              fallback: fallback,
            ),
            () => api.vat.validateBatch(
              [number],
              requesterVatNumber: requester,
              cache: cache,
              fallback: fallback,
            ),
            () => api.vat.submit(
              number,
              requesterVatNumber: requester,
              cache: cache,
              fallback: fallback,
            ),
            () => api.vat.submitBatch(
              [number],
              requesterVatNumber: requester,
              cache: cache,
              fallback: fallback,
            ),
          ]) {
            await expectLater(request(), throwsA(isA<AvatcadoException>()));
          }
          final suffix = options.entries
              .map((e) => '&${e.key}=${e.value}')
              .join();
          expect(
            sent.first.url.toString(),
            'https://api.avatcado.com/v1/validate?vat_number=DE%20%2B%26%3D$suffix',
          );
          for (final req in sent.skip(1)) {
            expect(jsonDecode(req.body), {
              if (req.url.path.endsWith('/batch'))
                'vat_numbers': [number]
              else
                'vat_number': number,
              ...options,
            });
          }
          expect(sent, hasLength(4));
        } finally {
          api.close();
          mock.close();
        }
      }
    }
  });
}
