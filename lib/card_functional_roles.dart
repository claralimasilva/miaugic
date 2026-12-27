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
        !_has(
          action,
          r'\b(?:target|each|an|that|one|all) opponents? add(?:s)?\b',
        ) &&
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
          !_has(
            action,
            r'\b(?:target|each|an|that|one|all) opponents? draw(?:s)?\b',
          ),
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
          !_has(
            action,
            r"\b(?:can't|cannot|don't|do not|doesn't|does not) counter\b",
          ),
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
        _has(action, r'(?:^|[:;,—•]\s*|\byou (?:may|can)\s+)\s*regenerate\b') &&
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

/// Display-only role universe. The legacy list above remains the whitelist
/// for manual edits, portable schema 1 and all version-1 synchronization.
/// Never serialize a derived display list as manual functions.
const List<String> cardDisplayRoleKeys = [
  ...cardFunctionalRoleKeys,
  'evasion',
  'combat_control',
  'pump',
  'copy',
  'opponent_access',
  'selection',
];

/// A valid manual v1 override wins (including []). Do not silently discard a
/// future or corrupt persisted role while calculating a display.
List<String> assignedCardDisplayRoles(
  Object? manual,
  Map<String, dynamic>? card,
) {
  if (manual == null) return autoCardRolesV2(card);
  if (manual is! List) {
    throw const FormatException('Invalid manual card roles.');
  }
  final selected = <String>{};
  for (final role in manual) {
    if (role is! String ||
        !cardFunctionalRoleKeys.contains(role) ||
        !selected.add(role)) {
      throw const FormatException('Incompatible manual card role.');
    }
  }
  return cardFunctionalRoleKeys.where(selected.contains).toList();
}

/// Derived local suggestions, never portable manual roles. Version 1's
/// autoCardRoles remains unchanged for consumers not migrated to this display.
List<String> autoCardRolesV2(Map<String, dynamic>? card) {
  if (card == null || isLandCard(card)) return [];
  final results = autoCardRoles(card).toSet();
  final texts = <String>{
    _string(card['oracle_text']),
    for (final face in _faces(card)) _string(face['oracle_text']),
  };
  for (final raw in texts) {
    // Treat each Oracle ability separately; a reference in reminder text or
    // in an unrelated ability must not become another automatic role.
    for (final line in raw.split(RegExp(r'[\r\n]+'))) {
      final text = _clean(_withoutReminder(line));
      if (text.isEmpty) continue;
      _classifyDisplayRoles(text, results);
    }
  }
  return cardDisplayRoleKeys.where(results.contains).toList();
}

String _withoutReminder(String line) {
  final result = StringBuffer();
  var depth = 0;
  for (final unit in line.codeUnits) {
    if (unit == 40) {
      depth++;
    } else if (unit == 41 && depth > 0) {
      depth--;
    } else if (depth == 0) {
      result.writeCharCode(unit);
    }
  }
  return result.toString();
}

const _evasionKeywords =
    r'(?:flying|shadow|menace|fear|intimidate|skulk|horsemanship|islandwalk|swampwalk|mountainwalk|forestwalk|plainswalk|nonbasic landwalk)';
const _keywordListPrefix =
    r'(?:(?:flying|shadow|menace|fear|intimidate|skulk|horsemanship|deathtouch|double strike|first strike|flash|haste|hexproof|indestructible|lifelink|reach|shroud|trample|vigilance|defender|exalted|prowess),\s*)*';

bool _displayKeyword(String text, String keyword) =>
    _has(text, '^$_keywordListPrefix(?:$keyword)(?=\\s*,|\\s*\$)');

String _displayEffectBody(String effect) {
  // Ability words are labels, not part of the triggered effect.
  final abilityWord = RegExp(
    r'^\s*[^,.—–]+[—–]\s*(?=(?:when(?:ever)?|if|at|as)\b)',
  ).firstMatch(effect);
  var current = abilityWord == null
      ? effect
      : effect.substring(abilityWord.end);
  // Repeated conditional clauses still do not supply their trigger event.
  for (var i = 0; i < 3; i++) {
    if (_has(current, r'^\s*(?:the next time|each time)\b')) {
      final comma = current.indexOf(',');
      if (comma >= 0) {
        current = current.substring(comma + 1).trim();
        continue;
      }
    }
    final body = _effectBody(current);
    if (body == current) break;
    current = body;
  }
  return current;
}

void _classifyDisplayRoles(String text, Set<String> roles) {
  if (_displayKeyword(text, _evasionKeywords)) roles.add('evasion');
  if (_displayKeyword(
    text,
    r'(?:exalted|prowess|megamorph\s+\{[a-z0-9/]+\}(?:\{[a-z0-9/]+\})*)',
  )) {
    roles.add('pump');
  }

  const ownSubject =
      r'(?:this creature|this permanent|enchanted creature|equipped creature|target creature|another target creature|(?:attacking )?creatures? you control)';
  const opponentCreature =
      r"(?:creatures? (?:an opponent controls|your opponents control|you don't control))";
  const opponentCard =
      r"\b(?:cards?|spells?|lands?) (?:an|target|one|each|that) opponent owns\b|\b(?:cards?|spells?|lands?)\b[^.]*\b(?:of|from|in) (?:an|target|one|each|that) opponent's (?:hand|library|graveyard)\b";
  final effects = text.split(RegExp(r'[.!?]\s*'));
  for (var i = 0; i < effects.length; i++) {
    final effect = effects[i];
    final previous = i == 0 ? '' : effects[i - 1];
    final next = i + 1 < effects.length ? effects[i + 1] : '';
    final action = _displayEffectBody(effect);
    final connected = '$action. $next';
    final opponentOnly = _has(
      action,
      r"\b(?:target|another target) creature (?:an opponent controls|you don't control)\b",
    );

    if (!opponentOnly &&
        (_has(
              action,
              '\\b$ownSubject (?:gains?|have|has) $_evasionKeywords\\b',
            ) ||
            _has(action, "\\b$ownSubject (?:can't|cannot) be blocked\\b"))) {
      roles.add('evasion');
    }

    // Tapping a creature as a cost does not control opposing combat.
    final tapControl =
        _has(
          action,
          '\\btap(?:s)? (?:up to $_quantity )?(?:target|all|each) [^.]*\\bcreatures?\\b',
        ) &&
        !_has(action, r'\btap[^.]*:') &&
        !_has(action, r'\btap[^.]*\bcreatures? you control\b');
    final attackBlockControl = _has(
      action,
      "\\b(?:target creature|$opponentCreature) [^.]*\\b(?:can't|cannot) (?:attack|block|untap)\\b",
    );
    final goad = _has(
      action,
      r'\bgoad(?:s)? (?:target|all|each|up to) [^.]*\bcreatures?\b',
    );
    final delayedUntap =
        _has(
          action,
          r"\b(?:doesn't|don't|can't|cannot) untap during (?:its|their) controller's (?:next )?untap step\b",
        ) &&
        _has(previous, '\\b(?:target creature|$opponentCreature)\\b');
    if (tapControl || attackBlockControl || goad || delayedUntap) {
      roles.add('combat_control');
    }

    final strengthening =
        _has(action, r'\bgets? \+(?:[0-9]+|x)/\+(?:[0-9]+|x)\b') &&
        !_has(action, r'\bgets? \+0/\+0\b');
    final growthCounter = _has(
      action,
      r'\bput(?:s)? [^.]*\+1/\+1 counters?\b[^.]*\bon\b',
    );
    final opponentPump = _has(
      action,
      '\\b$opponentCreature [^.]*\\bgets? \\+|\\bput[^.]*\\+1/\\+1 counters?[^.]*\\bon [^.]*\\b$opponentCreature\\b',
    );
    if (!opponentOnly && !opponentPump && (strengthening || growthCounter)) {
      roles.add('pump');
    }

    final triggerCopies = _has(
      action,
      r'\babilit(?:y|ies) [^.]*\btrigger(?:s)? (?:an additional time|twice|two additional times)\b',
    );
    final objectCopies = _has(
      action,
      r'\bcopy (?:target|that|the|a|an|all|each|up to|any number of) [^.]*\b(?:spells?|abilit(?:y|ies))\b|\bas a copy of [^.]*\b(?:creatures?|artifacts?|enchantments?|permanents?|cards?)\b|\btoken(?:s)? [^.]*\b(?:is|are|a) cop(?:y|ies) of\b',
    );
    final linkedCopy =
        _has(action, r'\bcopy it\b') &&
        _has('$previous. $effect', r'\b(?:spell|ability)\b');
    if (triggerCopies || objectCopies || linkedCopy) {
      roles.add('copy');
    }

    final canPlay = _has(
      action,
      r'(?:^|[:;,—•]\s*|\byou (?:may|can)\s+)(?:cast|play)\b',
    );
    final directOpponentAccess = _has(action, opponentCard);
    final linkedOpponentAccess =
        _has(
          action,
          r'\b(?:cast|play) (?:it|(?:that|those|the|these) cards?)\b',
        ) &&
        _has(previous, opponentCard);
    if (canPlay && (directOpponentAccess || linkedOpponentAccess)) {
      roles.add('opponent_access');
    }

    final cardFiltering =
        _has(action, '\\b(?:scry|surveil)(?:s)? (?:$_quantity)\\b') &&
        !_has(action, r'\b(?:scry|surveil)(?:s)? 0\b');
    final ownTop = _has(
      action,
      '\\b(?:look at|reveal) the top (?:$_quantity )?cards? of your library\\b',
    );
    final chooseTop = _has(
      connected,
      r'\b(?:put|choose|exile|reveal) (?:up to one|one|any number) of (?:them|those cards)\b|\bput (?:the rest|the remaining cards) [^.]*\b(?:bottom|top|library)\b|\bput (?:them|those cards) back in any order\b|\byou may put (?:it|that card) [^.]*\b(?:bottom|top|hand)\b',
    );
    if (cardFiltering || (ownTop && chooseTop)) {
      roles.add('selection');
    }

    // A direct alternate victory is evidence, not an inferred combo. Do not
    // classify mentions in a condition, quoted rules or another player's win.
    if (_has(action, r'\byou win the game\b') &&
        !_has(action, r"\b(?:words?|text|says?)\b[^.]*\byou win the game\b")) {
      roles.add('win');
    }
    // No automatic stax classification, even in V2.
  }
}
