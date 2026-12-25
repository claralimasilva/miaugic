import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cards_inline_guide.dart';
import 'mesa_ligamagic.dart';

/// Price sources. Only samples the app already fetched are ever recorded.
enum PriceSource {
  ligaMagic('LigaMagic/ReefAPI', 'ligamagic'),
  mypCards('MYP Cards', 'myp');

  const PriceSource(this.label, this.token);
  final String label, token;

  /// Official page of the source for the card (no scraping, just a link).
  Uri link(String catalogName) => switch (this) {
    ligaMagic => ligaMagicCardUrl(catalogName),
    mypCards => Uri.https('mypcards.com', '/'),
  };
}

class PriceSample {
  const PriceSample({
    required this.source,
    required this.finish,
    required this.cents,
    required this.observedAt,
    this.editionCode,
    this.editionNumber,
    this.editionName,
    this.language,
  });

  final PriceSource source;
  final String finish; // 'Normal' | 'Foil'
  final int cents;
  final DateTime observedAt;
  final String? editionCode, editionNumber, editionName, language;

  /// Unknown edition/language is a storage bucket, not a comparable series.
  /// The guide V3 currently does not report language.
  bool get comparable =>
      editionCode != null &&
      editionNumber != null &&
      language != null &&
      language != 'und';
  String get seriesKey => jsonEncode([
    source.token,
    finish,
    editionCode,
    editionNumber,
    language,
  ]);

  Map<String, Object?> toJson() => {
    's': source.token,
    'f': finish,
    'c': cents,
    't': observedAt.toUtc().toIso8601String(),
    'ec': editionCode,
    'en': editionNumber,
    'ed': editionName,
    'l': language,
  };

  static PriceSample? fromJson(Object? v) {
    if (v is! Map) return null;
    final source = PriceSource.values
        .where((s) => s.token == v['s'])
        .firstOrNull;
    final at = v['t'] is String ? DateTime.tryParse(v['t'] as String) : null;
    final cents = v['c'];
    final finish = v['f'];
    if (source == null ||
        at == null ||
        cents is! int ||
        cents <= 0 ||
        cents > 100000000 ||
        (finish != 'Normal' && finish != 'Foil')) {
      return null;
    }
    String? text(Object? x) =>
        x is String && x.trim().isNotEmpty && x.length <= 120 ? x : null;
    final lang = text(v['l']);
    if (v['l'] != null &&
        (lang == null ||
            !RegExp(r'^[a-z]{2,3}(?:-[a-z0-9]{2,8})?$').hasMatch(lang))) {
      return null;
    }
    final code = text(v['ec']);
    final number = text(v['en']);
    final name = text(v['ed']);
    if ((v['ec'] != null &&
            (code == null || !RegExp(r'^[A-Z0-9]{2,12}$').hasMatch(code))) ||
        (v['en'] != null &&
            (number == null ||
                !RegExp(r'^[0-9][0-9A-Z-]{0,15}$').hasMatch(number))) ||
        (v['ed'] != null &&
            (name == null ||
                RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]')
                    .hasMatch(name)))) {
      return null;
    }
    return PriceSample(
      source: source,
      finish: finish as String,
      cents: cents,
      observedAt: at,
      editionCode: code,
      editionNumber: number,
      editionName: name,
      language: lang,
    );
  }
}

/// Local-only history, isolated by a verified account/project hash.
/// The old unscoped V1 payload is deliberately left untouched.
class PriceHistory {
  static const storageKey = 'miaugic.prices.history.v2';
  static const perSeries = 60;
  static const maxCards = 300;
  static const maxSeriesPerCard = 40;
  static const maxScopeFiles = 16;
  static const maxBytes = 2000000;
  static Future<void> _queue = Future<void>.value();

  static bool validScope(String scope) =>
      RegExp(r'^[a-f0-9]{64}$').hasMatch(scope);
  static String keyFor(String scope) => '$storageKey.$scope';

  static Future<T> _serialized<T>(Future<T> Function() work) {
    final next = _queue.then((_) => work());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// Null means malformed/over-limit/unavailable: never overwrite it.
  static Map<String, List<PriceSample>>? _decode(String? raw) {
    final out = <String, List<PriceSample>>{};
    if (raw == null) return out;
    if (raw.length > maxBytes || utf8.encode(raw).length > maxBytes) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded.length > maxCards) return null;
      for (final e in decoded.entries) {
        if (e.key is! String ||
            (e.key as String).isEmpty ||
            (e.key as String).length > 200 ||
            e.value is! List ||
            (e.value as List).length > perSeries * maxSeriesPerCard) {
          return null;
        }
        final samples = <PriceSample>[];
        for (final s in e.value as List) {
          final sample = PriceSample.fromJson(s);
          if (sample == null) return null;
          samples.add(sample);
        }
        final series = samples.map((p) => p.seriesKey).toSet();
        if (series.length > maxSeriesPerCard) return null;
        out[e.key as String] = compact(samples);
      }
    } on FormatException {
      return null;
    }
    return out;
  }

  /// Same identity and timestamp means the same cached observation.
  /// Bounding each series here is shared by persistence and UI projection.
  static List<PriceSample> compact(Iterable<PriceSample> samples) {
    final byKey = <String, Map<int, PriceSample>>{};
    for (final s in samples) {
      byKey
          .putIfAbsent(s.seriesKey, () => {})
          .putIfAbsent(s.observedAt.microsecondsSinceEpoch, () => s);
    }
    final kept = <PriceSample>[];
    for (final bucket in byKey.values) {
      final series = bucket.values.toList()
        ..sort((a, b) => a.observedAt.compareTo(b.observedAt));
      kept.addAll(
        series.length > perSeries
            ? series.sublist(series.length - perSeries)
            : series,
      );
    }
    return kept;
  }

  /// Even on a cache hit the caller's authorization must still be current.
  static Future<List<PriceSample>> load(
    String scope,
    String catalogName, {
    required bool Function() stillAllowed,
  }) => _serialized<List<PriceSample>>(() async {
    if (!validScope(scope) || !stillAllowed()) return const [];
    final prefs = await SharedPreferences.getInstance();
    if (!stillAllowed()) return const [];
    await prefs.reload();
    if (!stillAllowed()) return const [];
    return _decode(prefs.getString(keyFor(scope)))?[catalogName] ?? const [];
  });

  /// Returns the authoritative bounded local list, or null when storage or
  /// authorization is unavailable. Do not evict other cards/accounts or
  /// discard malformed/oversized previous data to make room for a new sample.
  static Future<List<PriceSample>?> record(
    String scope,
    String catalogName,
    Iterable<PriceSample> samples, {
    required bool Function() stillAllowed,
  }) => _serialized<List<PriceSample>?>(() async {
    if (!validScope(scope) ||
        catalogName.isEmpty ||
        catalogName.length > 200 ||
        !stillAllowed() ||
        samples.isEmpty) {
      return null;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!stillAllowed()) return null;
    await prefs.reload();
    if (!stillAllowed()) return null;
    final key = keyFor(scope);
    final raw = prefs.getString(key);
    final all = _decode(raw);
    if (all == null) return null;
    if (raw == null &&
        prefs.getKeys().where((k) => k.startsWith('$storageKey.')).length >=
            maxScopeFiles) {
      return null;
    }
    final validated = <PriceSample>[];
    for (final sample in samples) {
      if (PriceSample.fromJson(sample.toJson()) == null) return null;
      validated.add(sample);
    }
    final kept = compact([...?all[catalogName], ...validated]);
    if (kept.map((s) => s.seriesKey).toSet().length > maxSeriesPerCard) {
      return null;
    }
    all[catalogName] = kept;
    if (all.length > maxCards) return null;
    final encoded = jsonEncode({
      for (final e in all.entries)
        e.key: [for (final s in e.value) s.toJson()],
    });
    if (utf8.encode(encoded).length > maxBytes || !stillAllowed()) {
      return null;
    }
    // The storage API cannot cancel a write once started. If access is
    // revoked during that await, the data stays in its owner-scoped key;
    // the final guard prevents publication and all later reads require access.
    if (encoded != raw && !await prefs.setString(key, encoded)) return null;
    return stillAllowed() ? kept : null;
  });

  /// Samples a successful LigaMagic/Reef query already produced.
  static List<PriceSample> fromGuide(CardsGuidePrice price) => [
    for (final (finish, side) in [
      ('Normal', price.normal),
      ('Foil', price.foil),
    ])
      if (side.cents case final cents?)
        PriceSample(
          source: PriceSource.ligaMagic,
          finish: finish,
          cents: cents,
          observedAt: price.observedAt.toUtc(),
          editionCode: side.code,
          editionNumber: side.number,
          editionName: side.name,
        ),
  ];
}

String formatBrl(int cents) =>
    'R\$ ${cents ~/ 100},${(cents % 100).toString().padLeft(2, '0')}';

/// Per-source prices with a discreet chart, or an empty state.
class PriceHistorySection extends StatelessWidget {
  const PriceHistorySection({
    super.key,
    required this.catalogName,
    required this.samples,
    required this.open,
  });

  final String catalogName;
  final List<PriceSample> samples;
  final Future<bool> Function(Uri) open;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final source in PriceSource.values)
          _source(context, source, style),
      ],
    );
  }

  Widget _source(BuildContext context, PriceSource source, TextStyle? style) {
    final series = <String, List<PriceSample>>{};
    for (final s in PriceHistory.compact(samples).where((s) => s.source == source)) {
      series.putIfAbsent(s.seriesKey, () => []).add(s);
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(source.label, style: style)),
              TextButton(
                onPressed: () => open(source.link(catalogName)),
                child: const Text('Abrir fonte'),
              ),
            ],
          ),
          if (series.isEmpty)
            Text('Sem histórico local desta fonte.', style: style)
          else
            for (final list in series.values) _series(context, list, style),
        ],
      ),
    );
  }

  Widget _series(BuildContext context, List<PriceSample> list, TextStyle? s) {
    list.sort((a, b) => a.observedAt.compareTo(b.observedAt));
    final last = list.last;
    final edition = [
      if (last.editionName != null) last.editionName,
      if (last.editionCode != null) '(${last.editionCode})',
      if (last.editionNumber != null) 'nº ${last.editionNumber}',
    ].join(' ');
    final date = MaterialLocalizations.of(context)
        .formatShortDate(last.observedAt.toLocal());
    final editionLabel = edition.isEmpty ? 'Edição não informada' : edition;
    final language = last.language == 'und' ? null : last.language;
    final label =
        '${last.finish} · ${formatBrl(last.cents)} · $editionLabel · $date · '
        'Idioma: ${language ?? 'não informado'} · '
        '${list.length} ${list.length == 1 ? 'amostra' : 'amostras'}';
    final description = last.comparable
        ? label
        : '$label\nSem tendência comparável para esta edição/idioma.';
    return Semantics(
      label: 'Histórico ${last.source.label}: $description',
      child: Row(
        children: [
          Expanded(child: Text(description, style: s)),
          if (last.comparable)
            SizedBox(
              width: 64,
              height: 20,
              child: CustomPaint(
                painter: PriceSparkline([
                  for (final p in list) p.cents,
                ], Theme.of(context).colorScheme.primary),
              ),
            ),
        ],
      ),
    );
  }
}

class PriceSparkline extends CustomPainter {
  PriceSparkline(this.values, this.color);
  final List<int> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final lo = values.reduce((a, b) => a < b ? a : b);
    final hi = values.reduce((a, b) => a > b ? a : b);
    final span = (hi - lo).toDouble();
    Offset at(int i) => Offset(
      values.length == 1
          ? size.width / 2
          : size.width * i / (values.length - 1),
      span == 0 ? size.height / 2 : size.height * (1 - (values[i] - lo) / span),
    );
    if (values.length == 1) {
      canvas.drawCircle(at(0), 2, paint..style = PaintingStyle.fill);
      return;
    }
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(PriceSparkline old) =>
      !listEquals(old.values, values) || old.color != color;
}
