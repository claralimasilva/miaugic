import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/main.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Cartas searches on submit and preserves the table on rotation', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final request = Completer<http.Response>();
    final calls = <Uri>[];
    final links = <Uri>[];
    await tester.pumpWidget(
      MiaugicApp(
        cardSearch: MesaArtSearch(
          get: (uri, _) {
            calls.add(uri);
            return request.future;
          },
        ),
        openCardLink: (uri) async {
          links.add(uri);
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('player-plus-1')));
    await tester.pumpAndSettle();
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      nav.destinations.cast<NavigationDestination>().map(
        (entry) => entry.label,
      ),
      ['Cartas', 'Mesão', 'Regras'],
    );
    await tester.tap(find.text('Cartas'));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('miaugic-cards-search'));
    await tester.enterText(search, 'Raio');
    expect(calls, isEmpty);
    await tester.tap(find.text('Buscar carta'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      calls.single.queryParameters['q'],
      'name:"Raio" (lang:pt OR lang:en)',
    );

    request.complete(
      http.Response(
        jsonEncode({
          'object': 'list',
          'data': [
            {
              'name': 'Lightning Bolt',
              'printed_name': 'Raio',
              'lang': 'pt',
              'set_name': 'Magic 2010',
              'artist': 'Test artist',
              'scryfall_uri': 'https://scryfall.com/card/m10/146/pt/raio',
              'image_uris': {
                'art_crop':
                    'https://cards.scryfall.io/art_crop/front/a/b/'
                    'ab000000-0000-0000-0000-000000000001.jpg',
              },
            },
          ],
        }),
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Raio'), findsWidgets);
    expect(find.text('Lightning Bolt'), findsOneWidget);
    expect(find.text('Magic 2010 · M10 · nº 146'), findsOneWidget);

    await tester.tap(find.text('Ver na LigaMagic'));
    await tester.pumpAndSettle();
    expect(find.text('Preço indisponível no app.'), findsOneWidget);
    expect(find.text('Consultar preço'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Ver na LigaMagic'),
      ),
    );
    await tester.pumpAndSettle();
    expect(links.single.host, 'www.ligamagic.com.br');
    expect(links.single.queryParameters['card'], 'Lightning Bolt');
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(search, findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('player-life-1'))).data,
      '41',
    );
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(search, findsOneWidget);
    expect(find.text('Lightning Bolt'), findsOneWidget);
    expect(calls, hasLength(1));
  }, skip: kIsWeb);
}
