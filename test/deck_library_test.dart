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

class FakeDeckStorage implements DeckStorage {
  FakeDeckStorage(this.persisted);
  String? persisted;
  String? cache;
  bool fail = false;
  bool failReadback = false;
  int writes = 0;

  @override
  Future<String?> read() async {
    if (failReadback && writes > 0) throw StateError('read failed');
    return persisted; // Deliberately not the optimistic cache.
  }

  @override
  Future<bool> write(String raw) async {
    writes++;
    cache = raw;
    if (fail) return false;
    persisted = raw;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'stable UUID and revisions; card quantities and commander round trip',
    () async {
      final start = LocalDeck.create('Meu deck');
      final first = sample();
      var deck = start.changeCard(first, 1).changeCard(sample(set: 'xyz'), 1);
      expect(deck.count, 2);
      expect(deck.cards.single.card.source, first.source);
      deck = deck.chooseCommander(deck.cards.single.id).rename('Novo nome');
      expect(deck.id, start.id);
      expect(deck.revision, 5);
      await DeckLibrary.save([deck], expected: const []);
      final restored = (await DeckLibrary.load()).single;
      expect(restored.id, start.id);
      expect(restored.name, 'Novo nome');
      expect(restored.commander?.quantity, 2);
      expect(restored.cards.single.id, deck.cards.single.id);
      expect(restored.revision, 5);
      final removed = restored.changeCard(first, -1).changeCard(first, -1);
      expect(removed.commander, isNull);
      expect(removed.count, 0);
    },
  );

  test('invalid schema fails without changing persistent data', () async {
    const raw = '{"schema":2,"decks":[]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(DeckLibrary.storageKey, raw);
    await expectLater(DeckLibrary.load(), throwsFormatException);
    expect(prefs.getString(DeckLibrary.storageKey), raw);
    final deck = LocalDeck.create('Um');
    expect(
      () => DeckLibrary.decode(DeckLibrary.encode([deck, deck])),
      throwsFormatException,
    );
  });

  test('failed write is not confirmed from optimistic cache; reload restores actual storage', () async {
    final original = LocalDeck.create('Original');
    final storage = FakeDeckStorage(DeckLibrary.encode([original]));
    final altered = original.rename('Mudança');
    storage.fail = true;
    await expectLater(
      DeckLibrary.save([altered], expected: [original], storage: storage),
      throwsA(isA<DeckSaveUncertain>()),
    );
    expect(storage.cache, DeckLibrary.encode([altered]));
    expect((await DeckLibrary.load(storage: storage)).single.name, 'Original');

    storage.fail = false;
    storage.failReadback = true;
    // Model a write that reached disk but its readback was unavailable.
    storage.writes = 0;
    await expectLater(
      DeckLibrary.save([altered], expected: [original], storage: storage),
      throwsA(isA<DeckSaveUncertain>()),
    );
    storage.failReadback = false;
    expect((await DeckLibrary.load(storage: storage)).single.name, 'Mudança');
    final writes = storage.writes;
    await expectLater(
      DeckLibrary.save([original], expected: [original], storage: storage),
      throwsA(isA<DeckSaveUncertain>()),
    );
    expect(storage.writes, writes);
  });

  test('duplicate row identities and duplicate catalog keys are rejected', () {
    final deck = LocalDeck.create('Duplicados').changeCard(sample(), 1);
    final row = deck.cards.single;
    final alternate = cardJson(set: 'xyz')..remove('oracleId');
    for (final duplicate in [
      DeckCard(row.id, MesaCardArt.fromJson(alternate)!, 2),
      DeckCard(newDeckId(), row.card, 1),
    ]) {
      final invalid = LocalDeck(
        id: deck.id,
        name: deck.name,
        cards: [row, duplicate],
      );
      expect(
        () => DeckLibrary.decode(DeckLibrary.encode([invalid])),
        throwsFormatException,
      );
    }
  });

  test('printing fallback keeps full translated printing paths distinct', () {
    final en = cardJson()..remove('oracleId');
    final pt = {...en, 'source': 'https://scryfall.com/card/abc/1/pt/carta'};
    final first = MesaCardArt.fromJson(en)!;
    final second = MesaCardArt.fromJson(pt)!;
    expect(deckCatalogKey(first), isNot(deckCatalogKey(second)));
    expect(deckPrintingKey(second), 'printing:/card/abc/1/pt/carta');
    final deck = LocalDeck.create('Edições')
        .changeCard(first, 1)
        .changeCard(second, 1);
    expect(
      DeckLibrary.decode(DeckLibrary.encode([deck])).single.cards,
      hasLength(2),
    );
  });

  testWidgets('create deck and choose a searched card at phone width', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var calls = 0;
    final search = MesaArtSearch(
      get: (_, _) async {
        calls++;
        return http.Response(
          jsonEncode({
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
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MiaugicDecksPage(search: search)),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('Novo deck'));
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Salvar');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'Deck da Nana');
    // Text input schedules the dialog rebuild that enables Salvar.
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(save, findsNothing);
    expect(find.text('Deck da Nana'), findsOneWidget);
    expect((await DeckLibrary.load()).single.name, 'Deck da Nana');
    await tester.tap(find.text('Adicionar carta'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Carta de teste');
    await tester.tap(find.text('Pesquisar'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    // The query field also contains this name; select the actual result tile.
    final result = find.widgetWithText(ListTile, 'Carta de teste');
    expect(result, findsOneWidget);
    await tester.ensureVisible(result);
    await tester.tap(result);
    await tester.pumpAndSettle();
    final added = (await DeckLibrary.load()).single.cards.single;
    expect(added.card.name, 'Carta de teste');
    expect(added.card.typeLine, 'Legendary Creature — Cat');
    expect(added.quantity, 1);
    expect(find.text('Criaturas (1)'), findsOneWidget);
    await tester.ensureVisible(find.text('Definir comandante'));
    await tester.tap(find.text('Definir comandante'));
    await tester.pumpAndSettle();
    expect(find.text('Comandante'), findsOneWidget);
    expect(find.text('1 carta · rascunho local'), findsOneWidget);
    expect(
      (await DeckLibrary.load()).single.commander?.card.name,
      'Carta de teste',
    );
    await tester.ensureVisible(find.text('Renomear deck'));
    await tester.tap(find.text('Renomear deck'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Deck revisado');
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.name, 'Deck revisado');
    final remove = find.byTooltip('Remover uma cópia de Carta de teste');
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    final updated = (await DeckLibrary.load()).single;
    expect(updated.count, 0);
    expect(updated.commander, isNull);
    await tester.ensureVisible(find.text('Meus decks'));
    await tester.tap(find.text('Meus decks'));
    await tester.pumpAndSettle();
    expect(find.text('Deck revisado'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
