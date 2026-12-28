import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miaugic/deck_import.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/deck_tokens.dart';
import 'package:miaugic/mesa_card_art.dart';

import 'deck_library_test.dart' show sample;

const tokenId = 'ab000000-0000-0000-0000-000000000042';
const otherId = 'ab000000-0000-0000-0000-000000000043';
Map<String, Object> relation(String id, {String component = 'token'}) => {
  'id': id,
  'name': 'Gato',
  'type_line': 'Token Creature — Cat',
  'component': component,
};

MesaCardArt card(List<Object> refs) =>
    MesaCardArt.fromJson({...sample().toJson(), 'tokenReferences': refs})!;

void main() {
  test(
    'legacy unknown differs from known empty and only token components survive',
    () {
      expect(sample().tokenReferences, isNull);
      expect(card([]).tokenReferences, isEmpty);
      final source = card([
        relation(tokenId),
        relation(tokenId),
        relation(otherId, component: 'combo_piece'),
      ]);
      expect(source.tokenReferences!.single.id, tokenId);
      expect(
        MesaCardArt.fromJson(source.toJson())!.tokenReferences!.single.id,
        tokenId,
      );
    },
  );

  test('same token names do not merge different UUIDs; no deck rows added', () {
    final source = card([relation(tokenId), relation(otherId)]);
    final deck = LocalDeck.create('Teste').changeCard(source, 1);
    final tokens = deriveDeckTokens(deck);
    expect(tokens.map((row) => row.token.id).toSet(), {tokenId, otherId});
    expect(tokens.every((row) => row.producers.length == 1), isTrue);
    expect(deck.count, 1);
    expect(deriveDeckTokens(deck.changeCard(source, -1)), isEmpty);
    expect(
      deriveDeckTokens(LocalDeck.create('Candidatas').addConsidering(source)),
      isEmpty,
    );
  });

  test('explicit details only accept exact UUID and official image paths', () async {
    var calls = 0;
    final catalog = DeckImportCatalog(
      delay: (_) async {},
      post: (uri, headers, body) async {
        calls++;
        expect(uri.path, '/cards/collection');
        expect(jsonDecode(body), {
          'identifiers': [
            {'id': tokenId},
          ],
        });
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'object': 'list',
              'data': [
                {
                  'object': 'card',
                  'layout': 'token',
                  'id': tokenId,
                  'name': 'Gato',
                  'type_line': 'Token Creature — Cat',
                  'oracle_text': '',
                  'image_uris': {
                    'small':
                        'https://cards.scryfall.io/small/front/a/b/$tokenId.jpg',
                    'normal':
                        'https://cards.scryfall.io/normal/front/a/b/$tokenId.jpg',
                  },
                },
              ],
            }),
          ),
          200,
        );
      },
    );
    expect(calls, 0);
    final details = await catalog.tokenDetails([tokenId, tokenId]);
    expect(calls, 1);
    final enriched = card([relation(tokenId)]).withTokenDetails(details);
    expect(enriched.tokenReferences!.single.hasDetails, isTrue);
    expect(
      MesaCardArt.fromJson(enriched.toJson())!
          .tokenReferences!
          .single
          .hasDetails,
      isTrue,
    );
  });
  test('token detail throttling never sends a second request early', () async {
    var calls = 0;
    final catalog = DeckImportCatalog(
      now: () => DateTime.utc(2026, 12, 28),
      delay: (_) async {},
      post: (uri, headers, body) async {
        calls++;
        return http.Response('', 429, headers: {'retry-after': '120'});
      },
    );
    await expectLater(catalog.tokenDetails([tokenId]), throwsFormatException);
    await expectLater(catalog.tokenDetails([tokenId]), throwsFormatException);
    expect(calls, 1);
  });

  test(
    'invalid token component and mixed component snapshots stay unknown',
    () {
      expect(
        card([
          {'id': tokenId},
        ]).tokenReferences,
        isNull,
      );
      expect(
        card([
          {'component': 1},
        ]).tokenReferences,
        isNull,
      );
      expect(
        card([
          relation(tokenId),
          {'component': 'unexpected'},
        ]).tokenReferences,
        isNull,
      );
      expect(
        card([relation(tokenId, component: 'combo_piece')]).tokenReferences,
        isEmpty,
      );
      expect(
        card([
          relation(tokenId),
          {...relation(tokenId), 'name': 'Outro'},
        ]).tokenReferences,
        isNull,
      );
    },
  );

  test('exact token relation cannot cross language or printing identity', () {
    final legacy = sample();
    final confirmed = card([relation(tokenId)]);
    expect(
      legacy.withCatalogAnalysis(confirmed).tokenReferences!.single.id,
      tokenId,
    );
    final differentImage = MesaCardArt.fromJson({
      ...confirmed.toJson(),
      'image': 'https://cards.scryfall.io/art_crop/front/a/b/$otherId.jpg',
    })!;
    expect(legacy.withCatalogAnalysis(differentImage).tokenReferences, isNull);
    final differentLanguage = MesaCardArt.fromJson({
      ...confirmed.toJson(),
      'source': 'https://scryfall.com/card/abc/1/pt/carta',
    })!;
    expect(
      legacy.withCatalogAnalysis(differentLanguage).tokenReferences,
      isNull,
    );
  });

  test(
    'collection cooldown waits once locally without bypassing provider limit',
    () async {
      var calls = 0;
      var now = DateTime.utc(2026, 12, 28);
      final catalog = DeckImportCatalog(
        now: () => now,
        delay: (duration) async {
          now = now.add(duration);
        },
        post: (uri, headers, body) async {
          calls++;
          if (calls == 1) {
            return http.Response(
              '{"object":"list","data":[],"not_found":[]}',
              200,
            );
          }
          return http.Response('', 429, headers: {'retry-after': '120'});
        },
      );
      expect(await catalog.tokenDetails([tokenId]), isEmpty);
      await expectLater(catalog.tokenDetails([tokenId]), throwsFormatException);
      await expectLater(catalog.tokenDetails([tokenId]), throwsFormatException);
      expect(calls, 2);
    },
  );
}
