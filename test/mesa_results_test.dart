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
