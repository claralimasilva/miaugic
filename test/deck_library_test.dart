import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/card_image_clipboard.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/deck_improvements.dart';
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

MesaCardArt anotherArt({String? oracleId}) => MesaCardArt.fromJson({
  ...cardJson(set: 'xyz'),
  'artist': 'Outra artista',
  'editionName': 'Outra edição',
  'image': 'https://cards.scryfall.io/art_crop/front/c/d/cd000000-0000-0000-0000-000000000001.jpg',
  if (oracleId != null) 'oracleId': oracleId,
})!;

Map<String, Object?> catalogRow(MesaCardArt card) => {
  'name': card.name,
  'artist': card.artist,
  'lang': 'en',
  'set_name': card.editionName ?? 'Edição original',
  'type_line': card.typeLine,
  'oracle_id': card.oracleId,
  'scryfall_uri': card.source.toString(),
  'image_uris': {'art_crop': card.image.toString()},
};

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

class _ControlledArtProvider extends ImageProvider<_ControlledArtProvider> {
  final ready = Completer<ImageInfo>();
  int loads = 0;

  @override
  Future<_ControlledArtProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _ControlledArtProvider key,
    ImageDecoderCallback decode,
  ) {
    loads++;
    return OneFrameImageStreamCompleter(ready.future);
  }

  void complete(Color color) {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(color, ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(4, 4);
    picture.dispose();
    ready.complete(ImageInfo(image: image));
  }
}

// Deck rows are lazy and may be outside the phone viewport. Scroll to the
// exact control, then paint the new position before performing a hit test.
Future<void> _revealDeckControl(
  WidgetTester tester,
  String deckId,
  Finder target, {
  double delta = 160,
}) async {
  final scrollable = find.descendant(
    of: find.byKey(PageStorageKey<String>('deck-list-$deckId')),
    matching: find.byType(Scrollable),
  );
  expect(scrollable, findsOneWidget);
  await tester.scrollUntilVisible(target, delta, scrollable: scrollable);
  await tester.pumpAndSettle();
}

Future<void> _tapDeckControl(
  WidgetTester tester,
  String deckId,
  Finder target, {
  double delta = 160,
}) async {
  await _revealDeckControl(tester, deckId, target, delta: delta);
  final visible = target.hitTestable();
  expect(visible, findsOneWidget);
  await tester.tap(visible);
}

Future<void> _tapDeckMenuItem(
  WidgetTester tester,
  String deckId,
  Finder item, {
  double delta = 160,
}) async {
  await _tapDeckControl(
    tester,
    deckId,
    find.byKey(const Key('deck-actions-menu')),
    delta: delta,
  );
  await tester.pumpAndSettle();
  expect(item.hitTestable(), findsOneWidget);
  await tester.tap(item.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _tapDeckRowMenuItem(
  WidgetTester tester,
  String deckId,
  String rowId,
  Finder item, {
  double delta = 160,
}) async {
  await _tapDeckControl(
    tester,
    deckId,
    find.byKey(ValueKey('deck-row-menu-$rowId')),
    delta: delta,
  );
  await tester.pumpAndSettle();
  expect(item.hitTestable(), findsOneWidget);
  await tester.tap(item.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'Considering stays separate, persists, moves atomically and survives edits',
    () async {
      final legacy = LocalDeck.create('Deck').changeCard(sample(), 1);
      final candidate = anotherArt(
        oracleId: 'ab000000-0000-0000-0000-000000000002',
      );
      final deck = legacy.addConsidering(candidate).rename('Novo');
      expect(deck.count, 1);
      expect(deck.consideringCount, 1);
      expect(deck.addConsidering(candidate), same(deck));
      expect(jsonDecode(DeckLibrary.encode([legacy]))['schema'], 1);
      expect(jsonDecode(DeckLibrary.encode([deck]))['schema'], 5);
      await DeckLibrary.save([deck], expected: const []);
      final restored = (await DeckLibrary.load()).single;
      final moved = moveConsideringToDeck(
        restored,
        restored.considering.single.id,
      );
      expect(moved.count, 2);
      expect(moved.considering, isEmpty);
      expect(moved.revision, restored.revision + 1);
      await DeckLibrary.save([moved], expected: [restored]);
      expect((await DeckLibrary.load()).single.toJson(), moved.toJson());
    },
  );

  test(
    'Considering promotion preserves notes, printing, art and owned copies',
    () {
      final original = sample();
      final alternate = anotherArt();
      final row = DeckCard(
        newDeckId(),
        original,
        2,
        alternateArt: alternate,
        owned: 1,
        note: 'Minha nota',
      );
      final deck = LocalDeck(
        id: newDeckId(),
        name: 'Candidatas',
        considering: [row],
      );
      final restored = DeckLibrary.decode(DeckLibrary.encode([deck])).single;
      final moved = moveConsideringToDeck(restored, row.id);
      expect(moved.cards.single.card.source, original.source);
      expect(moved.cards.single.alternateArt?.image, alternate.image);
      expect(moved.cards.single.note, 'Minha nota');
      expect(moved.cards.single.owned, 1);
      expect(moved.considering.single.id, row.id);
      expect(moved.considering.single.owned, 0);
      expect(moved.considering.single.note, 'Minha nota');
      expect(() => moveConsideringToDeck(moved, row.id), throwsFormatException);
      final unique = LocalDeck(
        id: newDeckId(),
        name: 'Única',
        considering: [
          DeckCard(
            row.id,
            original,
            1,
            alternateArt: alternate,
            owned: 0,
            note: 'Minha nota',
          ),
        ],
      );
      final promoted = moveConsideringToDeck(unique, row.id);
      expect(promoted.cards.single.id, row.id);
      expect(promoted.cards.single.note, 'Minha nota');
      expect(promoted.considering, isEmpty);
    },
  );

  test(
    'a full deck can grow or replace a main card when moving a candidate',
    () {
      final deck =
          LocalDeck(
            id: newDeckId(),
            name: 'Cheio',
            cards: [DeckCard(newDeckId(), sample(), 100)],
          ).addConsidering(
            anotherArt(oracleId: 'ab000000-0000-0000-0000-000000000002'),
          );
      final candidate = deck.considering.single;
      final grown = moveConsideringToDeck(deck, candidate.id);
      expect(grown.count, 101);
      expect(grown.considering, isEmpty);
      expect(grown.cards.last.id, candidate.id);
      expect(deck.consideringCount, 1);
      final next = moveConsideringToDeck(
        deck,
        candidate.id,
        removeRowId: deck.cards.single.id,
      );
      expect(next.count, 100);
      expect(next.considering, isEmpty);
    },
  );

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

  test(
    'bulk removes exact row IDs atomically and protects commander',
    () async {
      final commander = DeckCard(newDeckId(), sample(), 1);
      final removable = DeckCard(
        newDeckId(),
        anotherArt(oracleId: 'cd000000-0000-0000-0000-000000000001'),
        3,
      );
      final reserve = DeckCard(
        newDeckId(),
        sample(),
        2,
        alternateArt: anotherArt(),
      );
      final deck = LocalDeck(
        id: newDeckId(),
        name: 'Remoção',
        commanderRowId: commander.id,
        cards: [commander, removable],
        sideboard: [reserve],
      );
      await DeckLibrary.save([deck], expected: const []);
      expect(
        () => deck.removeRows({commander.id, reserve.id}),
        throwsFormatException,
      );
      expect(
        () => deck.removeRows({newDeckId(), removable.id}),
        throwsFormatException,
      );
      expect(identical(deck.removeRows({}), deck), isTrue);
      expect((await DeckLibrary.load()).single.toJson(), deck.toJson());
      final next = deck.removeRows({removable.id, reserve.id});
      expect(next.revision, deck.revision + 1);
      expect(next.commanderRowId, commander.id);
      expect(next.cards.single.toJson(), commander.toJson());
      expect(next.sideboard, isEmpty);
      expect(deck.count, 4);
      expect(deck.sideboardCount, 2);
      await DeckLibrary.save([next], expected: [deck]);
      expect((await DeckLibrary.load()).single.toJson(), next.toJson());
    },
  );

  testWidgets(
    'Considering search and move update persisted deck at phone width',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = LocalDeck.create('Deck Considering');
      await DeckLibrary.save([deck], expected: const []);
      final opened = <Uri>[];
      final search = MesaArtSearch(
        get: (_, _) async => http.Response(
          jsonEncode({
            'object': 'list',
            'data': [catalogRow(sample())],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiaugicDecksPage(
              search: search,
              open: (uri) async {
                opened.add(uri);
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(deck.name));
      await tester.pumpAndSettle();
      await _tapDeckControl(tester, deck.id, find.text('Guardar para avaliar'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Carta de teste');
      await tester.tap(find.text('Pesquisar'));
      await tester.pumpAndSettle();
      final searchLink = find.byTooltip('Ver na LigaMagic: Carta de teste');
      expect(searchLink.hitTestable(), findsOneWidget);
      await tester.tap(searchLink.hitTestable());
      await tester.pumpAndSettle();
      expect(opened.single.queryParameters['card'], 'Carta de teste');
      final result = find.widgetWithText(ListTile, 'Carta de teste');
      expect(result.hitTestable(), findsOneWidget);
      await tester.tap(result.hitTestable());
      await tester.pumpAndSettle();
      var saved = (await DeckLibrary.load()).single;
      expect(saved.count, 0);
      expect(saved.consideringCount, 1);
      await _tapDeckControl(tester, deck.id, find.text('Ver na LigaMagic'));
      await tester.pumpAndSettle();
      expect(opened, hasLength(2));
      expect(opened.last.queryParameters['card'], 'Carta de teste');
      await _tapDeckControl(
        tester,
        deck.id,
        find.text('Mover para o deck'),
        delta: -160,
      );
      await tester.pumpAndSettle();
      saved = (await DeckLibrary.load()).single;
      expect(saved.count, 1);
      expect(saved.considering, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('deck actions are compact and overflow stays accessible', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final deck = LocalDeck.create('Deck compacto');
    await DeckLibrary.save([deck], expected: const []);
    Widget app(double scale) => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: const Scaffold(body: MiaugicDecksPage()),
    );
    await tester.pumpWidget(app(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text(deck.name));
    await tester.pumpAndSettle();
    final analysis = find.byKey(const Key('deck-analysis-open'));
    final improvements = find.byKey(const Key('deck-improvements-open'));
    expect(find.text('Adicionar carta').hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(analysis).dy,
      closeTo(tester.getTopLeft(improvements).dy, 1),
    );
    expect(
      tester.getTopLeft(analysis).dx,
      lessThan(tester.getTopLeft(improvements).dx),
    );
    expect(find.text('Importar novo deck'), findsNothing);
    expect(find.text('Renomear deck'), findsNothing);
    await tester.tap(find.byKey(const Key('deck-actions-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Importar novo deck'), findsOneWidget);
    expect(find.text('Renomear deck'), findsOneWidget);
    final bulkRemove = find.byKey(const Key('deck-remove-selection'));
    final item = tester.widget<PopupMenuItem<dynamic>>(bulkRemove);
    expect(item.enabled, isFalse);
    await tester.tap(find.byKey(const Key('deck-delete-open')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Excluir "Deck compacto"'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(1.8));
    await tester.pumpAndSettle();
    expect(analysis, findsOneWidget);
    expect(improvements, findsOneWidget);
    expect(
      tester.getTopLeft(improvements).dy,
      greaterThan(tester.getTopLeft(analysis).dy),
    );
    expect(
      find.byKey(const Key('deck-actions-menu')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    expect((await DeckLibrary.load()).single.toJson(), deck.toJson());
  });

  testWidgets('grid hugs card art and reuses its cached image on reopen', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'miaugic.deck_view.v1': 'grid:2:2',
    });
    final deck = LocalDeck.create('Deck com arte').changeCard(sample(), 1);
    await DeckLibrary.save([deck], expected: const []);
    final provider = _ControlledArtProvider();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicDecksPage(
            artPreviewBuilder: (_) => Image(
              image: provider,
              fit: BoxFit.contain,
              gaplessPlayback: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(deck.name));
    await tester.pumpAndSettle();
    final tile = find.byKey(ValueKey('deck-grid-card-${deck.cards.single.id}'));
    final drawer = find.text('Criaturas (1)');
    final art = find.descendant(of: tile, matching: find.byType(AspectRatio));
    final title = find.descendant(of: tile, matching: find.text(sample().name));
    Future<void> reveal(Finder target, {double delta = 160}) async {
      await tester.scrollUntilVisible(
        target,
        delta,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    await reveal(tile);
    expect(provider.loads, 1);
    provider.complete(Colors.pink);
    await tester.pumpAndSettle();
    final frame = tester.getRect(art);
    final bounds = tester.getRect(tile);
    expect(frame.width / frame.height, closeTo(63 / 88, .02));
    expect(bounds.height, lessThan(320));
    expect(frame.top - bounds.top, lessThan(12));
    expect(tester.getRect(title).top - frame.bottom, lessThan(12));
    final raw = find.descendant(of: tile, matching: find.byType(RawImage));
    expect(tester.widget<RawImage>(raw).image, isNotNull);
    await reveal(drawer, delta: -160);
    await tester.tap(drawer.hitTestable());
    await tester.pumpAndSettle();
    expect(tile, findsNothing);
    await tester.tap(drawer.hitTestable());
    await tester.pumpAndSettle();
    await reveal(tile);
    expect(provider.loads, 1);
    expect(tester.widget<RawImage>(raw).image, isNotNull);
    await reveal(find.text('Meus decks'), delta: -160);
    await tester.tap(find.text('Meus decks').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text(deck.name));
    await tester.pumpAndSettle();
    await reveal(tile);
    expect(provider.loads, 1);
    expect(tester.widget<RawImage>(raw).image, isNotNull);
    final rows = find.byKey(const Key('deck-grid-rows'));
    await reveal(rows, delta: -160);
    expect(tester.widget<DropdownButton<int>>(rows).value, 2);
    expect(
      tester
          .widget<DropdownButton<int>>(
            find.byKey(const Key('deck-grid-columns')),
          )
          .value,
      2,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('delete deck confirms and preserves other decks on reopen', (
    tester,
  ) async {
    final first = LocalDeck.create('Deck para excluir').changeCard(sample(), 1);
    final second = LocalDeck.create('Deck mantido')
        .changeCard(sample(), 1)
        .changeCard(sample(), 1);
    await DeckLibrary.save([first, second], expected: const []);
    const page = MaterialApp(home: Scaffold(body: MiaugicDecksPage()));
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    final firstMenu = find.byKey(ValueKey('deck-card-menu-${first.id}'));
    final deleteFirst = find.byKey(ValueKey('delete-deck-${first.id}'));

    await tester.tap(firstMenu);
    await tester.pumpAndSettle();
    await tester.tap(deleteFirst);
    await tester.pumpAndSettle();
    expect(find.text('Excluir deck?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).map((deck) => deck.toJson()), [
      first.toJson(),
      second.toJson(),
    ]);

    await tester.tap(firstMenu);
    await tester.pumpAndSettle();
    await tester.tap(deleteFirst);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir deck'));
    await tester.pumpAndSettle();
    expect(find.text(first.name), findsNothing);
    expect((await DeckLibrary.load()).single.toJson(), second.toJson());

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    expect(find.text(first.name), findsNothing);
    await tester.tap(find.text(second.name));
    await tester.pumpAndSettle();
    final deleteDetail = find.byKey(const Key('deck-delete-open'));
    await _tapDeckMenuItem(tester, second.id, deleteDetail);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Excluir deck'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Novo deck'), findsOneWidget);
    expect(await DeckLibrary.load(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bulk removal confirms, protects commander and undoes all rows', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(340, 820);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final commander = DeckCard(newDeckId(), sample(), 1);
    final removable = DeckCard(
      newDeckId(),
      anotherArt(oracleId: 'cd000000-0000-0000-0000-000000000001'),
      3,
    );
    final reserve = DeckCard(
      newDeckId(),
      sample(),
      2,
      alternateArt: anotherArt(),
    );
    final deck = LocalDeck(
      id: newDeckId(),
      name: 'Remoção em grupo',
      commanderRowId: commander.id,
      cards: [commander, removable],
      sideboard: [reserve],
    );
    await DeckLibrary.save([deck], expected: const []);
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicDecksPage(
            search: MesaArtSearch(
              get: (_, _) async {
                calls++;
                return http.Response('', 500);
              },
            ),
            artPreviewBuilder: (_) => const ColoredBox(color: Colors.pink),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(deck.name));
    await tester.pumpAndSettle();
    final select = find.byKey(const Key('deck-remove-selection'));
    Future<void> openSelect() async {
      await _tapDeckMenuItem(tester, deck.id, select, delta: -160);
      await tester.pumpAndSettle();
    }

    Finder checkbox(DeckCard row) =>
        find.byKey(ValueKey('deck-remove-row-${row.id}'));
    Future<void> selectRows() async {
      expect(
        tester.widget<CheckboxListTile>(checkbox(commander)).onChanged,
        isNull,
      );
      for (final row in [removable, reserve]) {
        if (checkbox(row).evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            checkbox(row),
            70,
            scrollable: find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Scrollable),
            ),
          );
        }
        await Scrollable.ensureVisible(
          tester.element(checkbox(row)),
          alignment: .5,
        );
        await tester.pumpAndSettle();
        final control = find.descendant(
          of: checkbox(row),
          matching: find.byType(Checkbox),
        );
        expect(control.hitTestable(), findsOneWidget);
        await tester.tap(control.hitTestable());
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(checkbox(row)).value, isTrue);
      }
      await tester.tap(find.text('Revisar remoção (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Remover cartas?'), findsOneWidget);
      expect(find.textContaining('5 cópias'), findsOneWidget);
    }

    await openSelect();
    await selectRows();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.toJson(), deck.toJson());

    await openSelect();
    await selectRows();
    await tester.tap(find.text('Remover'));
    await tester.pumpAndSettle();
    final removed = (await DeckLibrary.load()).single;
    expect(removed.revision, deck.revision + 1);
    expect(removed.cards.single.id, commander.id);
    expect(removed.sideboard, isEmpty);
    await tester.tap(find.text('Desfazer'));
    await tester.pumpAndSettle();
    final restored = (await DeckLibrary.load()).single;
    expect(restored.revision, deck.revision + 2);
    expect(restored.toJson(), {
      ...deck.toJson(),
      'revision': deck.revision + 2,
    });
    expect(calls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deck detail saves owned copies and notes without a query', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final row = DeckCard(newDeckId(), sample(), 3);
    final deck = LocalDeck(
      id: newDeckId(),
      name: 'Coleção e comentários',
      cards: [row],
    );
    await DeckLibrary.save([deck], expected: const []);
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicDecksPage(
            search: MesaArtSearch(
              get: (_, _) async {
                calls++;
                return http.Response('', 500);
              },
            ),
            artPreviewBuilder: (_) => const ColoredBox(color: Colors.pink),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(deck.name));
    await tester.pumpAndSettle();
    final details = find.text('Detalhes e preços');
    await _tapDeckRowMenuItem(tester, deck.id, deck.cards.single.id, details);

    final owned = find.byKey(const Key('deck-owned-toggle'));
    final note = find.byKey(const Key('deck-note-edit'));
    Future<void> tapDetail(Finder control) async {
      await Scrollable.ensureVisible(tester.element(control), alignment: .5);
      await tester.pumpAndSettle();
      expect(control.hitTestable(), findsOneWidget);
      await tester.tap(control.hitTestable());
      await tester.pumpAndSettle();
    }

    expect(find.text('Marcar que tenho'), findsOneWidget);
    await tapDetail(owned);
    await tester.enterText(find.byKey(const Key('deck-owned-quantity')), '1');
    await tester.tap(find.text('Salvar quantidade'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.cards.single.owned, 1);
    expect(find.text('1 de 3 cópias em mãos'), findsOneWidget);
    await tapDetail(owned);
    final quantity = find.byKey(const Key('deck-owned-quantity'));
    await tester.enterText(quantity, '4');
    await tester.tap(find.text('Salvar quantidade'));
    await tester.pumpAndSettle();
    expect(find.text('Quantidade inválida.'), findsOneWidget);
    expect((await DeckLibrary.load()).single.cards.single.owned, 1);
    await tester.enterText(quantity, '3');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar quantidade'));
    await tester.pumpAndSettle();
    expect(find.text('Tenho a carta'), findsOneWidget);
    expect((await DeckLibrary.load()).single.cards.single.owned, 3);

    await tapDetail(note);
    final editor = find.byKey(const Key('deck-note-text'));
    await tester.enterText(editor, 'Trocar quando encontrar a edição.');
    await tester.tap(find.text('Salvar comentário'));
    await tester.pumpAndSettle();
    expect(
      (await DeckLibrary.load()).single.cards.single.note,
      'Trocar quando encontrar a edição.',
    );
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    await _tapDeckRowMenuItem(tester, deck.id, deck.cards.single.id, details);
    expect(find.text('Tenho a carta'), findsOneWidget);
    expect(find.text('Trocar quando encontrar a edição.'), findsOneWidget);
    await tapDetail(note);
    await tester.enterText(editor, 'Alteração cancelada.');
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    final saved = (await DeckLibrary.load()).single.cards.single;
    expect(saved.id, row.id);
    expect(saved.card.source, row.card.source);
    expect(saved.quantity, 3);
    expect(saved.owned, 3);
    expect(saved.note, 'Trocar quando encontrar a edição.');
    expect(calls, 0);
    expect(tester.takeException(), isNull);
  });

  test(
    'alternate art is separate, explicit, reversible and persisted',
    () async {
      final original = sample();
      final alternate = anotherArt();
      final initial = LocalDeck.create('Artes').changeCard(original, 1);
      final rowId = initial.cards.single.id;
      final withCommander = initial.chooseCommander(rowId);
      final chosen = withCommander
          .chooseArt(rowId, alternate)
          .changeCard(original, 1);
      await DeckLibrary.save([chosen], expected: const []);
      final raw = DeckLibrary.encode([chosen]);
      expect((jsonDecode(raw) as Map)['schema'], 3);
      final restored = (await DeckLibrary.load()).single;
      final row = restored.cards.single;
      expect(row.id, rowId);
      expect(row.quantity, 2);
      expect(row.card.source, original.source);
      expect(row.card.image, original.image);
      expect(row.displayedArt.image, alternate.image);
      expect(restored.commanderRowId, rowId);
      final reset = restored.chooseArt(rowId, null);
      expect(reset.cards.single.alternateArt, isNull);
      expect(reset.cards.single.displayedArt.image, original.image);
      expect((jsonDecode(DeckLibrary.encode([reset])) as Map)['schema'], 1);
      expect(
        () => restored.chooseArt(
          rowId,
          anotherArt(oracleId: 'cd000000-0000-0000-0000-000000000001'),
        ),
        throwsFormatException,
      );
      final unconfirmed = MesaCardArt.fromJson(cardJson()..remove('oracleId'))!;
      final legacy = LocalDeck.create('Antigo').changeCard(unconfirmed, 1);
      expect(
        () => legacy.chooseArt(legacy.cards.single.id, alternate),
        throwsFormatException,
      );
      final reserve = DeckCard(newDeckId(), original, 3);
      final withReserve = LocalDeck(
        id: newDeckId(),
        name: 'Reserva',
        sideboard: [reserve],
      );
      final changedReserve = withReserve
          .chooseArt(reserve.id, alternate)
          .changeReserve(reserve, 1);
      final reserveRestored = DeckLibrary.decode(
        DeckLibrary.encode([changedReserve]),
      ).single;
      expect(reserveRestored.sideboard.single.quantity, 4);
      expect(
        reserveRestored.sideboard.single.displayedArt.image,
        alternate.image,
      );
      expect(reserveRestored.sideboard.single.card.source, original.source);
      final oldSchema = jsonDecode(raw) as Map;
      oldSchema['schema'] = 1;
      expect(
        () => DeckLibrary.decode(jsonEncode(oldSchema)),
        throwsFormatException,
      );
    },
  );

  test(
    'printing search filters exact Oracle identity and reuses bounded cache',
    () async {
      final original = sample();
      final alternate = anotherArt();
      final foreign = anotherArt(
        oracleId: 'cd000000-0000-0000-0000-000000000001',
      );
      var calls = 0;
      final catalog = MesaArtSearch(
        get: (uri, _) async {
          calls++;
          expect(uri.path, '/cards/search');
          expect(uri.queryParameters['unique'], 'prints');
          return http.Response(
            jsonEncode({
              'object': 'list',
              'data': [
                catalogRow(foreign),
                catalogRow(original),
                catalogRow(alternate),
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        },
      );
      final found = await catalog.printings(original);
      expect(found.map((card) => card.image), [
        original.image,
        alternate.image,
      ]);
      expect(found.every((card) => card.oracleId == original.oracleId), isTrue);
      expect(await catalog.printings(original), found);
      expect(calls, 1);
    },
  );

  testWidgets('art popup cancels, saves, restores; price frames are explicit', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final original = sample();
    final alternate = anotherArt();
    final deck = LocalDeck.create('Meu deck de artes').changeCard(original, 1);
    await DeckLibrary.save([deck], expected: const []);
    var artCalls = 0;
    var priceCalls = 0;
    var authorizationCalls = 0;
    final opened = <Uri>[];
    final search = MesaArtSearch(
      get: (_, _) async {
        artCalls++;
        return http.Response(
          jsonEncode({
            'object': 'list',
            'data': [catalogRow(original), catalogRow(alternate)],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicDecksPage(
            search: search,
            artPreviewBuilder: (card) => Text(card.artist),
            open: (uri) async {
              opened.add(uri);
              return true;
            },
            ligaPrice: (_) async {
              priceCalls++;
              return null;
            },
            authorizePrices: () async {
              authorizationCalls++;
              return false;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meu deck de artes'));
    await tester.pumpAndSettle();
    expect(artCalls, 0);
    await _tapDeckRowMenuItem(
      tester,
      deck.id,
      deck.cards.single.id,
      find.text('Detalhes e preços'),
    );
    expect(find.text('MYP Cards\nConsultar'), findsOneWidget);
    expect(find.text('LigaMagic\nConsultar'), findsOneWidget);
    final direct = find.text('Ver na LigaMagic');
    final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(dialog.actions!.last.key, const Key('deck-detail-liga-link'));
    await tester.ensureVisible(direct);
    await tester.pumpAndSettle();
    await tester.tap(direct.hitTestable());
    await tester.pumpAndSettle();
    expect(opened.single.host, 'www.ligamagic.com.br');
    expect(opened.single.queryParameters['card'], original.catalogName);
    expect(priceCalls, 0);
    expect(authorizationCalls, 0);
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    await _tapDeckRowMenuItem(
      tester,
      deck.id,
      deck.cards.single.id,
      find.text('Outras artes'),
      delta: -160,
    );
    await tester.tap(find.byTooltip('Próxima arte'));
    await tester.pumpAndSettle();
    expect(find.text('Arte 2 de 2'), findsOneWidget);
    expect((await DeckLibrary.load()).single.cards.single.alternateArt, isNull);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.cards.single.alternateArt, isNull);
    await _tapDeckRowMenuItem(
      tester,
      deck.id,
      deck.cards.single.id,
      find.text('Outras artes'),
      delta: -160,
    );
    final thumbnail = find.byKey(const ValueKey('deck-art-thumbnail-1'));
    await Scrollable.ensureVisible(tester.element(thumbnail), alignment: .5);
    await tester.pumpAndSettle();
    expect(thumbnail.hitTestable(), findsOneWidget);
    await tester.tap(thumbnail.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Arte 2 de 2'), findsOneWidget);
    final compare = find.text('Comparar com a arte em uso');
    await Scrollable.ensureVisible(tester.element(compare), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(compare.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Comparar artes'), findsOneWidget);
    expect(find.text('Arte em uso'), findsOneWidget);
    expect(find.text('Arte candidata'), findsOneWidget);
    final pair = find.byKey(const Key('deck-art-comparison-pair'));
    expect(tester.widget(pair), isA<Row>());
    tester.view.physicalSize = const Size(320, 844);
    await tester.pumpAndSettle();
    expect(tester.widget(pair), isA<Column>());
    expect(find.text('Arte em uso'), findsOneWidget);
    expect(find.text('Arte candidata'), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.cards.single.alternateArt, isNull);
    final compareDialog = find.ancestor(
      of: find.text('Comparar artes'),
      matching: find.byType(AlertDialog),
    );
    final use = find.descendant(
      of: compareDialog,
      matching: find.widgetWithText(FilledButton, 'Usar arte'),
    );
    expect(use.hitTestable(), findsOneWidget);
    await tester.tap(use.hitTestable());
    await tester.pumpAndSettle();
    final saved = (await DeckLibrary.load()).single.cards.single;
    expect(saved.card.source, original.source);
    expect(saved.alternateArt?.image, alternate.image);
    expect(artCalls, 1);
    await _tapDeckRowMenuItem(
      tester,
      deck.id,
      deck.cards.single.id,
      find.text('Arte escolhida'),
      delta: -160,
    );
    await tester.pumpAndSettle();
    expect(find.text('Voltar arte original'), findsNothing);
    expect(find.text('Ver na LigaMagic'), findsNothing);
    expect(find.text('Cancelar'), findsOneWidget);
    expect(find.text('Usar arte'), findsOneWidget);
    await tester.tap(find.byKey(const Key('deck-art-actions-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Ver na LigaMagic'), findsOneWidget);
    await tester.tap(find.text('Voltar arte original'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.cards.single.alternateArt, isNull);
    expect(artCalls, 1);
    expect(priceCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('art popup keeps decoded frame until requested art is ready', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final original = sample();
    final alternate = anotherArt();
    MesaCardArt extra(String set, String id) => MesaCardArt.fromJson({
      ...cardJson(set: set),
      'artist': 'Artista $set',
      'image': 'https://cards.scryfall.io/art_crop/front/e/f/$id.jpg',
    })!;
    final third = extra('def', 'ef000000-0000-0000-0000-000000000002');
    final fourth = extra('ghi', 'ef000000-0000-0000-0000-000000000003');
    final cards = [original, alternate, third, fourth];
    final providers = {
      for (final card in cards) card.image: _ControlledArtProvider(),
    };
    final deck = LocalDeck.create('Deck sem flash').changeCard(original, 1);
    await DeckLibrary.save([deck], expected: const []);
    var artCalls = 0;
    final search = MesaArtSearch(
      get: (_, _) async {
        artCalls++;
        return http.Response(
          jsonEncode({
            'object': 'list',
            'data': cards.map(catalogRow).toList(),
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicDecksPage(
            search: search,
            artPreviewBuilder: (card) => Text(card.artist),
            artImageProvider: (card) => providers[card.image]!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deck sem flash'));
    await tester.pumpAndSettle();
    await _tapDeckRowMenuItem(
      tester,
      deck.id,
      deck.cards.single.id,
      find.text('Outras artes'),
    );

    final imageFinder = find.byKey(const Key('deck-art-decoded-frame'));
    final copyFinder = find.byKey(const Key('deck-art-copy-frame'));
    ui.Image? copyable() => tester.widget<CardCopyFrame>(copyFinder).image;
    ui.Image? presented() => tester.widget<RawImage>(imageFinder).image;
    final use = find.widgetWithText(FilledButton, 'Usar arte');
    bool canUse() => tester.widget<FilledButton>(use).onPressed != null;

    expect(providers[original.image]!.loads, 1);
    expect(providers[alternate.image]!.loads, 1);
    expect(providers[third.image]!.loads, 0);
    expect(providers[fourth.image]!.loads, 0);
    expect(canUse(), isFalse);
    providers[original.image]!.complete(Colors.red);
    await tester.pumpAndSettle();
    final firstFrame = presented();
    expect(firstFrame, isNotNull);
    expect(canUse(), isTrue);
    expect(copyable(), same(firstFrame));

    await tester.tap(find.byTooltip('Próxima arte'));
    await tester.pump();
    expect(presented(), same(firstFrame));
    expect(find.text('Arte 1 de 4'), findsOneWidget);
    expect(canUse(), isFalse);
    expect(copyFinder, findsNothing);
    expect(providers[third.image]!.loads, 1);
    expect(providers[fourth.image]!.loads, 0);

    // Move again before the first destination finishes. Only the latest
    // destination may change the displayed picture or its metadata.
    await tester.tap(find.byTooltip('Próxima arte'));
    await tester.pump();
    expect(presented(), same(firstFrame));
    expect(providers[fourth.image]!.loads, 1);
    providers[third.image]!.complete(Colors.green);
    await tester.pump();
    await tester.pump();
    final thirdFrame = presented();
    expect(thirdFrame, isNot(same(firstFrame)));
    expect(find.byKey(const Key('deck-art-outgoing-frame')), findsOneWidget);
    expect(canUse(), isFalse);
    expect(copyFinder, findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Arte 3 de 4'), findsOneWidget);
    expect(canUse(), isTrue);
    expect(copyable(), same(thirdFrame));
    providers[alternate.image]!.ready.completeError(StateError('synthetic'));
    await tester.pumpAndSettle();
    expect(presented(), same(thirdFrame));
    expect(find.text('Arte 3 de 4'), findsOneWidget);
    expect(canUse(), isTrue);

    // A failed neighbouring frame must not replace the visible image.
    await tester.tap(find.byTooltip('Arte anterior'));
    await tester.pump();
    expect(presented(), same(thirdFrame));
    expect(find.text('Não foi possível carregar esta arte.'), findsOneWidget);
    expect(providers[alternate.image]!.loads, 1);
    expect(copyable(), same(thirdFrame));

    await tester.tap(find.byTooltip('Próxima arte'));
    await tester.pump();
    expect(presented(), same(thirdFrame));
    expect(canUse(), isFalse);
    expect(copyFinder, findsNothing);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    providers[fourth.image]!.complete(Colors.blue);
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    await _revealDeckControl(
      tester,
      deck.id,
      find.text('Deck sem flash'),
      delta: -160,
    );
    expect(find.text('Deck sem flash'), findsOneWidget);
    expect((await DeckLibrary.load()).single.cards.single.alternateArt, isNull);
    expect(artCalls, 1);
    expect(tester.takeException(), isNull);
  });

  for (final reducedMotion in [false, true]) {
    testWidgets(
      'art slide direction and latest target (reduced: $reducedMotion)',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final original = sample();
        final alternate = anotherArt();
        final providers = {
          original.image: _ControlledArtProvider(),
          alternate.image: _ControlledArtProvider(),
        };
        final deck = LocalDeck.create('Deck de slide').changeCard(original, 1);
        await DeckLibrary.save([deck], expected: const []);
        final search = MesaArtSearch(
          get: (_, _) async => http.Response(
            jsonEncode({
              'object': 'list',
              'data': [catalogRow(original), catalogRow(alternate)],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(disableAnimations: reducedMotion),
              child: child!,
            ),
            home: Scaffold(
              body: MiaugicDecksPage(
                search: search,
                artPreviewBuilder: (card) => Text(card.artist),
                artImageProvider: (card) => providers[card.image]!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Deck de slide'));
        await tester.pumpAndSettle();
        await _tapDeckRowMenuItem(
          tester,
          deck.id,
          deck.cards.single.id,
          find.text('Outras artes'),
        );
        providers[original.image]!.complete(Colors.red);
        providers[alternate.image]!.complete(Colors.blue);
        await tester.pumpAndSettle();

        final incoming = find.byKey(const Key('deck-art-slide-in'));
        final outgoing = find.byKey(const Key('deck-art-slide-out'));
        final current = find.byKey(const Key('deck-art-decoded-frame'));
        final originalFrame = tester.widget<RawImage>(current).image;
        double incomingX() =>
            tester.widget<SlideTransition>(incoming).position.value.dx;

        await tester.tap(find.byTooltip('Próxima arte'));
        await tester.pump();
        expect(find.text('Arte 2 de 2'), findsOneWidget);
        if (reducedMotion) {
          expect(incoming, findsNothing);
          expect(outgoing, findsNothing);
          await tester.tap(find.byTooltip('Arte anterior'));
          await tester.pump();
          expect(incoming, findsNothing);
        } else {
          expect(incomingX(), closeTo(1, 0.01));
          expect(outgoing, findsOneWidget);
          await tester.tap(find.byTooltip('Arte anterior'));
          await tester.pump(const Duration(milliseconds: 90));
          expect(incomingX(), greaterThan(0));
          expect(outgoing, findsOneWidget);
          // The queued reverse begins only after the current pair finishes.
          await tester.pump(const Duration(milliseconds: 100));
          expect(incomingX(), lessThan(0));
          expect(outgoing, findsOneWidget);
          await tester.pumpAndSettle();
          expect(incoming, findsNothing);
          expect(outgoing, findsNothing);
        }
        expect(find.text('Arte 1 de 2'), findsOneWidget);
        expect(tester.widget<RawImage>(current).image, same(originalFrame));
        expect(providers[original.image]!.loads, 1);
        expect(providers[alternate.image]!.loads, 1);
        if (!reducedMotion) {
          await tester.tap(find.byTooltip('Próxima arte'));
          await tester.pump();
          expect(outgoing, findsOneWidget);
        }
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(
          (await DeckLibrary.load()).single.cards.single.alternateArt,
          isNull,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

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

  test('Oracle metadata is additive and preserves legacy deck documents', () {
    final legacy = LocalDeck.create('Legado').changeCard(sample(), 1);
    final raw = DeckLibrary.encode([legacy]);
    expect(raw, isNot(contains('oracleMetadata')));
    final restored = DeckLibrary.decode(raw).single;
    expect(restored.cards.single.functionalRoles, isNull);
    expect(DeckLibrary.encode([restored]), raw);

    final enriched = MesaCardArt.fromJson({
      ...cardJson(set: 'xyz'),
      'oracleMetadata': {'oracle_text': 'Draw two cards.'},
    })!;
    final updated = restored.changeCard(enriched, 1);
    expect(updated.count, 2);
    expect(updated.cards.single.id, restored.cards.single.id);
    expect(updated.cards.single.card.source, restored.cards.single.card.source);
    expect(updated.cards.single.functionalRoles, ['draw']);
    final roundTrip = DeckLibrary.decode(DeckLibrary.encode([updated])).single;
    expect(roundTrip.cards.single.functionalRoles, ['draw']);
    expect(roundTrip.cards.single.card.oracleMetadata?.text, 'Draw two cards.');
  });

  test(
    'Oracle roles distinguish wipe-only, multiple faces, and missing data',
    () {
      List<String>? roles(Object snapshot, {String? type = 'Sorcery'}) {
        final card = MesaCardArt.fromJson({
          ...cardJson(),
          'typeLine': type,
          'oracleMetadata': snapshot,
        })!;
        return LocalDeck.create('Teste')
            .changeCard(card, 1)
            .cards
            .single
            .functionalRoles;
      }

      expect(
        roles({
          'oracle_text':
              'This spell costs {1} less to cast for each creature. '
              'This spell deals 13 damage to each creature.',
        }),
        ['wipe'],
      );
      expect(
        roles({
          'card_faces': [
            {'oracle_text': 'Draw two cards.'},
            {'oracle_text': 'Counter target spell.'},
          ],
        }),
        ['draw', 'counter'],
      );
      expect(
        roles({
          'card_faces': [
            {'oracle_text': 'Draw two cards.'},
          ],
        }, type: 'Instant // Sorcery'),
        isNull,
      );
      for (final card in [
        {'oracle_text': 'Draw two cards.'},
        {'oracle_text': 'Draw two cards.', 'card_faces': []},
      ]) {
        expect(roles(card, type: 'Instant // Sorcery'), isNull);
      }
      expect(
        roles({
          'card_faces': [
            {'oracle_text': 'Draw two cards.'},
            {'oracle_text': 'Counter target spell.'},
          ],
        }, type: 'Instant // Sorcery'),
        ['draw', 'counter'],
      );
      expect(roles({'oracle_text': ''}), isEmpty);
      expect(roles({'oracle_text': 'Draw two cards.'}, type: null), isNull);
      expect(roles({'printed_text': 'Draw two cards.'}), isNull);
      expect(roles({'oracle_text': List.filled(4097, 'a').join()}), isNull);
      expect(
        roles({
          'card_faces': [
            {'oracle_text': 'Draw two cards.'},
            {'printed_text': 'Counter target spell.'},
          ],
        }),
        isNull,
      );
      expect(
        roles({
          'card_faces': List.generate(
            3,
            (_) => {'oracle_text': List.filled(3000, 'a').join()},
          ),
        }),
        isNull,
      );
      expect(
        roles({
          'card_faces': List.generate(9, (_) => {'oracle_text': ''}),
        }),
        isNull,
      );
    },
  );

  test(
    'explicit catalog search captures Oracle faces only when requested',
    () async {
      var calls = 0;
      MesaArtSearch search() => MesaArtSearch(
        get: (_, _) async {
          calls++;
          return http.Response(
            jsonEncode({
              'object': 'list',
              'data': [
                {
                  'name': 'Two faces',
                  'printed_name': 'Duas faces',
                  'lang': 'pt',
                  'type_line': 'Instant // Sorcery',
                  'artist': 'Artista sintético',
                  'scryfall_uri': cardJson()['source'],
                  'image_uris': {'art_crop': cardJson()['image']},
                  'card_faces': [
                    {
                      'oracle_text': 'Draw two cards.',
                      'printed_text': 'Texto localizado ignorado.',
                    },
                    {'oracle_text': 'Counter target spell.'},
                  ],
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        },
      );
      final normal = await search().search('Duas faces', catalog: true);
      expect(normal.single.oracleMetadata, isNull);
      final deckSearch = search();
      final captured = await deckSearch.search(
        'Duas faces',
        catalog: true,
        includeOracleText: true,
      );
      expect(captured.single.oracleMetadata?.faces, [
        'Draw two cards.',
        'Counter target spell.',
      ]);
      expect(
        await deckSearch.search(
          'Duas faces',
          catalog: true,
          includeOracleText: true,
        ),
        captured,
      );
      expect(calls, 2);
    },
  );

  test('catalog Oracle cache scope cannot collide with a user query', () async {
    var calls = 0;
    var now = DateTime.utc(2026, 12, 26);
    final search = MesaArtSearch(
      now: () => now,
      get: (_, _) async {
        calls++;
        return http.Response(
          jsonEncode({
            'object': 'list',
            'data': [
              {
                'name': 'Foo',
                'artist': 'Artista sintético',
                'type_line': 'Sorcery',
                'oracle_text': 'Draw two cards.',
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
    final plain = await search.search('oracle:foo', catalog: true);
    expect(plain.single.oracleMetadata, isNull);
    now = now.add(const Duration(seconds: 1));
    final enriched = await search.search(
      'foo',
      catalog: true,
      includeOracleText: true,
    );
    expect(enriched.single.oracleMetadata?.text, 'Draw two cards.');
    expect(await search.search('oracle:foo', catalog: true), plain);
    expect(
      await search.search('foo', catalog: true, includeOracleText: true),
      enriched,
    );
    expect(calls, 2);
  });

  testWidgets('local deck roles and unknown counts render without requests', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final known = MesaCardArt.fromJson({
      ...cardJson(),
      'oracleMetadata': {'oracle_text': 'Flying\nDraw two cards.'},
    })!;
    final unknown = MesaCardArt.fromJson({
      ...cardJson(set: 'xyz'),
      'name': 'Carta antiga',
      'oracleId': 'ab000000-0000-0000-0000-000000000002',
    })!;
    var deck = LocalDeck.create('Funções locais')
        .changeCard(known, 1)
        .changeCard(known, 1)
        .changeCard(unknown, 1);
    deck = deck.chooseCommander(deck.cards.first.id);
    final raw = DeckLibrary.encode([deck]);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(DeckLibrary.storageKey, raw);
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicDecksPage(
            artPreviewBuilder: (_) => const ColoredBox(color: Colors.pink),
            search: MesaArtSearch(
              get: (_, _) async {
                calls++;
                return http.Response('', 500);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Funções locais'));
    await tester.pumpAndSettle();
    expect(find.text('Comandante'), findsOneWidget);
    expect(find.text('Criaturas (1)'), findsOneWidget);
    expect(find.text('Funções: sem dados'), findsOneWidget);
    expect(find.text('1 carta sem dados'), findsOneWidget);
    final summary = find.byKey(ValueKey('deck-functional-roles-${deck.id}'));
    await tester.tap(summary);
    await tester.pumpAndSettle();
    final count = find.descendant(
      of: summary,
      matching: find.widgetWithText(ListTile, 'Compra de cartas'),
    );
    expect(
      find.descendant(of: count, matching: find.text('2')),
      findsOneWidget,
    );
    await tester.tap(count);
    await tester.pumpAndSettle();
    final matches = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(ListTile, known.name),
    );
    expect(matches, findsOneWidget);
    expect(
      find.descendant(of: matches, matching: find.text('×2')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(unknown.name),
      ),
      findsNothing,
    );
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    final evasion = find.descendant(
      of: summary,
      matching: find.widgetWithText(ListTile, 'Evasão'),
    );
    expect(
      find.descendant(of: evasion, matching: find.text('2')),
      findsOneWidget,
    );
    await tester.ensureVisible(evasion);
    await tester.tap(evasion);
    await tester.pumpAndSettle();
    expect(find.text('Evasão · função estimada'), findsOneWidget);
    final byIdentity = find.byKey(
      ValueKey('analysis-role-evasion-${deck.commanderRowId}'),
    );
    expect(byIdentity, findsOneWidget);
    await tester.tap(byIdentity);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(Chip, 'Evasão'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(prefs.getString(DeckLibrary.storageKey), raw);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('planeswalkers need explicit commander permission', () {
    bool eligible(String text) {
      final art = MesaCardArt.fromJson({
        ...cardJson(),
        'typeLine': 'Legendary Planeswalker — Test',
        'oracleMetadata': {'oracle_text': text},
      })!;
      return isDeckCommanderCandidate(DeckCard(newDeckId(), art, 1));
    }

    expect(eligible('Test can be your commander.'), isTrue);
    expect(eligible('Test pode ser seu comandante.'), isTrue);
    expect(eligible('If you control your commander, draw a card.'), isFalse);
    expect(eligible(''), isFalse);
  });

  test('commander type and main deck selection exclude tokens', () {
    DeckCard row(String type) {
      final art = MesaCardArt.fromJson({...cardJson(), 'typeLine': type})!;
      return DeckCard(newDeckId(), art, 1);
    }

    final leader = row('Legendary Artifact Creature — Cat');
    final token = row('Token Legendary Creature — Cat');
    final land = row('Legendary Land');
    expect(isDeckCommanderCandidate(leader), isTrue);
    expect(isDeckCommanderCandidate(token), isFalse);
    expect(isDeckCommanderCandidate(land), isFalse);
    expect(isDeckCommanderCandidate(row('Creature — Cat')), isFalse);
    expect(
      isDeckCommanderCandidate(row('Land // Legendary Creature')),
      isFalse,
    );
    final deck = LocalDeck(
      id: newDeckId(),
      name: 'Seleção',
      cards: [leader, token, land],
      sideboard: [row('Creature')],
      considering: [row('Artifact')],
    );
    expect(mainDeckSelectionIds(deck), {leader.id, land.id});
  });

  testWidgets('deck grid density, exact card popup and stable drawers', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    MesaCardArt fixture(String name, String set, String id, String type) =>
        MesaCardArt.fromJson({
          ...cardJson(set: set),
          'name': name,
          'oracleId': id,
          'typeLine': type,
        })!;
    final alpha = fixture(
      'Alfa',
      'abc',
      'ab000000-0000-0000-0000-000000000011',
      'Legendary Creature — Cat',
    );
    final zeta = fixture(
      'Zeta',
      'def',
      'ab000000-0000-0000-0000-000000000012',
      'Creature — Cat',
    );
    final land = fixture(
      'Terreno comum',
      'ghi',
      'ab000000-0000-0000-0000-000000000013',
      'Land',
    );
    final main = LocalDeck.create('Deck visual')
        .changeCard(zeta, 1)
        .changeCard(alpha, 1)
        .changeCard(land, 1);
    final reserve = fixture(
      'Carta reserva',
      'jkl',
      'ab000000-0000-0000-0000-000000000014',
      'Artifact',
    );
    final reserveId = newDeckId();
    final ownedId = main.cards
        .singleWhere((row) => row.card.name == alpha.name)
        .id;
    final deck = LocalDeck(
      id: main.id,
      name: main.name,
      revision: main.revision,
      cards: main.setOwned(ownedId, 1).cards,
      sideboard: [DeckCard(reserveId, reserve, 1)],
    );
    final alphaId = deck.cards
        .singleWhere((row) => row.card.name == alpha.name)
        .id;
    final zetaId = deck.cards
        .singleWhere((row) => row.card.name == zeta.name)
        .id;
    final landId = deck.cards
        .singleWhere((row) => row.card.name == land.name)
        .id;
    await DeckLibrary.save([deck], expected: const []);
    var catalogCalls = 0;
    final search = MesaArtSearch(
      get: (_, _) async {
        catalogCalls++;
        return http.Response('', 500);
      },
    );

    Widget app() => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(1.3)),
        child: child!,
      ),
      home: Scaffold(
        body: MiaugicDecksPage(
          search: search,
          artPreviewBuilder: (_) => const ColoredBox(color: Colors.pink),
        ),
      ),
    );
    Future<void> reveal(Finder finder, {double delta = 160}) async {
      await tester.scrollUntilVisible(
        finder,
        delta,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    Future<void> openDeck() async {
      await tester.tap(find.text('Deck visual'));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openDeck();
    final creatures = find.text('Criaturas (2)');
    final lands = find.text('Terrenos (1)');
    await reveal(find.text('Alfa'));
    expect(
      tester.getTopLeft(find.text('Alfa')).dy,
      lessThan(tester.getTopLeft(find.text('Zeta')).dy),
    );
    await reveal(lands);
    await tester.tap(lands);
    await tester.pumpAndSettle();
    await reveal(creatures, delta: -160);
    await tester.tap(creatures);
    await tester.pumpAndSettle();
    await reveal(lands);
    expect(find.text('Terreno comum'), findsNothing);
    expect(find.text('Alfa'), findsNothing);

    final grade = find.text('Grade de cartas');
    await reveal(grade, delta: -160);
    await tester.tap(grade);
    await tester.pumpAndSettle();
    await reveal(creatures);
    expect(find.byKey(ValueKey('deck-grid-card-$alphaId')), findsNothing);
    await reveal(lands);
    expect(find.byKey(ValueKey('deck-grid-card-$landId')), findsNothing);
    await reveal(creatures, delta: -160);
    await tester.tap(creatures);
    await tester.pumpAndSettle();

    final rows = find.byKey(const Key('deck-grid-rows'));
    final columns = find.byKey(const Key('deck-grid-columns'));
    await reveal(rows, delta: -160);
    await tester.tap(rows);
    await tester.pumpAndSettle();
    await tester.tap(find.text('4 linhas').last);
    await tester.pumpAndSettle();
    await reveal(columns, delta: -160);
    await tester.tap(columns);
    await tester.pumpAndSettle();
    await tester.tap(find.text('4 colunas').last);
    await tester.pumpAndSettle();

    final a = find.byKey(ValueKey('deck-grid-card-$alphaId'));
    final z = find.byKey(ValueKey('deck-grid-card-$zetaId'));
    await reveal(a);
    expect(z, findsOneWidget);
    final badge = find.byKey(ValueKey('deck-grid-owned-$alphaId'));
    expect(badge, findsOneWidget);
    expect(find.byKey(ValueKey('deck-grid-owned-$zetaId')), findsNothing);
    expect(
      find.descendant(of: badge, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
    expect(tester.getTopLeft(a).dy, closeTo(tester.getTopLeft(z).dy, 1));
    expect(tester.getTopLeft(a).dx, lessThan(tester.getTopLeft(z).dx));
    await tester.tap(a);
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Alfa')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Zeta')),
      findsNothing,
    );

    final plus = find.byTooltip('Adicionar uma cópia de Alfa');
    await tester.ensureVisible(plus);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(
      (await DeckLibrary.load()).single.cards
          .singleWhere((row) => row.id == alphaId)
          .quantity,
      2,
    );
    await tester.tap(find.byKey(const Key('deck-detail-actions-menu')));
    await tester.pumpAndSettle();
    final commander = find.text('Definir comandante');
    await tester.tap(commander);
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.commanderRowId, alphaId);
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    expect(catalogCalls, 0);

    await reveal(a);
    expect(
      find.descendant(of: badge, matching: find.byIcon(Icons.pie_chart)),
      findsOneWidget,
    );
    await reveal(find.text('Lista por nome'), delta: -160);
    await tester.tap(find.text('Lista por nome'));
    await tester.pumpAndSettle();
    await reveal(lands);
    expect(find.text('Terreno comum'), findsNothing);
    await reveal(find.text('Zeta'), delta: -160);
    await tester.tap(find.text('Zeta'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Zeta'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();

    await reveal(grade, delta: -160);
    await tester.tap(grade);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openDeck();
    await reveal(rows);
    expect(tester.widget<DropdownButton<int>>(rows).value, 4);
    expect(tester.widget<DropdownButton<int>>(columns).value, 4);
    final reserveTile = find.byKey(ValueKey('deck-grid-card-$reserveId'));
    await reveal(reserveTile);
    await tester.tap(reserveTile);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Definir comandante'),
      ),
      findsNothing,
    );
    final reservePlus = find.byTooltip('Adicionar uma cópia de Carta reserva');
    await tester.ensureVisible(reservePlus);
    await tester.tap(reservePlus);
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.sideboardCount, 2);
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    await reveal(find.text('Lista por nome'), delta: -160);
    await tester.tap(find.text('Lista por nome'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openDeck();
    expect(find.byKey(const Key('deck-grid-rows')), findsNothing);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Lista por nome'))
          .selected,
      isTrue,
    );
    expect(catalogCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'deck analysis opens the exact reserve card and refreshes after editing',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final card = MesaCardArt.fromJson({
        ...cardJson(),
        'oracleMetadata': {'oracle_text': 'Draw two cards.'},
        'analysisMetadata': {
          'cmc': 2.5,
          'colors': ['U'],
        },
      })!;
      final deck = LocalDeck.create('Deck analisado').changeCard(card, 1);
      final reserve = DeckCard(newDeckId(), card, 3);
      final withReserve = LocalDeck(
        id: deck.id,
        name: deck.name,
        revision: deck.revision,
        cards: deck.cards,
        sideboard: [reserve],
      );
      await DeckLibrary.save([withReserve], expected: const []);
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiaugicDecksPage(
              search: MesaArtSearch(
                get: (_, _) async {
                  calls++;
                  return http.Response('', 500);
                },
              ),
              artPreviewBuilder: (_) => const ColoredBox(color: Colors.pink),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deck analisado'));
      await tester.pumpAndSettle();
      final open = find.byKey(const Key('deck-analysis-open'));
      await _tapDeckControl(tester, deck.id, open, delta: -160);
      await tester.pumpAndSettle();
      expect(find.text('Mana média: 2,50'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Reserva'));
      await tester.pumpAndSettle();
      final role = find.byKey(const ValueKey('deck-analysis-role-draw'));
      await tester.ensureVisible(role);
      await tester.tap(role);
      await tester.pumpAndSettle();
      final exactReserve = find.byKey(
        ValueKey('analysis-role-draw-${reserve.id}'),
      );
      expect(exactReserve, findsOneWidget);
      expect(
        find.byKey(ValueKey('analysis-role-draw-${deck.cards.single.id}')),
        findsNothing,
      );
      expect(
        find.descendant(of: exactReserve, matching: find.text('×3')),
        findsOneWidget,
      );
      await tester.tap(exactReserve);
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text(card.name)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Definir comandante')),
        findsNothing,
      );
      final plus = find.descendant(
        of: dialog,
        matching: find.byTooltip('Adicionar uma cópia de ${card.name}'),
      );
      expect(plus, findsOneWidget);
      await tester.ensureVisible(plus);
      await tester.pumpAndSettle();
      expect(plus.hitTestable(), findsOneWidget);
      await tester.tap(plus.hitTestable());
      await tester.pumpAndSettle();
      final saved = (await DeckLibrary.load()).single;
      expect(saved.cards.single.quantity, 1);
      expect(saved.sideboard.single.quantity, 4);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      await _tapDeckControl(tester, deck.id, open, delta: -160);
      await tester.pumpAndSettle();
      expect(
        find.text('Principal: 1 · Comandante: 0 · Reserva: 4'),
        findsOneWidget,
      );
      expect(calls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ten selections keep the search viewport and footer usable', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final deck = LocalDeck.create('Busca');
    await DeckLibrary.save([deck], expected: const []);
    var calls = 0;
    final search = MesaArtSearch(
      get: (_, _) async {
        final id = (++calls).toString().padLeft(12, '0');
        return http.Response(
          jsonEncode({
            'object': 'list',
            'data': [
              {
                'name': 'Carta $calls',
                'artist': 'Artista',
                'lang': 'en',
                'type_line': 'Legendary Creature — Cat',
                'oracle_text': 'Draw two cards.',
                'oracle_id': 'ab000000-0000-0000-0000-$id',
                'scryfall_uri': 'https://scryfall.com/card/abc/$calls/carta',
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
        home: Scaffold(
          body: MiaugicDecksPage(
            search: search,
            artPreviewBuilder: (_) => const ColoredBox(color: Colors.pink),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(deck.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Adicionar carta'));
    await tester.pumpAndSettle();
    final drawer = find.byKey(const Key('deck-selection-drawer'));
    final list = find.byKey(const Key('deck-selection-list'));
    final confirm = find.byKey(const Key('deck-add-selection-confirm'));
    double? first;
    for (var i = 1; i <= 10; i++) {
      await tester.enterText(find.byType(TextField), 'Carta $i');
      await tester.tap(find.text('Pesquisar'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      first ??= tester.getTopLeft(drawer).dy;
      expect(tester.getTopLeft(drawer).dy, first);
      expect(list, findsNothing);
      expect(confirm.hitTestable(), findsOneWidget);
    }
    expect(find.text('Adicionar 10'), findsOneWidget);
    await tester.tap(drawer);
    await tester.pumpAndSettle();
    expect(list, findsOneWidget);
    await tester.tap(find.byTooltip('Remover Carta 1'));
    await tester.pumpAndSettle();
    expect(find.text('Adicionar 9'), findsOneWidget);
    await tester.drag(list, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remover Carta 10').hitTestable(), findsOneWidget);
    await tester.tap(drawer);
    await tester.pumpAndSettle();
    expect(list, findsNothing);
    expect(confirm.hitTestable(), findsOneWidget);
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
                'oracle_text': 'Draw two cards.',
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
    final created = (await DeckLibrary.load()).single;
    expect(created.name, 'Deck da Nana');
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
    await tester.pumpAndSettle();
    expect(result.hitTestable(), findsOneWidget);
    await tester.tap(result.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deck-add-selection-confirm')));
    await tester.pumpAndSettle();
    final added = (await DeckLibrary.load()).single.cards.single;
    expect(added.card.name, 'Carta de teste');
    expect(added.card.typeLine, 'Legendary Creature — Cat');
    expect(added.quantity, 1);
    expect(added.functionalRoles, ['draw']);
    expect(find.text('Criaturas (1)'), findsOneWidget);
    await _revealDeckControl(
      tester,
      created.id,
      find.widgetWithText(Chip, 'Compra de cartas'),
    );
    expect(find.widgetWithText(Chip, 'Compra de cartas'), findsOneWidget);
    expect(calls, 1);
    await _tapDeckRowMenuItem(
      tester,
      created.id,
      added.id,
      find.text('Definir comandante'),
    );
    await _revealDeckControl(
      tester,
      created.id,
      find.text('Comandante'),
      delta: -160,
    );
    expect(find.text('Comandante'), findsOneWidget);
    await _revealDeckControl(
      tester,
      created.id,
      find.text('1 carta · rascunho local'),
      delta: -160,
    );
    expect(find.text('1 carta · rascunho local'), findsOneWidget);
    expect(
      (await DeckLibrary.load()).single.commander?.card.name,
      'Carta de teste',
    );
    await _tapDeckMenuItem(
      tester,
      created.id,
      find.text('Renomear deck'),
      delta: -160,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Deck revisado');
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.name, 'Deck revisado');
    final remove = find.byTooltip('Remover uma cópia de Carta de teste');
    await _revealDeckControl(tester, created.id, remove);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip == 'Remover uma cópia de Carta de teste',
            ),
          )
          .onPressed,
      isNull,
    );
    await _tapDeckRowMenuItem(
      tester,
      created.id,
      added.id,
      find.text('Tirar comandante'),
    );
    await _tapDeckControl(tester, created.id, remove);
    await tester.pumpAndSettle();
    final updated = (await DeckLibrary.load()).single;
    expect(updated.count, 0);
    expect(updated.commander, isNull);
    expect(calls, 1);
    await _tapDeckControl(
      tester,
      created.id,
      find.text('Meus decks'),
      delta: -160,
    );
    await tester.pumpAndSettle();
    expect(find.text('Deck revisado'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
