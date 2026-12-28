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

String _identity(MesaMatchResult result) =>
    jsonEncode(result.toJson()..remove('id'));

String _immutableIdentity(MesaMatchResult result) => jsonEncode(
  result.toJson()
    ..remove('id')
    ..remove('playerDecks')
    ..remove('playerDeckChoices')
    ..remove('deckCorrected'),
);

({int added, int duplicates}) mergeMesaResultsBackup(
  MesaMatchResults local,
  List<MesaMatchResult> incoming,
) {
  final existing = local.newestFirst;
  final identities = existing.map(_identity).toSet();
  final corrected = existing
      .where((result) => result.deckCorrected)
      .map(_immutableIdentity)
      .toSet();
  final immutable = existing.map(_immutableIdentity).toSet();
  final additions = <MesaMatchResult>[];
  for (final result in incoming) {
    final key = _immutableIdentity(result);
    if (corrected.contains(key) ||
        (result.deckCorrected && immutable.contains(key)) ||
        !identities.add(_identity(result))) continue;
    additions.add(result);
    immutable.add(key);
    if (result.deckCorrected) corrected.add(key);
  }
  if (existing.length + additions.length > MesaMatchResults.limit) {
    // Never let the archive's normal trimming rule silently remove a match.
    throw StateError(
      'O histórico comporta até ${MesaMatchResults.limit} partidas. '
      'Exporte uma cópia antes de liberar espaço.',
    );
  }
  final ids = existing.map((result) => result.id).toSet();
  var sequence = 1;
  for (final result in additions) {
    // Imported games never take a live table's sequential mesa-N identifier.
    while (!ids.add('importado-$sequence')) {
      sequence++;
    }
    local.record(
      MesaMatchResult(
        id: 'importado-${sequence++}',
        playedAt: result.playedAt,
        playerNames: result.playerNames,
        playerDecks: result.playerDecks,
        playerDeckChoices: result.playerDeckChoices,
        deckCorrected: result.deckCorrected,
        winnerSeat: result.winnerSeat,
        session: result.session,
      ),
    );
  }
  return (
    added: additions.length,
    duplicates: incoming.length - additions.length,
  );
}
