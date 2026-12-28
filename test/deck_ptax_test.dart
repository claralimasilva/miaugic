import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miaugic/deck_ptax.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('PTAX fixed-point conversion and validation', () {
    final now = DateTime(2026, 12, 27);
    final quote = DeckPtaxQuote.parse([
      {'data': '24/12/2026', 'valor': '5.1234'},
    ], now)!;
    expect(quote.rate, 51234);
    expect(quote.date, '24/12/2026');
    expect(brlBudgetToUsdCents(512, quote.rate), 99);
    expect(brlBudgetToUsdCents(513, quote.rate), 100);
    expect(parseDeckExchangeRate('5,1234'), 51234);
    expect(parseDeckExchangeRate('0'), isNull);
    expect(
      DeckPtaxQuote.parse([
        {'data': '28/12/2026', 'valor': '5.1234'},
      ], now),
      isNull,
    );
    expect(
      DeckPtaxQuote.parse([
        {'data': '24/10/2026', 'valor': '5.1234'},
      ], now),
      isNull,
    );
    expect(
      DeckPtaxQuote.parse([
        {'data': '30/02/2026', 'valor': '5.1234'},
      ], now),
      isNull,
    );
    expect(
      DeckPtaxQuote.parse([
        {'data': '24/12/2026', 'valor': '0'},
      ], now),
      isNull,
    );
  });

  test(
    'one daily fixed endpoint, reuse successful quote across instances',
    () async {
      var now = DateTime(2026, 12, 27);
      var requests = 0;
      Future<http.Response> get(Uri uri) async {
        expect(
          uri.toString(),
          'https://api.bcb.gov.br/dados/serie/bcdata.sgs.1/dados/ultimos/1?formato=json',
        );
        requests++;
        return http.Response(
          jsonEncode([
            {'data': '24/12/2026', 'valor': '5.1234'},
          ]),
          200,
        );
      }

      final client = DeckPtaxRate(now: () => now, request: get);
      final both = await Future.wait([client.refresh(), client.refresh()]);
      expect(both.map((q) => q?.rate), [51234, 51234]);
      expect(requests, 1);
      expect(
        (await DeckPtaxRate(now: () => now, request: get).refresh())?.rate,
        51234,
      );
      expect(requests, 1);
      now = DateTime(2026, 12, 28);
      expect((await client.refresh())?.rate, 51234);
      expect(requests, 2);
    },
  );

  test(
    'malformed or failed quote is not silently substituted; no repeat today',
    () async {
      var requests = 0;
      final now = DateTime(2026, 12, 27);
      Future<http.Response> get(Uri uri) async {
        requests++;
        return http.Response('invalid', 200);
      }

      final client = DeckPtaxRate(now: () => now, request: get);
      expect(await client.refresh(), isNull);
      expect(
        await DeckPtaxRate(now: () => now, request: get).refresh(),
        isNull,
      );
      expect(requests, 1);
    },
  );
}
