import 'dart:convert';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/commander_catalog_page.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/deck_improvements.dart';
import 'package:miaugic/decks_page.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:miaugic/miaugic_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _id(int n) => 'ab000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

MesaCardArt _card(
  int printing, {
  int oracle = 10,
  bool known = true,
  bool partner = false,
}) => MesaCardArt.fromJson({
  'name': 'Carta $oracle',
  'artist': 'Arte sintética',
  'image': 'https://cards.scryfall.io/art_crop/front/a/b/${_id(printing)}.jpg',
  'source': 'https://scryfall.com/card/syn/$printing/teste',
  'editionName': 'Edição $printing',
  if (known) 'oracleId': _id(oracle),
  'typeLine': partner ? 'Legendary Creature — Cat' : 'Creature — Cat',
  'oracleMetadata': {'oracle_text': partner ? 'Partner' : 'Flying'},
  if (partner)
    'commanderFacts': {
      'paperLegal': true,
      'keywords': ['Partner'],
    },
  'analysisMetadata': {
    'cmc': 2,
    'colors': ['B'],
    'color_identity': ['B'],
  },
  'tokenReferences': [],
})!;

class _Memory implements DeckStorage {
  _Memory(this.raw);
  String? raw;
  bool fail = false;
  bool throwAfterWrite = false;
  int writes = 0;
  @override
  Future<String?> read() async => raw;

  @override
  Future<bool> write(String next) async {
    writes++;
    if (fail) throw StateError('write rejected');
    raw = next;
    if (throwAfterWrite) throw StateError('uncertain acknowledgment');
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'idle writer never retains a completed Future from another zone',
    (tester) async {
      final card = _card(1);
      final empty = DeckLibraryState();
      final first = empty.setBinderQuantity(card, 1);
      final second = first.setBinderQuantity(card, 2);
      final third = second.setBinderQuantity(card, 3);
      final storage = _Memory(null);

      // Begin in the widget test's fake-async zone.
      await DeckLibrary.saveState(first, expected: empty, storage: storage);
      // The fake clock is not pumped while runAsync uses the real zone.
      await tester.runAsync(() async {
        await DeckLibrary.saveState(
          second,
          expected: first,
          storage: storage,
        ).timeout(const Duration(seconds: 2));
      });
      expect(
        (await DeckLibrary.loadState(storage: storage)).available(card),
        2,
      );
      // Return to the fake zone; no completed real-zone Future is retained.
      await DeckLibrary.saveState(third, expected: second, storage: storage);
      expect(
        (await DeckLibrary.loadState(storage: storage)).available(card),
        3,
      );
      expect(storage.writes, 3);
    },
  );

  test(
    'owned Considering move allocates exactly one copy only when confirmed',
    () async {
      final card = _card(1);
      final art = _card(2);
      final candidate = DeckCard(
        newDeckId(),
        card,
        3,
        owned: 2,
        alternateArt: art,
        note: 'keep',
      );
      final deck = LocalDeck(
        id: newDeckId(),
        name: 'Teste',
        considering: [candidate],
      );
      final old = DeckLibraryState(decks: [deck]).setBinderQuantity(art, 3);
      final declined = moveConsideringWithBinder(old, deck.id, candidate.id);
      expect(declined.available(card), 3);
      expect(declined.decks.single.cards.single.owned, 1);
      expect(declined.decks.single.considering.single.owned, 1);
      final key = BinderCard(art, 1).key;
      expect(
        () => moveConsideringWithBinder(
          old,
          deck.id,
          candidate.id,
          withdrawals: {key: 2},
        ),
        throwsFormatException,
      );
      final confirmed = moveConsideringWithBinder(
        old,
        deck.id,
        candidate.id,
        withdrawals: {key: 1},
      );
      expect(confirmed.available(card), 2);
      final added = confirmed.decks.single.cards.single;
      expect(added.owned, 1);
      expect(added.note, 'keep');
      expect(added.alternateArt?.source, art.source);
      expect(confirmed.decks.single.considering.single.quantity, 2);
      expect(confirmed.decks.single.considering.single.owned, 1);
      final raw = DeckLibrary.encodeState(old);
      final disk = _Memory(raw)..fail = true;
      await expectLater(
        DeckLibrary.saveState(confirmed, expected: old, storage: disk),
        throwsA(isA<DeckSaveUncertain>()),
      );
      expect(disk.raw, raw);
      disk.fail = false;
      await DeckLibrary.saveState(confirmed, expected: old, storage: disk);
      expect((await DeckLibrary.loadState(storage: disk)).available(card), 2);
      await expectLater(
        DeckLibrary.saveState(confirmed, expected: old, storage: disk),
        throwsA(isA<DeckSaveUncertain>()),
      );
      expect((await DeckLibrary.loadState(storage: disk)).available(card), 2);
    },
  );

  test(
    'legacy decks migrate to physical, printing-specific Binder without loss',
    () async {
      final first = _card(1);
      final second = _card(2);
      final other = _card(3, oracle: 11);
      final row = DeckCard(newDeckId(), first, 4, owned: 1, note: 'keep');
      final deck = LocalDeck(id: newDeckId(), name: 'Teste', cards: [row]);
      final original = DeckLibrary.encode([deck]);
      final disk = _Memory(original);
      final old = await DeckLibrary.loadState(storage: disk);
      expect(old.binder, isEmpty);
      final next = old
          .setBinderQuantity(first, 2)
          .setBinderQuantity(second, 3)
          .setBinderQuantity(other, 1);
      expect(next.available(first), 5);
      expect(next.available(_card(4, known: false)), 0);
      expect(
        () => old.setBinderQuantity(_card(4, known: false), 1),
        throwsFormatException,
      );
      await DeckLibrary.saveState(next, expected: old, storage: disk);
      expect(jsonDecode(disk.raw!)['schema'], 8);
      expect(() => DeckLibrary.decode(disk.raw!), throwsFormatException);
      final malformed = jsonDecode(disk.raw!) as Map;
      (malformed['binder'] as List).add((malformed['binder'] as List).first);
      expect(
        () => DeckLibrary.decodeState(jsonEncode(malformed)),
        throwsFormatException,
      );
      final reopened = await DeckLibrary.loadState(storage: disk);
      expect(DeckLibrary.encode(reopened.decks), original);
      expect(reopened.available(second), 5);
      expect(reopened.binder.map((e) => e.card.editionName), [
        'Edição 1',
        'Edição 2',
        'Edição 3',
      ]);
      // Old deck-only callers cannot erase the Binder upon a rename.
      final renamed = deck.rename('Novo nome');
      await DeckLibrary.save([renamed], expected: [deck], storage: disk);
      expect((await DeckLibrary.loadState(storage: disk)).available(first), 5);
    },
  );

  test(
    'explicit withdrawal consumes only selected copies in a single CAS',
    () async {
      final first = _card(1);
      final second = _card(2);
      final row = DeckCard(newDeckId(), first, 4, owned: 1, note: 'keep');
      final deck = LocalDeck(id: newDeckId(), name: 'Teste', cards: [row]);
      final original = DeckLibraryState(decks: [deck])
          .setBinderQuantity(first, 1)
          .setBinderQuantity(second, 3);
      final unchanged = original.setDeckOwned(deck.id, row.id, 3);
      expect(
        unchanged.available(first),
        4,
        reason: 'Declining takes no copies',
      );
      expect(unchanged.decks.single.cards.single.owned, 3);
      final key = BinderCard(second, 1).key;
      final next = original.setDeckOwned(
        deck.id,
        row.id,
        3,
        withdrawals: {key: 2},
      );
      expect(next.available(first), 2);
      expect(next.binder.first.quantity, 1);
      expect(next.binder.last.quantity, 1);
      expect(next.decks.single.cards.single.owned, 3);
      expect(next.decks.single.cards.single.note, 'keep');
      expect(original.available(first), 4);
      expect(original.decks.single.cards.single.owned, 1);
      expect(
        () => original.setDeckOwned(deck.id, row.id, 2, withdrawals: {key: 2}),
        throwsFormatException,
      );
      expect(
        () => original.setDeckOwned(
          deck.id,
          row.id,
          3,
          withdrawals: {'other': 1},
        ),
        throwsFormatException,
      );
      final disk = _Memory(DeckLibrary.encodeState(original));
      await DeckLibrary.saveState(next, expected: original, storage: disk);
      expect(disk.writes, 1);
      await expectLater(
        DeckLibrary.saveState(next, expected: original, storage: disk),
        throwsA(isA<DeckSaveUncertain>()),
      );
      expect(disk.writes, 1);
      final actual = await DeckLibrary.loadState(storage: disk);
      expect(DeckLibrary.encodeState(actual), DeckLibrary.encodeState(next));
    },
  );

  test('write failure keeps both old values; competing writers cannot double-spend', () async {
    final card = _card(1);
    final row = DeckCard(newDeckId(), card, 2, owned: 0);
    final deck = LocalDeck(id: newDeckId(), name: 'Teste', cards: [row]);
    final old = DeckLibraryState(decks: [deck]).setBinderQuantity(card, 1);
    final next = old.setDeckOwned(
      deck.id,
      row.id,
      1,
      withdrawals: {BinderCard(card, 1).key: 1},
    );
    final raw = DeckLibrary.encodeState(old);
    final disk = _Memory(raw)..fail = true;
    await expectLater(
      DeckLibrary.saveState(next, expected: old, storage: disk),
      throwsA(isA<DeckSaveUncertain>()),
    );
    expect(disk.raw, raw);
    disk.fail = false;
    disk.throwAfterWrite = true;
    await DeckLibrary.saveState(next, expected: old, storage: disk);
    expect((await DeckLibrary.loadState(storage: disk)).binder, isEmpty);
    expect(
      (await DeckLibrary.loadState(storage: disk))
          .decks
          .single
          .cards
          .single
          .owned,
      1,
    );
    disk.raw = raw;
    disk.throwAfterWrite = false;
    Future<bool> attempt() async {
      try {
        await DeckLibrary.saveState(next, expected: old, storage: disk);
        return true;
      } on DeckSaveUncertain {
        return false;
      }
    }

    final results = await Future.wait([attempt(), attempt()]);
    expect(results.where((ok) => ok), hasLength(1));
    expect(
      (await DeckLibrary.loadState(storage: disk))
          .decks
          .single
          .cards
          .single
          .owned,
      1,
    );
  });

  testWidgets(
    'long press on commander art reorders and preserves the library',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 960);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final card = _card(1);
      final alternate = _card(2);
      final commander = DeckCard(
        newDeckId(),
        card,
        1,
        alternateArt: alternate,
        owned: 1,
        note: 'Manter esta edição',
      );
      final single = LocalDeck(
        id: newDeckId(),
        name: 'Um comandante',
        commanderRowId: commander.id,
        cards: [commander],
      );
      final firstPartner = _card(3, oracle: 11, partner: true);
      final secondPartner = _card(4, oracle: 12, partner: true);
      final partners = LocalDeck.create('Dois comandantes')
          .changeCard(firstPartner, 1)
          .changeCard(secondPartner, 1);
      final paired = partners
          .chooseCommander(partners.cards.first.id)
          .choosePartner(partners.cards.last.id);
      final empty = LocalDeck.create('Sem líder');
      final initial = DeckLibraryState(decks: [single, paired, empty])
          .setBinderQuantity(card, 2);
      SharedPreferences.setMockInitialValues({
        DeckLibrary.storageKey: DeckLibrary.encodeState(initial),
      });

      Future<void> openList() async {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(
              body: MiaugicDecksPage(
                artPreviewBuilder: (art) =>
                    ColoredBox(key: ValueKey(art.source), color: Colors.pink),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Finder tile(LocalDeck deck) =>
          find.byKey(ValueKey('deck-card-${deck.id}'));
      Finder preview(MesaCardArt art) => find.byKey(ValueKey(art.source));

      await openList();
      expect((await DeckLibrary.loadState()).decks.map((deck) => deck.id), [
        single.id,
        paired.id,
        empty.id,
      ]);
      Future<void> reveal(LocalDeck deck) async {
        await tester.scrollUntilVisible(
          tile(deck),
          120,
          scrollable: find.descendant(
            of: find.byType(ReorderableListView),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await reveal(empty);
      final solo = tester.getRect(preview(alternate));
      final first = tester.getRect(preview(firstPartner));
      final second = tester.getRect(preview(secondPartner));
      expect(preview(card), findsNothing);
      expect(solo.height, greaterThan(solo.width));
      expect(
        solo.right,
        lessThan(tester.getTopLeft(find.text(single.name)).dx),
      );
      expect(first.width, lessThan(solo.width));
      expect(first.right, lessThan(second.left));
      expect(find.text(empty.name), findsOneWidget);
      expect(tile(empty), findsOneWidget);
      final placeholder = find.descendant(
        of: tile(empty),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Sem comandante',
        ),
      );
      expect(placeholder, findsOneWidget);
      final placeholderSize = tester.getSize(placeholder);
      expect(placeholderSize.width, closeTo(solo.width, .01));
      expect(placeholderSize.height, closeTo(solo.height, .01));
      expect(find.byIcon(Icons.drag_handle), findsNothing);

      await tester.tapAt(solo.center);
      await tester.pumpAndSettle();
      expect(find.text('Adicionar carta'), findsOneWidget);
      await tester.tap(find.text('Meus decks'));
      await tester.pumpAndSettle();

      final from = tester.getRect(tile(paired));
      final to = tester.getRect(tile(single));
      final gesture = await tester.startGesture(
        tester.getCenter(preview(firstPartner)),
      );
      await tester.pump(kLongPressTimeout);
      await gesture.moveBy(Offset(0, to.top - from.top + 8));
      await tester.pumpAndSettle();
      await gesture.up();
      await tester.pumpAndSettle();

      final reloaded = await DeckLibrary.loadState();
      expect(reloaded.decks.map((deck) => deck.name), [
        paired.name,
        single.name,
        empty.name,
      ]);
      expect(
        DeckLibrary.encodeState(reloaded),
        DeckLibrary.encodeState(
          DeckLibraryState(
            decks: [paired, single, empty],
            binder: initial.binder,
          ),
        ),
      );
      expect(
        tester.getTopLeft(tile(paired)).dy,
        lessThan(tester.getTopLeft(tile(single)).dy),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await openList();
      await reveal(empty);
      expect(
        tester.getTopLeft(tile(paired)).dy,
        lessThan(tester.getTopLeft(tile(single)).dy),
      );
      expect(
        tester.getTopLeft(tile(single)).dy,
        lessThan(tester.getTopLeft(tile(empty)).dy),
      );
      await tester.tapAt(tester.getCenter(preview(alternate)));
      await tester.pumpAndSettle();
      expect(find.text('Adicionar carta'), findsOneWidget);
    },
  );

  testWidgets('Minha coleção opens local physical copies and persists edits', (
    tester,
  ) async {
    final card = _card(1);
    final state = DeckLibraryState().setBinderQuantity(card, 2);
    SharedPreferences.setMockInitialValues({
      DeckLibrary.storageKey: DeckLibrary.encodeState(state),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicDecksPage(artPreviewBuilder: (_) => const SizedBox()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Minha coleção'));
    await tester.pumpAndSettle();
    expect(find.text('2 cópia(s) · Edição 1'), findsOneWidget);
    await tester.tap(find.text(card.name));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('binder-quantity')), '3');
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.loadState()).available(card), 3);
    expect(find.text('3 cópia(s) · Edição 1'), findsOneWidget);
  });

  testWidgets('Tenho asks before withdrawing Binder copies', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final card = _card(1);
    final row = DeckCard(newDeckId(), card, 1, owned: 0);
    final deck = LocalDeck(id: newDeckId(), name: 'Deck teste', cards: [row]);
    final initial = DeckLibraryState(decks: [deck]).setBinderQuantity(card, 2);
    SharedPreferences.setMockInitialValues({
      DeckLibrary.storageKey: DeckLibrary.encodeState(initial),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicDecksPage(
            search: MesaArtSearch(get: (_, _) async => http.Response('', 500)),
            artPreviewBuilder: (_) => const ColoredBox(color: Colors.pink),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(deck.name));
    await tester.pumpAndSettle();
    final rowMenu = find.byKey(
      ValueKey('deck-row-menu-${deck.cards.single.id}'),
    );
    await tester.scrollUntilVisible(
      rowMenu,
      160,
      scrollable: find.descendant(
        of: find.byKey(PageStorageKey<String>('deck-list-${deck.id}')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(rowMenu.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Detalhes e preços').hitTestable());
    await tester.pumpAndSettle();
    final owned = find.byKey(const Key('deck-owned-toggle'));
    Future<void> tapOwned() async {
      await Scrollable.ensureVisible(tester.element(owned), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(owned.hitTestable());
      await tester.pumpAndSettle();
    }

    await tapOwned();
    expect(find.text('Retirou cartas da coleção?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.loadState()).available(card), 2);
    expect((await DeckLibrary.load()).single.cards.single.owned, 0);
    await tapOwned();
    await tester.tap(find.text('Não, vieram de outro lugar'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.loadState()).available(card), 2);
    expect((await DeckLibrary.load()).single.cards.single.owned, 1);
    await tapOwned(); // unmark owned, never replenish Binder automatically
    await tapOwned();
    await tester.tap(find.byTooltip('Aumentar retirada'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirar 1'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.loadState()).available(card), 1);
    expect((await DeckLibrary.load()).single.cards.single.owned, 1);
  });

  testWidgets(
    'owned Considering move asks, declines, undoes safely or withdraws without undo',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final card = _card(1);
      final row = DeckCard(newDeckId(), card, 1, owned: 1);
      final deck = LocalDeck(
        id: newDeckId(),
        name: 'Deck teste',
        considering: [row],
      );
      final initial = DeckLibraryState(decks: [deck])
          .setBinderQuantity(card, 2);
      SharedPreferences.setMockInitialValues({
        DeckLibrary.storageKey: DeckLibrary.encodeState(initial),
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiaugicDecksPage(
              search: MesaArtSearch(
                get: (_, _) async => http.Response('', 500),
              ),
              artPreviewBuilder: (_) => const ColoredBox(color: Colors.pink),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(deck.name));
      await tester.pumpAndSettle();
      Future<void> move() async {
        final button = find.text('Mover para o deck');
        await tester.scrollUntilVisible(
          button,
          160,
          scrollable: find.descendant(
            of: find.byKey(PageStorageKey<String>('deck-list-${deck.id}')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(button.hitTestable());
        await tester.pumpAndSettle();
        expect(find.text('Retirou cartas da coleção?'), findsOneWidget);
      }

      await move();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect((await DeckLibrary.loadState()).available(card), 2);
      expect((await DeckLibrary.load()).single.considering.single.owned, 1);
      expect((await DeckLibrary.load()).single.cards, isEmpty);
      await move();
      await tester.tap(find.text('Não, vieram de outro lugar'));
      await tester.pumpAndSettle();
      expect((await DeckLibrary.loadState()).available(card), 2);
      expect((await DeckLibrary.load()).single.cards.single.owned, 1);
      await tester.tap(find.text('Desfazer'));
      await tester.pumpAndSettle();
      expect((await DeckLibrary.load()).single.considering.single.owned, 1);
      expect((await DeckLibrary.loadState()).available(card), 2);
      await move();
      await tester.tap(find.byTooltip('Aumentar retirada'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retirar 1'));
      await tester.pumpAndSettle();
      expect((await DeckLibrary.loadState()).available(card), 1);
      expect((await DeckLibrary.load()).single.cards.single.owned, 1);
      expect((await DeckLibrary.load()).single.considering, isEmpty);
      expect(find.text('Desfazer'), findsNothing);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'Meus decks prioritizes decks and compact menus at 320 dp (${brightness.name})',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 640);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final card = _card(1);
        final first = LocalDeck.create('Deck Principal').changeCard(card, 1);
        final second = LocalDeck.create('Deck Secundário');
        SharedPreferences.setMockInitialValues({
          DeckLibrary.storageKey: DeckLibrary.encode([first, second]),
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: miaugicTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: Scaffold(
              body: MiaugicDecksPage(
                artPreviewBuilder: (art) =>
                    ColoredBox(key: ValueKey(art.source), color: Colors.pink),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final novoDeck = find.widgetWithText(FilledButton, 'Novo deck');
        final colecao = find.widgetWithText(OutlinedButton, 'Minha coleção');
        expect(novoDeck.hitTestable(), findsOneWidget);
        expect(colecao.hitTestable(), findsOneWidget);
        expect(find.text('Importar lista de deck'), findsNothing);
        expect(find.text('Restaurar backup JSON'), findsNothing);
        expect(find.text('Exportar backup JSON'), findsNothing);
        expect(find.text('Excluir deck'), findsNothing);

        final novoRect = tester.getRect(novoDeck);
        final colecaoRect = tester.getRect(colecao);
        final horizontalGap = colecaoRect.left >= novoRect.right
            ? colecaoRect.left - novoRect.right
            : novoRect.left - colecaoRect.right;
        final verticalGap = colecaoRect.top >= novoRect.bottom
            ? colecaoRect.top - novoRect.bottom
            : novoRect.top - colecaoRect.bottom;
        expect(
          horizontalGap >= 8 || verticalGap >= 8,
          isTrue,
          reason: 'Adjacent primary actions must keep at least 8 dp gap',
        );
        expect(novoRect.height, greaterThanOrEqualTo(48));
        expect(colecaoRect.height, greaterThanOrEqualTo(48));

        final firstCard = find.byKey(ValueKey('deck-card-${first.id}'));
        expect(firstCard.hitTestable(), findsOneWidget);
        expect(tester.getTopLeft(firstCard).dy, lessThan(320));

        await tester.tap(find.byKey(const Key('deck-library-menu')));
        await tester.pumpAndSettle();
        expect(find.text('Importar lista de deck'), findsOneWidget);
        expect(find.text('Restaurar backup JSON'), findsOneWidget);
        expect(find.text('Exportar backup JSON'), findsOneWidget);
        expect(
          tester
              .widget<PopupMenuItem<Object?>>(
                find.byKey(const Key('library-export-json')),
              )
              .enabled,
          isTrue,
        );
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(ValueKey('deck-card-menu-${second.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('delete-deck-${second.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect((await DeckLibrary.load()).map((d) => d.id), [
          first.id,
          second.id,
        ]);

        await tester.tap(find.byKey(ValueKey('deck-card-menu-${second.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('delete-deck-${second.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excluir deck'));
        await tester.pumpAndSettle();
        expect((await DeckLibrary.load()).map((d) => d.id), [first.id]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('catalog shortcuts remain reachable on narrow deck list', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final requests = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: miaugicTheme(Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: MiaugicDecksPage(
            search: MesaArtSearch(
              get: (uri, _) async {
                requests.add(uri.queryParameters['q']!);
                return http.Response(
                  '{"object":"list","data":[],"has_more":false}',
                  200,
                );
              },
              delay: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final staples = find.byKey(const Key('decks-open-staples'));
    final gameChangers = find.byKey(const Key('decks-open-game-changers'));
    final shortcuts = find.byKey(const Key('deck-catalog-actions'));
    expect(staples.hitTestable(), findsOneWidget);
    await tester.tap(staples);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CommanderCatalogView>(find.byType(CommanderCatalogView))
          .initialSection,
      CommanderCatalogSection.staples,
    );
    expect(tester.takeException(), isNull);
    final emptyResult = find.text('Nenhuma carta encontrada para este filtro.');
    await tester.ensureVisible(emptyResult);
    await tester.pumpAndSettle();
    expect(emptyResult.hitTestable(), findsOneWidget);
    final back = find.widgetWithText(TextButton, 'Meus decks');
    expect(back.hitTestable(), findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();

    await tester.drag(shortcuts, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(gameChangers.hitTestable(), findsOneWidget);
    await tester.tap(gameChangers);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CommanderCatalogView>(find.byType(CommanderCatalogView))
          .initialSection,
      CommanderCatalogSection.gameChangers,
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(emptyResult);
    await tester.pumpAndSettle();
    expect(emptyResult.hitTestable(), findsOneWidget);
    expect(back.hitTestable(), findsOneWidget);
    expect(requests, [
      'legal:commander game:paper',
      'is:gamechanger game:paper',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty library disables backup export in library menu', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        theme: miaugicTheme(Brightness.light),
        home: const Scaffold(body: MiaugicDecksPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Novo deck'), findsOneWidget);
    expect(find.text('Minha coleção'), findsOneWidget);
    await tester.tap(find.byKey(const Key('deck-library-menu')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<Object?>>(
            find.byKey(const Key('library-export-json')),
          )
          .enabled,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Detalhe do deck and Minha coleção stay compact and overflow-free across phone sizes and 2x text',
    (tester) async {
      final card = _card(1);
      final commander = DeckCard(newDeckId(), card, 1, owned: 1);
      final deck = LocalDeck(
        id: newDeckId(),
        name: 'Deck Compacto',
        commanderRowId: commander.id,
        cards: [commander],
      );
      SharedPreferences.setMockInitialValues({
        DeckLibrary.storageKey: DeckLibrary.encode([deck]),
      });

      const sizes = [
        Size(320, 640),
        Size(360, 800),
        Size(412, 915),
        Size(800, 360),
      ];
      for (final size in sizes) {
        for (final brightness in Brightness.values) {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              theme: miaugicTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: Scaffold(
                body: MiaugicDecksPage(
                  artPreviewBuilder: (art) =>
                      ColoredBox(key: ValueKey(art.source), color: Colors.pink),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Minha coleção'));
          await tester.pumpAndSettle();
          final binderBack = find.widgetWithText(TextButton, 'Meus decks');
          expect(tester.getTopLeft(binderBack).dx, lessThan(40));
          expect(
            tester.getSize(binderBack).width,
            lessThanOrEqualTo(size.width - 32),
          );
          expect(tester.takeException(), isNull);

          await tester.tap(binderBack);
          await tester.pumpAndSettle();
          await tester.tap(find.text(deck.name));
          await tester.pumpAndSettle();
          expect(find.text('Adicionar carta'), findsOneWidget);
          final deckScroll = find.descendant(
            of: find.byKey(PageStorageKey<String>('deck-list-${deck.id}')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            ),
          );
          final analysis = find.byKey(const Key('deck-analysis-open'));
          final improvements = find.byKey(const Key('deck-improvements-open'));
          await tester.scrollUntilVisible(
            analysis,
            120,
            scrollable: deckScroll,
          );
          await tester.pumpAndSettle();
          expect(analysis, findsOneWidget);
          await tester.scrollUntilVisible(
            improvements,
            120,
            scrollable: deckScroll,
          );
          await tester.pumpAndSettle();
          expect(improvements, findsOneWidget);
          expect(find.text('Outras artes'), findsNothing);
          expect(find.text('Detalhes e preços'), findsNothing);
          expect(find.text('Tirar comandante'), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );
}
