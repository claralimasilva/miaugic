import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/mesa_results.dart';

final _base = DateTime.utc(2026, 12, 18, 22, 14);

MesaMatchResult _outcome(String id, {int minute = 0}) => MesaMatchResult(
  id: id,
  playedAt: _base.add(Duration(minutes: minute)),
  playerNames: ['Rafa', null],
  winnerSeat: 0,
);

void main() {
  test('optional names normalize and default without corrupting Unicode', () {
    expect(normalizeMesaPlayerName('  '), isNull);
    expect(normalizeMesaPlayerName('  Lia\t Cavalcante\n'), 'Lia Cavalcante');
    expect(mesaPlayerDisplayName(null, 2), 'Jogador 3');
    final emoji = normalizeMesaPlayerName('🐱' * 42)!;
    expect(emoji, '🐱' * 40);
    expect(emoji.runes.length, mesaPlayerNameLimit);
  });

  test('UTC winner/name survives a persisted snapshot and later renaming', () {
    final names = ['  Ana ', 'Bia', null];
    final saved = MesaMatchResult(
      id: 'match-42',
      playedAt: DateTime.parse('2026-12-18T19:14:00-03:00'),
      playerNames: names,
      winnerSeat: 1,
    );
    names[1] = 'Beth';
    expect(() => saved.playerNames[1] = 'Beth', throwsUnsupportedError);
    final result = MesaMatchResult.tryFromJson(jsonDecode(jsonEncode(saved)))!;
    expect(result.playerNames, ['Ana', 'Bia', 'Jogador 3']);
    expect(result.winnerName, 'Bia');
    expect(result.playedAt, _base);
    expect(result.playedAt.isUtc, isTrue);
  });

  test('archived decks are normalized, immutable and aligned to seats', () {
    final decks = ['  Gatos\n de Selva  ', '🐱' * 182, '   ', 'Banco extra'];
    final outcome = MesaMatchResult(
      id: 'decks-1',
      playedAt: _base,
      playerNames: ['Lia', 'Bia', null],
      winnerSeat: 1,
      playerDecks: decks,
    );
    decks[1] = 'Mudou';
    expect(() => outcome.playerDecks[1] = null, throwsUnsupportedError);
    final restored = MesaMatchResult.tryFromJson(
      jsonDecode(jsonEncode(outcome)),
    )!;
    expect(restored.playerDecks, [
      'Gatos de Selva',
      '🐱' * mesaDeckNameLimit,
      null,
    ]);
    expect(restored.winnerDeck, '🐱' * mesaDeckNameLimit);
    expect(restored.winnerName, 'Bia');
  });

  test('legacy and malformed optional decks never erase a valid result', () {
    final old = _outcome('old').toJson();
    expect(old.containsKey('playerDecks'), isFalse);
    final restored = MesaMatchResult.tryFromJson(old)!;
    expect(restored.playerDecks, [null, null]);
    expect(restored.winnerDeck, isNull);
    for (final decks in [
      'wrong',
      [5],
      [null, '   '],
    ]) {
      final result = MesaMatchResult.tryFromJson({
        ...old,
        'playerDecks': decks,
      })!;
      expect(result.playerDecks, [null, null]);
      expect(result.winnerName, 'Rafa');
    }
    final partial = MesaMatchResult.tryFromJson({
      ...old,
      'playerDecks': ['Dragões'],
    })!;
    expect(partial.playerDecks, ['Dragões', null]);
    expect(partial.winnerDeck, 'Dragões');
    final draw = MesaMatchResult.tryFromJson({
      ...partial.toJson(),
      'winnerSeat': null,
    })!;
    expect(draw.winnerDeck, isNull);
  });

  test('removing an archived match affects only the requested stable ID', () {
    final results = MesaMatchResults()
      ..record(_outcome('old'))
      ..record(_outcome('new', minute: 1))
      ..record(_outcome('keep', minute: 2));
    expect(results.remove('nonexistent'), isFalse);
    expect(results.remove('new'), isTrue);
    expect(results.remove('new'), isFalse);
    final reopened = MesaMatchResults()
      ..restore(jsonDecode(jsonEncode(results.toJson())));
    expect(reopened.newestFirst.map((row) => row.id), ['keep', 'old']);
    expect(reopened.record(_outcome('old', minute: 5)), isFalse);
  });

  test('draw explicit; corrupt data are skipped and cannot become draws', () {
    final draw = MesaMatchResult(
      id: 'draw',
      playedAt: _base,
      playerNames: [null, null],
      winnerSeat: null,
    );
    expect(MesaMatchResult.tryFromJson(draw.toJson())!.winnerName, isNull);
    final missingWinner = draw.toJson()..remove('winnerSeat');
    for (final row in [
      null,
      [],
      missingWinner,
      {...draw.toJson(), 'winnerSeat': 2},
      {...draw.toJson(), 'playedAt': 'bad date'},
      {...draw.toJson(), 'id': ''},
      {
        ...draw.toJson(),
        'playerNames': [null, 4],
      },
    ]) {
      expect(MesaMatchResult.tryFromJson(row), isNull);
    }
  });

  test('history is newest first, bounded and duplicate saves are stable', () {
    final history = MesaMatchResults();
    expect(history.record(_outcome('first')), isTrue);
    expect(history.record(_outcome('first', minute: 5)), isFalse);
    expect(history.newestFirst.single.playedAt, _base);
    final valid = [
      for (var i = 0; i < MesaMatchResults.limit + 3; i++)
        _outcome('item-$i', minute: i).toJson(),
    ];
    history.restore([valid.last, 'bad', ...valid]);
    expect(history.newestFirst.length, MesaMatchResults.limit);
    expect(history.newestFirst.first.id, 'item-202');
    expect(history.newestFirst.last.id, 'item-3');
    final reopened = MesaMatchResults()
      ..restore(jsonDecode(jsonEncode(history.toJson())));
    expect(
      reopened.newestFirst.map((item) => item.id),
      history.newestFirst.map((item) => item.id),
    );
  });
}
