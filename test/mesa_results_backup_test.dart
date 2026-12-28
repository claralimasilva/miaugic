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
    expect(mergeMesaResultsBackup(local, incoming), (
      added: 1,
      duplicates: 0,
      corrected: 0,
      conflicts: 0,
    ));
    expect(local.newestFirst.map((entry) => entry.id), [
      'importado-1',
      'mesa-1',
    ]);
    expect(mergeMesaResultsBackup(local, incoming), (
      added: 0,
      duplicates: 1,
      corrected: 0,
      conflicts: 0,
    ));
    expect(local.newestFirst, hasLength(2));
  });

  test('older backups cannot duplicate or revert a corrected deck', () {
    final original = _match(2);
    final corrected = original.correctDecks({
      0: (
        commander: 'Comandante correto',
        deck: (id: 'deck-2', label: 'Deck 2'),
      ),
    });
    final local = MesaMatchResults()..record(corrected);
    final restored = decodeMesaResultsBackup(
      utf8.encode(encodeMesaResultsBackup(local)),
    );
    expect(restored.single.toJson(), corrected.toJson());
    expect(mergeMesaResultsBackup(local, [original]), (
      added: 0,
      duplicates: 1,
      corrected: 0,
      conflicts: 0,
    ));
    expect(local.newestFirst.single.toJson(), corrected.toJson());
  });

  test('incoming correction replaces exact uncorrected match and invalidates only changed seat', () {
    final original = _match(2);
    final corrected = original.correctDecks({
      0: (
        commander: 'Comandante correto',
        deck: (id: 'deck-2', label: 'Deck 2'),
      ),
    });
    final local = MesaMatchResults()..record(original);
    final affected = <(String, Set<int>)>[];
    final merged = mergeMesaResultsBackup(local, [
      corrected,
    ], onCorrected: (id, seats) => affected.add((id, seats)));
    expect(merged, (added: 0, duplicates: 0, corrected: 1, conflicts: 0));
    expect(affected, hasLength(1));
    expect(affected.single.$1, original.id);
    expect(affected.single.$2, {0});
    expect(local.newestFirst.single.toJson(), corrected.toJson());
    expect(mergeMesaResultsBackup(local, [original]).duplicates, 1);
    expect(local.newestFirst.single.toJson(), corrected.toJson());

    final divergent = original.correctDecks({
      0: (commander: 'Outra correção', deck: null),
    });
    expect(mergeMesaResultsBackup(local, [divergent]).conflicts, 1);
    expect(local.newestFirst.single.toJson(), corrected.toJson());
  });

  test('imported source ID reconciles in one batch and later backups', () {
    final original = _match(2);
    final corrected = original.correctDecks({
      0: (commander: 'Comandante correto', deck: null),
    });
    final local = MesaMatchResults();
    final merged = mergeMesaResultsBackup(local, [original, corrected]);
    expect(merged, (added: 1, duplicates: 0, corrected: 1, conflicts: 0));
    final only = local.newestFirst.single;
    expect(only.id, 'importado-1');
    expect(only.backupOriginId, original.id);
    expect(only.winnerDeck, 'Comandante correto');
    final reopened = MesaMatchResults()..restore(local.toJson());
    expect(mergeMesaResultsBackup(reopened, [original]).duplicates, 1);
    expect(reopened.newestFirst, hasLength(1));
  });

  test(
    'distinct original IDs with identical immutable facts remain distinct',
    () {
      final first = _match(
        2,
        id: 'mesa-1',
      ).correctDecks({0: (commander: 'Corrigido', deck: null)});
      final second = _match(2, id: 'mesa-2');
      final local = MesaMatchResults()..record(first);
      expect(mergeMesaResultsBackup(local, [second]).added, 1);
      expect(local.newestFirst, hasLength(2));
      expect(
        local.newestFirst.any((result) => result.backupOriginId == 'mesa-2'),
        isTrue,
      );
    },
  );

  test('legacy imported alias can reconcile uniquely but ambiguous aliases conflict', () {
    final original = _match(2, id: 'mesa-9');
    final corrected = original.correctDecks({
      0: (commander: 'Corrigido', deck: null),
    });
    final local = MesaMatchResults()..record(_match(2, id: 'importado-1'));
    expect(mergeMesaResultsBackup(local, [corrected]).corrected, 1);
    expect(local.newestFirst.single.id, 'importado-1');
    final ambiguous = MesaMatchResults()
      ..record(_match(2, id: 'importado-1'))
      ..record(_match(2, id: 'importado-2'));
    expect(mergeMesaResultsBackup(ambiguous, [corrected]).conflicts, 1);
    expect(ambiguous.newestFirst.every((row) => !row.deckCorrected), isTrue);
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
