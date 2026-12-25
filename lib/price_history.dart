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
  });

  final PriceSource source;
  final String finish; // 'Normal' | 'Foil'
  final int cents;
  final DateTime observedAt;
  final String? editionCode, editionNumber, editionName;

  /// One series per source, finish and printing; never mixes editions.
  String get seriesKey => '${source.token}|$finish|$editionCode|$editionNumber';

  Map<String, Object?> toJson() => {
    's': source.token,
    'f': finish,
    'c': cents,
    't': observedAt.toUtc().toIso8601String(),
    'ec': editionCode,
    'en': editionNumber,
    'ed': editionName,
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
        (finish != 'Normal' && finish != 'Foil')) {
      return null;
    }
    String? text(Object? x) => x is String && x.length <= 120 ? x : null;
    return PriceSample(
      source: source,
      finish: finish as String,
      cents: cents,
      observedAt: at,
      editionCode: text(v['ec']),
      editionNumber: text(v['en']),
      editionName: text(v['ed']),
    );
  }
}

/// Local-only history, stored per card (catalog name).
class PriceHistory {
  static const storageKey = 'miaugic.prices.history.v1';
  static const perSeries = 60;
  static const maxCards = 300;

  static Future<Map<String, List<PriceSample>>> _all() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    final out = <String, List<PriceSample>>{};
    if (raw == null || raw.length > 2000000) return out;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final e in decoded.entries) {
          if (e.key is! String || e.value is! List) continue;
          out[e.key as String] = [
            for (final s in e.value as List)
              if (PriceSample.fromJson(s) case final p?) p,
          ];
        }
      }
    } on FormatException {
      return {};
    }
    return out;
  }

  static Future<List<PriceSample>> load(String catalogName) async =>
      (await _all())[catalogName] ?? const [];

  /// Appends only genuinely new observations (same instant is deduplicated).
  static Future<void> record(
    String catalogName,
    Iterable<PriceSample> samples,
  ) async {
    if (samples.isEmpty) return;
    final all = await _all();
    final list = [...?all.remove(catalogName)];
    for (final s in samples) {
      final dup = list.any(
        (o) =>
            o.seriesKey == s.seriesKey &&
            o.observedAt.isAtSameMomentAs(s.observedAt),
      );
      if (!dup) list.add(s);
    }
    final byKey = <String, List<PriceSample>>{};
    for (final s in list) {
      byKey.putIfAbsent(s.seriesKey, () => []).add(s);
    }
    final kept = <PriceSample>[];
    for (final series in byKey.values) {
      series.sort((a, b) => a.observedAt.compareTo(b.observedAt));
      kept.addAll(series.length > perSeries ? series.sublist(series.length - perSeries) : series);
    }
    all[catalogName] = kept; // most recent card goes last
    while (all.length > maxCards) {
      all.remove(all.keys.first);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      storageKey,
      jsonEncode({
        for (final e in all.entries)
          e.key: [for (final s in e.value) s.toJson()],
      }),
    );
  }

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
    for (final s in samples.where((s) => s.source == source)) {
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
    final label =
        '${last.finish} · ${formatBrl(last.cents)} · $edition · $date · '
        '${list.length} ${list.length == 1 ? 'amostra' : 'amostras'}';
    return Semantics(
      label: 'Histórico ${last.source.label}: $label',
      child: Row(
        children: [
          Expanded(child: Text(label, style: s)),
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
