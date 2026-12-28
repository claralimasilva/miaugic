import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/deck_improvements.dart';
import 'package:miaugic/deck_analysis_panel.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/decks_page.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _id(int n) => 'ab000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

Map<String, Object?> _raw(
  int n, {
  List<String> colors = const ['U'],
  String legality = 'legal',
  String? price = '1.25',
  String oracle = 'Draw a card.',
}) => {
  'object': 'card',
  'id': _id(n),
  'oracle_id': _id(n),
  'name': 'Carta $n',
  'lang': 'en',
  'artist': 'Artista sintético',
  'set_name': 'Edição fictícia',
  'type_line': 'Creature — Cat',
  'oracle_text': oracle,
  'scryfall_uri': 'https://scryfall.com/card/syn/$n/carta',
  'image_uris': {
    'art_crop': 'https://cards.scryfall.io/art_crop/front/a/b/${_id(n)}.jpg',
    'normal': 'https://cards.scryfall.io/normal/front/a/b/${_id(n)}.jpg',
  },
  'cmc': 2,
  'colors': colors,
  'color_identity': colors,
  'legalities': {'commander': legality},
  'games': ['paper'],
  'prices': {'usd': price},
};

MesaCardArt _card(int n, {String oracle = 'Draw a card.'}) {
  final raw = _raw(n, oracle: oracle);
  return MesaCardArt.fromJson({
    'name': raw['name'],
    'artist': raw['artist'],
    'source': raw['scryfall_uri'],
    'image': (raw['image_uris'] as Map)['art_crop'],
    'cardPreview': (raw['image_uris'] as Map)['normal'],
    'oracleId': raw['oracle_id'],
    'typeLine': raw['type_line'],
    'oracleMetadata': raw,
    'analysisMetadata': raw,
  })!;
}

LocalDeck _fixture({int mainCopies = 1}) {
  final commander = DeckCard(
    newDeckId(),
    _card(1, oracle: 'Create a token. Draw a card.'),
    1,
  );
  return LocalDeck(
    id: newDeckId(),
    name: 'Deck sugestões',
    commanderRowId: commander.id,
    cards: [commander, DeckCard(newDeckId(), _card(2), mainCopies)],
    sideboard: [DeckCard(newDeckId(), _card(3), 1)],
  );
}

http.Response _page(List<Object?> cards, bool more) => http.Response(
  jsonEncode({
    'object': 'list',
    'data': cards,
    'has_more': more,
    'next_page': 'https://untrusted.invalid/not-used',
  }),
  200,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'explicit catalog pages, legality, identity, budget and duplicates',
    () async {
      var now = DateTime.utc(2026, 1, 1);
      final calls = <Uri>[];
      final catalog = MesaArtSearch(
        now: () => now,
        get: (uri, headers) async {
          calls.add(uri);
          expect(uri.scheme, 'https');
          expect(uri.host, 'api.scryfall.com');
          expect(uri.path, '/cards/search');
          expect(uri.queryParameters['q'], contains('commander:u legal:edh'));
          expect(uri.queryParameters['q'], contains('fo:"draw"'));
          expect(headers['Accept'], contains('application/json'));
          return uri.queryParameters['page'] == '1'
              ? _page([
                  _raw(2), _raw(3), // principal and reserve
                  _raw(4, colors: ['R']),
                  _raw(5, legality: 'banned'),
                  _raw(6, price: null),
                  _raw(7, price: '0.99'),
                  _raw(8, price: '30.00'),
                  _raw(9, oracle: 'Flying'),
                  for (int i = 10; i < 28; i++) _raw(i),
                ], true)
              : _page([_raw(7), _raw(29)], false);
        },
      );
      final deck = _fixture();
      final original = deck.toJson();
      expect(
        commanderImprovementCues(deck.commander!.card).first,
        MesaImprovementCue.tokens,
      );
      expect(calls, isEmpty);
      final first = await catalog.improvementPage(
        commanderColors: ['U'],
        cue: MesaImprovementCue.draw,
        page: 1,
      );
      expect(first.hasMore, isTrue);
      expect(first.cards.any((item) => item.card.oracleId == _id(4)), isFalse);
      expect(first.cards.any((item) => item.card.oracleId == _id(5)), isFalse);
      final visible = improvementMatches(
        deck: deck,
        cue: MesaImprovementCue.draw,
        candidates: first.cards,
        commanderColors: ['U'],
      );
      expect(visible.length, greaterThan(12));
      expect(visible.any((item) => item.card.oracleId == _id(2)), isFalse);
      expect(visible.any((item) => item.card.oracleId == _id(3)), isFalse);
      expect(visible.any((item) => item.card.oracleId == _id(9)), isFalse);
      expect(
        improvementMatches(
          deck: deck,
          cue: MesaImprovementCue.draw,
          candidates: first.cards,
          commanderColors: ['U'],
          maximumUsdCents: 100,
        ).map((item) => item.card.oracleId),
        [_id(7)],
      );
      expect(calls.length, 1);
      now = now.add(const Duration(seconds: 1));
      final next = await catalog.improvementPage(
        commanderColors: ['U'],
        cue: MesaImprovementCue.draw,
        page: 2,
      );
      expect(next.hasMore, isFalse);
      final combined = improvementMatches(
        deck: deck,
        cue: MesaImprovementCue.draw,
        candidates: [...first.cards, ...next.cards],
        commanderColors: ['U'],
      );
      expect(combined.where((item) => item.card.oracleId == _id(7)).length, 1);
      expect(combined.any((item) => item.card.oracleId == _id(29)), isTrue);
      expect(calls.map((uri) => uri.queryParameters['page']), ['1', '2']);
      await catalog.improvementPage(
        commanderColors: ['U'],
        cue: MesaImprovementCue.draw,
        page: 2,
      );
      expect(calls.length, 2);
      expect(deck.toJson(), original);
      expect(parseScryfallUsdCents(null), isNull);
      expect(parseScryfallUsdCents('-1'), isNull);
      expect(parseScryfallUsdCents('1.123'), isNull);
      expect(parseScryfallUsdCents('0.90'), 90);
    },
  );

  test(
    'new role filters are explicit Oracle-text queries and verify local roles',
    () async {
      final deck = _fixture();
      final roleCues = commanderImprovementCues(deck.commander!.card);
      expect(
        roleCues.where((cue) => cue.role != null).map((cue) => cue.role),
        containsAll([
          'evasion',
          'combat_control',
          'pump',
          'copy',
          'opponent_access',
          'selection',
          'win',
        ]),
      );
      expect(roleCues.any((cue) => cue.role == 'stax'), isFalse);
      var calls = 0;
      final catalog = MesaArtSearch(
        get: (uri, _) async {
          calls++;
          expect(uri.queryParameters['q'], contains('fo:"flying"'));
          return _page([
            _raw(40, oracle: 'Flying'),
            _raw(
              41,
              oracle: 'Whenever a creature with flying enters, draw a card.',
            ),
          ], false);
        },
      );
      final page = await catalog.improvementPage(
        commanderColors: ['U'],
        cue: MesaImprovementCue.evasion,
        page: 1,
      );
      final visible = improvementMatches(
        deck: deck,
        cue: MesaImprovementCue.evasion,
        candidates: page.cards,
        commanderColors: ['U'],
      );
      expect(visible.map((item) => item.card.oracleId), [_id(40)]);
      expect(estimatedRoles(visible.single.card), ['evasion']);
      expect(calls, 1);
      expect(
        matchesImprovementCue(
          _card(42, oracle: 'You win the game.'),
          MesaImprovementCue.win,
        ),
        isTrue,
      );
      expect(
        matchesImprovementCue(
          _card(43, oracle: 'Target player wins the game.'),
          MesaImprovementCue.win,
        ),
        isFalse,
      );
    },
  );

  test(
    'old unknown identities fail closed; rate limit does not retry',
    () async {
      final known = _fixture();
      final legacy = MesaCardArt.fromJson({
        'name': 'Carta sem ID',
        'artist': 'Artista fictício',
        'source': 'https://scryfall.com/card/syn/99/legacy',
        'image': 'https://cards.scryfall.io/art_crop/front/a/b/${_id(99)}.jpg',
      })!;
      final deck = LocalDeck(
        id: known.id,
        name: known.name,
        commanderRowId: known.commanderRowId,
        cards: [...known.cards, DeckCard(newDeckId(), legacy, 1)],
        sideboard: known.sideboard,
      );
      expect(hasConfirmedDeckIdentities(deck), isFalse);
      expect(missingFromDeck(deck, _card(4)), isFalse);
      expect(
        improvementMatches(
          deck: deck,
          cue: MesaImprovementCue.draw,
          candidates: [MesaImprovementCard(_card(4), 10)],
          commanderColors: ['U'],
        ),
        isEmpty,
      );
      var calls = 0;
      final catalog = MesaArtSearch(
        now: () => DateTime.utc(2026),
        get: (_, _) async {
          calls++;
          return http.Response('', 429, headers: {'retry-after': '120'});
        },
      );
      await expectLater(
        catalog.improvementPage(
          commanderColors: ['U'],
          cue: MesaImprovementCue.draw,
          page: 1,
        ),
        throwsA(isA<MesaArtSearchProblem>()),
      );
      await expectLater(
        catalog.improvementPage(
          commanderColors: ['U'],
          cue: MesaImprovementCue.draw,
          page: 1,
        ),
        throwsA(isA<MesaArtSearchProblem>()),
      );
      expect(calls, 1);
    },
  );

  test(
    'multi-category catalog search is one bounded cached OR query',
    () async {
      final requests = <Uri>[];
      final catalog = MesaArtSearch(
        now: () => DateTime.utc(2026),
        get: (uri, _) async {
          requests.add(uri);
          return _page([
            _raw(4, oracle: 'Create a token.'),
            _raw(5),
            _raw(6, legality: 'banned'),
            _raw(7, colors: ['R']),
          ], false);
        },
      );
      final first = await catalog.improvementPage(
        commanderColors: ['U'],
        cues: [MesaImprovementCue.draw, MesaImprovementCue.tokens],
        page: 1,
      );
      expect(requests, hasLength(1));
      expect(requests.single.host, 'api.scryfall.com');
      expect(
        requests.single.queryParameters['q'],
        contains('commander:u legal:edh'),
      );
      expect(
        requests.single.queryParameters['q'],
        contains('fo:"draw" OR fo:"token"'),
      );
      expect(first.cards.map((item) => item.card.oracleId), [_id(4), _id(5)]);
      final cached = await catalog.improvementPage(
        commanderColors: ['U'],
        cues: [MesaImprovementCue.tokens, MesaImprovementCue.draw],
        page: 1,
      );
      expect(cached, same(first));
      expect(requests, hasLength(1));
      for (final invalid in [
        <MesaImprovementCue>[],
        [MesaImprovementCue.draw, MesaImprovementCue.draw],
      ]) {
        await expectLater(
          catalog.improvementPage(
            commanderColors: ['U'],
            cues: invalid,
            page: 1,
          ),
          throwsA(isA<MesaArtSearchProblem>()),
        );
      }
      expect(requests, hasLength(1));
    },
  );

  test('one explicit replacement preserves commander, reserve and total', () {
    final full = _fixture(mainCopies: 99);
    final candidate = _card(4);
    expect(full.count, 100);
    final grown = applyDeckCardAddition(full, candidate, requireMissing: true);
    expect(grown.count, 101);
    expect(grown.commanderRowId, full.commanderRowId);
    expect(grown.sideboard.single.toJson(), full.sideboard.single.toJson());
    final draft = _fixture(mainCopies: 98);
    final exactly = applyDeckCardAddition(
      draft,
      candidate,
      requireMissing: true,
    );
    expect(exactly.count, 100);
    expect(
      DeckLibrary.decode(DeckLibrary.encode([draft, grown]))
          .map((d) => d.count),
      [99, 101],
    );
    expect(
      () => applyDeckCardAddition(
        full,
        candidate,
        removeRowId: full.commanderRowId,
      ),
      throwsFormatException,
    );
    expect(
      () => applyDeckCardAddition(
        full,
        candidate,
        removeRowId: full.sideboard.single.id,
      ),
      throwsFormatException,
    );
    expect(
      () => applyDeckCardAddition(
        full,
        full.sideboard.single.card,
        removeRowId: full.cards.last.id,
        requireMissing: true,
      ),
      throwsFormatException,
    );
    final next = applyDeckCardAddition(
      full,
      candidate,
      removeRowId: full.cards.last.id,
      requireMissing: true,
    );
    expect(next.count, 100);
    expect(next.revision, full.revision + 1);
    expect(next.commanderRowId, full.commanderRowId);
    expect(next.sideboard.single.toJson(), full.sideboard.single.toJson());
    expect(
      next.cards.singleWhere((row) => row.id == full.cards.last.id).quantity,
      98,
    );
    expect(
      next.cards
          .singleWhere((row) => row.card.oracleId == candidate.oracleId)
          .quantity,
      1,
    );
    expect(full.cards.last.quantity, 99);
  });

  testWidgets('Commander size warning is advisory for 99 and 101 cards', (
    tester,
  ) async {
    for (final count in [99, 100, 101]) {
      final deck = _fixture(mainCopies: count - 1);
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(count),
          home: Scaffold(
            body: SingleChildScrollView(child: DeckAnalysisPanel(deck: deck)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('deck-commander-size-warning')),
        count == 100 ? findsNothing : findsOneWidget,
      );
    }
  });

  testWidgets('land is labeled Terreno, not an unidentified function', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 1100);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final land = MesaCardArt.fromJson({
      ..._card(33).toJson(),
      'typeLine': 'Basic Land — Island',
      'oracleMetadata': {'oracle_text': ''},
    })!;
    final deck = LocalDeck.create('Teste terreno').changeCard(land, 1);
    await DeckLibrary.save([deck], expected: const []);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: MiaugicDecksPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Teste terreno'));
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(Card, land.name);
    expect(tile, findsOneWidget);
    expect(
      find.descendant(of: tile, matching: find.text('Terreno')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tile,
        matching: find.text('Funções: nenhuma identificada'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(of: tile, matching: find.text('Funções: sem dados')),
      findsNothing,
    );
  });

  testWidgets(
    'full deck recommends automatically, retains filters on reopen, and confirms both previews',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final full = _fixture(mainCopies: 99);
      await DeckLibrary.save([full], expected: const []);
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiaugicDecksPage(
              search: MesaArtSearch(
                get: (_, _) async {
                  calls++;
                  return _page([_raw(4, oracle: 'Create a token.')], false);
                },
              ),
              artPreviewBuilder: (card) => ColoredBox(
                key: ValueKey('preview-${card.oracleId}'),
                color: Colors.pink,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deck sugestões'));
      await tester.pumpAndSettle();
      final improvements = find.byKey(const Key('deck-improvements-open'));
      await tester.ensureVisible(improvements);
      await tester.pumpAndSettle();
      expect(improvements.hitTestable(), findsOneWidget);
      await tester.tap(improvements.hitTestable());
      await tester.pumpAndSettle();
      expect(calls, 1);
      final resultsScroll = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      expect(resultsScroll, findsOneWidget);
      final category = find.byKey(
        const ValueKey('deck-improvement-category-recommended'),
      );
      expect(
        tester.widget<DropdownButtonFormField<String>>(category).initialValue,
        'recommended',
      );
      expect(find.text('Recomendadas para este deck'), findsOneWidget);
      final toggle = find.byKey(const Key('deck-improvement-limit-price'));
      final price = find.byKey(const Key('deck-improvement-price'));
      Future<void> togglePrice() async {
        await Scrollable.ensureVisible(tester.element(toggle), alignment: .5);
        await tester.pumpAndSettle();
        final control = find.descendant(
          of: toggle,
          matching: find.byType(Checkbox),
        );
        await tester.tap(control.hitTestable());
        await tester.pumpAndSettle();
      }

      expect(price, findsNothing);
      await togglePrice();
      expect(price, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(price), alignment: .5);
      await tester.pumpAndSettle();
      await tester.enterText(price, '0,50');
      await tester.pumpAndSettle();
      await togglePrice();
      expect(price, findsNothing);
      expect(calls, 1);
      Navigator.of(tester.element(resultsScroll)).pop();
      await tester.pumpAndSettle();
      await tester.ensureVisible(improvements);
      await tester.tap(improvements.hitTestable());
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(price, findsNothing);
      expect(
        find.text('1 sugestões das 1 páginas consultadas.'),
        findsOneWidget,
      );
      await togglePrice();
      expect(tester.widget<TextField>(price).controller!.text, '0,50');
      expect(
        find.text('0 sugestões das 1 páginas consultadas.'),
        findsOneWidget,
      );
      await togglePrice();
      expect(price, findsNothing);
      expect(
        find.text('1 sugestões das 1 páginas consultadas.'),
        findsOneWidget,
      );
      expect(calls, 1);
      final candidate = find.byKey(ValueKey('deck-improvement-${_id(4)}'));
      await tester.scrollUntilVisible(
        candidate,
        160,
        scrollable: resultsScroll,
      );
      await tester.pumpAndSettle();
      expect(candidate, findsOneWidget);
      await togglePrice();
      final budget = price;
      await Scrollable.ensureVisible(tester.element(budget), alignment: .5);
      await tester.pumpAndSettle();
      await tester.enterText(budget, '0,50');
      await tester.pumpAndSettle();
      expect(candidate, findsNothing);
      expect(
        find.text(
          'Nenhuma carta nova atende aos filtros nas páginas consultadas.',
        ),
        findsOneWidget,
      );
      expect(calls, 1);
      await tester.enterText(budget, '');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        candidate,
        160,
        scrollable: resultsScroll,
      );
      await tester.pumpAndSettle();
      expect(candidate, findsOneWidget);
      expect(candidate.hitTestable(), findsOneWidget);
      await tester.tap(candidate.hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Escolher troca'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('deck-replace-${full.commanderRowId}')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('deck-replace-${full.sideboard.single.id}')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(ValueKey('deck-replace-${full.cards.last.id}')),
      );
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.byKey(ValueKey('preview-${_id(2)}')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.byKey(ValueKey('preview-${_id(4)}')),
        ),
        findsOneWidget,
      );
      expect((await DeckLibrary.load()).single.toJson(), full.toJson());
      await tester.tap(find.text('Confirmar troca'));
      await tester.pumpAndSettle();
      final saved = (await DeckLibrary.load()).single;
      expect(saved.count, 100);
      expect(saved.cards.last.card.oracleId, _id(4));
      expect(saved.commanderRowId, full.commanderRowId);
      expect(saved.sideboard.single.id, full.sideboard.single.id);
      expect(calls, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
