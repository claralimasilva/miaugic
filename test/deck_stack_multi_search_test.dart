import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/card_favorites.dart';
import 'package:miaugic/cards_page.dart';
import 'package:miaugic/deck_card_stack.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/decks_page.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

MesaCardArt fixture(String name, int id) => MesaCardArt.fromJson({
  'name': name,
  'artist': 'Synthetic artist',
  'typeLine': 'Creature — Cat',
  'oracleId': 'ab000000-0000-0000-0000-00000000000$id',
  'image':
      'https://cards.scryfall.io/art_crop/front/a/b/ab000000-0000-0000-0000-00000000000$id.jpg',
  'source': 'https://scryfall.com/card/abc/$id/carta-$id',
})!;

Map<String, Object?> responseRow(MesaCardArt card) => {
  'name': card.name,
  'artist': card.artist,
  'type_line': card.typeLine,
  'oracle_id': card.oracleId,
  'lang': 'en',
  'scryfall_uri': card.source.toString(),
  'image_uris': {'art_crop': card.image.toString()},
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('stack exposes every title but renders only final portrait', (
    tester,
  ) async {
    final a = DeckCard('a', fixture('Alpha', 1), 2);
    final b = DeckCard('b', fixture('Beta', 2), 1);
    final rendered = <String>[];
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DeckCardStack(
              rows: [a, b],
              enabled: true,
              preview: (row) {
                rendered.add(row.id);
                return const SizedBox();
              },
              onOpen: (row) => opened.add(row.id),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('×2'), findsOneWidget);
    expect(rendered.toSet(), {'b'});
    await tester.tap(find.text('Alpha'));
    expect(opened, ['a']);
  });

  testWidgets(
    'multi-selection survives search changes and saves only after explicit confirmation',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(680, 1050);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = LocalDeck.create('Multi');
      await DeckLibrary.save([deck], expected: const []);
      final a = fixture('Alpha', 1);
      final b = fixture('Beta', 2);
      var requests = 0;
      var clock = DateTime(2026, 12, 27);
      final catalog = MesaArtSearch(
        now: () {
          clock = clock.add(const Duration(seconds: 1));
          return clock;
        },
        get: (uri, _) async {
          requests++;
          final card = (uri.queryParameters['q'] ?? '').contains('Alpha')
              ? a
              : b;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'object': 'list',
                'data': [responseRow(card)],
              }),
            ),
            200,
          );
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiaugicDecksPage(
              search: catalog,
              artPreviewBuilder: (_) => const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(deck.name));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Adicionar carta'));
      await tester.pumpAndSettle();
      Future<void> select(String name) async {
        await tester.enterText(find.byType(TextField), name);
        await tester.tap(find.text('Pesquisar'));
        await tester.pumpAndSettle();
        final tile = find.widgetWithText(ListTile, name);
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pumpAndSettle();
      }

      await select('Alpha');
      expect((await DeckLibrary.load()).single.count, 0);
      await select('Beta');
      expect(find.text('2 cartas selecionadas'), findsOneWidget);
      expect((await DeckLibrary.load()).single.count, 0);
      await tester.tap(find.byKey(const Key('deck-add-selection-confirm')));
      await tester.pumpAndSettle();
      expect(
        (await DeckLibrary.load()).single.cards
            .map((row) => row.card.name)
            .toSet(),
        {'Alpha', 'Beta'},
      );
      expect(requests, 2);
    },
  );

  testWidgets(
    'known card can target another stored deck without another lookup',
    (tester) async {
      final a = LocalDeck.create('Primeiro');
      final b = LocalDeck.create('Segundo');
      await DeckLibrary.save([a, b], expected: const []);
      final key = GlobalKey<MiaugicDecksPageState>();
      final search = MesaArtSearch(
        get: (_, _) async {
          fail('Using a known card must not repeat the search');
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiaugicDecksPage(key: key, search: search),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = key.currentState!.useSearchedCard(fixture('Alpha', 1));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Segundo').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Adicionar'));
      await tester.pumpAndSettle();
      await action;
      final saved = await DeckLibrary.load();
      expect(saved.first.count, 0);
      expect(saved.last.cards.single.card.name, 'Alpha');
    },
  );
  testWidgets(
    'known card retains Oracle text for decks but new favorite stays compact',
    (tester) async {
      final card = fixture('Alpha', 1);
      MesaCardArt? captured;
      final catalog = MesaArtSearch(
        get: (_, _) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'object': 'list',
              'data': [
                {...responseRow(card), 'oracle_text': 'Draw a card.'},
              ],
            }),
          ),
          200,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiaugicCardsPage(
              search: catalog,
              open: (_) async => true,
              onUseInDeck: (card) async {
                captured = card;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Alpha');
      await tester.tap(find.text('Buscar carta'));
      await tester.pumpAndSettle();
      final favorite = find.byTooltip('Favoritar carta');
      await tester.ensureVisible(favorite);
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      expect((await CardFavorites.load()).single.oracleMetadata, isNull);
      final use = find.text('Usar no deck');
      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(captured?.oracleMetadata, isNotNull);
    },
  );

  testWidgets(
    'deck search shows clear button, autocomplete suggestions, and camera scan',
    (tester) async {
      final deck = LocalDeck.create('Busca UX');
      await DeckLibrary.save([deck], expected: const []);
      final alpha = fixture('Alpha Bolt', 1);
      final requests = <Uri>[];
      final catalog = MesaArtSearch(
        get: (uri, _) async {
          requests.add(uri);
          if (uri.path == '/cards/autocomplete') {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'object': 'catalog',
                  'data': ['Alpha Bolt'],
                }),
              ),
              200,
            );
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'object': 'list',
                'data': [responseRow(alpha)],
              }),
            ),
            200,
          );
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiaugicDecksPage(
              search: catalog,
              captureCard: () async => ['2R', 'Alpha Bolt'],
              artPreviewBuilder: (_) => const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(deck.name));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Adicionar carta'));
      await tester.pumpAndSettle();

      // Clear button hidden while empty.
      expect(
        find.byKey(const ValueKey('deck-card-search-clear')),
        findsNothing,
      );
      final field = find.byType(TextField);
      await tester.enterText(field, 'Alp');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('deck-card-search-clear')),
        findsOneWidget,
      );

      // Debounced autocomplete suggestions appear and trigger search on tap.
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('deck-card-suggestions')),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(ListTile, 'Alpha Bolt'));
      await tester.pumpAndSettle();
      expect(requests.any((uri) => uri.path == '/cards/autocomplete'), isTrue);
      expect(find.widgetWithText(ListTile, 'Alpha Bolt'), findsOneWidget);

      // Clear button resets text and previous results.
      await tester.tap(find.byKey(const ValueKey('deck-card-search-clear')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller?.text, isEmpty);
      expect(find.widgetWithText(ListTile, 'Alpha Bolt'), findsNothing);

      // Camera scan opens shared review dialog and searches only after confirm.
      final beforeScan = requests.length;
      await tester.tap(find.byKey(const ValueKey('deck-card-scan')));
      await tester.pumpAndSettle();
      expect(find.text('Conferir carta fotografada'), findsOneWidget);
      expect(requests.length, beforeScan);
      await tester.tap(find.byKey(const ValueKey('miaugic-card-scan-clear')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('miaugic-card-scan-name')),
            )
            .controller
            ?.text,
        isEmpty,
      );
      await tester.enterText(
        find.byKey(const ValueKey('miaugic-card-scan-name')),
        'Alpha Bolt',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('miaugic-card-scan-confirm')));
      await tester.pumpAndSettle();
      expect(requests.length, beforeScan + 1);
      expect(find.widgetWithText(ListTile, 'Alpha Bolt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
