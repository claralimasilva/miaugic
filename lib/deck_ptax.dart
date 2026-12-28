import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// Banco Central do Brasil, SGS série 1 (PTAX venda, BRL/USD).
// https://dadosabertos.bcb.gov.br/dataset/1-taxa-de-cambio---livre---dolar-americano-venda---diario
final deckPtaxUrl = Uri.https(
  'api.bcb.gov.br',
  '/dados/serie/bcdata.sgs.1/dados/ultimos/1',
  {'formato': 'json'},
);

String _day(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

DateTime? _quoteDate(String raw) {
  final match = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(raw);
  if (match == null) return null;
  final year = int.parse(match.group(3)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(1)!);
  final value = DateTime.utc(year, month, day);
  return value.year == year && value.month == month && value.day == day
      ? value
      : null;
}

/// Fixed-point BRL per USD (units of 0.0001). No floating point budget drift.
int? parseDeckExchangeRate(String raw) {
  final match = RegExp(r'^(\d{1,4})(?:[.,](\d{1,4}))?$').firstMatch(raw.trim());
  if (match == null) return null;
  final value =
      int.parse(match.group(1)!) * 10000 +
      int.parse((match.group(2) ?? '').padRight(4, '0'));
  return value >= 1000 && value <= 10000000 ? value : null;
}

int brlBudgetToUsdCents(int brlCents, int rate) => brlCents * 10000 ~/ rate;

String formatDeckRate(int units) {
  final fraction = (units % 10000).toString().padLeft(4, '0');
  return '${units ~/ 10000},$fraction';
}

class DeckPtaxQuote {
  const DeckPtaxQuote(this.rate, this.date, this.fetchedDay);
  final int rate;
  final String date, fetchedDay;

  bool isCurrent(DateTime now) => fetchedDay == _day(now);

  static DeckPtaxQuote? parse(Object? data, DateTime now) {
    if (data is! List || data.length != 1 || data.first is! Map) return null;
    final value = data.first as Map;
    final rateRaw = value['valor'];
    final dateRaw = value['data'];
    if (rateRaw is! String || dateRaw is! String) return null;
    final rate = parseDeckExchangeRate(rateRaw);
    final date = _quoteDate(dateRaw);
    final today = DateTime.utc(now.year, now.month, now.day);
    if (rate == null ||
        date == null ||
        date.isAfter(today) ||
        today.difference(date).inDays > 30) {
      return null;
    }
    return DeckPtaxQuote(rate, dateRaw, _day(now));
  }

  Map<String, Object> toJson() => {
    'valor': formatDeckRate(rate),
    'data': date,
    'fetchedDay': fetchedDay,
  };

  static DeckPtaxQuote? fromCache(Object? value, DateTime now) {
    if (value is! Map || value['fetchedDay'] != _day(now)) return null;
    return parse([value], now);
  }
}

class DeckPtaxRate {
  DeckPtaxRate({
    Future<http.Response> Function(Uri)? request,
    DateTime Function()? now,
  }) : _request = request ?? _network,
       _now = now ?? DateTime.now;
  static final shared = DeckPtaxRate();
  static const storageKey = 'miaugic.deck_ptax.v1';
  final Future<http.Response> Function(Uri) _request;
  final DateTime Function() _now;
  Future<DeckPtaxQuote?>? _pending;

  Future<DeckPtaxQuote?> refresh() {
    final existing = _pending;
    if (existing != null) return existing;
    final future = _refresh();
    _pending = future;
    return future.whenComplete(() {
      if (identical(_pending, future)) _pending = null;
    });
  }

  Future<DeckPtaxQuote?> _refresh() async {
    try {
      final now = _now();
      final day = _day(now);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      final Object? saved = raw != null && raw.length <= 1024
          ? jsonDecode(raw)
          : null;
      if (saved is Map && saved['attemptedDay'] == day) {
        return DeckPtaxQuote.fromCache(saved['quote'], now);
      }
      // Reserve today's attempt before any network activity, even on failure.
      final attempted = await prefs.setString(
        storageKey,
        jsonEncode({'attemptedDay': day}),
      );
      if (!attempted) return null;
      final response = await _request(deckPtaxUrl)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200 || response.bodyBytes.length > 4096) {
        return null;
      }
      if (_day(_now()) != day) return null;
      final quote = DeckPtaxQuote.parse(
        jsonDecode(utf8.decode(response.bodyBytes)),
        now,
      );
      if (quote == null) return null;
      await prefs.setString(
        storageKey,
        jsonEncode({'attemptedDay': day, 'quote': quote.toJson()}),
      );
      return quote;
    } catch (_) {
      return null;
    }
  }

  static Future<http.Response> _network(Uri uri) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      final stream = await client
          .send(request)
          .timeout(const Duration(seconds: 12));
      if (stream.statusCode != 200 || (stream.contentLength ?? 0) > 4096) {
        return http.Response('', stream.statusCode);
      }
      final bytes = <int>[];
      await for (final chunk in stream.stream.timeout(
        const Duration(seconds: 12),
      )) {
        if (bytes.length + chunk.length > 4096) {
          throw const FormatException('PTAX muito grande');
        }
        bytes.addAll(chunk);
      }
      return http.Response.bytes(
        bytes,
        stream.statusCode,
        headers: stream.headers,
      );
    } finally {
      client.close();
    }
  }
}
