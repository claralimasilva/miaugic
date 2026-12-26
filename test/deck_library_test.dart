import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/decks_page.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, String> cardJson({String set = 'abc'}) => {
  'name': 'Carta de teste',
  'artist': 'Artista sintético',
  'typeLine': 'Legendary Creature — Cat',
  'oracleId': 'ab000000-0000-0000-0000-000000000001',
  'image': 'https://cards.scryfall.io/art_crop/front/a/b/ab000000-0000-0000-0000-000000000001.jpg',
  'source': 'https://scryfall.com/card/$set/1/carta',
};
MesaCardArt sample({String set = 'abc'}) =>
    MesaCardArt.fromJson(cardJson(set: set))!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('stable UUID and revisions; card quantities and commander round trip', () async {
    final start = LocalDeck.create('Meu deck');
    final first = sample();
    var deck = start.changeCard(first, 1)
        .changeCard(sample(set: 'xyz'), 1);
    expect(deck.count, 2);
    expect(deck.cards.single.card.source, first.source);
    deck = deck.chooseCommander(deck.cards.single.id).rename('Novo nome');
    expect(deck.id, start.id);
    expect(deck.revision, 5);
    await DeckLibrary.save([deck]);
    final restored = (await DeckLibrary.load()).single;
    expect(restored.id, start.id);
    expect(restored.name, 'Novo nome');
    expect(restored.commander?.quantity, 2);
    expect(restored.cards.single.id, deck.cards.single.id);
    expect(restored.revision, 5);
    final removed = restored.changeCard(first, -1).changeCard(first, -1);
    expect(removed.commander, isNull);
    expect(removed.count, 0);
  });

  test('invalid schema fails without changing persistent data', () async {
    const raw = '{"schema":2,"decks":[]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(DeckLibrary.storageKey, raw);
    await expectLater(DeckLibrary.load(), throwsFormatException);
    expect(prefs.getString(DeckLibrary.storageKey), raw);
    final deck = LocalDeck.create('Um');
    expect(() => DeckLibrary.decode(DeckLibrary.encode([deck, deck])),
      throwsFormatException);
  });

  testWidgets('create deck and choose a searched card at phone width', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var calls = 0;
    final search = MesaArtSearch(get: (_, _) async {
      calls++;
      return http.Response(jsonEncode({
        'object': 'list',
        'data': [
          {
            'name': 'Carta de teste',
            'artist': 'Artista sintético',
            'lang': 'en',
            'type_line': 'Legendary Creature — Cat',
            'oracle_id': 'ab000000-0000-0000-0000-000000000001',
            'scryfall_uri': cardJson()['source'],
            'image_uris': {'art_crop': cardJson()['image']},
          },
        ],
      }), 200);
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MiaugicDecksPage(search: search))));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('Novo deck'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Deck da Nana');
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Adicionar carta'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Carta de teste');
    await tester.tap(find.text('Pesquisar'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.tap(find.text('Carta de teste'));
    await tester.pumpAndSettle();
    expect(find.text('Criaturas (1)'), findsOneWidget);
    await tester.ensureVisible(find.text('Definir comandante'));
    await tester.tap(find.text('Definir comandante'));
    await tester.pumpAndSettle();
    expect(find.text('Comandante'), findsOneWidget);
    expect(find.text('1 carta · rascunho local'), findsOneWidget);
    expect((await DeckLibrary.load()).single.commander?.card.name, 'Carta de teste');
    await tester.ensureVisible(find.text('Meus decks'));
    await tester.tap(find.text('Meus decks'));
    await tester.pumpAndSettle();
    expect(find.text('Deck da Nana'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
