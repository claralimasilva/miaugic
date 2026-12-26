import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'card_favorites.dart';
import 'mesa_card_art.dart';

final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

String newDeckId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class DeckCard {
  const DeckCard(this.id, this.card, this.quantity);
  final String id;
  final MesaCardArt card;
  final int quantity;
  String get key => favoriteCardKey(card);

  Map<String, Object> toJson() => {
    'id': id,
    'key': key,
    'card': card.toJson(),
    'quantity': quantity,
  };

  static DeckCard decode(Object? value) {
    if (value case {
      'id': final String id,
      'key': final String key,
      'card': final Object cardData,
      'quantity': final int quantity,
    }) {
      final card = MesaCardArt.fromJson(cardData);
      if (_uuid.hasMatch(id) && card != null && quantity >= 1 && quantity <= 999 &&
          favoriteCardKey(card) == key) {
        return DeckCard(id, card, quantity);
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
    List<DeckCard> cards = const [],
  }) : cards = List.unmodifiable(cards);

  factory LocalDeck.create(String name) =>
      LocalDeck(id: newDeckId(), name: _validName(name));

  final String id;
  final String name;
  final int revision;
  final String? commanderRowId;
  final List<DeckCard> cards;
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
    id: id, name: _validName(value), revision: revision + 1,
    commanderRowId: commanderRowId, cards: cards,
  );

  LocalDeck changeCard(MesaCardArt card, int delta) {
    if (delta != 1 && delta != -1) throw ArgumentError.value(delta);
    final key = favoriteCardKey(card);
    final list = [...cards];
    final index = list.indexWhere((row) => row.key == key);
    if (index < 0) {
      if (delta < 0) return this;
      if (list.length >= 1000) throw const FormatException('Limite local de cartas distintas.');
      list.add(DeckCard(newDeckId(), card, 1));
    } else {
      final row = list[index];
      final quantity = row.quantity + delta;
      if (quantity > 999) throw const FormatException('Limite local de quantidade.');
      if (quantity == 0) {
        list.removeAt(index);
      } else {
        // Keep the chosen printing when another printing of the same card is added.
        list[index] = DeckCard(row.id, row.card, quantity);
      }
    }
    return LocalDeck(
      id: id, name: name, revision: revision + 1, cards: list,
      commanderRowId: list.any((row) => row.id == commanderRowId) ? commanderRowId : null,
    );
  }

  LocalDeck chooseCommander(String? rowId) {
    if (rowId != null && !cards.any((row) => row.id == rowId)) {
      throw const FormatException('Selecione uma carta deste deck.');
    }
    if (rowId == commanderRowId) return this;
    return LocalDeck(id: id, name: name, revision: revision + 1,
      commanderRowId: rowId, cards: cards);
  }

  Map<String, Object?> toJson() => {
    'id': id, 'name': name, 'revision': revision,
    'commanderRowId': commanderRowId,
    'cards': cards.map((row) => row.toJson()).toList(),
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
      if (!_uuid.hasMatch(id) || revision < 1 || rows.length > 1000 ||
          (commander != null && commander is! String)) {
        throw const FormatException('Deck inválido.');
      }
      final cards = rows.map(DeckCard.decode).toList();
      final keys = cards.map((row) => row.key).toSet();
      final ids = cards.map((row) => row.id).toSet();
      if (keys.length != cards.length || ids.length != cards.length ||
          (commander != null && !ids.contains(commander))) {
        throw const FormatException('Identidades de carta inválidas.');
      }
      return LocalDeck(id: id, name: _validName(name), revision: revision,
        commanderRowId: commander as String?, cards: cards);
    }
    throw const FormatException('Deck inválido.');
  }
}

class DeckLibrary {
  static const storageKey = 'miaugic.decks.local.v1';
  static const maxDecks = 200;

  static String encode(List<LocalDeck> decks) => jsonEncode({
    'schema': 1,
    'decks': decks.map((deck) => deck.toJson()).toList(),
  });

  static List<LocalDeck> decode(String raw) {
    // Fail closed; an unreadable or future document is not an empty library.
    if (raw.length > 16000000) throw const FormatException('Biblioteca muito grande.');
    if (jsonDecode(raw) case {'schema': 1, 'decks': final List rows}) {
      if (rows.length > maxDecks) throw const FormatException('Muitos decks.');
      final decks = rows.map(LocalDeck.decode).toList();
      if (decks.map((deck) => deck.id).toSet().length != decks.length) {
        throw const FormatException('Identidades de deck duplicadas.');
      }
      return List.unmodifiable(decks);
    }
    throw const FormatException('Formato de decks não reconhecido.');
  }

  static Future<List<LocalDeck>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    return raw == null ? const [] : decode(raw);
  }

  static Future<void> save(List<LocalDeck> decks) async {
    final raw = encode(decks);
    decode(raw); // All-or-nothing validation, including capacity.
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(storageKey, raw)) {
      throw StateError('Não foi possível salvar os decks.');
    }
  }
}
