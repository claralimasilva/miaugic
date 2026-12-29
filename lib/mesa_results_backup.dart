import 'dart:convert';

import 'mesa_results.dart';

const _format = 'miaugic.match-results';
const mesaResultsBackupMaxBytes = 2 * 1024 * 1024;

String encodeMesaResultsBackup(MesaMatchResults results) =>
    jsonEncode({'format': _format, 'version': 1, 'results': results.toJson()});

List<MesaMatchResult> decodeMesaResultsBackup(List<int> bytes) {
  if (bytes.length > mesaResultsBackupMaxBytes) {
    throw const FormatException('Backup grande demais.');
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map || data['format'] != _format || data['version'] != 1) {
    throw const FormatException('Arquivo não é um backup de vitórias.');
  }
  final rows = data['results'];
  if (rows is! List || rows.length > MesaMatchResults.limit) {
    throw const FormatException('Quantidade de registros inválida.');
  }
  final results = <MesaMatchResult>[];
  final ids = <String>{};
  for (final row in rows) {
    final result = MesaMatchResult.tryFromJson(row);
    if (result == null ||
        (row is Map && row['session'] != null && result.session == null) ||
        !ids.add(result.id)) {
      throw const FormatException('O arquivo contém um registro inválido.');
    }
    results.add(result);
  }
  return results;
}

String _immutableIdentity(MesaMatchResult result) => jsonEncode(
  result.toJson()
    ..remove('id')
    ..remove('backupOriginId')
    ..remove('playerDecks')
    ..remove('playerDeckChoices')
    ..remove('deckCorrected'),
);

String _origin(MesaMatchResult result) => result.backupOriginId ?? result.id;

Set<int> _differentDeckSeats(MesaMatchResult previous, MesaMatchResult next) =>
    {
      for (var seat = 0; seat < previous.playerNames.length; seat++)
        if (previous.playerDecks[seat] != next.playerDecks[seat] ||
            previous.playerDeckChoices[seat] != next.playerDeckChoices[seat])
          seat,
    };

typedef MesaBackupMerge = ({
  int added,
  int duplicates,
  int corrected,
  int conflicts,
});

MesaBackupMerge mergeMesaResultsBackup(
  MesaMatchResults local,
  List<MesaMatchResult> incoming, {
  void Function(String matchId, Set<int> seats)? onCorrected,
}) {
  final existing = local.newestFirst;
  final working = [...existing];
  final ids = existing.map((result) => result.id).toSet();
  var sequence = 1;
  var added = 0;
  var duplicates = 0;
  var corrected = 0;
  var conflicts = 0;

  for (final result in incoming) {
    final fingerprint = _immutableIdentity(result);
    final sameFacts = working
        .where((candidate) => _immutableIdentity(candidate) == fingerprint)
        .toList();
    final exact = sameFacts
        .where((candidate) => _origin(candidate) == _origin(result))
        .toList();
    MesaMatchResult? previous;
    if (exact.length == 1) {
      previous = exact.single;
    } else if (exact.length > 1) {
      conflicts++;
      continue;
    } else {
      // Old imports predate the source-ID field. Only a unique local alias
      // can be reconciled by its immutable fingerprint, never an unrelated
      // locally recorded match. Multiple candidates require a decision.
      final aliases = sameFacts
          .where(
            (candidate) =>
                candidate.id.startsWith('importado-') &&
                candidate.backupOriginId == null,
          )
          .toList();
      if (aliases.isNotEmpty) {
        if (sameFacts.length != 1 || aliases.length != 1) {
          conflicts++;
          continue;
        }
        previous = aliases.single;
      }
    }

    if (previous != null) {
      final seats = _differentDeckSeats(previous, result);
      if (previous.deckCorrected && result.deckCorrected && seats.isNotEmpty) {
        conflicts++;
        continue; // Keep the local correction; never choose between edits.
      }
      if (result.deckCorrected && !previous.deckCorrected) {
        final next = previous.correctDecks(
          {
            for (var seat = 0; seat < previous.playerNames.length; seat++)
              if (seats.contains(seat) || seats.isEmpty && seat == 0)
                seat: (
                  commander: result.playerDecks[seat],
                  deck: result.playerDeckChoices[seat],
                ),
          },
          confirmedBackupOriginId: previous.id.startsWith('importado-')
              ? _origin(result)
              : null,
        );
        working[working.indexOf(previous)] = next;
        corrected++;
      } else if (!previous.deckCorrected &&
          !result.deckCorrected &&
          seats.isNotEmpty) {
        // A legacy version with differing deck labels has no explicit
        // correction provenance. Keep the local result and report conflict.
        conflicts++;
      } else {
        duplicates++;
      }
      continue;
    }

    while (!ids.add('importado-$sequence')) {
      sequence++;
    }
    working.add(
      MesaMatchResult(
        id: 'importado-${sequence++}',
        backupOriginId: _origin(result),
        playedAt: result.playedAt,
        playerNames: result.playerNames,
        playerDecks: result.playerDecks,
        playerDeckChoices: result.playerDeckChoices,
        deckCorrected: result.deckCorrected,
        winnerSeat: result.winnerSeat,
        startingSeat: result.startingSeat,
        session: result.session,
      ),
    );
    added++;
  }

  if (working.length > MesaMatchResults.limit) {
    // Preflight all additions and corrections before touching local history.
    throw StateError(
      'O histórico comporta até ${MesaMatchResults.limit} partidas. '
      'Exporte uma cópia antes de liberar espaço.',
    );
  }
  final initial = {for (final result in existing) result.id: result};
  for (final result in working) {
    final previous = initial[result.id];
    if (previous == null) {
      local.record(result);
    } else if (!identical(previous, result)) {
      if (!local.replaceCorrected(previous, result)) {
        throw StateError('O resultado foi alterado durante a restauração.');
      }
      final seats = _differentDeckSeats(previous, result);
      if (seats.isNotEmpty) onCorrected?.call(result.id, seats);
    }
  }
  return (
    added: added,
    duplicates: duplicates,
    corrected: corrected,
    conflicts: conflicts,
  );
}
