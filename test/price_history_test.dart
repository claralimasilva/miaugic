import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/cards_inline_guide.dart';
import 'package:miaugic/price_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

PriceSample sample(int cents, int day, {String finish = 'Normal'}) =>
    PriceSample(
      source: PriceSource.ligaMagic,
      finish: finish,
      cents: cents,
      observedAt: DateTime.utc(2026, 1, day),
      editionCode: 'LEA',
      editionNumber: '161',
      editionName: 'Alpha',
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('records, deduplicates and reloads samples per card', () async {
    await PriceHistory.record('Lightning Bolt', [sample(1000, 1)]);
    await PriceHistory.record('Lightning Bolt', [
      sample(1000, 1),
      sample(900, 2),
    ]);
    final list = await PriceHistory.load('Lightning Bolt');
    expect(list.map((s) => s.cents), [1000, 900]);
    expect(await PriceHistory.load('Other'), isEmpty);
  });

  test('keeps a bounded series per printing', () async {
    for (var i = 1; i <= 28; i++) {
      await PriceHistory.record('A', [
        sample(100 + i, i),
        sample(200 + i, i, finish: 'Foil'),
      ]);
    }
    await PriceHistory.record('A', [
      for (var i = 0; i < 40; i++)
        PriceSample(
          source: PriceSource.ligaMagic,
          finish: 'Normal',
          cents: 50 + i,
          observedAt: DateTime.utc(2027, 1, 1, i),
          editionCode: 'LEA',
          editionNumber: '161',
        ),
    ]);
    final list = await PriceHistory.load('A');
    expect(list.where((s) => s.finish == 'Foil'), hasLength(28));
    expect(list.where((s) => s.finish == 'Normal'), hasLength(60));
  });

  test('ignores corrupt storage', () async {
    SharedPreferences.setMockInitialValues({PriceHistory.storageKey: '{bad'});
    expect(await PriceHistory.load('A'), isEmpty);
  });

  test('guide price yields only real finishes with edition', () {
    final guide = CardsGuidePrice.parse({
      'schema': 3,
      'mode': 'cheapest_edition',
      'name': 'Bolt',
      'currency': 'BRL',
      'observedAt': '2026-01-01T00:00:00Z',
      'stale': false,
      'prices': {
        'normal': {
          'priceCents': 1234,
          'edition': {'code': 'LEA', 'number': '161', 'name': 'Alpha'},
        },
        'foil': {'priceCents': null, 'edition': null},
      },
    }, 'Bolt');
    final samples = PriceHistory.fromGuide(guide);
    expect(samples, hasLength(1));
    expect(samples.single.finish, 'Normal');
    expect(samples.single.editionCode, 'LEA');
  });

  testWidgets('shows empty state and per-source samples with links', (t) async {
    final opened = <Uri>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PriceHistorySection(
            catalogName: 'Lightning Bolt',
            samples: [sample(1000, 1), sample(900, 2)],
            open: (u) async {
              opened.add(u);
              return true;
            },
          ),
        ),
      ),
    );
    expect(find.textContaining('R\$ 9,00'), findsOneWidget);
    expect(find.textContaining('Alpha (LEA) nº 161'), findsOneWidget);
    expect(find.textContaining('2 amostras'), findsOneWidget);
    expect(find.text('Sem histórico local desta fonte.'), findsOneWidget);
    await t.tap(find.text('Abrir fonte').first);
    expect(opened.single.host, contains('ligamagic'));
  });
}
