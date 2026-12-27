import 'package:flutter_test/flutter_test.dart';

import 'package:miaugic/card_functional_roles.dart';

Map<String, dynamic> card(String oracle, {String type = 'Sorcery'}) => {
  'oracle_text': oracle,
  'type_line': type,
};

void main() {
  test('canonical ordering and invalid manual input', () {
    expect(cardFunctionalRoleKeys, [
      'ramp',
      'draw',
      'counter',
      'removal',
      'wipe',
      'tutor',
      'protect',
      'recursion',
      'gravehate',
      'discard',
      'tokens',
      'burn',
      'lifegain',
      'wheel',
      'cost',
      'stax',
      'win',
    ]);
    expect(sanitizeCardRoles(['win', 2, null, 'draw', 'draw', 'bad']), [
      'draw',
      'win',
    ]);
    expect(sanitizeCardRoles('draw'), isEmpty);
    final c = card('Draw two cards.');
    expect(assignedCardRoles(null, c), ['draw']);
    expect(assignedCardRoles([], c), isEmpty);
    expect(assignedCardRoles(['tokens'], c), ['tokens']);
  });

  test('invalid text and land exclusion', () {
    expect(autoCardRoles(null), isEmpty);
    expect(
      autoCardRoles({
        'oracle_text': 22,
        'type_line': false,
        'card_faces': [
          null,
          'Draw two cards.',
          {'oracle_text': []},
        ],
      }),
      isEmpty,
    );
    final land = card('{T}: Add {G}.', type: 'Basic Land — Forest');
    expect(isLandCard(land), isTrue);
    expect(autoCardRoles(land), isEmpty);
    expect(assignedCardRoles(['ramp'], land), ['ramp']);
  });

  test('independent faces and deterministic role order', () {
    expect(
      autoCardRoles({
        'type_line': 'Instant // Sorcery',
        'oracle_text': null,
        'card_faces': [
          {'oracle_text': 'Create two 1/1 white Cat creature tokens.'},
          {'oracle_text': 'Draw two cards. You gain 3 life.'},
        ],
      }),
      ['draw', 'tokens', 'lifegain'],
    );
  });

  test('mana and land deployment differ from library tutors', () {
    expect(autoCardRoles(card('{T}: Add {G}.')), ['ramp']);
    expect(
      autoCardRoles(
        card(
          'Search your library for a basic land card, reveal it. '
          'Put it onto the battlefield tapped. Shuffle.',
        ),
      ),
      ['ramp'],
    );
    expect(
      autoCardRoles(
        card(
          'Search your library for an artifact card, put it onto the battlefield.',
        ),
      ),
      ['tutor'],
    );
    expect(
      autoCardRoles(
        card('Search your library for a land card, put it into your hand.'),
      ),
      ['tutor'],
    );
  });

  test('counter spells rather than marking creatures', () {
    expect(autoCardRoles(card('Counter target spell. Draw a card.')), [
      'draw',
      'counter',
    ]);
    expect(
      autoCardRoles(card('Put two +1/+1 counters on target creature.')),
      isEmpty,
    );
  });

  test('single removal, global removal and self-discount', () {
    expect(autoCardRoles(card('Destroy target artifact.')), ['removal']);
    expect(autoCardRoles(card('Exile all creatures.')), ['wipe']);
    expect(
      autoCardRoles(
        card(
          'This spell costs {1} less to cast for each creature on the battlefield. '
          'This spell deals 13 damage to each creature.',
        ),
      ),
      ['wipe'],
    );
    expect(
      autoCardRoles(card('Creature spells you cast cost {1} less to cast.')),
      ['cost'],
    );
    expect(
      autoCardRoles(
        card(
          'Exile target creature you control. '
          'Return it to the battlefield.',
        ),
      ),
      isEmpty,
    );
  });

  test('protect, hate and return have separate scopes', () {
    expect(autoCardRoles(card('Creatures you control gain indestructible.')), [
      'protect',
    ]);
    expect(
      autoCardRoles(
        card('Return target creature card from your graveyard to your hand.'),
      ),
      ['recursion'],
    );
    expect(autoCardRoles(card('Exile all cards from target graveyard.')), [
      'gravehate',
    ]);
  });

  test('Treasure production and named land searches', () {
    expect(autoCardRoles(card('Create two Treasure tokens.')), [
      'ramp',
      'tokens',
    ]);
    expect(
      autoCardRoles(
        card(
          'Search your library for a Forest card. Put it onto the battlefield tapped.',
        ),
      ),
      ['ramp'],
    );
    expect(
      autoCardRoles(
        card(
          'Search your library for a Plains or Island card, put it onto the battlefield.',
        ),
      ),
      ['ramp'],
    );
    expect(
      autoCardRoles(
        card(
          'Search your library for a card named Forest Guardian, put it onto the battlefield.',
        ),
      ),
      ['tutor'],
    );
  });

  test('opponent life loss differs from your own costs', () {
    expect(
      autoCardRoles(card('Each opponent loses 4 life. You gain 4 life.')),
      ['burn', 'lifegain'],
    );
    expect(autoCardRoles(card('Target opponent loses 2 life.')), ['burn']);
    expect(autoCardRoles(card('You lose 3 life. Pay 2 life: Draw a card.')), [
      'draw',
    ]);
  });

  test('standalone protective abilities and non-damage board effects', () {
    for (final text in [
      'Ward {2}',
      'Flying, hexproof',
      'Indestructible\nWhen this enters, create a Cat token.',
      'Protection from red',
    ]) {
      expect(autoCardRoles(card(text)), contains('protect'), reason: text);
    }
    expect(
      autoCardRoles(card('Prevent all damage to each creature.')),
      isEmpty,
    );
  });

  test('explicit extra land mana, not arbitrary untapping or a trigger', () {
    for (final text in [
      'Untap up to two target lands you control.',
      'Untap target basic land.',
      "Lands you control untap during each opponent's untap step.",
      'When this enters, add mana equal to its power.',
    ]) {
      expect(autoCardRoles(card(text)), ['ramp'], reason: text);
    }
    for (final text in [
      'Untap target creature.',
      'Untap target artifact.',
      'Untap a land an opponent controls.',
      "Untap all lands you don't control.",
      'Lands you control untap during your untap step.',
      'Target opponent adds {G}.',
    ]) {
      expect(autoCardRoles(card(text)), isEmpty, reason: text);
    }
    expect(
      autoCardRoles(card('Whenever you untap a land, create a Cat token.')),
      ['tokens'],
    );
  });

  test('graveyard keywords and costs are not graveyard hate', () {
    for (final text in [
      'Flashback {1}{R}',
      'Escape—{2}{B}, Exile three other cards from your graveyard.',
      'Unearth {2}{B}',
      'Disturb {3}{U}',
      'Retrace',
      'Jump-start',
      'Aftermath',
      'Flying, undying',
      'Persist',
    ]) {
      expect(autoCardRoles(card(text)), ['recursion'], reason: text);
    }
    expect(
      autoCardRoles(card('The flashback cost is increased by {1}.')),
      isEmpty,
    );
    expect(
      autoCardRoles(card('Exile two cards from your graveyard: Add {B}.')),
      ['ramp'],
    );
    expect(autoCardRoles(card('Exile target card from a graveyard.')), [
      'gravehate',
    ]);
  });

  test('card draw amounts, not draw triggers or opponent-only draw', () {
    for (final text in [
      'Draw a number of cards equal to your power.',
      'Draw cards equal to the number of lands you control.',
      'Draw an additional card.',
      'Draw any number of cards.',
      'Draw up to X cards.',
      'Whenever you attack, draw that many cards.',
    ]) {
      expect(autoCardRoles(card(text)), ['draw'], reason: text);
    }
    expect(
      autoCardRoles(card('Whenever you draw a card, create a Cat token.')),
      ['tokens'],
    );
    expect(autoCardRoles(card('Target opponent draws two cards.')), isEmpty);
    expect(autoCardRoles(card("You can't draw cards.")), isEmpty);
    expect(autoCardRoles(card('Scry 2. Surveil 2. Proliferate.')), isEmpty);
  });

  test('counter spells and abilities, not triggers or +1/+1 counters', () {
    for (final text in [
      'Counter target ability.',
      'Counter target activated or triggered ability.',
      'Whenever an opponent casts a spell, counter it.',
      'Counter up to one target spell unless its controller pays {1}.',
    ]) {
      expect(autoCardRoles(card(text)), ['counter'], reason: text);
    }
    expect(
      autoCardRoles(card('Whenever you counter a spell, create a Cat token.')),
      ['tokens'],
    );
    expect(autoCardRoles(card("This spell can't be countered.")), isEmpty);
    expect(
      autoCardRoles(card('Put a +1/+1 counter on target creature.')),
      isEmpty,
    );
  });

  test('explicit fight removal and gain of a written quantity of life', () {
    expect(
      autoCardRoles(
        card(
          "Target creature you control fights target creature you don't control.",
        ),
      ),
      ['removal'],
    );
    expect(autoCardRoles(card('You gain three life.')), ['lifegain']);
    expect(autoCardRoles(card('Target opponent gains two life.')), isEmpty);
    expect(
      autoCardRoles(card('Whenever you gain one life, create a Cat token.')),
      ['tokens'],
    );
  });

  test(
    'power based damage, explicit sacrifice and opposing graveyard replacement',
    () {
      expect(
        autoCardRoles(
          card(
            "Whenever another creature enters, this creature deals damage equal to that creature's power to any target.",
          ),
        ),
        ['removal', 'burn'],
      );
      expect(
        autoCardRoles(
          card('Whenever this creature deals damage to a player, draw a card.'),
        ),
        ['draw'],
      );
      expect(
        autoCardRoles(
          card(
            "When this enters, each player sacrifices a creature or planeswalker. Each player who can't discards a card.",
          ),
        ),
        ['removal', 'discard'],
      );
      expect(
        autoCardRoles(
          card(
            'As an additional cost to cast this spell, sacrifice a creature.',
          ),
        ),
        isEmpty,
      );
      expect(
        autoCardRoles(
          card(
            "If a card would be put into an opponent's graveyard from anywhere, instead exile it with a void counter on it.",
          ),
        ),
        ['gravehate'],
      );
      expect(
        autoCardRoles(
          card(
            'If this card would be put into a graveyard from anywhere, exile it instead.',
          ),
        ),
        isEmpty,
      );
    },
  );

  test('regeneration is protection, not a trigger mention or prohibition', () {
    expect(autoCardRoles(card('{B}: Regenerate this creature.')), ['protect']);
    expect(autoCardRoles(card('{2}{B}: Regenerate Synthetic Creature.')), [
      'protect',
    ]);
    expect(
      autoCardRoles(card("Destroy target creature. It can't be regenerated.")),
      ['removal'],
    );
    expect(
      autoCardRoles(
        card('Whenever you regenerate a creature, create a Cat token.'),
      ),
      ['tokens'],
    );
    // Evasion, pump, or copying triggers have no current category.
    expect(
      autoCardRoles(
        card(
          'Shadow\nWhenever another creature dies, put a +1/+1 counter on this creature.',
        ),
      ),
      isEmpty,
    );
  });

  test('player-facing effects and alternate victory', () {
    expect(autoCardRoles(card('Target opponent discards a card.')), [
      'discard',
    ]);
    expect(
      autoCardRoles(card('This creature deals 2 damage to each opponent.')),
      ['burn'],
    );
    expect(
      autoCardRoles(
        card('Each player discards their hand, then draws seven cards.'),
      ),
      ['draw', 'discard', 'wheel'],
    );
    final lock = card('Players can’t cast more than one spell each turn.');
    final victory = card(
      'At your upkeep, if you control ten Cats, you win the game.',
    );
    expect(autoCardRoles(lock), isEmpty);
    expect(autoCardRoles(victory), isEmpty);
    expect(assignedCardRoles(['stax'], lock), ['stax']);
    expect(assignedCardRoles(['win'], victory), ['win']);
  });

  test('display V2 leaves the manual v1 enum and automatic V1 untouched', () {
    expect(
      cardDisplayRoleKeys.take(cardFunctionalRoleKeys.length),
      cardFunctionalRoleKeys,
    );
    expect(cardDisplayRoleKeys.skip(cardFunctionalRoleKeys.length), [
      'evasion',
      'combat_control',
      'pump',
      'copy',
      'opponent_access',
      'selection',
    ]);
    expect(cardDisplayRoleKeys.toSet().length, 23);
    final c = card('Flying\nDraw a card.', type: 'Creature — Cat');
    expect(autoCardRoles(c), ['draw']);
    expect(autoCardRolesV2(c), ['draw', 'evasion']);
    expect(assignedCardDisplayRoles(null, c), ['draw', 'evasion']);
    expect(assignedCardDisplayRoles([], c), isEmpty);
    expect(assignedCardDisplayRoles(['protect'], c), ['protect']);
    expect(
      () => assignedCardDisplayRoles(['evasion'], c),
      throwsFormatException,
    );
    expect(
      () => assignedCardDisplayRoles(['draw', 'draw'], c),
      throwsFormatException,
    );
    expect(() => assignedCardDisplayRoles('draw', c), throwsFormatException);
    expect(sanitizeCardRoles(['evasion', 'draw']), ['draw']);
    expect(
      autoCardRolesV2(card('{T}: Add {G}.', type: 'Land — Forest')),
      isEmpty,
    );
  });

  test('evasion is explicit, not trample or a mention of flying', () {
    for (final text in [
      'Flying, vigilance',
      'Haste, shadow',
      'Menace',
      'Creatures you control gain flying until end of turn.',
      "Target creature can't be blocked this turn.",
      'Islandwalk',
    ]) {
      expect(autoCardRolesV2(card(text)), ['evasion'], reason: text);
    }
    expect(autoCardRolesV2(card('Trample')), isEmpty);
    expect(
      autoCardRolesV2(
        card('Whenever a creature with flying enters, draw a card.'),
      ),
      ['draw'],
    );
    expect(
      autoCardRolesV2(
        card("Target creature an opponent controls gains flying."),
      ),
      isEmpty,
    );
  });

  test('combat control, not a tap cost or a self drawback', () {
    expect(
      autoCardRolesV2(
        card(
          "Tap up to two target creatures. They don't untap during their controller's next untap step.",
        ),
      ),
      ['combat_control'],
    );
    expect(
      autoCardRolesV2(
        card("Creatures your opponents control can't attack or block."),
      ),
      ['combat_control'],
    );
    expect(autoCardRolesV2(card('Goad target creature.')), ['combat_control']);
    expect(
      autoCardRolesV2(
        card('Tap an untapped creature you control: Draw a card.'),
      ),
      ['draw'],
    );
    expect(
      autoCardRolesV2(
        card("This creature doesn't untap during your untap step."),
      ),
      isEmpty,
    );
  });

  test('strengthening via growth, not weakening or opponent-only pump', () {
    for (final text in [
      'This creature gets +1/+1.',
      'Put a +1/+1 counter on target creature.',
      'Exalted',
      'Prowess',
      'Megamorph {2}{B}',
      'Magecraft — Whenever you cast or copy an instant or sorcery spell, this creature gets +1/+1 until end of turn.',
    ]) {
      expect(autoCardRolesV2(card(text)), ['pump'], reason: text);
    }
    expect(autoCardRolesV2(card('Target creature gets -2/-2.')), ['removal']);
    expect(
      autoCardRolesV2(card('Creatures an opponent controls get +2/+2.')),
      isEmpty,
    );
  });

  test('copying and trigger doubling, not a trigger mentioning copying', () {
    for (final text in [
      'Copy target activated ability.',
      'Whenever you cast a spell, you may copy it.',
      'If a spell causes an ability to trigger, that ability triggers an additional time.',
    ]) {
      expect(autoCardRolesV2(card(text)), ['copy'], reason: text);
    }
    expect(
      autoCardRolesV2(
        card('Create a token that is a copy of target creature.'),
      ),
      ['tokens', 'copy'],
    );
    expect(autoCardRolesV2(card('Whenever you copy a spell, draw a card.')), [
      'draw',
    ]);
    expect(
      autoCardRolesV2(
        card(
          'Magecraft — Whenever you cast or copy a spell, this creature gets +1/+1.',
        ),
      ),
      ['pump'],
    );
  });

  test('opponent card access requires an explicit card and permission to use it', () {
    expect(
      autoCardRolesV2(
        card(
          "Choose an exiled card an opponent owns. You may play it this turn.",
        ),
      ),
      ['opponent_access'],
    );
    expect(
      autoCardRolesV2(
        card(
          "Exile the top card of target opponent's library. You may cast that card this turn.",
        ),
      ),
      ['opponent_access'],
    );
    expect(
      autoCardRolesV2(
        card("You may cast creature spells from an opponent's graveyard."),
      ),
      ['recursion', 'opponent_access'],
    );
    expect(
      autoCardRolesV2(
        card('Exile the top card of your library. You may play it this turn.'),
      ),
      isEmpty,
    );
  });

  test(
    'selection is a choice of cards, not draw or passive top visibility',
    () {
      for (final text in [
        'Scry 2.',
        'Surveil 3.',
        'Look at the top three cards of your library. Put one of them into your hand.',
        'Look at the top card of your library. You may put it on the bottom of your library.',
      ]) {
        expect(autoCardRolesV2(card(text)), ['selection'], reason: text);
      }
      expect(autoCardRolesV2(card('Draw two cards.')), ['draw']);
      expect(
        autoCardRolesV2(
          card('You may look at the top card of your library any time.'),
        ),
        isEmpty,
      );
      expect(
        autoCardRolesV2(card('Whenever you scry 2, create a Cat token.')),
        ['tokens'],
      );
      expect(autoCardRolesV2(card('Scry 0.')), isEmpty);
    },
  );

  test('win is explicit in V2 only; no inferred combos or automatic stax', () {
    final victory = card(
      'At the beginning of your upkeep, if you control ten Cats, you win the game.',
    );
    expect(autoCardRoles(victory), isEmpty);
    expect(autoCardRolesV2(victory), ['win']);
    expect(assignedCardDisplayRoles([], victory), isEmpty);
    expect(autoCardRolesV2(card("You can't win the game.")), isEmpty);
    expect(autoCardRolesV2(card('Target player wins the game.')), isEmpty);
    expect(
      autoCardRolesV2(card('Whenever you win the game, create a Cat token.')),
      ['tokens'],
    );
    expect(
      autoCardRolesV2(
        card("Players can't cast more than one spell each turn."),
      ),
      isEmpty,
    );
    expect(assignedCardDisplayRoles(['stax'], victory), ['stax']);
  });
}
