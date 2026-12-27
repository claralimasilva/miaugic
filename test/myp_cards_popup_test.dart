import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:miaugic/myp_cards_popup.dart';

MesaCardArt _card(String name, String source) => MesaCardArt.fromJson({
  'name': name,
  'artist': 'Fixture',
  'image': 'https://cards.scryfall.io/art_crop/front/a/b/ab000000-0000-0000-0000-000000000001.jpg',
  'source': source,
})!;

void main() {
  test('accepts only official MYP Magic product URLs or bounded IDs', () {
    expect(MypCardProduct.parse('273501')?.id, '273501');
    expect(
      MypCardProduct.parse(
        'https://mypcards.com/magic/produto/273501/tidus-yunas-guardian',
      )?.id,
      '273501',
    );
    expect(
      MypCardProduct.parse(
        'https://mypcards.com/outros/produto/320027/nekusar-o-arrasador-de-mentes',
      )?.id,
      '320027',
    );
    for (final input in [
      '0',
      '99999999999',
      'http://mypcards.com/magic/produto/273501/tidus',
      'https://mypcards.com.evil.example/magic/produto/273501/tidus',
      'https://mypcards.com@evil.example/magic/produto/273501/tidus',
      'https://mypcards.com/magic/produto/273501/tidus?next=example',
      'https://mypcards.com/pokemon/produto/273501/tidus',
      'https://mypcards.com:443/outros/produto/320027/carta',
      'https://mypcards.com/outros/produto/320027/carta#fragment',
      'https://mypcards.com/outros/produto/320027/%2e%2e',
      'https://mypcards.com/outros/produto/320027/carta?next=example',
      '<script>alert(1)</script>',
    ]) {
      expect(MypCardProduct.parse(input), isNull, reason: input);
    }
  });

  testWidgets('unknown prints require explicit product and keep attribution', (
    tester,
  ) async {
    final card = _card(
      'Raio',
      'https://scryfall.com/card/m10/146/lightning-bolt',
    );
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMypCardsPopup(
                context,
                card: card,
                open: (url) async {
                  opened.add(url);
                  return true;
                },
                widgetBuilder: (_, id) => Text('Widget $id'),
              ),
              child: const Text('Abrir preços'),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('Abrir preços'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('Widget 2'), findsNothing);
    final input = find.byKey(const ValueKey('miaugic-myp-product'));
    await tester.enterText(
      input,
      'https://example.net/magic/produto/273501/tidus',
    );
    await tester.tap(find.text('Mostrar widget'));
    await tester.pumpAndSettle();
    expect(find.text('Use um link de produto do MYP Cards.'), findsOneWidget);
    await tester.enterText(
      input,
      'https://mypcards.com/magic/produto/273501/tidus-yunas-guardian',
    );
    await tester.tap(find.text('Mostrar widget'));
    await tester.pumpAndSettle();
    expect(find.text('Widget 273501'), findsOneWidget);
    expect(
      find.text('Edição informada por você; confira a carta no MYP Cards.'),
      findsOneWidget,
    );
    expect(opened, isEmpty);
    final attribution = find.text('Fonte: MYP Cards');
    await Scrollable.ensureVisible(tester.element(attribution), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(attribution.hitTestable());
    await tester.pumpAndSettle();
    expect(opened.single, Uri.parse('https://mypcards.com/'));
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('confirmed exact FIC printing loads without manual input', (
    tester,
  ) async {
    final card = _card(
      "Tidus, Yuna's Guardian",
      'https://scryfall.com/card/fic/5/tidus-yunas-guardian',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMypCardsPopup(
                context,
                card: card,
                open: (_) async => true,
                widgetBuilder: (_, id) => Text('Widget $id'),
              ),
              child: const Text('Abrir preços'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir preços'));
    await tester.pumpAndSettle();
    expect(find.text('Widget 273501'), findsOneWidget);
    expect(find.byKey(const ValueKey('miaugic-myp-product')), findsNothing);
    expect(find.textContaining('Edição informada por você'), findsNothing);
  });
}
