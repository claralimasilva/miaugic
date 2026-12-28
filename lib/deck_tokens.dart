import 'deck_library.dart';
import 'mesa_card_art.dart';

class DeckToken {
  const DeckToken(this.token, this.producers);
  final CardTokenReference token;
  final List<String> producers;
}

/// No rows or guessed counts are added to a deck: this is a projection of
/// currently active cards, including the commander and excluding reserves.
List<DeckToken> deriveDeckTokens(LocalDeck deck) {
  final references = <String, CardTokenReference>{};
  final producers = <String, Set<String>>{};
  for (final row in deck.cards) {
    for (final token
        in row.card.tokenReferences ?? const <CardTokenReference>[]) {
      final old = references[token.id];
      if (old == null || (!old.hasDetails && token.hasDetails)) {
        references[token.id] = token;
      }
      producers.putIfAbsent(token.id, () => {}).add(row.card.name);
    }
  }
  final result =
      [
        for (final token in references.values)
          DeckToken(
            token,
            List.unmodifiable(producers[token.id]!.toList()..sort()),
          ),
      ]..sort((a, b) {
        final name = a.token.name.compareTo(b.token.name);
        return name == 0 ? a.token.id.compareTo(b.token.id) : name;
      });
  return List.unmodifiable(result);
}
