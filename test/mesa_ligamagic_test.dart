import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_ligamagic.dart';

void main() {
  test('builds official link with the canonical card name', () {
    final url = ligaMagicCardUrl('Fire // Ice');
    expect(url.host, 'www.ligamagic.com.br');
    expect(url.queryParameters, {'view': 'cards/card', 'card': 'Fire // Ice'});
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
}
