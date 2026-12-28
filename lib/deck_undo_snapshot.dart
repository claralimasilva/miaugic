import 'deck_library.dart';

/// An in-memory undo receipt for the latest confirmed addition or swap.
/// A fresh save, reload, replacement or deletion invalidates it by identity.
class DeckUndoSnapshot {
  const DeckUndoSnapshot(this.before, this.after);

  final LocalDeck before, after;

  bool matches(LocalDeck current) =>
      identical(current, after) &&
      before.id == after.id &&
      before.revision < after.revision;

  LocalDeck restore(LocalDeck current) {
    if (!matches(current)) {
      throw const FormatException('O deck mudou.');
    }
    return LocalDeck(
      id: after.id,
      name: before.name,
      revision: after.revision + 1,
      commanderRowId: before.commanderRowId,
      partnerRowId: before.partnerRowId,
      cards: before.cards,
      sideboard: before.sideboard,
      considering: before.considering,
    );
  }
}
