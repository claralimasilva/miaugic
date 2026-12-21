import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/card_favorites.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _oracle = 'ab000000-0000-0000-0000-000000000001';

MesaCardArt _card(String code, {String? oracle, String? type}) =>
    MesaCardArt.fromJson({
      'name': 'Yuriko',
      'artist': 'Artista',
      'editionName': code.toUpperCase(),
      'oracleId': oracle,
      'typeLine': type,
      'source': 'https://scryfall.com/card/$code/364/yuriko',
      'image':
          'https://cards.scryfall.io/art_crop/front/a/b/'
          'ab000000-0000-0000-0000-000000000001.jpg',
    })!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('deduplicates Oracle IDs and keeps the chosen printing', () async {
    final chosen = _card('cmm', oracle: _oracle);
    final alternative = _card('c18', oracle: _oracle.toUpperCase());
    SharedPreferences.setMockInitialValues({
      CardFavorites.storageKey: jsonEncode([
        chosen.toJson(),
        alternative.toJson(),
        {'name': 'invalid'},
      ]),
    });
    expect(favoriteCardKey(chosen), favoriteCardKey(alternative));
    final result = await CardFavorites.load();
    expect(result.single.source, chosen.source);
    expect(result.single.editionName, 'CMM');
    expect(await CardFavorites.save([]), isTrue);
    expect(await CardFavorites.load(), isEmpty);
  });

  test('hybrid, split and unknown cards get one stable category', () {
    expect(
      FavoriteCardType.of(_card('cmm', type: 'Artifact Creature — Cat')),
      FavoriteCardType.creature,
    );
    expect(
      FavoriteCardType.of(_card('cmm', type: 'Instant // Sorcery')),
      FavoriteCardType.instant,
    );
    expect(
      FavoriteCardType.of(_card('cmm', type: 'Enchantment — Aura')),
      FavoriteCardType.enchantment,
    );
    expect(FavoriteCardType.of(_card('cmm')), FavoriteCardType.other);
    expect(favoriteCardKey(_card('c18')), isNot(favoriteCardKey(_card('cmm'))));
  });
}
