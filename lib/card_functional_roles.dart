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
    if (_standaloneRecursion(text)) results.add('recursion');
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

bool _standaloneRecursion(String text) {
  // These keyword abilities explicitly reuse a card from the graveyard.
  // Merely mentioning the keyword or its cost elsewhere is not evidence.
  final keyword = RegExp(
    r'^(?:flashback|escape|unearth|disturb)(?:\s+\{[a-z0-9/]+\}|\s*[—–-]\s*(?:\{|[a-z]))|^(?:(?:flying|first strike|double strike|vigilance|haste|trample|reach|menace|deathtouch|lifelink|hexproof|indestructible|shroud),\s*)*(?:retrace|jump-start|aftermath|persist|undying)(?:\s*[(,]|$)',
    caseSensitive: false,
  );
  return text
      .split(RegExp(r'[\r\n]+'))
      .any((line) => keyword.hasMatch(line.trim()));
}

String _effectBody(String effect) {
  // An event referenced as a trigger is not necessarily supplied by the
  // card itself: "Whenever you draw ..., ..." does not provide card draw.
  if (_has(effect, r'^\s*(?:when(?:ever)?|if|as|at)\b')) {
    final comma = effect.indexOf(',');
    if (comma >= 0) return effect.substring(comma + 1).trim();
  }
  return effect;
}

const _quantity =
    r'(?:a|an|one|two|three|four|five|six|seven|eight|nine|ten|x|\d+|that many|that much)';

void _classify(String text, Set<String> roles) {
  if (text.isEmpty) return;

  // Keep effects local to their sentence unless the rule explicitly ties
  // two sentences together (e.g. discard then draw, or search then put).
  final effects = text.split(RegExp(r'[.!?]\s*'));
  void add(String role, bool found) {
    if (found) roles.add(role);
  }

  for (var i = 0; i < effects.length; i++) {
    final effect = effects[i];
    final next = i + 1 < effects.length ? effects[i + 1] : '';
    final connected = '$effect. $next';
    final action = _effectBody(effect);

    final mana =
        _has(
          action,
          '\\badd(?:s)? (?:an additional )?(?:\\{[a-z0-9/]+\\}|(?:$_quantity|an amount of|one or more|any amount of) mana|mana (?:equal to|of any|of the chosen))',
        ) &&
        !_has(action, r'\b(?:target|each|an|that|one|all) opponents? add(?:s)?\b') &&
        !_has(action, r"\b(?:can't|cannot|don't|do not) add\b");
    add('ramp', mana);

    // Lands are explicit mana resources; untapping arbitrary creatures or
    // artifacts does not establish mana acceleration. Respect opponent-only
    // targets and ordinary "during your untap step" language.
    final landUntap =
        _has(
          action,
          '\\buntap(?:s)? (?:up to )?(?:(?:$_quantity|all|each|any number of) )?(?:target )?(?:(?:tapped|basic|nonbasic|other) )*lands?\\b',
        ) &&
        !_has(
          action,
          r"\blands? (?:an|each|target|one|that|all) opponents? controls?\b|\blands? you (?:don't|do not) control\b",
        ) &&
        !_has(
          action,
          r"\b(?:can't|cannot|don't|do not|doesn't|does not) untap\b",
        );
    final extraLandUntap = _has(
      action,
      r"\blands? you control untap(?:s)? during (?:each other player's|each opponent's|every other player's) untap step\b",
    );
    add('ramp', landUntap || extraLandUntap);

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
          action,
          '\\bdraw(?:s)?\\s+(?:(?:up to )?(?:$_quantity|a number of|any number of|an additional|another|additional|one or more) )?cards?\\b',
        ) &&
        !_has(
          action,
          r"\b(?:instead of drawing|can't draw|cannot draw|can't be drawn|cannot be drawn|skip[^.]*draw)\b",
        );
    add(
      'draw',
      draws &&
          !_has(action, r'\b(?:target|each|an|that|one|all) opponents? draw(?:s)?\b'),
    );
    final explicitCounter = _has(
      action,
      r'\bcounter(?:s)? (?:a|an|target|that|the|all|each|up to|any number of) [^.]*(?:spells?|abilit(?:y|ies))\b',
    );
    final referentCounter =
        _has(effect, r'^\s*(?:when(?:ever)?|if)\b') &&
        _has(action, r'\bcounter(?:s)? it\b') &&
        _has(
          effect,
          r'\b(?:a|an|the|that|target) (?:[a-z-]+ ){0,4}(?:spell|activated ability|triggered ability)\b[^.]*\bcounter(?:s)? it\b',
        );
    add(
      'counter',
      (explicitCounter || referentCounter) &&
          !_has(action, r"\b(?:can't|cannot|don't|do not|doesn't|does not) counter\b"),
    );

    final grave = _has(effect, r'\bgraveyards?\b');
    final permanent =
        r'(?:creatures?|artifacts?|enchantments?|planeswalkers?|battles?|permanents?|lands?)';
    final all = r'(?:all|each|every|everything)';
    // Damage may be explicit, X, or a value such as the entering creature's
    // power. Use the effect body, not damage mentioned only as a trigger.
    const damageTo = r'\bdamage(?: equal to [^.]+?)? to';
    final damage = _has(action, '\\bdeal(?:s)? [^.]*$damageTo\\b');
    final broadDamage =
        damage && _has(action, '$damageTo (?:$all) [^.]*\\b$permanent\\b');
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
      '\\b(?:destroy|exile|return) (?:target|up to|another target) [^.]*\\b$permanent\\b|\\b(?:target|each|an|all) (?:opponents?|players?) sacrifices?\\b|\\btarget [^.]*\\b$permanent\\b[^.]*\\bgets? -[0-9x]+/-[0-9x]+',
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
                    action,
                    '$damageTo (?:any target|target [^.]*\\b(?:creature|planeswalker|battle)\\b)',
                  )) ||
              _has(
                action,
                r"\bfights? (?:up to one )?target creature (?:you don't control|an opponent controls)\b",
              )),
    );

    add(
      'burn',
      (damage &&
              _has(
                action,
                '$damageTo (?:each|all|target|that|any) (?:opponents?|players?|target)\\b|$damageTo you and each opponent\\b',
              )) ||
          _has(
            effect,
            r'\b(?:each|all|target|that|an|one) opponents? (?:loses?|lose) [^.]*\blife\b',
          ),
    );
    final regenerate =
        _has(
          action,
          r'(?:^|[:;,—•]\s*|\byou (?:may|can)\s+)\s*regenerate\b',
        ) &&
        !_has(
          action,
          r"\b(?:can't|cannot|don't|do not|doesn't|does not) regenerate\b|\bregenerate [^.]*\b(?:an opponent controls|you don't control)\b",
        );
    add('protect', regenerate);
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
    final ownGraveyardCost = _has(
      effect,
      r'\b(?:as an additional cost|escape\s*[—–-])[^.]*\bexile\b[^.]*\bfrom your graveyard\b|\bexile\b[^:]*\bfrom your graveyard\b[^:]*:',
    );
    // A general/opponent graveyard replacement is hate; a card exiling
    // itself instead of returning to its own graveyard is not.
    final graveReplacement = _has(
      effect,
      r"\b(?:a|any|another|each) (?:(?:nonland|nontoken|creature) )?(?:card(?: or token)?|creature|token) would be put into (?:an? opponent's|a|any|a player's|target player's) graveyard\b[^.]*\b(?:instead exile it|exile it instead)\b",
    );
    add(
      'gravehate',
      grave &&
          !ownGraveyardCost &&
          (graveReplacement ||
              _has(
                effect,
                r'\bexile (?:all|each|target|up to|any number of) [^.]*\bgraveyards?\b|\bexile (?:target |all |each |up to )?[^.]*\b(?:cards?|creatures?)\b[^.]*\bfrom [^.]*\bgraveyards?\b|\b(?:cards?|creatures?) [^.]*\bgraveyards?\b[^.]*\b(?:can.t|cannot)\b',
              )),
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
        action,
        '\\b(?:gain|gains) (?:$_quantity|one or more) life\\b|\\b(?:gain|gains) life equal to\\b|\\blifelink\\b',
      ) &&
          !_has(
            action,
            '\\b(?:target|each|an|that|one|all) opponents? gains? (?:life|(?:$_quantity|one or more) life)\\b',
          ) &&
          !_has(action, r"\b(?:can't|cannot|don't|do not) gain\b"),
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
