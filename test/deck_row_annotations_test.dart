import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/mesa_card_art.dart';

MesaCardArt _card({
  String set = 'abc',
  String imageId = 'ab000000-0000-0000-0000-000000000001',
  String oracleId = 'ab000000-0000-0000-0000-000000000001',
}) => MesaCardArt.fromJson({
  'name': 'Carta sintética',
  'artist': 'Artista de teste',
  'typeLine': 'Legendary Creature — Cat',
  'oracleId': oracleId,
  'image': 'https://cards.scryfall.io/art_crop/front/a/b/$imageId.jpg',
  'source': 'https://scryfall.com/card/$set/1/carta',
})!;

class _Storage implements DeckStorage {
  _Storage(this.raw);
  String? raw;
  int writes = 0;

  @override
  Future<String?> read() async => raw;

  @override
  Future<bool> write(String value) async {
    writes++;
    raw = value;
    return true;
  }
}

int _schema(LocalDeck deck) =>
    (jsonDecode(DeckLibrary.encode([deck])) as Map)['schema'] as int;

void main() {
  test('legacy schemas stay absent; explicit zero and empty belong to v4', () {
    final card = _card();
    final alternate = _card(
      set: 'xyz',
      imageId: 'cd000000-0000-0000-0000-000000000001',
    );
    final main = DeckCard(newDeckId(), card, 2);
    final reserve = DeckCard(newDeckId(), card, 1);
    final v1 = LocalDeck(id: newDeckId(), name: 'Legado', cards: [main]);
    final v2 = LocalDeck(
      id: v1.id,
      name: v1.name,
      cards: [main],
      sideboard: [reserve],
    );
    final v3 = v2.chooseArt(main.id, alternate);
    for (final (deck, schema) in [(v1, 1), (v2, 2), (v3, 3)]) {
      expect(_schema(deck), schema);
      final restored = DeckLibrary.decode(DeckLibrary.encode([deck])).single;
      expect(restored.cards.single.owned, isNull);
      expect(restored.cards.single.note, isNull);
    }
    final v4 = v3.setOwned(main.id, 0).setNote(main.id, '');
    expect(_schema(v4), 4);
    final restored = DeckLibrary.decode(DeckLibrary.encode([v4])).single;
    expect(restored.cards.single.owned, 0);
    expect(restored.cards.single.note, '');
    expect(restored.cards.single.alternateArt?.image, alternate.image);
    expect(restored.sideboard.single.owned, isNull);
    expect(restored.sideboard.single.note, isNull);
    final forged = jsonDecode(DeckLibrary.encode([v4])) as Map;
    forged['schema'] = 3;
    expect(() => DeckLibrary.decode(jsonEncode(forged)), throwsFormatException);
  });

  test('quantity, commander, art and reserve preserve row annotations', () {
    final original = _card();
    final alternate = _card(
      set: 'xyz',
      imageId: 'cd000000-0000-0000-0000-000000000001',
    );
    final main = DeckCard(newDeckId(), original, 3);
    final reserve = DeckCard(newDeckId(), original, 2);
    var deck = LocalDeck(
      id: newDeckId(),
      name: 'Deck',
      commanderRowId: main.id,
      cards: [main],
      sideboard: [reserve],
    );
    deck = deck.setOwned(main.id, 3).setNote(main.id, 'Linha A\r\n🐱');
    deck = deck.setOwned(reserve.id, 2).setNote(reserve.id, 'Reserva');
    expect(deck.revision, 5);
    expect(deck.commander?.note, 'Linha A\n🐱');
    expect(deck.setOwned(main.id, 3), same(deck));
    expect(deck.setNote(main.id, 'Linha A\n🐱'), same(deck));
    deck = deck.chooseArt(main.id, alternate).changeCard(original, -1);
    expect(deck.commander?.owned, 2);
    expect(deck.commander?.quantity, 2);
    expect(deck.commander?.card.source, original.source);
    expect(deck.commander?.alternateArt?.image, alternate.image);
    expect(deck.commander?.note, 'Linha A\n🐱');
    deck = deck.changeCard(original, 1);
    expect(deck.commander?.owned, 2);
    expect(deck.commander?.quantity, 3);
    deck = deck.changeReserve(deck.sideboard.single, -1);
    expect(deck.sideboard.single.owned, 1);
    expect(deck.sideboard.single.note, 'Reserva');
    deck = deck.chooseCommander(null).chooseArt(main.id, null);
    expect(deck.cards.single.id, main.id);
    expect(deck.cards.single.note, 'Linha A\n🐱');
    expect(deck.cards.single.owned, 2);
    expect(deck.sideboard.single.id, reserve.id);
  });

  test('invalid owned and note metadata fail closed, never truncate', () {
    final card = DeckCard(newDeckId(), _card(), 2);
    final deck = LocalDeck(id: newDeckId(), name: 'Deck', cards: [card]);
    expect(() => deck.setOwned(card.id, -1), throwsFormatException);
    expect(() => deck.setOwned(card.id, 3), throwsFormatException);
    expect(() => deck.setOwned(newDeckId(), 1), throwsFormatException);
    expect(() => deck.setNote(card.id, 'x' * 4001), throwsFormatException);
    expect(() => deck.setNote(card.id, 'x\u0000'), throwsFormatException);
    expect(
      () => deck.setNote(card.id, String.fromCharCode(0xd800)),
      throwsFormatException,
    );
    expect(deck.setNote(card.id, 'x' * 4000).cards.single.note?.length, 4000);
    expect(
      deck.setNote(card.id, '<b>texto</b>').cards.single.note,
      '<b>texto</b>',
    );
    for (final (field, value) in <(String, Object?)>[
      ('owned', null),
      ('owned', 3),
      ('owned', '1'),
      ('note', null),
      ('note', 7),
      ('note', 'x\r\n'),
      ('note', 'x' * 4001),
    ]) {
      final json = {...card.toJson(), field: value};
      expect(() => DeckCard.decode(json), throwsFormatException);
    }
  });

  test('round trip, stale CAS and undo snapshots preserve metadata', () async {
    final row = DeckCard(newDeckId(), _card(), 2);
    final before = LocalDeck(
      id: newDeckId(),
      name: 'Deck',
      cards: [row],
    ).setOwned(row.id, 1).setNote(row.id, 'Comentário privado');
    final storage = _Storage(DeckLibrary.encode([before]));
    final removed = before.removeRows({row.id});
    await DeckLibrary.save([removed], expected: [before], storage: storage);
    final restored = LocalDeck(
      id: removed.id,
      name: before.name,
      revision: removed.revision + 1,
      commanderRowId: before.commanderRowId,
      cards: before.cards,
      sideboard: before.sideboard,
    );
    await DeckLibrary.save([restored], expected: [removed], storage: storage);
    final loaded = (await DeckLibrary.load(storage: storage)).single;
    expect(loaded.cards.single.owned, 1);
    expect(loaded.cards.single.note, 'Comentário privado');
    final raw = storage.raw;
    final stale = before.setNote(row.id, 'Edição obsoleta');
    await expectLater(
      DeckLibrary.save([stale], expected: [before], storage: storage),
      throwsA(isA<DeckSaveUncertain>()),
    );
    expect(storage.raw, raw);
    expect(storage.writes, 2);
  });
}
