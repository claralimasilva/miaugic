import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/card_functional_roles.dart';
import 'package:miaugic/deck_analysis.dart';
import 'package:miaugic/deck_analysis_panel.dart';
import 'package:miaugic/deck_import.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/mesa_card_art.dart';

String _uuid(int number) =>
    'ab000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

Map<String, Object?> _cardJson(
  int number, {
  String? type,
  String? oracle,
  Map<String, Object?>? stats,
}) => {
  'name': 'Carta $number',
  'artist': 'Artista sintético',
  'image': 'https://cards.scryfall.io/art_crop/front/a/b/${_uuid(number)}.jpg',
  'source': 'https://scryfall.com/card/syn/$number/card',
  'oracleId': _uuid(number),
  if (type != null) 'typeLine': type,
  if (oracle != null) 'oracleMetadata': {'oracle_text': oracle},
  if (stats != null) 'analysisMetadata': stats,
};

DeckCard _row(
  int number,
  int quantity, {
  String? type,
  String? oracle,
  Map<String, Object?>? stats,
  int? identity,
}) => DeckCard(
  _uuid(number + 100),
  MesaCardArt.fromJson(
    _cardJson(identity ?? number, type: type, oracle: oracle, stats: stats),
  )!,
  quantity,
);

LocalDeck _fixture() {
  final commander = _row(
    1,
    2,
    type: 'Legendary Creature — Cat',
    oracle: 'Draw a card.',
    stats: {
      'cmc': 3.5,
      'colors': ['U'],
      'color_identity': ['U', 'R'],
    },
  );
  final ramp = _row(
    2,
    2,
    type: 'Artifact Creature — Cat',
    oracle: 'Add {G}. Draw a card.',
    stats: {
      'cmc': 2,
      'colors': ['G', 'R'],
    },
  );
  final land = _row(
    3,
    4,
    type: 'Basic Land — Forest',
    oracle: '',
    stats: {'cmc': 0, 'colors': []},
  );
  final unknown = _row(4, 2, type: 'Sorcery');
  return LocalDeck(
    id: _uuid(999),
    name: 'Fixture',
    cards: [commander, ramp, land, unknown],
    commanderRowId: commander.id,
    sideboard: [
      _row(
        5,
        3,
        identity: 2,
        type: 'Artifact Creature — Cat',
        oracle: 'Add {G}. Draw a card.',
        stats: {
          'cmc': 2,
          'colors': ['G', 'R'],
        },
      ),
    ],
  );
}

void main() {
  test(
    'transform cards use explicit front colors only and preserve known values',
    () {
      final original = MesaCardArt.fromJson(
        _cardJson(
          1,
          type: 'Creature — Cat',
          stats: {
            'cmc': 2,
            'layout': 'transform',
            'card_faces': [
              {
                'colors': ['U'],
              },
              {
                'colors': ['R'],
              },
            ],
            'color_identity': ['U', 'R'],
          },
        ),
      )!;
      expect(original.analysisMetadata?.colors, ['U']);
      expect(original.analysisMetadata?.manaValue, 2);
      final other = MesaCardArt.fromJson(
        _cardJson(
          2,
          stats: {
            'cmc': 9,
            'colors': ['R'],
          },
        ),
      )!;
      expect(original.withCatalogAnalysis(other), same(original));
      final legacy = MesaCardArt.fromJson(
        _cardJson(1, type: 'Creature — Cat'),
      )!;
      final enriched = legacy.withCatalogAnalysis(original);
      expect(enriched.analysisMetadata?.colors, ['U']);
      expect(enriched.analysisMetadata?.manaValue, 2);
      expect(enriched.source, legacy.source);
    },
  );

  test('weighted decimal average excludes lands and unconfirmed values', () {
    final deck = _fixture();
    final original = deck.toJson();
    final result = analyzeDeck(deck);
    expect(result.active.total, 10);
    expect(result.main.total, 8);
    expect(result.commander.total, 2);
    expect(result.reserve.total, 3);
    expect(result.active.lands, 4);
    expect(result.active.knownNonlandMana, 4);
    expect(result.active.unknownMana, 2);
    expect(result.active.meanMana, 2.75);
    expect(result.main.meanMana, 2);
    expect(result.commander.meanMana, 3.5);
    expect(result.reserve.meanMana, 2);
    expect(result.active.curve.map((bin) => bin.manaValue), [2, 3.5]);
    expect(result.active.curve.map((bin) => bin.quantity), [2, 2]);
    expect(result.active.curve.first.counts[DeckAnalysisColor.multicolor], 2);
    expect(result.active.curve.last.counts[DeckAnalysisColor.blue], 2);
    expect(result.active.types['Artefato + Criatura'], 2);
    expect(result.active.types['Terreno'], 4);
    expect(result.active.types.values.fold<int>(0, (a, b) => a + b), 10);
    expect(result.active.colors[DeckAnalysisColor.colorless], 4);
    expect(result.active.colors[DeckAnalysisColor.unknown], 2);
    expect(result.active.colors.values.fold<int>(0, (a, b) => a + b), 10);
    expect(deck.toJson(), original);
  });

  test('roles expose exact matching copies without counting reserve twice', () {
    final result = analyzeDeck(_fixture());
    expect(result.active.roleCount('draw'), 4);
    expect(result.active.roleCount('ramp'), 2);
    expect(result.reserve.roleCount('draw'), 3);
    expect(result.commander.roleCount('draw'), 2);
    expect(result.active.unknownRoles, 2);
    expect(result.active.noEstimatedRole, 0);
    expect(result.active.roleCards['draw']!.map((entry) => entry.area), [
      DeckAnalysisArea.commander,
      DeckAnalysisArea.main,
    ]);
    expect(result.active.roleCards['draw']!.map((entry) => entry.quantity), [
      2,
      2,
    ]);
    expect(result.active.roleCards['ramp']!.single.row.card.name, 'Carta 2');
    expect(
      result.reserve.roleCards['ramp']!.single.area,
      DeckAnalysisArea.reserve,
    );
    expect(result.active.roleCount('counter'), 0);
    expect(result.active.roleCards['counter'], isEmpty);
  });

  test('lands, missing Oracle and known unclassified cards stay separate', () {
    final partialFaces = MesaCardArt.fromJson(
      _cardJson(38, type: 'Creature — Cat // Sorcery', oracle: 'Draw a card.'),
    )!;
    expect(partialFaces.oracleMetadata, isNull);
    final invalidOracle = _cardJson(34, type: 'Sorcery')
      ..['oracleMetadata'] = {'oracle_text': false};
    final deck = LocalDeck(
      id: _uuid(998),
      name: 'Cobertura',
      cards: [
        _row(30, 30, type: 'Basic Land — Forest'),
        _row(31, 5, type: 'Land — Desert', oracle: '{T}: Add {C}.'),
        _row(32, 3, type: 'Creature — Cat', oracle: ''),
        _row(
          33,
          2,
          type: 'Creature — Cat',
          oracle: 'This creature has no abilities.',
        ),
        DeckCard(_uuid(134), MesaCardArt.fromJson(invalidOracle)!, 4),
        _row(35, 2, type: 'Sorcery'),
        _row(36, 1, oracle: 'Draw a card.'),
        _row(37, 2, type: 'Sorcery', oracle: 'Draw a card.'),
      ],
    );
    final summary = analyzeDeck(deck).active;
    expect(summary.total, 49);
    expect(summary.lands, 35);
    expect(summary.types['Terreno'], 35);
    expect(summary.noEstimatedRole, 5);
    expect(summary.unknownRoles, 7);
    expect(summary.roleCount('draw'), 2);
    expect(summary.roleCount('ramp'), 0);
  });

  test('v2 display roles have exact contributors and never serialize as manual roles', () {
    final examples = {
      'evasion': 'Flying',
      'combat_control': 'Goad target creature.',
      'pump': 'This creature gets +1/+1.',
      'copy': 'Copy target activated ability.',
      'opponent_access': "Exile the top card of target opponent's library. You may cast that card this turn.",
      'selection': 'Scry 2.',
      'win': 'At the beginning of your upkeep, if you control ten Cats, you win the game.',
    };
    final entries = examples.entries.toList();
    final rows = [
      for (var index = 0; index < entries.length; index++)
        _row(
          50 + index,
          index + 1,
          type: 'Creature — Cat',
          oracle: entries[index].value,
        ),
    ];
    final deck = LocalDeck(
      id: _uuid(998),
      name: 'Funções v2',
      cards: [
        ...rows,
        _row(70, 3, type: 'Basic Land — Forest'),
        _row(71, 2, type: 'Sorcery'),
      ],
    );
    final raw = DeckLibrary.encode([deck]);
    final summary = analyzeDeck(deck).active;
    expect(cardFunctionalRoleKeys.length, 17);
    expect(cardDisplayRoleKeys.length, 23);
    expect(deckAnalysisRoleLabels.keys.toSet(), cardDisplayRoleKeys.toSet());
    expect(deckAnalysisRoleLabel('win'), 'Vitória / finalização');
    expect(deckAnalysisRoleLabel('unexpected'), 'unexpected');
    for (var index = 0; index < entries.length; index++) {
      final role = entries[index].key;
      expect(rows[index].functionalRoles, contains(role));
      expect(summary.roleCount(role), index + 1);
      expect(summary.roleCards[role]!.single.row.id, rows[index].id);
    }
    expect(summary.lands, 3);
    expect(summary.unknownRoles, 2);
    expect(summary.noEstimatedRole, 0);
    expect(raw, isNot(contains('"functions"')));
    expect(raw, isNot(contains('"functionalRoles"')));
    final restored = DeckLibrary.decode(raw).single;
    expect(analyzeDeck(restored).active.roleCount('evasion'), 1);
    expect(DeckLibrary.encode([restored]), raw);
    expect(DeckLibrary.encode([deck]), raw);
  });

  testWidgets('new display role opens the matching contributor', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final row = _row(77, 2, type: 'Creature — Cat', oracle: 'Flying');
    final other = _row(78, 1, type: 'Sorcery', oracle: 'Scry 2.');
    final deck = LocalDeck(
      id: _uuid(991),
      name: 'Funções v2',
      cards: [row, other],
    );
    final original = DeckLibrary.encode([deck]);
    DeckAnalysisEntry? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DeckAnalysisPanel(
              deck: deck,
              openCard: (entry) async {
                selected = entry;
              },
            ),
          ),
        ),
      ),
    );
    final role = find.byKey(const ValueKey('deck-analysis-role-evasion'));
    await tester.ensureVisible(role);
    await tester.tap(role);
    await tester.pumpAndSettle();
    expect(find.text('2 cópias nesta seção.'), findsOneWidget);
    final contributor = find.byKey(ValueKey('analysis-role-evasion-${row.id}'));
    expect(contributor, findsOneWidget);
    expect(
      find.byKey(ValueKey('analysis-role-evasion-${other.id}')),
      findsNothing,
    );
    await tester.tap(contributor);
    await tester.pumpAndSettle();
    expect(selected?.row.id, row.id);
    expect(selected?.quantity, 2);
    expect(DeckLibrary.encode([deck]), original);
    expect(tester.takeException(), isNull);
  });

  test('actual wipe is counted independently; invalid and old metadata stay unknown', () {
    final wipe = _row(
      11,
      2,
      type: 'Sorcery',
      oracle: 'Destroy all creatures.',
      stats: {
        'cmc': 5,
        'colors': ['R'],
      },
    );
    final invalid = MesaCardArt.fromJson(
      _cardJson(
        12,
        stats: {
          'cmc': '3',
          'colors': ['R', 'R'],
          'color_identity': [],
        },
      ),
    )!;
    expect(invalid.analysisMetadata?.manaValue, isNull);
    expect(invalid.analysisMetadata?.colors, isNull);
    expect(invalid.analysisMetadata?.colorIdentity, isEmpty);
    final legacy = _row(13, 1);
    final deck = LocalDeck(
      id: _uuid(999),
      name: 'Legacy',
      cards: [wipe, DeckCard(_uuid(112), invalid, 1), legacy],
    );
    final restored = LocalDeck.decode(jsonDecode(jsonEncode(deck.toJson())));
    expect(restored.cards.last.card.analysisMetadata, isNull);
    expect(restored.cards.first.card.analysisMetadata?.manaValue, 5);
    final summary = analyzeDeck(restored).active;
    expect(summary.meanMana, 5);
    expect(summary.unknownMana, 2);
    expect(summary.roleCount('wipe'), 2);
    expect(summary.roleCount('cost'), 0);
    expect(summary.types[deckAnalysisUnknownType], 2);

    final empty = analyzeDeck(LocalDeck.create('Vazio')).active;
    expect(empty.meanMana, isNull);
    expect(empty.curve, isEmpty);
  });

  test(
    'catalog search and import retain only confirmed statistical fields',
    () async {
      final raw = {
        'object': 'card',
        'id': _uuid(20),
        'name': 'Carta 20',
        'artist': 'Artista sintético',
        'oracle_id': _uuid(20),
        'type_line': 'Creature — Cat',
        'oracle_text': 'Draw a card.',
        'set': 'syn',
        'collector_number': '20',
        'scryfall_uri': 'https://scryfall.com/card/syn/20/card',
        'image_uris': {
          'art_crop':
              'https://cards.scryfall.io/art_crop/front/a/b/${_uuid(20)}.jpg',
        },
        'cmc': 1.5,
        'colors': ['W'],
        'color_identity': ['W', 'U'],
        'unrelated': 'do not persist',
      };
      var requests = 0;
      http.Response response() => http.Response(
        jsonEncode({
          'object': 'list',
          'data': [raw],
          'not_found': [],
        }),
        200,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );
      final search = MesaArtSearch(
        get: (_, _) async {
          requests++;
          return response();
        },
      );
      final found = await search.search(
        'Carta 20',
        catalog: true,
        includeOracleText: true,
      );
      expect(requests, 1);
      expect(found.single.analysisMetadata?.toJson(), {
        'cmc': 1.5,
        'colors': ['W'],
        'color_identity': ['W', 'U'],
      });
      final review = await DeckImportCatalog(
        post: (uri, _, _) async {
          expect(uri.path, '/cards/collection');
          requests++;
          return response();
        },
      ).resolve(DeckImportList.parse('2 Carta 20 (SYN) 20'));
      expect(review.complete, isTrue);
      final imported = review.newDeck('Importado');
      expect(requests, 2);
      final loaded = LocalDeck.decode(
        jsonDecode(jsonEncode(imported.toJson())),
      );
      expect(loaded.cards.single.card.analysisMetadata?.manaValue, 1.5);
      expect(analyzeDeck(loaded).active.meanMana, 1.5);
      expect(analyzeDeck(loaded).active.knownNonlandMana, 2);
      expect(requests, 2);
    },
  );

  testWidgets(
    'role details list matching rows, area, quantity and open callback',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      DeckAnalysisEntry? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DeckAnalysisPanel(
                deck: _fixture(),
                openCard: (entry) async {
                  opened = entry;
                },
              ),
            ),
          ),
        ),
      );
      expect(find.text('Mana média: 2,75'), findsOneWidget);
      final role = find.byKey(const ValueKey('deck-analysis-role-draw'));
      await tester.ensureVisible(role);
      await tester.tap(role);
      await tester.pumpAndSettle();
      expect(find.text('4 cópias nesta seção.'), findsOneWidget);
      final commander = find.widgetWithText(ListTile, 'Carta 1');
      final main = find.widgetWithText(ListTile, 'Carta 2');
      expect(commander, findsOneWidget);
      expect(main, findsOneWidget);
      expect(
        find.descendant(of: commander, matching: find.text('×2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: main, matching: find.text('×2')),
        findsOneWidget,
      );
      expect(find.text('×3'), findsNothing);
      await tester.tap(main);
      await tester.pumpAndSettle();
      expect(opened?.row.card.name, 'Carta 2');
      expect(opened?.quantity, 2);
      expect(opened?.area, DeckAnalysisArea.main);
      expect(tester.takeException(), isNull);
    },
  );
}
