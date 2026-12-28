import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/card_favorites.dart';
import 'package:miaugic/cards_page.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _id = 'ab000000-0000-0000-0000-000000000001';
const _thumb = 'https://cards.scryfall.io/small/front/a/b/$_id.jpg';
const _normal = 'https://cards.scryfall.io/normal/front/a/b/$_id.jpg';
const _bad = 'https://cards.scryfall.io.example.net/small/front/a/b/$_id.jpg';

http.Response _response(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

http.Response _catalog({bool invalidThumbnail = false}) => _response({
  'object': 'list',
  'data': [
    {
      'name': 'Lightning Bolt',
      'lang': 'pt',
      'printed_name': 'Raio',
      'artist': 'Fixture',
      'scryfall_uri': 'https://scryfall.com/card/m10/146/lightning-bolt',
      'image_uris': {
        'art_crop': 'https://cards.scryfall.io/art_crop/front/a/b/$_id.jpg',
        'small': invalidThumbnail ? _bad : _thumb,
        'normal': _normal,
      },
    },
  ],
});

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('portable card parser ignores untrusted thumbnail URLs', () async {
    final search = MesaArtSearch(
      get: (uri, _) async => _catalog(invalidThumbnail: true),
    );
    final card = (await search.search('Raio', catalog: true)).single;
    expect(card.cardThumbnail, isNull);
    expect(card.cardPreview.toString(), _normal);
  });

  testWidgets('Raio suggests by name and only results show expandable art', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final queries = <String>[];
    final search = MesaArtSearch(
      now: tester.binding.clock.now,
      get: (uri, _) async {
        queries.add(uri.queryParameters['q']!);
        if (uri.path == '/cards/autocomplete') {
          return _response({
            'object': 'catalog',
            'data': ['Samurai of the Pale Curtain'],
          });
        }
        return _catalog();
      },
    );
    var quotes = 0;
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicCardsPage(
            search: search,
            open: (uri) async {
              opened.add(uri);
              return true;
            },
            ligaPrice: (_) async {
              quotes++;
              return null;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('miaugic-cards-search'));
    final panel = find.byKey(const ValueKey('miaugic-card-suggestions'));
    final enlarge = find.byTooltip('Ampliar carta: Raio');
    await tester.enterText(field, 'raio');
    await tester.pump(const Duration(milliseconds: 200));
    // Outbound autocomplete and Portuguese lookup are separated by 550ms.
    // Use the binding clock so pumping both timers advances the rate gate.
    expect(queries, ['raio']);
    await tester.pump(const Duration(milliseconds: 549));
    expect(queries, ['raio']);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: panel, matching: find.text('Raio')),
      findsOneWidget,
    );
    expect(find.text('Samurai of the Pale Curtain'), findsNothing);
    expect(
      find.descendant(of: panel, matching: find.byType(Image)),
      findsNothing,
    );
    expect(quotes, 0);
    expect(queries, ['raio', '"raio" lang:pt']);

    await tester.tap(find.byKey(const ValueKey('miaugic-cards-submit')));
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
    expect(enlarge, findsOneWidget);
    expect(
      tester.getCenter(enlarge).dx,
      lessThan(tester.getCenter(find.text('Raio')).dx),
    );
    final thumbnail = tester.widget<Image>(
      find.descendant(of: enlarge, matching: find.byType(Image)),
    );
    expect((thumbnail.image as NetworkImage).url, _thumb);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(enlarge);
    await tester.pumpAndSettle();
    final dialog = find.byType(Dialog);
    final preview = tester.widget<Image>(
      find.descendant(of: dialog, matching: find.byType(Image)),
    );
    expect((preview.image as NetworkImage).url, _normal);
    final previewLink = find.descendant(
      of: dialog,
      matching: find.text('Ver na LigaMagic'),
    );
    expect(previewLink.hitTestable(), findsOneWidget);
    await tester.tap(previewLink.hitTestable());
    await tester.pumpAndSettle();
    expect(opened.single.queryParameters['card'], 'Lightning Bolt');
    expect(dialog, findsOneWidget);
    expect(quotes, 0);
    await tester.tap(find.byTooltip('Fechar prévia'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(enlarge, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('favorites reuse the real thumbnail and enlarged preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const crop = 'https://cards.scryfall.io/art_crop/front/a/b/$_id.jpg';
    final saved = MesaCardArt.fromJson({
      'name': 'Raio',
      'catalogName': 'Lightning Bolt',
      'artist': 'Fixture',
      'typeLine': 'Instant',
      'source': 'https://scryfall.com/card/m10/146/lightning-bolt',
      'image': crop,
      'cardThumbnail': _thumb,
      'cardPreview': _normal,
    })!;
    final legacy = MesaCardArt.fromJson({
      'name': 'Floresta',
      'artist': 'Fixture',
      'typeLine': 'Basic Land — Forest',
      'source': 'https://scryfall.com/card/m10/248/forest',
      'image': crop,
    })!;
    expect(await CardFavorites.save([saved, legacy]), isTrue);
    var requests = 0;
    var quotes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicCardsPage(
            search: MesaArtSearch(
              get: (_, _) async {
                requests++;
                return _catalog();
              },
            ),
            open: (_) async => true,
            ligaPrice: (_) async {
              quotes++;
              return null;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favoritos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Instantâneas'));
    await tester.pumpAndSettle();
    final enlarge = find.byTooltip('Ampliar carta: Raio');
    final thumbnail = tester.widget<Image>(
      find.descendant(of: enlarge, matching: find.byType(Image)),
    );
    expect((thumbnail.image as NetworkImage).url, _thumb);
    expect(find.byTooltip('Ampliar arte: Floresta'), findsNothing);
    expect(find.byTooltip('Remover dos favoritos'), findsOneWidget);

    await tester.tap(enlarge);
    await tester.pumpAndSettle();
    final preview = tester.widget<Image>(
      find.descendant(of: find.byType(Dialog), matching: find.byType(Image)),
    );
    expect((preview.image as NetworkImage).url, _normal);
    await tester.tap(find.byTooltip('Fechar prévia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terrenos'));
    await tester.pumpAndSettle();
    final oldArt = find.byTooltip('Ampliar arte: Floresta');
    expect(oldArt, findsOneWidget);
    final oldImage = tester.widget<Image>(
      find.descendant(of: oldArt, matching: find.byType(Image)),
    );
    expect((oldImage.image as NetworkImage).url, crop);
    await tester.tap(oldArt);
    await tester.pumpAndSettle();
    final oldPreview = tester.widget<Image>(
      find.descendant(of: find.byType(Dialog), matching: find.byType(Image)),
    );
    expect((oldPreview.image as NetworkImage).url, crop);
    expect(requests, 0);
    expect(quotes, 0);
    expect((await CardFavorites.load()).length, 2);
    expect(tester.takeException(), isNull);
  });
}
