import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/deck_backup.dart';
import 'package:miaugic/deck_commander_rules.dart';
import 'package:miaugic/deck_import.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/deck_analysis.dart';
import 'package:miaugic/mesa_card_art.dart';

MesaCardArt card(
  int index,
  String name,
  String type,
  String oracle,
  String keyword, {
  String color = 'U',
  bool verified = true,
}) => MesaCardArt.fromJson({
  'name': name,
  'artist': 'Synthetic artist',
  'image':
      'https://cards.scryfall.io/art_crop/front/a/b/ab000000-0000-0000-0000-00000000000${index}.jpg',
  'source': 'https://scryfall.com/card/syn/$index/card',
  'oracleId': '00000000-0000-0000-0000-00000000000${index}',
  'typeLine': type,
  'oracleMetadata': {'oracle_text': oracle},
  'analysisMetadata': {
    'cmc': 2,
    'colors': [color],
    'color_identity': [color],
  },
  if (verified)
    'commanderFacts': {
      'paperLegal': true,
      'keywords': [keyword],
    },
  if (index == 1)
    'tokenReferences': [
      {
        'id': '00000000-0000-0000-0000-000000000010',
        'component': 'token',
        'name': 'Synthetic Token',
        'type_line': 'Token Creature — Cat',
      },
    ],
})!;

void main() {
  const legendary = 'Legendary Creature — Human';
  final first = card(1, 'Primeiro', legendary, 'Partner', 'Partner');
  final second = card(
    2,
    'Segundo',
    legendary,
    'Partner',
    'Partner',
    color: 'R',
  );

  LocalDeck makePair() {
    var deck = LocalDeck.create('Parceiros')
        .changeCard(first, 1)
        .changeCard(second, 1);
    deck = deck.chooseCommander(deck.cards.first.id);
    return deck.choosePartner(deck.cards.last.id);
  }

  test('pair is separate and color analysis aggregates exact commanders', () {
    final pair = makePair();
    expect(pair.count, 2);
    expect(pair.commanders.map((row) => row.card.name), [
      'Primeiro',
      'Segundo',
    ]);
    expect(pair.commanderColorIdentity, ['U', 'R']);
    expect(analyzeDeck(pair).commander.total, 2);
    expect(analyzeDeck(pair).main.total, 0);
    expect(pair.rename('Outro').partnerRowId, pair.partnerRowId);
    expect(() => pair.removeRows({pair.partnerRowId!}), throwsFormatException);
    expect(() => pair.changeCard(second, 1), throwsFormatException);
    final serialized = DeckLibrary.encode([pair]);
    expect(jsonDecode(serialized)['schema'], 7);
    final restored = DeckLibrary.decode(serialized).single;
    expect(restored.commanderRowIds, pair.commanderRowIds);
    expect(
      restored.removeCommander(restored.commanderRowId!).commander?.card.name,
      'Segundo',
    );
  });

  test('legacy singular still round trips and incompatible pairs rejected', () {
    final one = LocalDeck.create('Antigo').changeCard(first, 1);
    final legacy = one.chooseCommander(one.cards.first.id);
    expect(jsonDecode(DeckLibrary.encode([legacy]))['schema'], 1);
    expect(
      DeckLibrary.decode(DeckLibrary.encode([legacy])).single.partnerRowId,
      isNull,
    );
    final unknown = card(
      3,
      'Desconhecido',
      legendary,
      'Partner',
      'Partner',
      verified: false,
    );
    expect(validCommanderPair(first, unknown), isFalse);
    final background = card(
      4,
      'História',
      'Legendary Enchantment — Background',
      '',
      'None',
    );
    final adventurer = card(
      5,
      'Aventureiro',
      legendary,
      'Choose a Background',
      'Choose a Background',
    );
    expect(validCommanderPair(first, background), isFalse);
    expect(validCommanderPair(adventurer, background), isTrue);
    final namedA = card(6, 'A', legendary, 'Partner with B', 'Partner');
    final namedB = card(7, 'B', legendary, 'Partner with A', 'Partner');
    expect(validCommanderPair(namedA, namedB), isTrue);
    expect(validCommanderPair(namedA, first), isFalse);
  });

  test(
    'changing primary preserves compatible partner and rejects silent removal',
    () {
      var pair = makePair();
      final third = card(8, 'Terceiro', legendary, 'Partner', 'Partner');
      final nonPartner = card(9, 'Sem parceria', legendary, 'Flying', 'Flying');
      pair = pair.changeCard(third, 1).changeCard(nonPartner, 1);
      final compatibleId = pair.cards
          .firstWhere((row) => row.card.name == 'Terceiro')
          .id;
      final incompatibleId = pair.cards
          .firstWhere((row) => row.card.name == 'Sem parceria')
          .id;
      final changed = pair.chooseCommander(compatibleId);
      expect(changed.partnerRowId, pair.partnerRowId);
      expect(changed.count, 4);
      expect(
        () => changed.chooseCommander(incompatibleId),
        throwsFormatException,
      );
      final explicit = changed.chooseCommander(
        incompatibleId,
        removePartner: true,
      );
      expect(explicit.partnerRowId, isNull);
      expect(explicit.count, 4);
      expect(
        explicit.cards.map((row) => row.id),
        pair.cards.map((row) => row.id),
      );
    },
  );

  test('TXT list and native JSON preserve boards and commander pair', () async {
    var pair = makePair();
    pair = pair
        .addConsidering(first)
        .setNote(pair.commanderRowId!, 'Não perder');
    pair = pair.setManualRoles(pair.partnerRowId!, ['ramp']);
    pair = pair.rename('Conservar anotações');
    final text = encodeDeckList(pair);
    final rows = DeckImportList.parse(text).lines;
    expect(rows.where((row) => row.commander).length, 2);
    expect(rows.where((row) => row.considering).length, 1);
    final backup = encodeDeckBackup([pair]);
    final restored = await readDeckBackup(
      'backup.json',
      Stream.value(utf8.encode(backup)),
    );
    expect(DeckLibrary.encode(restored), DeckLibrary.encode([pair]));
    expect(restored.single.commander!.note, 'Não perder');
    expect(
      restored.single.commander!.card.tokenReferences?.single.name,
      'Synthetic Token',
    );
    expect(restored.single.commanders.last.manualRoles, ['ramp']);
    final decoded = jsonDecode(backup) as Map;
    final library = decoded['library'] as Map;
    final deck = (library['decks'] as List).first as Map;
    final firstRow = (deck['cards'] as List).first as Map;
    (firstRow['card'] as Map)['futureField'] = 'must not be dropped';
    await expectLater(
      readDeckBackup(
        'backup.json',
        Stream.value(utf8.encode(jsonEncode(decoded))),
      ),
      throwsFormatException,
    );
    final extra = jsonDecode(backup) as Map;
    extra['unrecognized'] = true;
    await expectLater(
      readDeckBackup(
        'backup.json',
        Stream.value(utf8.encode(jsonEncode(extra))),
      ),
      throwsFormatException,
    );
    final reordered = <String, Object?>{
      'library': jsonDecode(backup)['library'],
      'version': 1,
      'format': 'miaugic.decks',
    };
    final restoredReordered = await readDeckBackup(
      'backup.json',
      Stream.value(utf8.encode(jsonEncode(reordered))),
    );
    expect(DeckLibrary.encode(restoredReordered), DeckLibrary.encode([pair]));
    await expectLater(
      readDeckBackup('backup.json', Stream.value([0xff])),
      throwsFormatException,
    );
    await expectLater(
      readDeckBackup('backup.json', Stream.value(utf8.encode('{"decks":[]}'))),
      throwsFormatException,
    );
  });
}
