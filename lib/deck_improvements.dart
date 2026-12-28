import 'deck_library.dart';
import 'mesa_card_art.dart';

const recommendedCommanderDeckSize = 100;

List<String>? estimatedRoles(MesaCardArt card) =>
    DeckCard('temporary', card, 1).functionalRoles;

String _oracleText(MesaCardArt card) {
  final metadata = card.oracleMetadata;
  return metadata == null
      ? ''
      : [
          if (metadata.text != null) metadata.text!,
          ...metadata.faces,
        ].join(' ').toLowerCase();
}


/// Restrict this recommendation heuristic to the single fully recognized
/// fetch ability. Generic land search, additional utility, missing metadata
/// and manual deck editing are deliberately unaffected.
bool hasCompatibleFetchTarget(
  MesaCardArt card,
  List<String> commanderColors,
) {
  final metadata = card.oracleMetadata;
  if (card.typeLine != 'Land' ||
      metadata == null ||
      metadata.faces.isNotEmpty ||
      metadata.text == null) {
    return true;
  }
  const types = {
    'plains': 'W',
    'island': 'U',
    'swamp': 'B',
    'mountain': 'R',
    'forest': 'G',
  };
  const landType = '(Plains|Island|Swamp|Mountain|Forest)';
  final name = RegExp.escape(card.catalogName);
  final pattern = RegExp(
    r'^\{T\}, Pay 1 life, Sacrifice (?:this land|' +
        name +
        '): Search your library for a $landType or $landType card, ' +
        r'put it onto the battlefield, then shuffle\.$',
    caseSensitive: false,
  );
  final match = pattern.firstMatch(metadata.text!.trim());
  if (match == null) return true;
  return [match.group(1)!, match.group(2)!].any(
    (type) => commanderColors.contains(types[type.toLowerCase()]),
  );
}

bool matchesImprovementCue(MesaCardArt card, MesaImprovementCue cue) {
  if (cue.role case final role?) {
    return estimatedRoles(card)?.contains(role) == true;
  }
  final text = _oracleText(card);
  return cue.terms.any(text.contains);
}

/// Text matches from confirmed Oracle metadata, followed by generic deck roles.
/// No claims about observed synergy; these are manual search categories.
List<MesaImprovementCue> commanderImprovementCues(MesaCardArt commander) {
  final specific = MesaImprovementCue.values.where(
    (cue) => cue.role == null && matchesImprovementCue(commander, cue),
  );
  final roles = MesaImprovementCue.values.where((cue) => cue.role != null);
  return List.unmodifiable([...specific, ...roles]);
}

Set<String> _knownDeckIds(LocalDeck deck) => {
  for (final row in [...deck.cards, ...deck.sideboard])
    if (row.card.oracleId case final id?) id,
};

bool hasConfirmedDeckIdentities(LocalDeck deck) => [
  ...deck.cards,
  ...deck.sideboard,
].every((row) => row.card.oracleId != null);

bool missingFromDeck(LocalDeck deck, MesaCardArt candidate) =>
    hasConfirmedDeckIdentities(deck) &&
    candidate.oracleId != null &&
    !_knownDeckIds(deck).contains(candidate.oracleId);

List<MesaImprovementCard> improvementMatches({
  required LocalDeck deck,
  required MesaImprovementCue cue,
  required List<MesaImprovementCard> candidates,
  required List<String> commanderColors,
  int? maximumUsdCents,
}) {
  if (!hasConfirmedDeckIdentities(deck)) return const [];
  final seen = _knownDeckIds(deck);
  return [
    for (final item in candidates)
      if (item.card.oracleId != null &&
          item.card.analysisMetadata?.colorIdentity != null &&
          item.card.analysisMetadata!.colorIdentity!.every(
            commanderColors.contains,
          ) &&
          hasCompatibleFetchTarget(item.card, commanderColors) &&
          matchesImprovementCue(item.card, cue) &&
          (maximumUsdCents == null ||
              (item.usdCents != null && item.usdCents! <= maximumUsdCents)) &&
          seen.add(item.card.oracleId!))
        item,
  ];
}

/// A replacement is a single local save: no intermediate state is persisted.
/// Never replace the commander, reserve, or the same card. Draft sizes are
/// unrestricted by Commander rules; local storage bounds still apply.
LocalDeck applyDeckCardAddition(
  LocalDeck deck,
  MesaCardArt incoming, {
  String? removeRowId,
  bool requireMissing = false,
}) {
  if (requireMissing && !missingFromDeck(deck, incoming)) {
    throw const FormatException(
      'Carta já presente ou identidade não confirmada.',
    );
  }
  if (removeRowId == null) {
    return deck.changeCard(incoming, 1);
  }
  final eligible = replacementCards(deck, incoming);
  DeckCard? selected;
  for (final row in eligible) {
    if (row.id == removeRowId) {
      selected = row;
      break;
    }
  }
  if (selected == null) {
    throw const FormatException('Escolha uma carta principal para substituir.');
  }
  final next = deck.changeCard(selected.card, -1).changeCard(incoming, 1);
  if (next.count != deck.count ||
      next.commanderRowId != deck.commanderRowId ||
      next.partnerRowId != deck.partnerRowId) {
    throw const FormatException(
      'Não foi possível preservar o deck durante a troca.',
    );
  }
  return LocalDeck(
    id: deck.id,
    name: deck.name,
    revision: deck.revision + 1,
    commanderRowId: deck.commanderRowId,
    partnerRowId: deck.partnerRowId,
    cards: next.cards,
    sideboard: deck.sideboard,
    considering: deck.considering,
  );
}

List<DeckCard> replacementCards(LocalDeck deck, MesaCardArt incoming) => [
  for (final row in deck.cards)
    if (!deck.commanderRowIds.contains(row.id) &&
        row.key != deckCatalogKey(incoming))
      row,
];

LocalDeck moveConsideringToDeck(
  LocalDeck deck,
  String rowId, {
  String? removeRowId,
}) {
  final row = deck.considering.firstWhere(
    (row) => row.id == rowId,
    orElse: () => throw const FormatException('Carta indisponível.'),
  );
  final existing = deck.cards
      .where((entry) => entry.key == row.key)
      .firstOrNull;
  // An existing row has its own printing and metadata. Never silently
  // discard a candidate's independent annotation or chosen art on a merge.
  if (existing != null &&
      (row.alternateArt != null ||
          row.owned != null ||
          row.note != null ||
          row.manualRoles != null ||
          existing.card.source != row.card.source)) {
    throw const FormatException(
      'Esta carta já está no deck com uma ficha distinta. Revise as duas fichas.',
    );
  }
  final next = applyDeckCardAddition(
    deck.removeConsidering(rowId, oneCopy: true),
    row.card,
    removeRowId: removeRowId,
  );
  final cards = [
    for (final added in next.cards)
      if (existing == null && added.key == row.key)
        DeckCard(
          row.quantity == 1 ? row.id : added.id,
          row.card,
          1,
          alternateArt: row.alternateArt,
          owned: row.owned == null ? null : (row.owned! > 0 ? 1 : 0),
          note: row.note,
          manualRoles: row.manualRoles,
        )
      else
        added,
  ];
  return LocalDeck(
    id: deck.id,
    name: deck.name,
    revision: deck.revision + 1,
    commanderRowId: next.commanderRowId,
    partnerRowId: next.partnerRowId,
    cards: cards,
    sideboard: next.sideboard,
    considering: next.considering,
  );
}

/// Moving one candidate keeps its annotation and moves at most one owned
/// copy. The Binder is consumed only by an explicit confirmed allocation.
DeckLibraryState moveConsideringWithBinder(
  DeckLibraryState state,
  String deckId,
  String rowId, {
  String? removeRowId,
  Map<String, int> withdrawals = const {},
}) {
  final deck = state.decks.where((entry) => entry.id == deckId).firstOrNull;
  final row = deck?.considering.where((entry) => entry.id == rowId).firstOrNull;
  if (deck == null || row == null) {
    throw const FormatException('Carta indisponível.');
  }
  final next = moveConsideringToDeck(deck, rowId, removeRowId: removeRowId);
  return DeckLibraryState(
    decks: [
      for (final entry in state.decks)
        if (entry.id == deckId) next else entry,
    ],
    binder: state.withdrawBinderCopies(
      row.card,
      (row.owned ?? 0) > 0 ? 1 : 0,
      withdrawals,
    ),
  );
}
