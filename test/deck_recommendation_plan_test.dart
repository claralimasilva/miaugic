import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/deck_improvements.dart';
import 'package:miaugic/deck_recommendation_plan.dart';
import 'package:miaugic/mesa_card_art.dart';

String _oracleId(int n) =>
    'aa000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

MesaCardArt _card(
  int n, {
  String? oracle,
  String type = 'Creature — Cat',
  List<String>? identity = const ['U'],
  bool knownId = true,
}) => MesaCardArt.fromJson({
  'name': 'Gato $n',
  'artist': 'Arte sintética',
  'source': 'https://scryfall.com/card/cat/$n/gato',
  'image': 'https://cards.scryfall.io/art_crop/front/a/a/${_oracleId(n)}.jpg',
  if (knownId) 'oracleId': _oracleId(n),
  'typeLine': type,
  if (oracle != null) 'oracleMetadata': {'oracle_text': oracle},
  if (identity != null) 'analysisMetadata': {'color_identity': identity},
})!;

LocalDeck _fixture({bool missingId = false, bool missingColors = false}) {
  final commander = DeckCard(
    'commander',
    _card(
      1,
      oracle: 'Create a 1/1 Cat creature token. Draw a card.',
      identity: missingColors ? null : const ['U'],
    ),
    2,
  );
  return LocalDeck(
    id: 'deck',
    name: 'Gatos',
    commanderRowId: commander.id,
    cards: [
      commander,
      DeckCard('main', _card(2, oracle: 'Draw a card.'), 3),
      DeckCard('unknown', _card(3, knownId: !missingId), 4),
      DeckCard('land', _card(4, type: 'Land'), 5),
    ],
    sideboard: [DeckCard('reserve', _card(5, oracle: 'Draw two cards.'), 7)],
  );
}

void main() {
  test('fetchlands with impossible target colors are not recommended', () {
    final leader = DeckCard(
      'leader',
      _card(50, oracle: 'Sacrifice a creature.', identity: ['B']),
      1,
    );
    final deck = LocalDeck(
      id: 'mono-black',
      name: 'Mono preta',
      commanderRowId: leader.id,
      cards: [leader],
    );
    MesaCardArt land(int id, String oracle) =>
        _card(id, oracle: oracle, type: 'Land', identity: []);
    final incompatible = land(
      51,
      '{T}, Pay 1 life, Sacrifice this land: Search your library for a Plains '
      'or Island card, put it onto the battlefield, then shuffle.',
    );
    final compatible = land(
      52,
      '{T}, Pay 1 life, Sacrifice this land: Search your library for a Swamp '
      'or Island card, put it onto the battlefield, then shuffle.',
    );
    final generic = land(
      53,
      '{T}, Sacrifice this land: Search your library for a basic land card, '
      'put it onto the battlefield tapped, then shuffle.',
    );
    final utility = land(54, '{T}, Sacrifice this land: Draw a card.');
    final multiAbility = land(
      55,
      '{T}: Add {C}.\n'
      '{T}, Pay 1 life, Sacrifice this land: Search your library for a Plains '
      'or Island card, put it onto the battlefield, then shuffle.',
    );
    expect(hasCompatibleFetchTarget(incompatible, ['B']), isFalse);
    expect(hasCompatibleFetchTarget(incompatible, ['U', 'B']), isTrue);
    expect(hasCompatibleFetchTarget(compatible, ['B']), isTrue);
    expect(hasCompatibleFetchTarget(generic, ['B']), isTrue);
    expect(hasCompatibleFetchTarget(utility, ['B']), isTrue);
    expect(hasCompatibleFetchTarget(multiAbility, ['B']), isTrue);
    final candidates = [
      for (final card in [
        incompatible,
        compatible,
        generic,
        utility,
        multiAbility,
      ])
        MesaImprovementCard(card, 10),
    ];
    final plan = planDeckRecommendations(deck);
    final query = plan.query(MesaImprovementCue.sacrifice)!;
    expect(
      plan
          .matches(query: query, candidates: candidates)
          .map((item) => item.card.oracleId),
      [_oracleId(52), _oracleId(53), _oracleId(54), _oracleId(55)],
    );
    expect(
      improvementMatches(
        deck: deck,
        cue: MesaImprovementCue.sacrifice,
        candidates: candidates,
        commanderColors: ['B'],
      ).map((item) => item.card.oracleId),
      [_oracleId(52), _oracleId(53), _oracleId(54), _oracleId(55)],
    );
    // Manual editing is independent of the recommendation heuristic.
    expect(applyDeckCardAddition(deck, incompatible).cards.length, 2);
  });

  test('contagens ponderadas e desconhecidas, sem somar reserva ou duplicar comandante', () {
    final deck = _fixture();
    final before = deck.toJson();
    final plan = planDeckRecommendations(deck);
    final draw = plan.functions['draw']!;
    expect(draw.main.copies, 3);
    expect(draw.commander.copies, 2);
    expect(draw.reserve.copies, 7);
    expect(draw.active.copies, 5);
    expect(draw.active.unknown, 4); // Known lands are not unknown roles.
    expect(plan.functions['counter']!.active.copies, 0);
    expect(plan.functions['counter']!.active.confirmedAbsent, isFalse);
    expect(plan.functions['stax']!.active.copies, 0);
    final themes = plan.cues.where((item) => item.commanderMentionsTheme);
    expect(themes.map((item) => item.cue), contains(MesaImprovementCue.tokens));
    expect(plan.cues.first.commanderMentionsTheme, isTrue);
    expect(
      plan.cues
          .singleWhere((item) => item.cue == MesaImprovementCue.draw)
          .commanderProvidesEstimatedRole,
      isTrue,
    );
    expect(deck.toJson(), before);
  });

  test('Recomendadas limita escolhas a evidência ou lacuna confirmada', () {
    final plan = planDeckRecommendations(_fixture());
    final recommended = plan.recommendedQuery()!;
    expect(recommended.cues, contains(MesaImprovementCue.tokens));
    expect(recommended.cues.length, lessThanOrEqualTo(3));
    for (final cue in recommended.cues) {
      final evidence = plan.cues.singleWhere((item) => item.cue == cue);
      expect(
        evidence.commanderMentionsTheme ||
            evidence.commanderProvidesEstimatedRole ||
            evidence.coverage.active.confirmedAbsent,
        isTrue,
      );
    }
    expect(recommended.cues, isNot(contains(MesaImprovementCue.counter)));
    expect(
      planDeckRecommendations(_fixture(missingId: true)).recommendedQuery(),
      isNull,
    );
  });

  test(
    'Todas representa uma única disjunção, sem texto cru ou termos repetidos',
    () {
      final plan = planDeckRecommendations(_fixture());
      final all = plan.query()!;
      expect(all.cues.length, plan.cues.length);
      expect(all.terms.length, all.terms.toSet().length);
      expect(all.oracleDisjunction, contains('fo:"draw"'));
      expect(all.oracleDisjunction, contains('fo:"token"'));
      expect(all.oracleDisjunction, isNot(contains('1/1 Cat')));
      final draw = plan.query(MesaImprovementCue.draw)!;
      expect(draw.terms, ['draw']);
      expect(draw.oracleDisjunction, 'fo:"draw"');
      expect(all.cacheKey, isNot(draw.cacheKey));
      expect(plan.query(MesaImprovementCue.landfall), isNull);
    },
  );

  test('um só filtro local mantém ordem, identidade, cor e preço; reserva exclui duplicata', () {
    final plan = planDeckRecommendations(_fixture());
    final all = plan.query()!;
    MesaImprovementCard candidate(
      int id, {
      String oracle = 'Draw a card.',
      List<String>? identity = const ['U'],
      int? cents = 50,
    }) => MesaImprovementCard(
      _card(id, oracle: oracle, identity: identity),
      cents,
    );
    final candidates = [
      candidate(2),
      candidate(5),
      candidate(6, oracle: 'Create a Cat creature token.'),
      candidate(7),
      candidate(6, oracle: 'Draw a card.'),
      candidate(8, identity: ['R']),
      candidate(9, identity: null),
      candidate(10, cents: null),
      candidate(11, cents: 200),
      candidate(12, oracle: ''),
    ];
    expect(
      plan
          .matches(query: all, candidates: candidates, maximumUsdCents: 100)
          .map((item) => item.card.oracleId),
      [_oracleId(6), _oracleId(7)],
    );
    expect(
      plan
          .matches(
            query: plan.query(MesaImprovementCue.draw)!,
            candidates: candidates,
            maximumUsdCents: 100,
          )
          .map((item) => item.card.oracleId),
      [_oracleId(7), _oracleId(6)],
    );
  });

  test('ausência de identidade ou cor impede consulta, só o comandante exato serve', () {
    expect(planDeckRecommendations(_fixture(missingId: true)).query(), isNull);
    final noColors = _fixture(missingColors: true);
    expect(planDeckRecommendations(noColors).query(), isNull);
    expect(
      planDeckRecommendations(noColors, confirmedCommander: _card(99)).query(),
      isNull,
    );
    final confirmed = _card(1, oracle: 'Draw a card.');
    expect(
      planDeckRecommendations(noColors, confirmedCommander: confirmed).query(),
      isNotNull,
    );
    expect(noColors.commander!.card.analysisMetadata, isNull);
    final noCommander = LocalDeck(id: 'empty', name: 'Vazio');
    expect(planDeckRecommendations(noCommander).query(), isNull);
  });
}
