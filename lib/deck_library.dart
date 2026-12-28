import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'card_functional_roles.dart';
import 'deck_commander_rules.dart';
import 'mesa_card_art.dart';

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

String newDeckId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

// With no Oracle ID, the full trusted catalog path is a conservative
// identity: it includes translated printing routes and never merges them.
String deckPrintingKey(MesaCardArt card) => 'printing:${card.source.path}';
String deckCatalogKey(MesaCardArt card) =>
    card.oracleId == null ? deckPrintingKey(card) : 'oracle:${card.oracleId}';

class DeckCard {
  const DeckCard(
    this.id,
    this.card,
    this.quantity, {
    this.alternateArt,
    this.owned,
    this.note,
    this.manualRoles,
  });
  final String id;
  final MesaCardArt card;
  final int quantity;
  final MesaCardArt? alternateArt;
  // Null preserves the absence of collection/note data in legacy documents.
  // Explicit zero and empty text are distinct local choices.
  final int? owned;
  final String? note;

  /// Null is automatic; an explicit empty list disables all automatic roles.
  final List<String>? manualRoles;

  static List<String> validateManualRoles(Object? value) {
    if (value is! List ||
        value.any(
          (role) => role is! String || !cardFunctionalRoleKeys.contains(role),
        ) ||
        value.toSet().length != value.length) {
      throw const FormatException('Funções manuais inválidas.');
    }
    return List.unmodifiable(cardFunctionalRoleKeys.where(value.contains));
  }

  bool get missingCopies => (owned ?? 0) < quantity;

  static const maxNoteLength = 4000;

  static String validateNote(String value) {
    if (value.length > maxNoteLength) {
      throw const FormatException('Comentário de até 4000 caracteres.');
    }
    final normalized = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final units = normalized.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final code = units[i];
      if ((code < 32 && code != 9 && code != 10) ||
          (code >= 127 && code <= 159)) {
        throw const FormatException('Comentário contém caracteres inválidos.');
      }
      if (code >= 0xd800 && code <= 0xdbff) {
        if (++i >= units.length || units[i] < 0xdc00 || units[i] > 0xdfff) {
          throw const FormatException(
            'Comentário contém caracteres inválidos.',
          );
        }
      } else if (code >= 0xdc00 && code <= 0xdfff) {
        throw const FormatException('Comentário contém caracteres inválidos.');
      }
    }
    return normalized;
  }

  MesaCardArt get displayedArt => alternateArt ?? card;
  String get key => deckCatalogKey(card);

  // null means insufficient data, not a negative classification.
  List<String>? get functionalRoles {
    if (manualRoles != null) return validateManualRoles(manualRoles);
    final metadata = card.oracleMetadata;
    final type = card.typeLine;
    if (metadata == null || type == null) return null;
    return autoCardRolesV2({...metadata.toJson(), 'type_line': type});
  }

  Map<String, Object> toJson() => {
    'id': id,
    'key': key,
    'printingKey': deckPrintingKey(card),
    'card': card.toJson(),
    'quantity': quantity,
    if (alternateArt case final art?) 'alternateArt': art.toJson(),
    if (owned case final value?) 'owned': value,
    if (note case final value?) 'note': value,
    if (manualRoles case final roles?)
      'manualRoles': validateManualRoles(roles),
  };

  static bool canUseAlternate(MesaCardArt original, MesaCardArt art) =>
      original.oracleId != null &&
      original.oracleId == art.oracleId &&
      original.image.path != art.image.path;

  static DeckCard decode(Object? value) {
    if (value case {
      'id': final String id,
      'key': final String key,
      'printingKey': final String printingKey,
      'card': final Object cardData,
      'quantity': final int quantity,
    }) {
      final card = MesaCardArt.fromJson(cardData);
      if (_uuid.hasMatch(id) &&
          card != null &&
          quantity >= 1 &&
          quantity <= 999 &&
          deckCatalogKey(card) == key &&
          deckPrintingKey(card) == printingKey) {
        final map = value as Map;
        final data = map['alternateArt'];
        final alternate = MesaCardArt.fromJson(data);
        if (map.containsKey('alternateArt') &&
            (alternate == null || !canUseAlternate(card, alternate))) {
          throw const FormatException('Arte alternativa inválida.');
        }
        final owned = map['owned'];
        if (map.containsKey('owned') &&
            (owned is! int || owned < 0 || owned > quantity)) {
          throw const FormatException('Quantidade possuída inválida.');
        }
        final note = map['note'];
        if (map.containsKey('note') &&
            (note is! String || validateNote(note) != note)) {
          throw const FormatException('Comentário inválido.');
        }
        return DeckCard(
          id,
          card,
          quantity,
          alternateArt: alternate,
          owned: owned as int?,
          note: note as String?,
          manualRoles: map.containsKey('manualRoles')
              ? validateManualRoles(map['manualRoles'])
              : null,
        );
      }
    }
    throw const FormatException('Carta inválida no deck.');
  }
}

class LocalDeck {
  LocalDeck({
    required this.id,
    required this.name,
    this.revision = 1,
    this.commanderRowId,
    this.partnerRowId,
    List<DeckCard> cards = const [],
    List<DeckCard> sideboard = const [],
    List<DeckCard> considering = const [],
  }) : cards = List.unmodifiable(cards),
       sideboard = List.unmodifiable(sideboard),
       considering = List.unmodifiable(considering);

  factory LocalDeck.create(String name) =>
      LocalDeck(id: newDeckId(), name: _validName(name));

  final String id;
  final String name;
  final int revision;
  final String? commanderRowId;
  final String? partnerRowId;
  Set<String> get commanderRowIds => {
    if (commanderRowId case final id?) id,
    if (partnerRowId case final id?) id,
  };
  List<DeckCard> get commanders => [
    for (final id in commanderRowIds) ...cards.where((row) => row.id == id),
  ];
  List<String>? get commanderColorIdentity {
    if (commanders.isEmpty ||
        commanders.any(
          (row) => row.card.analysisMetadata?.colorIdentity == null,
        )) {
      return null;
    }
    return List.unmodifiable([
      for (final color in ['W', 'U', 'B', 'R', 'G'])
        if (commanders.any(
          (row) => row.card.analysisMetadata!.colorIdentity!.contains(color),
        ))
          color,
    ]);
  }

  final List<DeckCard> cards;
  final List<DeckCard> sideboard;
  final List<DeckCard> considering;
  int get consideringCount =>
      considering.fold(0, (sum, row) => sum + row.quantity);
  int get sideboardCount =>
      sideboard.fold(0, (total, row) => total + row.quantity);
  int get count => cards.fold(0, (total, row) => total + row.quantity);
  DeckCard? get commander {
    for (final row in cards) {
      if (row.id == commanderRowId) return row;
    }
    return null;
  }

  static String _validName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 80) {
      throw const FormatException('Use um nome de 1 a 80 caracteres.');
    }
    return trimmed;
  }

  LocalDeck rename(String value) => LocalDeck(
    id: id,
    name: _validName(value),
    revision: revision + 1,
    commanderRowId: commanderRowId,
    partnerRowId: partnerRowId,
    cards: cards,
    sideboard: sideboard,
    considering: considering,
  );

  LocalDeck changeCard(MesaCardArt card, int delta) {
    if (delta != 1 && delta != -1) throw ArgumentError.value(delta);
    final key = deckCatalogKey(card);
    final list = [...cards];
    final index = list.indexWhere((row) => row.key == key);
    if (index < 0) {
      if (delta < 0) return this;
      if (list.length + sideboard.length + considering.length >= 1000) {
        throw const FormatException('Limite local de cartas distintas.');
      }
      list.add(DeckCard(newDeckId(), card, 1));
    } else {
      final row = list[index];
      if (partnerRowId != null && commanderRowIds.contains(row.id)) {
        throw const FormatException(
          'Cada comandante deve ter apenas uma cópia.',
        );
      }
      final quantity = row.quantity + delta;
      if (quantity > 999) {
        throw const FormatException('Limite local de quantidade.');
      }
      if (quantity == 0) {
        list.removeAt(index);
      } else {
        // Keep the chosen printing. Enrich missing metadata only when the
        // confirmed identity and type already match the explicit add result.
        var enriched =
            delta > 0 &&
                row.card.oracleMetadata == null &&
                row.card.typeLine != null &&
                row.card.typeLine == card.typeLine &&
                card.oracleMetadata != null
            ? row.card.withOracleMetadata(card.oracleMetadata!)
            : row.card;
        if (delta > 0) enriched = enriched.withCatalogAnalysis(card);
        list[index] = DeckCard(
          row.id,
          enriched,
          quantity,
          alternateArt: row.alternateArt,
          owned: row.owned == null ? null : min(row.owned!, quantity),
          note: row.note,
          manualRoles: row.manualRoles,
        );
      }
    }
    return LocalDeck(
      id: id,
      name: name,
      revision: revision + 1,
      cards: list,
      sideboard: sideboard,
      considering: considering,
      commanderRowId: list.any((row) => row.id == commanderRowId)
          ? commanderRowId
          : null,
      partnerRowId: partnerRowId,
    );
  }

  /// Apply confirmed catalog facts in one revision without changing row
  /// IDs, quantities, printing, art, notes, ownership or candidate cards.
  LocalDeck withAnalysisMetadata(Map<String, MesaCardArt> confirmed) {
    var changed = false;
    DeckCard enrich(DeckCard row) {
      final incoming = confirmed[row.id];
      if (incoming == null) return row;
      final enriched = row.card.withCatalogAnalysis(incoming);
      if (identical(enriched, row.card)) return row;
      changed = true;
      return DeckCard(
        row.id,
        enriched,
        row.quantity,
        alternateArt: row.alternateArt,
        owned: row.owned,
        note: row.note,
        manualRoles: row.manualRoles,
      );
    }

    final nextCards = cards.map(enrich).toList();
    final nextReserve = sideboard.map(enrich).toList();
    if (!changed) return this;
    return LocalDeck(
      id: id,
      name: name,
      revision: revision + 1,
      commanderRowId: commanderRowId,
      partnerRowId: partnerRowId,
      cards: nextCards,
      sideboard: nextReserve,
      considering: considering,
    );
  }

  /// Candidate cards are independent of main and reserve counts.
  LocalDeck addConsidering(MesaCardArt card) {
    final key = deckCatalogKey(card);
    if (considering.any((row) => row.key == key)) return this;
    if (cards.length + sideboard.length + considering.length >= 1000) {
      throw const FormatException('Limite local de cartas distintas.');
    }
    return _withConsidering([...considering, DeckCard(newDeckId(), card, 1)]);
  }

  LocalDeck removeConsidering(String rowId, {bool oneCopy = false}) {
    final index = considering.indexWhere((row) => row.id == rowId);
    if (index < 0) throw const FormatException('Carta indisponível.');
    final next = [...considering];
    final row = next[index];
    if (oneCopy && row.quantity > 1) {
      next[index] = DeckCard(
        row.id,
        row.card,
        row.quantity - 1,
        alternateArt: row.alternateArt,
        owned: row.owned == null ? null : max(0, row.owned! - 1),
        note: row.note,
        manualRoles: row.manualRoles,
      );
    } else {
      next.removeAt(index);
    }
    return _withConsidering(next);
  }

  LocalDeck _withConsidering(List<DeckCard> rows) => LocalDeck(
    id: id,
    name: name,
    revision: revision + 1,
    commanderRowId: commanderRowId,
    partnerRowId: partnerRowId,
    cards: cards,
    sideboard: sideboard,
    considering: rows,
  );

  LocalDeck changeReserve(DeckCard row, int delta) {
    if (delta != 1 && delta != -1) throw ArgumentError.value(delta);
    final list = [...sideboard];
    final index = list.indexWhere((item) => item.id == row.id);
    if (index < 0) {
      throw const FormatException('Carta de reserva indisponível.');
    }
    final current = list[index];
    final quantity = current.quantity + delta;
    if (quantity > 999) {
      throw const FormatException('Limite local de quantidade.');
    }
    if (quantity == 0) {
      list.removeAt(index);
    } else {
      list[index] = DeckCard(
        current.id,
        current.card,
        quantity,
        alternateArt: current.alternateArt,
        owned: current.owned == null ? null : min(current.owned!, quantity),
        note: current.note,
        manualRoles: current.manualRoles,
      );
    }
    return LocalDeck(
      id: id,
      name: name,
      revision: revision + 1,
      commanderRowId: commanderRowId,
      partnerRowId: partnerRowId,
      cards: cards,
      sideboard: list,
      considering: considering,
    );
  }

  /// Remove whole, explicitly selected rows in one new revision. The
  /// commander is protected even if a caller supplies its ID.
  LocalDeck removeRows(Set<String> rowIds, {bool oneCopy = false}) {
    if (rowIds.isEmpty) return this;
    final available = {
      ...cards.map((row) => row.id),
      ...sideboard.map((row) => row.id),
    };
    if (rowIds.any(commanderRowIds.contains) ||
        !available.containsAll(rowIds)) {
      throw const FormatException(
        'Seleção de cartas inválida ou inclui o comandante.',
      );
    }
    List<DeckCard> remaining(List<DeckCard> source) => [
      for (final row in source)
        if (!rowIds.contains(row.id))
          row
        else if (oneCopy && row.quantity > 1)
          DeckCard(
            row.id,
            row.card,
            row.quantity - 1,
            alternateArt: row.alternateArt,
            owned: row.owned == null ? null : min(row.owned!, row.quantity - 1),
            note: row.note,
            manualRoles: row.manualRoles,
          ),
    ];
    return LocalDeck(
      id: id,
      name: name,
      revision: revision + 1,
      commanderRowId: commanderRowId,
      partnerRowId: partnerRowId,
      cards: remaining(cards),
      sideboard: remaining(sideboard),
      considering: considering,
    );
  }

  LocalDeck chooseArt(String rowId, MesaCardArt? alternate) {
    final row = [...cards, ...sideboard, ...considering].firstWhere(
      (row) => row.id == rowId,
      orElse: () => throw const FormatException('Carta indisponível.'),
    );
    if (alternate != null && !DeckCard.canUseAlternate(row.card, alternate)) {
      throw const FormatException('Arte de outra carta ou não confirmada.');
    }
    if (row.alternateArt?.image.path == alternate?.image.path) return this;
    return _editRow(
      rowId,
      (_) => DeckCard(
        row.id,
        row.card,
        row.quantity,
        alternateArt: alternate,
        owned: row.owned,
        note: row.note,
        manualRoles: row.manualRoles,
      ),
    );
  }

  LocalDeck _editRow(String rowId, DeckCard Function(DeckCard) edit) {
    final main = cards.any((row) => row.id == rowId);
    final reserve = sideboard.any((row) => row.id == rowId);
    final source = main
        ? cards
        : reserve
        ? sideboard
        : considering;
    final index = source.indexWhere((row) => row.id == rowId);
    if (index < 0) throw const FormatException('Carta indisponível.');
    final row = source[index];
    final updated = edit(row);
    if (identical(updated, row)) return this;
    final next = [...source];
    next[index] = updated;
    return LocalDeck(
      id: id,
      name: name,
      revision: revision + 1,
      cards: main ? next : cards,
      sideboard: reserve ? next : sideboard,
      considering: main || reserve ? considering : next,
      commanderRowId: commanderRowId,
      partnerRowId: partnerRowId,
    );
  }

  LocalDeck setOwned(String rowId, int value) => _editRow(rowId, (row) {
    if (value < 0 || value > row.quantity) {
      throw const FormatException('Quantidade possuída inválida.');
    }
    if (row.owned == value) return row;
    return DeckCard(
      row.id,
      row.card,
      row.quantity,
      alternateArt: row.alternateArt,
      owned: value,
      note: row.note,
      manualRoles: row.manualRoles,
    );
  });

  LocalDeck setNote(String rowId, String value) => _editRow(rowId, (row) {
    final note = DeckCard.validateNote(value);
    if (row.note == note) return row;
    return DeckCard(
      row.id,
      row.card,
      row.quantity,
      alternateArt: row.alternateArt,
      owned: row.owned,
      note: note,
      manualRoles: row.manualRoles,
    );
  });

  LocalDeck setManualRoles(String rowId, List<String>? roles) =>
      _editRow(rowId, (row) {
        final validated = roles == null
            ? null
            : DeckCard.validateManualRoles(roles);
        if (validated == null && row.manualRoles == null) return row;
        if (validated != null &&
            row.manualRoles != null &&
            validated.length == row.manualRoles!.length &&
            validated.every(row.manualRoles!.contains)) {
          return row;
        }
        return DeckCard(
          row.id,
          row.card,
          row.quantity,
          alternateArt: row.alternateArt,
          owned: row.owned,
          note: row.note,
          manualRoles: validated,
        );
      });

  /// Retain the old partner only when the new primary is a verified
  /// compatible singleton. Never erase a designation without caller consent.
  bool canRetainPartnerWithPrimary(String? rowId) {
    if (partnerRowId == null) return true;
    final primary = cards.where((row) => row.id == rowId).firstOrNull;
    final partner = cards.where((row) => row.id == partnerRowId).firstOrNull;
    return primary != null &&
        partner != null &&
        primary.id != partner.id &&
        primary.quantity == 1 &&
        partner.quantity == 1 &&
        validCommanderPair(primary.card, partner.card);
  }

  LocalDeck chooseCommander(String? rowId, {bool removePartner = false}) {
    if (rowId != null && !cards.any((row) => row.id == rowId)) {
      throw const FormatException('Selecione uma carta deste deck.');
    }
    if (rowId == commanderRowId) return this;
    final retain = canRetainPartnerWithPrimary(rowId);
    if (!retain && !removePartner) {
      throw const FormatException(
        'A troca exige remover o segundo comandante.',
      );
    }
    return LocalDeck(
      id: id,
      name: name,
      revision: revision + 1,
      commanderRowId: rowId,
      partnerRowId: retain && !removePartner ? partnerRowId : null,
      cards: cards,
      sideboard: sideboard,
      considering: considering,
    );
  }

  /// A second commander is only selected with exact, locally cached
  /// official catalog evidence; absence of evidence does not imply legality.
  bool canChoosePartner(String rowId) {
    final primary = commander;
    final candidates = cards.where((row) => row.id == rowId);
    if (primary == null || candidates.length != 1 || primary.quantity != 1) {
      return false;
    }
    final candidate = candidates.single;
    return candidate.quantity == 1 &&
        candidate.id != primary.id &&
        validCommanderPair(primary.card, candidate.card);
  }

  LocalDeck choosePartner(String rowId) {
    if (!canChoosePartner(rowId)) {
      throw const FormatException(
        'A combinação de comandantes não foi confirmada pelos metadados.',
      );
    }
    if (rowId == partnerRowId) return this;
    return LocalDeck(
      id: id,
      name: name,
      revision: revision + 1,
      commanderRowId: commanderRowId,
      partnerRowId: rowId,
      cards: cards,
      sideboard: sideboard,
      considering: considering,
    );
  }

  LocalDeck removeCommander(String rowId) {
    if (rowId == partnerRowId) {
      if (!eligibleSingleCommander(commander!.card)) {
        return chooseCommander(null, removePartner: true);
      }
      return LocalDeck(
        id: id,
        name: name,
        revision: revision + 1,
        commanderRowId: commanderRowId,
        cards: cards,
        sideboard: sideboard,
        considering: considering,
      );
    }
    if (rowId != commanderRowId) return this;
    final remaining = commanders.where((row) => row.id != rowId).firstOrNull;
    return chooseCommander(
      remaining != null && eligibleSingleCommander(remaining.card)
          ? remaining.id
          : null,
      removePartner: true,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'revision': revision,
    'commanderRowId': commanderRowId,
    if (partnerRowId case final id?) 'partnerRowId': id,
    'cards': cards.map((row) => row.toJson()).toList(),
    if (sideboard.isNotEmpty)
      'sideboard': sideboard.map((row) => row.toJson()).toList(),
    if (considering.isNotEmpty)
      'considering': considering.map((row) => row.toJson()).toList(),
  };

  static LocalDeck decode(Object? value) {
    if (value case {
      'id': final String id,
      'name': final String name,
      'revision': final int revision,
      'cards': final List rows,
    }) {
      final map = value as Map;
      final commander = map['commanderRowId'];
      final partner = map['partnerRowId'];
      final reserve = map['sideboard'];
      final candidates = map['considering'];
      if (map.containsKey('considering') && candidates is! List) {
        throw const FormatException('Lista de cartas em avaliação inválida.');
      }
      final candidateRows = candidates as List? ?? const [];
      if (reserve != null && reserve is! List) {
        throw const FormatException('Reserva inválida.');
      }
      final reserveRows = reserve as List? ?? const [];
      if (!_uuid.hasMatch(id) ||
          revision < 1 ||
          rows.length + reserveRows.length + candidateRows.length > 1000 ||
          (commander != null && commander is! String) ||
          (map.containsKey('partnerRowId') && partner is! String)) {
        throw const FormatException('Deck inválido.');
      }
      final cards = rows.map(DeckCard.decode).toList();
      final sideboard = reserveRows.map(DeckCard.decode).toList();
      final considering = candidateRows.map(DeckCard.decode).toList();
      final candidateKeys = considering.map((row) => row.key).toSet();
      final reserveKeys = sideboard.map((row) => row.key).toSet();
      final keys = cards.map((row) => row.key).toSet();
      final ids = cards.map((row) => row.id).toSet();
      if (keys.length != cards.length ||
          reserveKeys.length != sideboard.length ||
          candidateKeys.length != considering.length ||
          {
                ...ids,
                ...sideboard.map((row) => row.id),
                ...considering.map((row) => row.id),
              }.length !=
              cards.length + sideboard.length + considering.length ||
          ids.length != cards.length ||
          (commander != null && !ids.contains(commander))) {
        throw const FormatException('Identidades de carta inválidas.');
      }
      if (partner != null) {
        final primary = cards.where((row) => row.id == commander).firstOrNull;
        final secondary = cards.where((row) => row.id == partner).firstOrNull;
        if (primary == null ||
            secondary == null ||
            primary.id == secondary.id ||
            primary.quantity != 1 ||
            secondary.quantity != 1 ||
            !validCommanderPair(primary.card, secondary.card)) {
          throw const FormatException('Combinação de comandantes inválida.');
        }
      }
      return LocalDeck(
        id: id,
        name: _validName(name),
        revision: revision,
        commanderRowId: commander as String?,
        partnerRowId: partner as String?,
        cards: cards,
        sideboard: sideboard,
        considering: considering,
      );
    }
    throw const FormatException('Deck inválido.');
  }
}

/// A read must return persisted data, not an optimistic preference cache.
abstract interface class DeckStorage {
  Future<String?> read();
  Future<bool> write(String raw);
}

class _PreferencesDeckStorage implements DeckStorage {
  @override
  Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getString(DeckLibrary.storageKey);
  }

  @override
  Future<bool> write(String raw) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(DeckLibrary.storageKey, raw);
  }
}

class DeckSaveUncertain implements Exception {
  const DeckSaveUncertain();
}

/// Physical, unassigned copies. Printing-specific rows retain the selected
/// art and edition; totals are combined only when the Oracle ID is known.
class BinderCard {
  const BinderCard(this.card, this.quantity);
  final MesaCardArt card;
  final int quantity;

  String get key => '${card.oracleId}|${deckPrintingKey(card)}';

  Map<String, Object> toJson() => {
    'key': key,
    'card': card.toJson(),
    'quantity': quantity,
  };

  static BinderCard decode(Object? value) {
    if (value case {
      'key': final String key,
      'card': final Object raw,
      'quantity': final int quantity,
    }) {
      final card = MesaCardArt.fromJson(raw);
      if (card != null &&
          card.oracleId != null &&
          quantity >= 1 &&
          quantity <= 999) {
        final entry = BinderCard(card, quantity);
        if (entry.key == key) return entry;
      }
    }
    throw const FormatException('Carta inválida no fichário.');
  }
}

class DeckLibraryState {
  DeckLibraryState({
    List<LocalDeck> decks = const [],
    List<BinderCard> binder = const [],
  }) : decks = List.unmodifiable(decks),
       binder = List.unmodifiable(binder);

  final List<LocalDeck> decks;
  final List<BinderCard> binder;

  int available(MesaCardArt card) => card.oracleId == null
      ? 0
      : binder
            .where((entry) => entry.card.oracleId == card.oracleId)
            .fold<int>(0, (sum, entry) => sum + entry.quantity);

  DeckLibraryState setBinderQuantity(MesaCardArt card, int quantity) {
    if (card.oracleId == null || quantity < 0 || quantity > 999) {
      throw const FormatException('Quantidade ou carta inválida no fichário.');
    }
    final key = BinderCard(card, 1).key;
    final found = binder.where((entry) => entry.key == key).firstOrNull;
    return DeckLibraryState(
      decks: decks,
      binder: [
        for (final entry in binder)
          if (entry.key != key)
            entry
          else if (quantity > 0)
            BinderCard(entry.card, quantity),
        if (found == null && quantity > 0) BinderCard(card, quantity),
      ],
    );
  }

  /// Explicit allocation by printing. Empty allocations leave the Binder
  /// unchanged, preserving the distinct meaning of a deck's owned quantity.
  DeckLibraryState setDeckOwned(
    String deckId,
    String rowId,
    int value, {
    Map<String, int> withdrawals = const {},
  }) {
    final deck = decks.where((entry) => entry.id == deckId).firstOrNull;
    final row = deck == null
        ? null
        : [
            ...deck.cards,
            ...deck.sideboard,
            ...deck.considering,
          ].where((entry) => entry.id == rowId).firstOrNull;
    if (deck == null || row == null) {
      throw const FormatException('Carta indisponível.');
    }
    final next = deck.setOwned(rowId, value);
    if (withdrawals.isEmpty) {
      return DeckLibraryState(
        decks: [
          for (final entry in decks)
            if (entry.id == deckId) next else entry,
        ],
        binder: binder,
      );
    }

    if (deck.considering.any((entry) => entry.id == rowId)) {
      throw const FormatException('Retirada do fichário inválida.');
    }
    return DeckLibraryState(
      decks: [
        for (final entry in decks)
          if (entry.id == deckId) next else entry,
      ],
      binder: withdrawBinderCopies(
        row.card,
        value - (row.owned ?? 0),
        withdrawals,
      ),
    );
  }

  /// Compute a validated allocation for a single combined library write.
  /// Empty allocations are an explicit choice to leave the Binder intact.
  List<BinderCard> withdrawBinderCopies(
    MesaCardArt card,
    int maximum,
    Map<String, int> withdrawals,
  ) {
    if (withdrawals.isEmpty) return binder;
    final total = withdrawals.values.fold<int>(0, (sum, n) => sum + n);
    if (card.oracleId == null ||
        maximum <= 0 ||
        total <= 0 ||
        total > maximum) {
      throw const FormatException('Retirada do fichário inválida.');
    }
    for (final entry in withdrawals.entries) {
      final stored = binder.where((item) => item.key == entry.key).firstOrNull;
      if (stored == null ||
          stored.card.oracleId != card.oracleId ||
          entry.value <= 0 ||
          entry.value > stored.quantity) {
        throw const FormatException('Quantidade no fichário insuficiente.');
      }
    }
    return List.unmodifiable([
      for (final entry in binder)
        if (entry.quantity > (withdrawals[entry.key] ?? 0))
          BinderCard(
            entry.card,
            entry.quantity - (withdrawals[entry.key] ?? 0),
          ),
    ]);
  }
}

class DeckLibrary {
  static const storageKey = 'miaugic.decks.local.v1';
  static const maxDecks = 200;

  static int _schema(List<LocalDeck> decks) {
    if (decks.any((deck) => deck.partnerRowId != null)) return 7;
    if (decks.any(
      (deck) => [
        ...deck.cards,
        ...deck.sideboard,
        ...deck.considering,
      ].any((row) => row.manualRoles != null),
    )) {
      return 6;
    }
    if (decks.any((deck) => deck.considering.isNotEmpty)) return 5;
    if (decks.any(
      (deck) => [
        ...deck.cards,
        ...deck.sideboard,
      ].any((row) => row.owned != null || row.note != null),
    )) {
      return 4;
    }
    if (decks.any(
      (deck) => [
        ...deck.cards,
        ...deck.sideboard,
      ].any((row) => row.alternateArt != null),
    )) {
      return 3;
    }
    return decks.any((deck) => deck.sideboard.isNotEmpty) ? 2 : 1;
  }

  static String encode(List<LocalDeck> decks) => jsonEncode({
    // Older clients reject newer schemas rather than dropping choices.
    'schema': _schema(decks),
    'decks': decks.map((deck) => deck.toJson()).toList(),
  });

  static List<LocalDeck> decode(String raw) {
    // Fail closed; an unreadable or future document is not an empty library.
    if (raw.length > 16000000) {
      throw const FormatException('Biblioteca muito grande.');
    }
    if (jsonDecode(raw)
        case {'schema': final int schema, 'decks': final List rows}
        when schema == 1 ||
            schema == 2 ||
            schema == 3 ||
            schema == 4 ||
            schema == 5 ||
            schema == 6 ||
            schema == 7) {
      if (rows.length > maxDecks) throw const FormatException('Muitos decks.');
      final decks = rows.map(LocalDeck.decode).toList();
      if (schema != _schema(decks)) {
        throw const FormatException('Versão dos dados locais inválida.');
      }
      if (decks.map((deck) => deck.id).toSet().length != decks.length) {
        throw const FormatException('Identidades de deck duplicadas.');
      }
      return List.unmodifiable(decks);
    }
    throw const FormatException('Formato de decks não reconhecido.');
  }

  static const maxBinderRows = 5000;
  static Future<void>? _pendingWrite;

  static String encodeState(DeckLibraryState state) => state.binder.isEmpty
      ? encode(state.decks)
      : jsonEncode({
          'schema': 8,
          'decks': state.decks.map((deck) => deck.toJson()).toList(),
          'binder': state.binder.map((entry) => entry.toJson()).toList(),
        });

  static DeckLibraryState decodeState(String raw) {
    if (raw.length > 16000000) {
      throw const FormatException('Biblioteca muito grande.');
    }
    final json = jsonDecode(raw);
    if (json is! Map || json['schema'] is! int || json['schema'] != 8) {
      return DeckLibraryState(decks: decode(raw));
    }
    final rows = json['decks'];
    final binderRows = json['binder'];
    if (rows is! List ||
        rows.length > maxDecks ||
        binderRows is! List ||
        binderRows.isEmpty ||
        binderRows.length > maxBinderRows) {
      throw const FormatException('Biblioteca ou fichário inválido.');
    }
    final decks = rows.map(LocalDeck.decode).toList();
    // Reuse the full existing deck validation, including duplicate IDs.
    decode(encode(decks));
    final binder = binderRows.map(BinderCard.decode).toList();
    if (binder.map((entry) => entry.key).toSet().length != binder.length) {
      throw const FormatException('Cartas duplicadas no fichário.');
    }
    return DeckLibraryState(decks: decks, binder: binder);
  }

  static Future<DeckLibraryState> loadState({DeckStorage? storage}) async {
    final raw = await (storage ?? _PreferencesDeckStorage()).read();
    return raw == null ? DeckLibraryState() : decodeState(raw);
  }

  static Future<List<LocalDeck>> load({DeckStorage? storage}) async =>
      (await loadState(storage: storage)).decks;

  // Same-isolate writers are serialized. A single persisted string holds both
  // decks and physical Binder copies, with full-state CAS and readback.
  // This does not claim a cross-process database transaction.
  static Future<void> _serializeWrite(Future<void> Function() write) async {
    final previous = _pendingWrite;
    final completion = Completer<void>();
    final tail = completion.future;
    _pendingWrite = tail;
    try {
      if (previous != null) await previous;
      await write();
    } finally {
      // Retain only active writers. A completed Future can belong to a
      // scheduler (e.g. a Flutter fake-async test zone) that no longer runs.
      // Do not clear an already queued successor.
      if (identical(_pendingWrite, tail)) _pendingWrite = null;
      completion.complete();
    }
  }

  static Future<void> _writeState(
    DeckStorage backend,
    DeckLibraryState next,
  ) async {
    final raw = encodeState(next);
    decodeState(raw);
    try {
      await backend.write(raw);
    } catch (_) {
      // Readback is authoritative even if the backend threw after writing.
    }
    if (await backend.read() != raw) throw const DeckSaveUncertain();
  }

  static Future<void> saveState(
    DeckLibraryState next, {
    required DeckLibraryState expected,
    DeckStorage? storage,
  }) async {
    decodeState(encodeState(next));
    return _serializeWrite(() async {
      final backend = storage ?? _PreferencesDeckStorage();
      try {
        final current = await loadState(storage: backend);
        if (encodeState(current) != encodeState(expected)) {
          throw const DeckSaveUncertain();
        }
        await _writeState(backend, next);
      } catch (_) {
        throw const DeckSaveUncertain();
      }
    });
  }

  /// Legacy callers updating only decks must preserve the Binder snapshot.
  static Future<void> save(
    List<LocalDeck> decks, {
    required List<LocalDeck> expected,
    DeckStorage? storage,
  }) async {
    final raw = encode(decks);
    decode(raw);
    return _serializeWrite(() async {
      final backend = storage ?? _PreferencesDeckStorage();
      try {
        final current = await loadState(storage: backend);
        if (encode(current.decks) != encode(expected)) {
          throw const DeckSaveUncertain();
        }
        await _writeState(
          backend,
          DeckLibraryState(decks: decks, binder: current.binder),
        );
      } catch (_) {
        throw const DeckSaveUncertain();
      }
    });
  }
}
