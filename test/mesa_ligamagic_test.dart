import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_ligamagic.dart';

void main() {
  test('builds official link with the canonical card name', () {
    final url = ligaMagicCardUrl('Fire // Ice');
    expect(url.host, 'www.ligamagic.com.br');
    expect(url.queryParameters, {
      'view': 'cards/card',
      'show': '1',
      'card': 'Fire // Ice',
    });
  });

  testWidgets('requests an exact foil edition only after tap', (tester) async {
    final queries = <Map<String, String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: LigaMagicDialog(
          displayName: 'Raio',
          catalogName: 'Lightning Bolt',
          printing: Uri.parse(
            'https://scryfall.com/card/m11/149/lightning-bolt',
          ),
          lookup: (card) async {
            queries.add(card);
            return {
              'schema': 1,
              'currency': 'BRL',
              'priceCents': 1234,
              'observedAt': '2026-12-01T13:00:00Z',
            };
          },
          open: (_) async {},
        ),
      ),
    );
    expect(queries, isEmpty);
    await tester.tap(find.text('Foil'));
    await tester.pump();
    expect(queries, isEmpty);
    await tester.tap(find.text('Consultar preço'));
    await tester.pumpAndSettle();
    expect(queries.single, {
      'name': 'Lightning Bolt',
      'edition': 'm11',
      'collectorNumber': '149',
      'finish': 'foil',
    });
    expect(find.text('A partir de R\$ 12,34 · sem frete'), findsOneWidget);
    expect(find.text('Ver na LigaMagic'), findsOneWidget);
  });

  testWidgets('shows only the winning edition symbol beside guide price', (
    tester,
  ) async {
    final queries = <Map<String, String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: LigaMagicDialog(
          displayName: 'Raio',
          catalogName: 'Lightning Bolt',
          printing: Uri.parse(
            'https://scryfall.com/card/m11/149/lightning-bolt',
          ),
          cheapestEdition: true,
          setSymbol: (code) => Icon(Icons.star, key: ValueKey(code)),
          lookup: (query) async {
            queries.add(query);
            return {
              'schema': 2,
              'mode': 'cheapest_edition',
              'name': 'Lightning Bolt',
              'finish': 'foil',
              'currency': 'BRL',
              'priceCents': 750,
              'observedAt': '2026-12-01T13:00:00Z',
              'edition': {'code': 'TRC', 'number': '499', 'name': 'Fixture'},
            };
          },
          open: (_) async {},
        ),
      ),
    );
    await tester.tap(find.text('Foil'));
    await tester.pump();
    expect(queries, isEmpty);
    await tester.tap(find.text('Consultar preço'));
    await tester.pumpAndSettle();
    expect(queries.single, {
      'name': 'Lightning Bolt',
      'mode': 'cheapest_edition',
      'finish': 'foil',
    });
    expect(find.text('R\$ 7,50'), findsOneWidget);
    expect(find.byKey(const ValueKey('TRC')), findsOneWidget);
    expect(find.byTooltip('Fixture (TRC) · nº 499'), findsOneWidget);
    expect(find.text('Fixture'), findsNothing);
    expect(find.text('M11 · nº 149'), findsNothing);
  });

  for (final allowed in [true, false]) {
    testWidgets('pilot price controls require access: $allowed', (
      tester,
    ) async {
      var authChecks = 0;
      var quotes = 0;
      final links = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          home: LigaMagicDialog(
            displayName: 'Raio',
            catalogName: 'Lightning Bolt',
            printing: Uri.parse('https://scryfall.com/card/m11/149/bolt'),
            cheapestEdition: true,
            authorize: () async {
              authChecks++;
              return allowed;
            },
            lookup: (_) async {
              quotes++;
              return null;
            },
            open: (url) async {
              links.add(url);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(authChecks, 1);
      expect(quotes, 0);
      expect(
        find.text('Consultar preço'),
        allowed ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Preço indisponível no app.'),
        allowed ? findsNothing : findsOneWidget,
      );
      await tester.tap(find.text('Ver na LigaMagic'));
      expect(links.single.host, 'www.ligamagic.com.br');
      expect(links.single.queryParameters['show'], '1');
      expect(quotes, 0);
    });
  }

  testWidgets('old fallback quote shows a dated cache label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LigaMagicDialog(
          displayName: 'Raio',
          catalogName: 'Lightning Bolt',
          printing: Uri.parse('https://scryfall.com/card/m11/149/bolt'),
          cheapestEdition: true,
          setSymbol: (_) => const Icon(Icons.style_outlined),
          lookup: (_) async => {
            'schema': 2,
            'mode': 'cheapest_edition',
            'name': 'Lightning Bolt',
            'finish': 'normal',
            'currency': 'BRL',
            'priceCents': 750,
            'edition': {'code': 'ABC', 'number': '123', 'name': 'Fixture'},
            'observedAt': '2026-12-20T16:00:00Z',
            'stale': true,
          },
          open: (_) async {},
        ),
      ),
    );
    await tester.tap(find.text('Consultar preço'));
    await tester.pumpAndSettle();
    expect(find.text('R\$ 7,50'), findsOneWidget);
    final timestamp = tester.widget<Text>(
      find.textContaining('Referência anterior em cache'),
    );
    expect(timestamp.data, contains('2026'));
    expect(find.text('Fixture'), findsNothing);
    expect(find.textContaining('não confirma oferta ou frete'), findsOneWidget);
  });
}
