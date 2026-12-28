import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/mesa_results.dart';
import 'package:miaugic/mesa_results_backup.dart';

MesaMatchResult _match(int minute, {String id = 'mesa-1', int? winner = 0}) =>
    MesaMatchResult(
      id: id,
      playedAt: DateTime.utc(2026, 12, 18, 20, minute),
      playerNames: const ['Clara', 'João'],
      playerDecks: const ['Átraxa + parceira', null],
      winnerSeat: winner,
    );

void main() {
  test('round-trips dates, accents, commanders and draws', () {
    final original = MesaMatchResults()
      ..record(_match(10))
      ..record(_match(12, id: 'mesa-2', winner: null));
    final restored = decodeMesaResultsBackup(
      utf8.encode(encodeMesaResultsBackup(original)),
    );
    expect(restored.map((entry) => entry.toJson()), original.toJson());
  });

  test('same sequence in two installs does not overwrite either match', () {
    final local = MesaMatchResults()..record(_match(1));
    final incoming = [_match(2)];
    expect(mergeMesaResultsBackup(local, incoming), (added: 1, duplicates: 0));
    expect(local.newestFirst.map((entry) => entry.id), [
      'importado-1',
      'mesa-1',
    ]);
    expect(mergeMesaResultsBackup(local, incoming), (added: 0, duplicates: 1));
    expect(local.newestFirst, hasLength(2));
  });

  test('older backups cannot duplicate or revert a corrected deck', () {
    final original = _match(2);
    final corrected = original.correctDecks({
      0: (commander: 'Comandante correto', deck: (id: 'deck-2', label: 'Deck 2')),
    });
    final local = MesaMatchResults()..record(corrected);
    final restored = decodeMesaResultsBackup(utf8.encode(encodeMesaResultsBackup(local)));
    expect(restored.single.toJson(), corrected.toJson());
    expect(mergeMesaResultsBackup(local, [original]), (added: 0, duplicates: 1));
    expect(local.newestFirst.single.toJson(), corrected.toJson());
  });

  test('rejects malformed or foreign files', () {
    for (final input in [
      'not JSON',
      '{"format":"elsewhere","version":1,"results":[]}',
      '{"format":"miaugic.match-results","version":1,"results":[null]}',
      '{"format":"miaugic.match-results","version":2,"results":[]}',
    ]) {
      expect(
        () => decodeMesaResultsBackup(utf8.encode(input)),
        throwsFormatException,
      );
    }
  });

  test('capacity failure leaves each existing result unchanged', () {
    final local = MesaMatchResults();
    for (var i = 0; i < MesaMatchResults.limit; i++) {
      local.record(_match(i, id: 'mesa-$i'));
    }
    final before = local.toJson();
    expect(
      () => mergeMesaResultsBackup(local, [_match(500)]),
      throwsStateError,
    );
    expect(local.toJson(), before);
  });
}
