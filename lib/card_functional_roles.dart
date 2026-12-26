/// Classificação funcional de cartas, portada do Miau Decks (`autoRoles`).
/// Usa só metadados Scryfall já carregados; não faz chamadas nem persiste.
library;

const List<String> cardFunctionalRoleKeys = [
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
];

bool isLandCard(Map<String, dynamic>? card) {
  final type = (card?['type_line'] as String? ?? '').split('—').first;
  return RegExp(r'\bland\b', caseSensitive: false).hasMatch(type);
}

String _oracle(Map<String, dynamic> c) {
  final o = c['oracle_text'];
  final text = o is String
      ? o
      : (c['card_faces'] is List
                ? (c['card_faces'] as List)
                      .map((f) => f is Map ? (f['oracle_text'] ?? '') : '')
                      .join('\n')
                : '')
            .toString();
  return text.toLowerCase().replaceAll('’', "'").replaceAll('−', '-');
}

bool _m(String p, String t) => RegExp(p).hasMatch(t);

/// Funções automáticas (stax e win são sempre manuais). Terrenos: vazio.
List<String> autoCardRoles(Map<String, dynamic>? card) {
  if (card == null || isLandCard(card)) return const [];
  final t = _oracle(card);
  final tags = <String>[];
  void add(String k, bool ok) {
    if (ok) tags.add(k);
  }

  const landWord = r'(?:land|forest|island|mountain|swamp|plains)';
  add(
    'ramp',
    _m(
          r'\badd\s+(?:\{[^}]+\}|(?:one|two|three|four|five|six|an amount of|x) mana|one mana of any color|mana of any color|an additional \{)',
          t,
        ) ||
        _m(
          'search your library for[^.\\n]*$landWord[^.\\n]*(?:onto|to) the battlefield',
          t,
        ) ||
        _m(
          r'play an additional land|untap (?:all|up to (?:two|three|four)|two|three|four) (?:target )?lands|create[^.\n]*treasure token',
          t,
        ),
  );
  add(
    'draw',
    _m(
          r'\bdraws? (?:a|one|two|three|four|five|six|seven|eight|nine|x|that many|a number of) cards?\b|\bdraws? cards? equal to\b',
          t,
        ) &&
        !_m(r'^(?:target opponent|each opponent) draws?[^.]*\.?$', t),
  );
  add(
    'counter',
    _m(
      r'\bcounter\s+(?:target|up to (?:one|two|three|x) target|that|the)\s+(?:[^.\n]{0,55}\s+)?spell\b',
      t,
    ),
  );
  add(
    'removal',
    (_m(
              r'\b(?:destroy|exile|return|bounce)\s+(?:up to (?:one|two|three|x) )?target\s+[^.\n]{0,65}\b(?:creature|artifact|enchantment|planeswalker|battle|permanent|land)s?\b',
              t,
            ) &&
            !_m(
              r"(?:return|exile) target [^.\n]+ you control[^.\n]*(?:to its owner's hand|return)|(?:return|exile) target [^.\n]+ card[^.\n]*from[^.\n]*graveyard",
              t,
            )) ||
        _m(r'\btarget (?:creature|planeswalker)[^.\n]*gets -\d+/-\d+', t) ||
        _m(
          r'\btarget (?:opponent|player) sacrifices (?:a|one|two) (?:creature|permanent|artifact|enchantment)',
          t,
        ),
  );
  add(
    'wipe',
    _m(
          r'\b(?:destroy|exile|return) (?:all|each|every) [^.\n]{0,50}\b(?:creatures?|artifacts?|enchantments?|permanents?|planeswalkers?|lands?)\b',
          t,
        ) ||
        _m(
          r'all creatures[^.\n]*get -\d+/-\d+|deals? [^.\n]+ damage to (?:each|all) creatures?\b|each player sacrifices (?:all|each|every) [^.\n]*permanents',
          t,
        ),
  );
  add(
    'tutor',
    _m('search your library for', t) &&
        !(_m(
              'search your library for[^.\\n]*$landWord[^.\\n]*(?:onto|to) the battlefield',
              t,
            ) &&
            !_m(
              r'search your library for[^.\n]*(?:nonland|creature|artifact|enchantment|planeswalker)',
              t,
            )),
  );
  add(
    'protect',
    _m(r'\b(?:hexproof|shroud|indestructible|ward)\b', t) ||
        _m(
          r'protection from|phase out|prevent all damage that would be dealt to',
          t,
        ),
  );
  add(
    'recursion',
    _m(
      r"\breturn[^.\n]*from (?:your|a) graveyard[^.\n]*(?:to (?:your|its owner's) hand|to the battlefield)|cast[^.\n]*from your graveyard|escape|flashback|unearth|reanimate",
      t,
    ),
  );
  add(
    'gravehate',
    _m(
      r"exile (?:all|target|up to (?:one|two|x) target|any number of target)[^.\n]*cards? (?:from|in) [^.\n]*graveyard|exile (?:target player's|all) graveyards?|cards in graveyards? can't",
      t,
    ),
  );
  add(
    'discard',
    _m(
      r'\b(?:target opponent|each opponent|all opponents|each player|target player) discards? (?:a|one|two|three|their|x)\b',
      t,
    ),
  );
  add('tokens', _m(r'\bcreate(?:s)?\s+[^.\n]{0,100}\btoken(?:s)?\b', t));
  add(
    'burn',
    _m(
      r'\bdeals? [^.\n]{0,65} damage to (?:any target|target player|target opponent|each opponent|each player)|\b(?:target opponent|each opponent) loses? [^.\n]* life',
      t,
    ),
  );
  add(
    'lifegain',
    _m(
      r'\b(?:you gain|gain) (?:\d+|x|that much|life equal to)[^.\n]*life|\blifelink\b',
      t,
    ),
  );
  add(
    'wheel',
    _m(
      r'\b(?:each player|all players|target player|each opponent)[^.\n]*discard[^.\n]*(?:hand|hands)[^.\n]*draw|discard[^.\n]*hand[^.\n]*then draw|shuffle[^.\n]*hand[^.\n]*into[^.\n]*library[^.\n]*draw',
      t,
    ),
  );
  add(
    'cost',
    t
        .split(RegExp(r'[.\n]+'))
        .any(
          (p) =>
              !_m(r'\bthis (?:spell|ability)\b[^.]*\bcosts?\b', p) &&
              _m(
                r'(?:spells?[^.]*costs?\s+[^.]*less to cast|abilities[^.]*cost[^.]*less to activate)',
                p,
              ),
        ),
  );
  return tags;
}

/// Mantém só chaves conhecidas, sem repetição.
List<String> sanitizeCardRoles(Object? roles) => roles is List
    ? roles
          .whereType<String>()
          .where(cardFunctionalRoleKeys.contains)
          .toSet()
          .toList()
    : <String>[];

/// Categoria manual (lista, mesmo vazia) vence a automática; ausente = auto.
List<String> assignedCardRoles(Object? manual, Map<String, dynamic>? card) =>
    manual is List ? sanitizeCardRoles(manual) : autoCardRoles(card);
