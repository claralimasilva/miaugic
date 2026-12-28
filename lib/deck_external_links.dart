import 'deck_library.dart';

final edhrecRecsUrl = Uri.https('edhrec.com', '/recs');

/// EDHREC accepts the main list after selecting commanders manually. Copy
/// only the canonical names and quantities; no notes, owned counts, art,
/// reserve, considering or token data is included or transferred.
String edhrecActiveDeckText(LocalDeck deck) => [
  for (final row in deck.cards)
    if (!deck.commanderRowIds.contains(row.id))
      '${row.quantity} ${row.card.catalogName.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')}',
].join('\n');
