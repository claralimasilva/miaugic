import 'dart:convert';

import 'deck_import.dart';
import 'deck_library.dart';

const deckBackupMaxBytes = 8 * 1024 * 1024;

String encodeDeckBackup(List<LocalDeck> decks) {
  final body = DeckLibrary.encode(decks);
  DeckLibrary.decode(body);
  final raw = jsonEncode({
    'format': 'miaugic.decks',
    'version': 1,
    'library': jsonDecode(body),
  });
  if (utf8.encode(raw).length > deckBackupMaxBytes) {
    throw const FormatException('Backup muito grande (limite de 8 MiB).');
  }
  return raw;
}

Future<List<LocalDeck>> readDeckBackup(
  String name,
  Stream<List<int>> stream,
) async {
  if (!name.toLowerCase().endsWith('.json')) {
    throw const FormatException('Escolha um backup JSON do Miaugic.');
  }
  final bytes = <int>[];
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > deckBackupMaxBytes) {
      throw const FormatException('Backup muito grande (limite de 8 MiB).');
    }
    bytes.addAll(chunk);
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map || data['format'] != 'miaugic.decks' ||
      data['version'] != 1 || data['library'] is! Map) {
    throw const FormatException('Este JSON não é um backup do Miaugic. Use TXT para listas de outros gerenciadores.');
  }
  return DeckLibrary.decode(jsonEncode(data['library']));
}

/// Portable list, intentionally not a full backup. Notes, chosen alternate
/// art and inventory stay in the full JSON. Validate every line round-trip.
String encodeDeckList(LocalDeck deck) {
  final rows = <String>[];
  final expected = <(String, int, String, String?, String?)>[];
  void add(String header, Iterable<DeckCard> entries) {
    if (entries.isEmpty) return;
    rows.add(header);
    for (final row in entries) {
      final name = row.card.catalogName;
      if (name.contains(RegExp(r'[\r\n]'))) {
        throw const FormatException('Nome de carta inválido. Use JSON.');
      }
      final path = row.card.source.pathSegments;
      final printing = path.length >= 4 &&
          path.first == 'card' &&
          RegExp(r'^[a-z0-9]{2,8}$').hasMatch(path[1]) &&
          RegExp(r'^[a-zA-Z0-9]{1,20}$').hasMatch(path[2]);
      rows.add('${row.quantity} $name${printing ? ' (${path[1]}) ${path[2]}' : ''}');
      expected.add((name, row.quantity, header, printing ? path[1] : null, printing ? path[2] : null));
    }
  }

  add('Commander', deck.commanders);
  add('Deck', deck.cards.where((row) => !deck.commanderRowIds.contains(row.id)));
  add('Sideboard', deck.sideboard);
  add('Considering', deck.considering);
  final raw = '${rows.join('\n')}\n';
  final parsed = DeckImportList.parse(raw);
  if (parsed.count != deck.count + deck.sideboardCount + deck.consideringCount ||
      parsed.lines.length != deck.cards.length + deck.sideboard.length + deck.considering.length) {
    throw const FormatException('A lista não pode ser exportada sem perder cartas. Use JSON.');
  }
  for (final (index, row) in parsed.lines.indexed) {
    final header = row.commander ? 'Commander' : row.sideboard ? 'Sideboard' :
        row.considering ? 'Considering' : 'Deck';
    if ((row.name, row.quantity, header, row.setCode, row.collector) != expected[index]) {
      throw const FormatException('A lista não preserva esta edição ou seção. Use JSON.');
    }
  }
  return raw;
}
