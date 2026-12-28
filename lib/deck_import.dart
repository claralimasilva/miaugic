import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'deck_library.dart';
import 'mesa_card_art.dart';

String _normalized(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

class DeckImportLine {
  const DeckImportLine({
    required this.name,
    required this.quantity,
    required this.commander,
    required this.sideboard,
    this.considering = false,
    required this.lineNumber,
    this.setCode,
    this.collector,
  });

  final String name;
  final int quantity;
  final bool commander;
  final bool sideboard;
  final bool considering;
  final int lineNumber;
  final String? setCode;
  final String? collector;

  Map<String, String> get identifier => collector != null
      ? {'set': setCode!, 'collector_number': collector!}
      : {if (setCode != null) 'set': setCode!, 'name': name};
  String get label =>
      '$quantity $name${setCode == null ? '' : ' ($setCode)${collector == null ? '' : ' $collector'}'}';

  DeckImportLine withQuantity(int value) => DeckImportLine(
    name: name,
    quantity: value,
    commander: commander,
    sideboard: sideboard,
    considering: considering,
    lineNumber: lineNumber,
    setCode: setCode,
    collector: collector,
  );
}

/// Reads one local TXT without unbounded buffering or network access.
Future<String> readDeckImportText(
  String fileName,
  Stream<List<int>> bytes,
) async {
  if (!fileName.toLowerCase().endsWith('.txt')) {
    throw const FormatException('Selecione um arquivo .txt.');
  }
  // UTF-8 may need three bytes per UTF-16 code unit, plus a BOM.
  const maxBytes = 64000 * 3 + 3;
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in bytes) {
    if (chunk.length > maxBytes - buffer.length) {
      throw const FormatException('Arquivo TXT muito grande.');
    }
    buffer.add(chunk);
  }
  final String text;
  try {
    text = utf8.decode(buffer.takeBytes());
  } on FormatException {
    throw const FormatException('O arquivo TXT precisa estar em UTF-8.');
  }
  DeckImportList.parse(text);
  return text;
}

class DeckImportList {
  const DeckImportList._(this.lines);
  final List<DeckImportLine> lines;
  int get count => lines.fold(0, (value, line) => value + line.quantity);

  static DeckImportList parse(String raw) {
    if (raw.length > 64000) {
      throw const FormatException('Lista muito grande.');
    }
    final rows = <(String, String?, String?, String), DeckImportLine>{};
    final identifiers = <String, String>{};
    var section = 'deck';
    var commanderRows = 0;
    var total = 0;
    final input = const LineSplitter().convert(
      raw.replaceFirst(RegExp(r'^\ufeff'), ''),
    );
    if (input.length > 500) {
      throw const FormatException('Limite de 500 linhas.');
    }
    for (final (index, original) in input.indexed) {
      final text = original.trim();
      if (text.isEmpty) continue;
      final header = text
          .replaceFirst(RegExp(r'^(?://|#)\s*'), '')
          .replaceFirst(RegExp(r':$'), '')
          .toLowerCase();
      if (['commander', 'comandante', 'commanders'].contains(header)) {
        section = 'commander';
        continue;
      }
      if (['deck', 'mainboard', 'main deck', 'principal'].contains(header)) {
        section = 'deck';
        continue;
      }
      if (['sideboard', 'reserva'].contains(header)) {
        section = 'sideboard';
        continue;
      }
      if (['maybeboard', 'considering'].contains(header)) {
        section = 'considering';
        continue;
      }
      if (['companheiro', 'companion'].contains(header)) {
        section = 'unsupported';
        continue;
      }
      FormatException error(String message) =>
          FormatException('Linha ${index + 1}: $message');
      if (section == 'unsupported') {
        throw error(
          'Esta seção adicional ainda não é suportada. Nada foi importado.',
        );
      }
      final match = RegExp(r'^(\d{1,3})[xX]?\s+(.+)$').firstMatch(text);
      if (match == null) throw error('Use quantidade e nome da carta.');
      final qty = int.parse(match.group(1)!);
      if (qty < 1 || qty > 999) throw error('Quantidade inválida.');
      var name = match.group(2)!.trim();
      String? setCode;
      String? collector;
      final edition = RegExp(
        r'^(.+?)\s+\(([A-Za-z0-9]{2,8})\)(?:\s+([A-Za-z0-9]+))?$',
      ).firstMatch(name);
      if (edition != null) {
        name = edition.group(1)!.trim();
        setCode = edition.group(2)!.toLowerCase();
        collector = edition.group(3);
        if (collector != null && collector.length > 20) {
          throw error('Número da edição muito longo.');
        }
      }
      if (name.length < 2 ||
          name.length > 180 ||
          RegExp(r'[\x00-\x1f\x7f\[\]{}*\\]').hasMatch(name) ||
          RegExp(r'\([^)]*\)\s+\S').hasMatch(name) ||
          name.startsWith('http:') ||
          name.startsWith('https:')) {
        throw error('Nome ou detalhes da carta não suportados.');
      }
      final commander = section == 'commander';
      final sideboard = section == 'sideboard';
      final considering = section == 'considering';
      if (commander && (qty != 1 || ++commanderRows != 1)) {
        throw error(
          'O gerenciador atual aceita apenas um comandante com quantidade 1.',
        );
      }
      total += qty;
      if (total > 1000) throw error('Limite de 1000 cartas por importação.');
      final line = DeckImportLine(
        name: name,
        quantity: qty,
        commander: commander,
        sideboard: sideboard,
        considering: considering,
        lineNumber: index + 1,
        setCode: setCode,
        collector: collector,
      );
      final key = (
        _normalized(name),
        setCode,
        collector,
        sideboard
            ? 'sideboard'
            : considering
            ? 'considering'
            : 'deck',
      );
      final old = rows[key];
      if (old != null) {
        if (old.commander || commander || old.quantity + qty > 999) {
          throw error(
            'Carta repetida em seção incompatível ou quantidade excedida.',
          );
        }
        rows[key] = old.withQuantity(old.quantity + qty);
      } else {
        final identifier = _identifierKey(line.identifier);
        final previousName = identifiers[identifier];
        if (previousName != null && previousName != _normalized(name)) {
          throw error('Identificador repetido com nomes diferentes.');
        }
        identifiers[identifier] = _normalized(name);
        rows[key] = line;
      }
      if (rows.length > 300) throw error('Limite de 300 identificadores.');
    }
    if (rows.isEmpty) throw const FormatException('Cole ao menos uma carta.');
    return DeckImportList._(List.unmodifiable(rows.values));
  }
}

String _identifierKey(Map<String, String> fields) {
  final keys = fields.keys.toList()..sort();
  return jsonEncode([
    for (final key in keys)
      [key, key == 'name' ? _normalized(fields[key]!) : fields[key]],
  ]);
}

class DeckImportResolved {
  const DeckImportResolved(this.line, this.card, this.problem);
  final DeckImportLine line;
  final MesaCardArt? card;
  final String? problem;
}

class DeckImportReview {
  DeckImportReview(List<DeckImportResolved> rows)
    : rows = List.unmodifiable(rows);
  final List<DeckImportResolved> rows;
  bool get complete =>
      rows.isNotEmpty &&
      rows.every((row) => row.card != null && row.problem == null);
  int get count => rows.fold(0, (total, row) => total + row.line.quantity);

  LocalDeck newDeck(String name) {
    if (!complete) {
      throw const FormatException('Revise todas as cartas antes de salvar.');
    }
    final deck = LocalDeck.create(name);
    final merged = <String, DeckCard>{};
    final reserve = <String, DeckCard>{};
    final considering = <String, DeckCard>{};
    String? commander;
    for (final row in rows) {
      final card = row.card!;
      final key = deckCatalogKey(card);
      final section = row.line.considering
          ? considering
          : row.line.sideboard
          ? reserve
          : merged;
      final old = section[key];
      if (old != null) {
        // V1 cannot keep different printings with one Oracle identity.
        if (deckPrintingKey(old.card) != deckPrintingKey(card) ||
            old.id == commander ||
            row.line.commander ||
            old.quantity + row.line.quantity > 999) {
          throw const FormatException(
            'Há cartas ou edições conflitantes. Nada foi salvo.',
          );
        }
        section[key] = DeckCard(
          old.id,
          old.card,
          old.quantity + row.line.quantity,
        );
      } else {
        final id = newDeckId();
        if (row.line.commander) {
          if (commander != null) {
            throw const FormatException('Há mais de um comandante.');
          }
          commander = id;
        }
        section[key] = DeckCard(id, card, row.line.quantity);
      }
    }
    final imported = LocalDeck(
      id: deck.id,
      name: deck.name,
      cards: merged.values.toList(),
      sideboard: reserve.values.toList(),
      considering: considering.values.toList(),
      commanderRowId: commander,
    );
    if (imported.count + imported.sideboardCount + imported.consideringCount !=
        count) {
      throw const FormatException('Quantidade divergente.');
    }
    return LocalDeck.decode(imported.toJson());
  }
}

typedef DeckCollectionPost = Future<http.Response> Function(
  Uri uri,
  Map<String, String> headers,
  String body,
);

class DeckImportCatalog {
  DeckImportCatalog({
    DeckCollectionPost? post,
    DateTime Function()? now,
    Future<void> Function(Duration)? delay,
  }) : _post = post ?? _fetch,
       _now = now ?? DateTime.now,
       _delay = delay ?? ((duration) => Future<void>.delayed(duration));

  final DeckCollectionPost _post;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;
  DateTime? _retryAfter;
  bool _busy = false;
  bool _rateBlocked = false;

  static final _endpoint = Uri.https('api.scryfall.com', '/cards/collection');
  static const _maxBytes = 4 * 1024 * 1024;
  static const _headers = {
    'User-Agent': 'Miaugic (github.com/claralimasilva/miaugic)',
    'Accept': 'application/json;q=0.9,*/*;q=0.8',
    'Content-Type': 'application/json',
  };

  static Future<http.Response> _fetch(
    Uri uri,
    Map<String, String> headers,
    String body,
  ) async {
    final client = http.Client();
    try {
      final request = http.Request('POST', uri)
        ..followRedirects = false
        ..headers.addAll(headers)
        ..body = body;
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 12));
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 12),
      )) {
        if (bytes.length + chunk.length > _maxBytes) {
          throw const FormatException('Resposta do catálogo muito grande.');
        }
        bytes.addAll(chunk);
      }
      return http.Response.bytes(
        bytes,
        response.statusCode,
        headers: response.headers,
      );
    } finally {
      client.close();
    }
  }

  /// Use at most one collection request per explicit completion action.
  Future<Map<String, MesaCardArt>> completeAnalysis(
    LocalDeck deck, {
    bool Function()? stillCurrent,
    bool tokensOnly = false,
  }) async {
    final selected = <String, DeckImportLine>{};
    final rowKeys = <String, String>{};
    for (final row in [...deck.cards, if (!tokensOnly) ...deck.sideboard]) {
      if (tokensOnly
          ? row.card.tokenReferences != null
          : !row.card.needsAnalysisMetadata) continue;
      final path = row.card.source.pathSegments;
      if (path.length < 4 ||
          path[0] != 'card' ||
          !RegExp(r'^[a-z0-9]{2,8}$').hasMatch(path[1]) ||
          !RegExp(r'^[a-zA-Z0-9]{1,20}$').hasMatch(path[2])) {
        continue;
      }
      final line = DeckImportLine(
        name: row.card.catalogName,
        quantity: 1,
        commander: false,
        sideboard: false,
        lineNumber: selected.length + 1,
        setCode: path[1],
        collector: path[2],
      );
      final key = _identifierKey(line.identifier);
      if (!selected.containsKey(key) && selected.length >= 75) continue;
      selected.putIfAbsent(key, () => line);
      if (_normalized(selected[key]!.name) != _normalized(line.name)) continue;
      rowKeys[row.id] = key;
    }
    if (selected.isEmpty) return const {};
    final review = await resolve(
      DeckImportList._(List.unmodifiable(selected.values)),
      stillCurrent: stillCurrent,
    );
    final confirmed = <String, MesaCardArt>{
      for (final row in review.rows)
        // A multiple-printing warning from import does not merge rows here.
        // The resolver has already checked printing and name individually.
        if (row.card != null) _identifierKey(row.line.identifier): row.card!,
    };
    return {
      for (final entry in rowKeys.entries)
        if (confirmed[entry.value] case final card?) entry.key: card,
    };
  }

  /// One bounded explicit lookup; never follows the all_parts URI.
  Future<Map<String, CardTokenReference>> tokenDetails(
    Iterable<String> ids, {
    bool Function()? stillCurrent,
  }) async {
    final selected = ids.toSet().take(75).toList();
    if (selected.isEmpty) return const {};
    if (selected.any((id) => !RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
    DeckImportList input, {
    bool Function()? stillCurrent,
  }) async {
    if (_busy || _rateBlocked || (_retryAfter?.isAfter(_now()) ?? false)) {
      throw const FormatException('Aguarde antes de consultar novamente.');
    }
    _busy = true;
    final result = <DeckImportResolved>[];
    final unique = <String, DeckImportLine>{
      for (final line in input.lines) _identifierKey(line.identifier): line,
    }.values.toList();
    try {
      for (var offset = 0; offset < unique.length; offset += 75) {
        if (offset != 0) await _delay(const Duration(milliseconds: 550));
        if (stillCurrent?.call() == false) {
          throw const FormatException('Consulta encerrada.');
        }
        final batch = unique.skip(offset).take(75).toList();
        try {
          final response = await _post(
            _endpoint,
            _headers,
            jsonEncode({
              'identifiers': batch.map((line) => line.identifier).toList(),
            }),
          ).timeout(const Duration(seconds: 20));
          if (stillCurrent?.call() == false) {
            throw const FormatException('Consulta encerrada.');
          }
          if (response.statusCode == 429) {
            final raw = response.headers['retry-after'];
            final wait = raw == null ? 60 : int.tryParse(raw);
            // Unknown HTTP-date or extremely long wait: don't shorten the
            // server's instruction. Stop this catalog instance instead.
            if (wait == null || wait > 86400) {
              _rateBlocked = true;
            } else {
              _retryAfter = _now().add(Duration(seconds: math.max(60, wait)));
            }
            throw const FormatException('Scryfall pediu uma pausa.');
          }
          if (response.statusCode != 200 ||
              response.bodyBytes.length > _maxBytes) {
            throw const FormatException('Resposta indisponível.');
          }
          result.addAll(
            _matchBatch(batch, jsonDecode(utf8.decode(response.bodyBytes))),
          );
        } catch (_) {
          if (stillCurrent?.call() == false) {
            throw const FormatException('Consulta encerrada.');
          }
          // Do not issue any further requests on failure, rate limit or malformed response.
          result.addAll([
            for (final line in unique.skip(offset))
              DeckImportResolved(
                line,
                null,
                'Consulta interrompida. Confira a conexão e tente mais tarde.',
              ),
          ]);
          break;
        }
      }
      final resolved = <String, DeckImportResolved>{
        for (final row in result) _identifierKey(row.line.identifier): row,
      };
      result
        ..clear()
        ..addAll([
          for (final line in input.lines)
            DeckImportResolved(
              line,
              resolved[_identifierKey(line.identifier)]?.card,
              resolved[_identifierKey(line.identifier)]?.problem,
            ),
        ]);
      // Review within each independent section before confirmation.
      final byOracle = <(bool, bool, String), List<int>>{};
      for (final (index, row) in result.indexed) {
        if (row.card != null) {
          byOracle
              .putIfAbsent((
                row.line.sideboard,
                row.line.considering,
                deckCatalogKey(row.card!),
              ), () => [])
              .add(index);
        }
      }
      for (final indexes in byOracle.values) {
        if (indexes.length < 2) continue;
        final rows = indexes.map((index) => result[index]).toList();
        if (rows.any((row) => row.line.commander) ||
            rows.map((row) => deckPrintingKey(row.card!)).toSet().length != 1 ||
            rows.fold<int>(0, (sum, row) => sum + row.line.quantity) > 999) {
          for (final index in indexes) {
            final row = result[index];
            result[index] = DeckImportResolved(
              row.line,
              row.card,
              'O deck local não representa edições distintas da mesma carta ou comandante repetido.',
            );
          }
        }
      }
      return DeckImportReview(result);
    } finally {
      _busy = false;
      final next = _now().add(const Duration(milliseconds: 550));
      if (_retryAfter == null || _retryAfter!.isBefore(next)) {
        _retryAfter = next;
      }
    }
  }

  List<DeckImportResolved> _matchBatch(
    List<DeckImportLine> lines,
    Object? value,
  ) {
    if (value is! Map ||
        value['object'] != 'list' ||
        value['data'] is! List ||
        value['not_found'] is! List) {
      throw const FormatException('Resultado inválido.');
    }
    final raw = value['data'] as List;
    final notFound = value['not_found'] as List;
    if (raw.length + notFound.length != lines.length) {
      throw const FormatException('Resultado incompleto.');
    }
    final known = lines.map((line) => _identifierKey(line.identifier)).toSet();
    final missing = <String>{};
    for (final item in notFound) {
      if (item is! Map ||
          item.keys.any((key) => key is! String) ||
          item.values.any((value) => value is! String)) {
        throw const FormatException('Identificador inválido.');
      }
      final key = _identifierKey(Map<String, String>.from(item));
      if (!known.contains(key) || !missing.add(key)) {
        throw const FormatException('Identificador desconhecido.');
      }
    }
    final candidates = <String, Map>{};
    final matchedIds = <String>{};
    for (final row in raw) {
      if (row is! Map ||
          row['object'] != 'card' ||
          row['id'] is! String ||
          row['name'] is! String ||
          row['set'] is! String ||
          row['collector_number'] is! String) {
        throw const FormatException('Carta inválida.');
      }
      final id = row['id'] as String;
      if (!RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      ).hasMatch(id)) {
        throw const FormatException('Identidade inválida.');
      }
      final prior = candidates[id];
      if (prior != null && jsonEncode(prior) != jsonEncode(row)) {
        throw const FormatException('Identidade divergente.');
      }
      candidates[id] = row;
    }
    final result = <DeckImportResolved>[];
    for (final line in lines) {
      if (missing.contains(_identifierKey(line.identifier))) {
        result.add(DeckImportResolved(line, null, 'Carta não encontrada.'));
        continue;
      }
      final matches = candidates.entries.where((entry) {
        final row = entry.value;
        final name = _normalized(row['name'] as String);
        final printed = row['printed_name'];
        return (_normalized(line.name) == name ||
                (printed is String &&
                    _normalized(line.name) == _normalized(printed))) &&
            (line.setCode == null || row['set'] == line.setCode) &&
            (line.collector == null ||
                row['collector_number'] == line.collector);
      }).toList();
      for (final match in matches) {
        matchedIds.add(match.key);
      }
      final card = matches.length == 1
          ? _decodeCard(matches.single.value)
          : null;
      result.add(
        DeckImportResolved(
          line,
          card,
          card == null
              ? 'Nome ou edição não confirmado(a). Confira a lista.'
              : null,
        ),
      );
    }
    // Never accept extra unsolicited catalog rows, even if all inputs match.
    if (!matchedIds.containsAll(candidates.keys)) {
      throw const FormatException('Resultado contém cartas não solicitadas.');
    }
    return result;
  }

  MesaCardArt? _decodeCard(Map row) {
    final faces = row['card_faces'];
    final part = row['image_uris'] is Map
        ? row
        : faces is List && faces.isNotEmpty && faces.first is Map
        ? faces.first as Map
        : null;
    if (part == null || part['image_uris'] is! Map) return null;
    final image = part['image_uris'] as Map;
    final card = MesaCardArt.fromJson({
      'name': row['printed_name'] ?? row['name'],
      'catalogName': row['name'],
      'artist': part['artist'] ?? row['artist'],
      'image': image['art_crop'],
      'source': row['scryfall_uri'],
      'editionName': row['set_name'],
      'oracleId': row['oracle_id'],
      'typeLine': row['type_line'],
      'cardThumbnail': image['small'],
      'cardPreview': image['normal'],
      'oracleMetadata': row,
      'analysisMetadata': row,
      'tokenReferences': CardTokenReference.catalogJson(row),
    });
    if (card == null ||
        card.oracleId == null ||
        card.image.pathSegments.last != '${row['id']}.jpg') {
      return null;
    }
    final route = card.source.pathSegments;
    if (route.length < 4 ||
        route[0] != 'card' ||
        route[1] != row['set'] ||
        route[2] != row['collector_number']) {
      return null;
    }
    return card;
  }
}

        ).hasMatch(id))) {
      throw const FormatException('Identificador de ficha inválido.');
    }
    if (_busy || _rateBlocked || (_retryAfter?.isAfter(_now()) ?? false)) {
      throw const FormatException('Aguarde antes de consultar novamente.');
    }
    _busy = true;
    try {
      await _delay(const Duration(milliseconds: 550));
      if (stillCurrent?.call() == false) return const {};
      final response = await _post(
        _endpoint, _headers,
        jsonEncode({'identifiers': [for (final id in selected) {'id': id}]}),
      ).timeout(const Duration(seconds: 20));
      if (stillCurrent?.call() == false) return const {};
      if (response.statusCode == 429) {
        final wait = int.tryParse(response.headers['retry-after'] ?? '60');
        if (wait == null || wait > 86400) {
          _rateBlocked = true;
        } else {
          _retryAfter = _now().add(Duration(seconds: math.max(60, wait)));
        }
        throw const FormatException('Scryfall pediu uma pausa.');
      }
      if (response.statusCode != 200 ||
          response.bodyBytes.length > _maxBytes) {
        throw const FormatException('Resposta indisponível.');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map || data['object'] != 'list' || data['data'] is! List) {
        throw const FormatException('Resposta de fichas inválida.');
      }
      final rows = data['data'] as List;
      if (rows.length > selected.length) {
        throw const FormatException('Resposta de fichas inválida.');
      }
      final result = <String, CardTokenReference>{};
      final seen = <String>{};
      for (final row in rows) {
        if (row is! Map || row['id'] is! String ||
            !selected.contains(row['id']) ||
            !seen.add(row['id'] as String)) {
          throw const FormatException('Ficha não solicitada.');
        }
        final token = CardTokenReference.fromCatalogCard(row);
        if (token != null) result[token.id] = token;
      }
      return result;
    } finally {
      _busy = false;
    }
  }

  Future<DeckImportReview> resolve(
    DeckImportList input, {
    bool Function()? stillCurrent,
  }) async {
    if (_busy || _rateBlocked || (_retryAfter?.isAfter(_now()) ?? false)) {
      throw const FormatException('Aguarde antes de consultar novamente.');
    }
    _busy = true;
    final result = <DeckImportResolved>[];
    final unique = <String, DeckImportLine>{
      for (final line in input.lines) _identifierKey(line.identifier): line,
    }.values.toList();
    try {
      for (var offset = 0; offset < unique.length; offset += 75) {
        if (offset != 0) await _delay(const Duration(milliseconds: 550));
        if (stillCurrent?.call() == false) {
          throw const FormatException('Consulta encerrada.');
        }
        final batch = unique.skip(offset).take(75).toList();
        try {
          final response = await _post(
            _endpoint,
            _headers,
            jsonEncode({
              'identifiers': batch.map((line) => line.identifier).toList(),
            }),
          ).timeout(const Duration(seconds: 20));
          if (stillCurrent?.call() == false) {
            throw const FormatException('Consulta encerrada.');
          }
          if (response.statusCode == 429) {
            final raw = response.headers['retry-after'];
            final wait = raw == null ? 60 : int.tryParse(raw);
            // Unknown HTTP-date or extremely long wait: don't shorten the
            // server's instruction. Stop this catalog instance instead.
            if (wait == null || wait > 86400) {
              _rateBlocked = true;
            } else {
              _retryAfter = _now().add(Duration(seconds: math.max(60, wait)));
            }
            throw const FormatException('Scryfall pediu uma pausa.');
          }
          if (response.statusCode != 200 ||
              response.bodyBytes.length > _maxBytes) {
            throw const FormatException('Resposta indisponível.');
          }
          result.addAll(
            _matchBatch(batch, jsonDecode(utf8.decode(response.bodyBytes))),
          );
        } catch (_) {
          if (stillCurrent?.call() == false) {
            throw const FormatException('Consulta encerrada.');
          }
          // Do not issue any further requests on failure, rate limit or malformed response.
          result.addAll([
            for (final line in unique.skip(offset))
              DeckImportResolved(
                line,
                null,
                'Consulta interrompida. Confira a conexão e tente mais tarde.',
              ),
          ]);
          break;
        }
      }
      final resolved = <String, DeckImportResolved>{
        for (final row in result) _identifierKey(row.line.identifier): row,
      };
      result
        ..clear()
        ..addAll([
          for (final line in input.lines)
            DeckImportResolved(
              line,
              resolved[_identifierKey(line.identifier)]?.card,
              resolved[_identifierKey(line.identifier)]?.problem,
            ),
        ]);
      // Review within each independent section before confirmation.
      final byOracle = <(bool, bool, String), List<int>>{};
      for (final (index, row) in result.indexed) {
        if (row.card != null) {
          byOracle
              .putIfAbsent((
                row.line.sideboard,
                row.line.considering,
                deckCatalogKey(row.card!),
              ), () => [])
              .add(index);
        }
      }
      for (final indexes in byOracle.values) {
        if (indexes.length < 2) continue;
        final rows = indexes.map((index) => result[index]).toList();
        if (rows.any((row) => row.line.commander) ||
            rows.map((row) => deckPrintingKey(row.card!)).toSet().length != 1 ||
            rows.fold<int>(0, (sum, row) => sum + row.line.quantity) > 999) {
          for (final index in indexes) {
            final row = result[index];
            result[index] = DeckImportResolved(
              row.line,
              row.card,
              'O deck local não representa edições distintas da mesma carta ou comandante repetido.',
            );
          }
        }
      }
      return DeckImportReview(result);
    } finally {
      _busy = false;
      final next = _now().add(const Duration(milliseconds: 550));
      if (_retryAfter == null || _retryAfter!.isBefore(next)) {
        _retryAfter = next;
      }
    }
  }

  List<DeckImportResolved> _matchBatch(
    List<DeckImportLine> lines,
    Object? value,
  ) {
    if (value is! Map ||
        value['object'] != 'list' ||
        value['data'] is! List ||
        value['not_found'] is! List) {
      throw const FormatException('Resultado inválido.');
    }
    final raw = value['data'] as List;
    final notFound = value['not_found'] as List;
    if (raw.length + notFound.length != lines.length) {
      throw const FormatException('Resultado incompleto.');
    }
    final known = lines.map((line) => _identifierKey(line.identifier)).toSet();
    final missing = <String>{};
    for (final item in notFound) {
      if (item is! Map ||
          item.keys.any((key) => key is! String) ||
          item.values.any((value) => value is! String)) {
        throw const FormatException('Identificador inválido.');
      }
      final key = _identifierKey(Map<String, String>.from(item));
      if (!known.contains(key) || !missing.add(key)) {
        throw const FormatException('Identificador desconhecido.');
      }
    }
    final candidates = <String, Map>{};
    final matchedIds = <String>{};
    for (final row in raw) {
      if (row is! Map ||
          row['object'] != 'card' ||
          row['id'] is! String ||
          row['name'] is! String ||
          row['set'] is! String ||
          row['collector_number'] is! String) {
        throw const FormatException('Carta inválida.');
      }
      final id = row['id'] as String;
      if (!RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      ).hasMatch(id)) {
        throw const FormatException('Identidade inválida.');
      }
      final prior = candidates[id];
      if (prior != null && jsonEncode(prior) != jsonEncode(row)) {
        throw const FormatException('Identidade divergente.');
      }
      candidates[id] = row;
    }
    final result = <DeckImportResolved>[];
    for (final line in lines) {
      if (missing.contains(_identifierKey(line.identifier))) {
        result.add(DeckImportResolved(line, null, 'Carta não encontrada.'));
        continue;
      }
      final matches = candidates.entries.where((entry) {
        final row = entry.value;
        final name = _normalized(row['name'] as String);
        final printed = row['printed_name'];
        return (_normalized(line.name) == name ||
                (printed is String &&
                    _normalized(line.name) == _normalized(printed))) &&
            (line.setCode == null || row['set'] == line.setCode) &&
            (line.collector == null ||
                row['collector_number'] == line.collector);
      }).toList();
      for (final match in matches) {
        matchedIds.add(match.key);
      }
      final card = matches.length == 1
          ? _decodeCard(matches.single.value)
          : null;
      result.add(
        DeckImportResolved(
          line,
          card,
          card == null
              ? 'Nome ou edição não confirmado(a). Confira a lista.'
              : null,
        ),
      );
    }
    // Never accept extra unsolicited catalog rows, even if all inputs match.
    if (!matchedIds.containsAll(candidates.keys)) {
      throw const FormatException('Resultado contém cartas não solicitadas.');
    }
    return result;
  }

  MesaCardArt? _decodeCard(Map row) {
    final faces = row['card_faces'];
    final part = row['image_uris'] is Map
        ? row
        : faces is List && faces.isNotEmpty && faces.first is Map
        ? faces.first as Map
        : null;
    if (part == null || part['image_uris'] is! Map) return null;
    final image = part['image_uris'] as Map;
    final card = MesaCardArt.fromJson({
      'name': row['printed_name'] ?? row['name'],
      'catalogName': row['name'],
      'artist': part['artist'] ?? row['artist'],
      'image': image['art_crop'],
      'source': row['scryfall_uri'],
      'editionName': row['set_name'],
      'oracleId': row['oracle_id'],
      'typeLine': row['type_line'],
      'cardThumbnail': image['small'],
      'cardPreview': image['normal'],
      'oracleMetadata': row,
      'analysisMetadata': row,
      'tokenReferences': CardTokenReference.catalogJson(row),
    });
    if (card == null ||
        card.oracleId == null ||
        card.image.pathSegments.last != '${row['id']}.jpg') {
      return null;
    }
    final route = card.source.pathSegments;
    if (route.length < 4 ||
        route[0] != 'card' ||
        route[1] != row['set'] ||
        route[2] != row['collector_number']) {
      return null;
    }
    return card;
  }
}
