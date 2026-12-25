import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/cards_inline_guide.dart';
import 'package:miaugic/price_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

const scopeA =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const scopeB =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
bool allowed() => true;

PriceSample sample(
  int cents,
  int day, {
  String finish = 'Normal',
  String? language = 'en',
}) => PriceSample(
  source: PriceSource.ligaMagic,
  finish: finish,
  cents: cents,
  observedAt: DateTime.utc(2026, 1, day),
  editionCode: 'LEA',
  editionNumber: '161',
  editionName: 'Alpha',
  language: language,
);

Future<List<PriceSample>?> record(String name, Iterable<PriceSample> samples) =>
    PriceHistory.record(scopeA, name, samples, stillAllowed: allowed);
Future<List<PriceSample>> load(String name) =>
    PriceHistory.load(scopeA, name, stillAllowed: allowed);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('records, deduplicates and reloads samples per card', () async {
    await record('Lightning Bolt', [sample(1000, 1)]);
    await record('Lightning Bolt', [sample(1000, 1), sample(900, 2)]);
    final list = await load('Lightning Bolt');
    expect(list.map((s) => s.cents), [1000, 900]);
    expect(await load('Other'), isEmpty);
  });

  test('keeps a bounded series per printing', () async {
    for (var i = 1; i <= 28; i++) {
      await record('A', [
        sample(100 + i, i),
        sample(200 + i, i, finish: 'Foil'),
      ]);
    }
    await record('A', [
      for (var i = 0; i < 40; i++)
        PriceSample(
          source: PriceSource.ligaMagic,
          finish: 'Normal',
          cents: 50 + i,
          observedAt: DateTime.utc(2027, 1, 1, i),
          editionCode: 'LEA',
          editionNumber: '161',
          language: 'en',
        ),
    ]);
    final list = await load('A');
    expect(list.where((s) => s.finish == 'Foil'), hasLength(28));
    expect(list.where((s) => s.finish == 'Normal'), hasLength(60));
  });

  test('ignores corrupt storage', () async {
    final key = PriceHistory.keyFor(scopeA);
    SharedPreferences.setMockInitialValues({key: '{bad'});
    expect(await load('A'), isEmpty);
    expect(await record('A', [sample(123, 1)]), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key), '{bad');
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
    expect(samples.single.language, isNull);
    expect(samples.single.comparable, isFalse);
  });

  test(
    'concurrent recordings keep both cards and deduplicate a cached quote',
    () async {
      await Future.wait([
        record('A', [sample(100, 1)]),
        record('B', [sample(200, 1)]),
        record('A', [sample(100, 1)]),
      ]);
      expect((await load('A')).map((s) => s.cents), [100]);
      expect((await load('B')).map((s) => s.cents), [200]);
    },
  );

  test('scope isolation, revocation and legacy data are fail closed', () async {
    const v1 = 'miaugic.prices.history.v1';
    const legacy = '{"unknown-owner":[]}';
    SharedPreferences.setMockInitialValues({v1: legacy});
    await record('A', [sample(100, 1)]);
    expect(
      await PriceHistory.load(scopeB, 'A', stillAllowed: allowed),
      isEmpty,
    );
    expect(
      await PriceHistory.load(scopeA, 'A', stillAllowed: () => false),
      isEmpty,
    );
    var valid = true;
    final pending = PriceHistory.record(scopeB, 'A', [
      sample(200, 1),
    ], stillAllowed: () => valid);
    valid = false;
    expect(await pending, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(PriceHistory.keyFor(scopeB)), isFalse);
    expect(prefs.getString(v1), legacy);
    expect((await load('A')).single.cents, 100);
  });

  test(
    'over-limit existing history stays intact instead of being replaced',
    () async {
      final key = PriceHistory.keyFor(scopeA);
      final oversized = List.filled(PriceHistory.maxBytes + 1, 'x').join();
      SharedPreferences.setMockInitialValues({key: oversized});
      expect(await record('A', [sample(100, 1)]), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(key), oversized);
    },
  );

  test(
    'known languages, editions and unknown language are separate buckets',
    () async {
      await record('A', [
        sample(100, 1, language: 'en'),
        sample(200, 1, language: 'pt'),
        sample(300, 1, language: null),
        PriceSample(
          source: PriceSource.ligaMagic,
          finish: 'Normal',
          cents: 400,
          observedAt: DateTime.utc(2026, 1, 1),
          editionCode: 'LEB',
          editionNumber: '161',
          language: 'en',
        ),
        PriceSample(
          source: PriceSource.mypCards,
          finish: 'Normal',
          cents: 500,
          observedAt: DateTime.utc(2026, 1, 1),
          editionCode: 'LEA',
          editionNumber: '161',
          language: 'en',
        ),
      ]);
      final samples = await load('A');
      expect(samples.map((s) => s.seriesKey).toSet(), hasLength(5));
      expect(
        samples.singleWhere((s) => s.language == null).comparable,
        isFalse,
      );
    },
  );

  testWidgets('unknown language shows a reference but never a trend', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PriceHistorySection(
            catalogName: 'A',
            samples: [
              sample(100, 1, language: null),
              sample(200, 2, language: null),
            ],
            open: (_) async => true,
          ),
        ),
      ),
    );
    expect(find.textContaining('Idioma: não informado'), findsOneWidget);
    expect(find.textContaining('Sem tendência comparável'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is PriceSparkline,
      ),
      findsNothing,
    );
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
