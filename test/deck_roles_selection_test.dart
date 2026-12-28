import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miaugic/deck_analysis.dart';
import 'package:miaugic/deck_improvements.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/mesa_card_art.dart';

String _id(int n) => 'ab000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

Map<String, Object?> _raw(
  int n, {
  String type = 'Creature — Cat',
  List<String> colors = const ['U'],
  String oracle = 'Draw a card.',
}) => {
  'object': 'card',
  'id': _id(n),
  'oracle_id': _id(n),
  'name': 'Carta $n',
  'lang': 'en',
  'artist': 'Artista sintético',
  'set_name': 'Edição fictícia',
  'type_line': type,
  'oracle_text': oracle,
  'scryfall_uri': 'https://scryfall.com/card/syn/$n/carta',
  'image_uris': {
    'art_crop': 'https://cards.scryfall.io/art_crop/front/a/b/${_id(n)}.jpg',
    'normal': 'https://cards.scryfall.io/normal/front/a/b/${_id(n)}.jpg',
  },
  'cmc': 2,
  'colors': colors,
  'color_identity': colors,
  'legalities': {'commander': 'legal'},
  'games': ['paper'],
};

MesaCardArt _art(int n, {String oracle = 'Draw a card.'}) {
  final raw = _raw(n, oracle: oracle);
  return MesaCardArt.fromJson({
    'name': raw['name'],
    'artist': raw['artist'],
    'source': raw['scryfall_uri'],
    'image': (raw['image_uris'] as Map)['art_crop'],
    'cardPreview': (raw['image_uris'] as Map)['normal'],
    'oracleId': raw['oracle_id'],
    'typeLine': raw['type_line'],
    'oracleMetadata': raw,
    'analysisMetadata': raw,
  })!;
}

void main() {
  test(
    'manual roles distinguish empty override from automatic and survive edits',
    () {
      final row = DeckCard(newDeckId(), _art(1), 2);
      final deck = LocalDeck(id: newDeckId(), name: 'Deck', cards: [row]);
      expect(row.functionalRoles, contains('draw'));
      final empty = deck.setManualRoles(row.id, []);
      expect(empty.cards.single.functionalRoles, isEmpty);
      expect(analyzeDeck(empty).active.roleCount('draw'), 0);
      expect(jsonDecode(DeckLibrary.encode([empty]))['schema'], 6);
      final restored = DeckLibrary.decode(DeckLibrary.encode([empty])).single;
      final edited = restored
          .setManualRoles(row.id, ['protect'])
          .setOwned(row.id, 1)
          .setNote(row.id, 'Nota')
          .changeCard(row.card, 1);
      expect(edited.cards.single.manualRoles, ['protect']);
      expect(edited.cards.single.missingCopies, isTrue);
      expect(analyzeDeck(edited).active.roleCount('protect'), 3);
      expect(analyzeDeck(edited).active.roleCount('draw'), 0);
      expect(
        edited.setManualRoles(row.id, null).cards.single.functionalRoles,
        contains('draw'),
      );
      expect(
        () => deck.setManualRoles(row.id, ['unknown']),
        throwsFormatException,
      );
      expect(
        () => DeckCard.decode({...row.toJson(), 'manualRoles': null}),
        throwsFormatException,
      );
    },
  );

  test('derived display-only roles cannot become persisted manual roles', () {
    final row = DeckCard(
      newDeckId(),
      _art(1, oracle: 'Flying\nDraw a card.'),
      1,
    );
    final deck = LocalDeck(id: newDeckId(), name: 'Deck', cards: [row]);
    expect(row.functionalRoles, containsAll(['draw', 'evasion']));
    expect(analyzeDeck(deck).active.roleCount('evasion'), 1);
    expect(
      () => deck.setManualRoles(row.id, ['evasion']),
      throwsFormatException,
    );
    expect(
      () => DeckCard.decode({
        ...row.toJson(),
        'manualRoles': ['evasion'],
      }),
      throwsFormatException,
    );
    final forged = DeckCard(
      row.id,
      row.card,
      1,
      manualRoles: const ['evasion'],
    );
    expect(
      () => DeckLibrary.encode([
        LocalDeck(id: deck.id, name: deck.name, cards: [forged]),
      ]),
      throwsFormatException,
    );
    final manual = deck.setManualRoles(row.id, []);
    expect(manual.cards.single.functionalRoles, isEmpty);
    final restored = manual.setManualRoles(row.id, null);
    expect(
      restored.cards.single.functionalRoles,
      containsAll(['draw', 'evasion']),
    );
  });

  test('explicit one-copy and full removal protect commander and preserve other areas', () {
    final commander = DeckCard(newDeckId(), _art(1), 1);
    final row = DeckCard(
      newDeckId(),
      _art(2),
      3,
      owned: 3,
      note: 'Keep',
      manualRoles: const ['draw'],
    );
    final reserve = DeckCard(newDeckId(), _art(3), 1);
    final deck = LocalDeck(
      id: newDeckId(),
      name: 'Deck',
      commanderRowId: commander.id,
      cards: [commander, row],
      sideboard: [reserve],
    );
    expect(
      () => deck.removeRows({commander.id}, oneCopy: true),
      throwsFormatException,
    );
    final next = deck.removeRows({row.id}, oneCopy: true);
    expect(next.cards.last.quantity, 2);
    expect(next.cards.last.owned, 2);
    expect(next.cards.last.note, 'Keep');
    expect(next.cards.last.manualRoles, ['draw']);
    expect(next.revision, deck.revision + 1);
    expect(next.sideboard, [reserve]);
    expect(next.removeRows({row.id}).cards, [commander]);
    expect(next.removeRows({reserve.id}, oneCopy: true).sideboard, isEmpty);
  });

  test('explicit replacement works below 100 and never consumes reserve', () {
    final commander = DeckCard(newDeckId(), _art(1), 1);
    final row = DeckCard(newDeckId(), _art(2), 2);
    final reserve = DeckCard(newDeckId(), _art(3), 1);
    final current = LocalDeck(
      id: newDeckId(),
      name: 'Deck',
      commanderRowId: commander.id,
      cards: [commander, row],
      sideboard: [reserve],
    );
    expect(
      () => applyDeckCardAddition(current, _art(4), removeRowId: reserve.id),
      throwsFormatException,
    );
    expect(
      () => applyDeckCardAddition(current, _art(4), removeRowId: commander.id),
      throwsFormatException,
    );
    final next = applyDeckCardAddition(current, _art(4), removeRowId: row.id);
    expect(next.count, current.count);
    expect(next.commanderRowId, commander.id);
    expect(next.sideboard, [reserve]);
    expect(next.cards.firstWhere((item) => item.id == row.id).quantity, 1);
  });

  test(
    'candidate annotations persist and move together outside active count',
    () {
      final start = LocalDeck.create('Deck').addConsidering(_art(1));
      final candidate = start.considering.single;
      final annotated = start
          .setNote(candidate.id, 'Candidata')
          .setOwned(candidate.id, 1)
          .setManualRoles(candidate.id, []);
      final restored = DeckLibrary.decode(DeckLibrary.encode([annotated]))
          .single;
      expect(restored.count, 0);
      expect(restored.considering.single.note, 'Candidata');
      expect(restored.considering.single.owned, 1);
      expect(restored.considering.single.manualRoles, isEmpty);
      final added = moveConsideringToDeck(restored, candidate.id);
      expect(added.count, 1);
      expect(added.considering, isEmpty);
      expect(added.cards.single.note, 'Candidata');
      expect(added.cards.single.owned, 1);
      expect(added.cards.single.manualRoles, isEmpty);
    },
  );

  test('similar lookup uses bounded fixed catalog query, filters color/type and caches', () async {
    final requests = <Uri>[];
    final catalog = MesaArtSearch(
      get: (uri, headers) async {
        requests.add(uri);
        return http.Response(
          jsonEncode({
            'object': 'list',
            'data': [
              _raw(1),
              _raw(2),
              _raw(3, colors: ['R']),
              _raw(4, type: 'Sorcery'),
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );
    final source = _art(1);
    final found = await catalog.similarCards(source);
    expect(found.map((card) => card.oracleId), [_id(2)]);
    expect(requests.single.host, 'api.scryfall.com');
    expect(requests.single.path, '/cards/search');
    expect(requests.single.queryParameters['q'], contains('id<=u t:creature'));
    expect(await catalog.similarCards(source), same(found));
    expect(requests, hasLength(1));
  });
}
