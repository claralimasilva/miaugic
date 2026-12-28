import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'mesa_card_art.dart';

enum FavoriteCardType {
  creature('Criaturas', 'creature'),
  land('Terrenos', 'land'),
  artifact('Artefatos', 'artifact'),
  enchantment('Encantamentos', 'enchantment'),
  instant('Instantâneas', 'instant'),
  sorcery('Feitiços', 'sorcery'),
  planeswalker('Planeswalkers', 'planeswalker'),
  battle('Batalhas', 'battle'),
  kindred('Tribais', 'kindred'),
  other('Outros', '');

  const FavoriteCardType(this.label, this.token);

  final String label, token;

  static FavoriteCardType of(MesaCardArt card) {
    // Subtypes after the em dash are not card types (e.g. Artifact — Vehicle).
    // For split and hybrid cards use the first supported type in this list.
    final tokens = (card.typeLine ?? '')
        .toLowerCase()
        .split('//')
        .expand((face) => face.split('—').first.split(RegExp(r'\s+')))
        .toSet();
    for (final type in values) {
      if (type != other && tokens.contains(type.token)) return type;
    }
    return other;
  }
}

String favoriteCardKey(MesaCardArt card) {
  if (card.oracleId case final oracle?) return 'oracle:$oracle';
  // Older or incomplete data still has an exact trusted Scryfall printing.
  return 'printing:${card.source.pathSegments.take(3).join('/')}';
}

class CardFavorites {
  static const storageKey = 'miaugic.cards.favorites.v1';
  static const capacity = 1000;

  static Future<List<MesaCardArt>> load() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(storageKey);
    if (raw == null || raw.length > 1200000) return const [];
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    final cards = <String, MesaCardArt>{};
    if (decoded is List) {
      for (final entry in decoded.take(capacity)) {
        if (MesaCardArt.fromJson(entry) case final card?) {
          cards.putIfAbsent(favoriteCardKey(card), () => card);
        }
      }
    }
    return List.unmodifiable(cards.values);
  }

  static Future<bool> save(List<MesaCardArt> cards) async {
    final preferences = await SharedPreferences.getInstance();
    final raw = jsonEncode(cards.map((card) => card.toJson()).toList());
    // Never write a library that load() would interpret as empty.
    if (cards.length > capacity || raw.length > 1200000) return false;
    return preferences.setString(storageKey, raw);
  }
}
