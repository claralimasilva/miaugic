/// A local, best-effort classification of English Oracle text.
/// It intentionally does not try to simulate the rules of Magic.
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

String _string(Object? value) => value is String ? value : '';

Iterable<Map> _faces(Map<String, dynamic> card) sync* {
  final faces = card['card_faces'];
  if (faces is List) {
    yield* faces.whereType<Map>();
  }
}

String _clean(String text) => text
    .toLowerCase()
    .replaceAll('’', "'")
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool isLandCard(Map<String, dynamic>? card) {
  if (card == null) return false;
  var type = _string(card['type_line']);
  if (type.trim().isEmpty) {
    for (final face in _faces(card)) {
      type = _string(face['type_line']);
      if (type.trim().isNotEmpty) break;
    }
  }
  // Use the front face to identify the card, not a modal land back face.
  final front = type.split('//').first.split('—').first;
  return RegExp(r'\bland\b', caseSensitive: false).hasMatch(front);
}

List<String> sanitizeCardRoles(Object? roles) {
  if (roles is! List) return [];
  final requested = roles.whereType<String>().toSet();
  return cardFunctionalRoleKeys.where(requested.contains).toList();
}

List<String> assignedCardRoles(Object? manual, Map<String, dynamic>? card) =>
    manual is List ? sanitizeCardRoles(manual) : autoCardRoles(card);

List<String> autoCardRoles(Map<String, dynamic>? card) {
  if (card == null || isLandCard(card)) return [];
  final results = <String>{};
  final texts = <String>{
    _string(card['oracle_text']),
    for (final face in _faces(card)) _string(face['oracle_text']),
  };
  for (final text in texts) {
    if (_standaloneProtection(text)) results.add('protect');
    _classify(_clean(text), results);
  }
  return cardFunctionalRoleKeys.where(results.contains).toList();
}

bool _has(String text, String pattern) => RegExp(pattern).hasMatch(text);

bool _standaloneProtection(String text) {
  // Keyword ability lines, including comma-separated keyword lists.
  final keyword = RegExp(
    r'^(?:[^,.\n]+,\s*)*(?:hexproof|indestructible|shroud|ward|protection from)(?:\b|$)',
    caseSensitive: false,
  );
  return text
      .split(RegExp(r'[\r\n]+'))
      .any((line) => keyword.hasMatch(line.trim()));
}

void _classify(String text, Set<String> roles) {
  if (text.isEmpty) return;

  // Keep effects local to their sentence unless the rule explicitly ties
  // two sentences together (e.g. discard then draw, or search then put).
  final effects = text.split(RegExp(r'[.!?]\s*'));
  void add(String role, bool found) {
    if (found) roles.add(role);
  }

  final mana = _has(
    text,
    r'\badd(?:s)? (?:an additional )?(?:\{[a-z0-9/]+\}|(?:one|two|three|x|that much|an amount of|one or more|any amount of) mana)',
  );
  add('ramp', mana);

  for (var i = 0; i < effects.length; i++) {
    final effect = effects[i];
    final next = i + 1 < effects.length ? effects[i + 1] : '';
    final connected = '$effect. $next';

    if (_has(effect, r'\bsearch(?:es)? [^.]*\blibrar(?:y|ies)\b')) {
      final land =
          _has(
            effect,
            r'\b(?:basic |nonbasic )?land cards?\b|\b(?:plains|islands?|swamps?|mountains?|forests?)(?=\s+cards?\b|[,.]|$|\s+(?:or|and)\s+(?:plains|islands?|swamps?|mountains?|forests?)\b)',
          ) &&
          !_has(
            effect,
            r'\b(?:nonland|creature|artifact|enchantment|instant|sorcery|planeswalker) cards?\b',
          );
      final deploy = _has(
        connected,
        r'\bput(?:s)? [^.]*\b(?:onto|on) the battlefield\b',
      );
      add('ramp', land && deploy);
      add('tutor', !land || !deploy);
    }
    add(
      'ramp',
      _has(
        effect,
        r'\bput(?:s)? [^.]*\bland cards?\b[^.]*\b(?:onto|on) the battlefield\b|\bplay (?:an|one|two) additional lands?\b',
      ),
    );

    final draws =
        _has(
          effect,
          r'\bdraw(?:s)?\s+(?:a|an|one|two|three|four|five|six|seven|eight|nine|ten|x|\d+|that many|up to|cards?\b)\b',
        ) &&
        !_has(
          effect,
          r'\b(?:instead of drawing|can.t draw|can.t be drawn|skip[^.]*draw)\b',
        );
    add(
      'draw',
      draws && !_has(effect, r'\b(?:target|each|an) opponent draws\b'),
    );
    add(
      'counter',
      _has(
        effect,
        r'\bcounter(?:s)? (?:target|that|the|it|all|each|up to|any number of) [^.]*(?:spells?|activated abilit(?:y|ies)|triggered abilit(?:y|ies))\b',
      ),
    );

    final grave = _has(effect, r'\bgraveyards?\b');
    final permanent =
        r'(?:creatures?|artifacts?|enchantments?|planeswalkers?|battles?|permanents?|lands?)';
    final all = r'(?:all|each|every|everything)';
    final damage = _has(effect, r'\bdeal(?:s)? [^.]*\bdamage to\b');
    final broadDamage =
        damage && _has(effect, '\\bdamage to (?:$all) [^.]*\\b$permanent\\b');
    final broadRemoval = _has(
      effect,
      '\\b(?:destroy|exile|return) (?:$all) [^.]*\\b$permanent\\b|\\b(?:each|all) (?:opponents?|players?) sacrifices? [^.]*(?:all|each)\\b',
    );
    final broadDebuff = _has(
      effect,
      '\\b(?:$all) [^.]*\\b$permanent\\b[^.]*\\bgets? -[0-9x]+/-[0-9x]+',
    );
    final wipe = !grave && (broadDamage || broadRemoval || broadDebuff);
    add('wipe', wipe);
    final targetedRemoval = _has(
      effect,
      '\\b(?:destroy|exile|return) (?:target|up to|another target) [^.]*\\b$permanent\\b|\\b(?:target|each|an) (?:opponent|player) sacrifices?\\b|\\btarget [^.]*\\b$permanent\\b[^.]*\\bgets? -[0-9x]+/-[0-9x]+',
    );
    // Flicker effects are not removal; graveyard cards are separate.
    add(
      'removal',
      !wipe &&
          !grave &&
          ((targetedRemoval &&
                  !_has(
                    connected,
                    r'\breturn (?:it|that card|that permanent) (?:to|onto) the battlefield\b',
                  )) ||
              (damage &&
                  _has(
                    effect,
                    r'\bdamage to (?:any target|target [^.]*\b(?:creature|planeswalker|battle)\b)',
                  ))),
    );

    add(
      'burn',
      (damage &&
              _has(
                effect,
                r'\bdamage to (?:each|all|target|that|any) (?:opponents?|players?|target)\b|\bdamage to you and each opponent\b',
              )) ||
          _has(
            effect,
            r'\b(?:each|all|target|that|an|one) opponents? (?:loses?|lose) [^.]*\blife\b',
          ),
    );
    add(
      'protect',
      _has(
        effect,
        r'\b(?:you|permanents? you control|creatures? you control|target [^.]*you control) (?:have|has|gain|gains) (?:hexproof|shroud|indestructible|protection)\b|\b(?:target|another target) [^.]*\b(?:gains?|gets?) (?:hexproof|indestructible|protection from|shroud)\b|\b(?:this creature|this permanent|this card) (?:has|gains?) (?:hexproof|indestructible|shroud|protection)\b|\bprevent [^.]*\bdamage [^.]*\b(?:you|you control)\b',
      ),
    );

    add(
      'recursion',
      grave &&
          _has(
            connected,
            r'\b(?:return|put|cast|play) [^.]*\bfrom [^.]*\bgraveyards?\b[^.]*\b(?:hand|battlefield|library)\b|\b(?:cast|play) [^.]*\bfrom [^.]*\bgraveyards?\b',
          ),
    );
    add(
      'gravehate',
      grave &&
          _has(
            effect,
            r'\bexile (?:all|each|target|up to|any number of) [^.]*\bgraveyards?\b|\bexile (?:target |all |each |up to )?[^.]*\b(?:cards?|creatures?)\b[^.]*\bfrom [^.]*\bgraveyards?\b|\b(?:cards?|creatures?) [^.]*\bgraveyards?\b[^.]*\b(?:can.t|cannot)\b|\bexile it instead\b',
          ),
    );

    final discards = _has(
      effect,
      r'\bdiscard(?:s)? (?:a|an|one|two|three|x|that many|all|their|your|up to|any number of)\b',
    );
    add(
      'discard',
      discards &&
          !_has(effect, r'\b(?:as an additional cost|discard [^:]*:)\b'),
    );
    add('tokens', _has(effect, r'\bcreat(?:e|es) [^.]*\btokens?\b'));
    add('ramp', _has(effect, r'\bcreat(?:e|es) [^.]*\btreasure tokens?\b'));
    add(
      'lifegain',
      _has(
        effect,
        r'\b(?:you gain|gain|gains) (?:\d+|x|that much|that many|life equal to) (?:life\b|[^.]*\blife\b)|\b(?:you )?gain life equal to\b|\blifelink\b',
      ),
    );

    // Self-discounting spells do not reduce future casting costs.
    add(
      'cost',
      _has(
            effect,
            r'\b(?:spells? you cast|spells? your [^.]*cast|activated abilities [^.]*activate) [^.]*\bcosts? [^.]*\bless\b|\b(?:spells?|activated abilities) (?:cost|costs) [^.]*\bless\b',
          ) &&
          !_has(effect, r'\bthis spell costs\b'),
    );

    // Stax and alternate-win roles require manual assignment.
  }
  final handReset = _has(
    text,
    r'\b(?:each|all|target) (?:player|players|opponent|opponents) [^.]*(?:discard|discards|shuffle|shuffles|put|puts|exile|exiles) [^.]*\b(?:hand|hands)\b',
  );
  final refill = _has(
    text,
    r'\bdraw(?:s)? (?:a|one|two|three|four|five|six|seven|eight|nine|ten|x|\d+|that many|cards equal to)\b',
  );
  add('wheel', handReset && refill);
}
