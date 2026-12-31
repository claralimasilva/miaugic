import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/card_scanner.dart';
import 'package:miaugic/cards_page.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('OCR candidates are bounded and deduplicated, not identities', () {
    expect(
      cardNameCandidates([
        ' Sol Ring ',
        'sol ring',
        '\n',
        List.filled(81, 'A').join(),
        'Lightning Bolt',
        'Anel Solar',
      ]),
      ['Sol Ring', 'Lightning Bolt', 'Anel Solar'],
    );
    expect(validScanName(''), isFalse);
    expect(validScanName('x\u0000y'), isFalse);
  });

  Widget screen(
    Future<List<String>?> Function() capture,
    List<Uri> requests, {
    bool active = true,
  }) => MaterialApp(
    home: Scaffold(
      body: MiaugicCardsPage(
        active: active,
        captureCard: capture,
        open: (_) async => true,
        search: MesaArtSearch(
          get: (uri, _) async {
            requests.add(uri);
            return http.Response(
              jsonEncode({
                'object': 'list',
                'data': [
                  {
                    'name': 'Sol Ring',
                    'lang': 'en',
                    'type_line': 'Artifact',
                    'set_name': 'Synthetic set',
                    'artist': 'Test artist',
                    'scryfall_uri':
                        'https://scryfall.com/card/sld/1753/sol-ring',
                    'image_uris': {
                      'art_crop': 'https://cards.scryfall.io/art_crop/front/a/b/ab000000-0000-0000-0000-000000000001.jpg',
                    },
                  },
                ],
              }),
              200,
            );
          },
        ),
      ),
    ),
  );

  testWidgets(
    'capture asks for explicit editable lookup; cancel never searches',
    (tester) async {
      final requests = <Uri>[];
      await tester.pumpWidget(
        screen(() async => ['Other title', 'Sol Ring'], requests),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('miaugic-card-scan')));
      await tester.pumpAndSettle();
      expect(find.text('Conferir carta fotografada'), findsOneWidget);
      expect(requests, isEmpty);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);

      await tester.tap(find.byKey(const ValueKey('miaugic-card-scan')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('miaugic-card-scan-name'));
      await tester.tap(find.byKey(const ValueKey('miaugic-card-scan-clear')));
      await tester.pump();
      expect(tester.widget<TextField>(field).controller?.text, isEmpty);
      await tester.enterText(field, 'Sol Ring');
      await tester.pump();
      expect(requests, isEmpty);
      await tester.tap(find.byKey(const ValueKey('miaugic-card-scan-confirm')));
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(requests.single.host, 'api.scryfall.com');
      expect(requests.single.path, '/cards/search');
      expect(requests.single.queryParameters['q'], contains('Sol Ring'));
      expect(find.text('Conferir carta fotografada'), findsNothing);
    },
  );

  testWidgets('cancelled capture and hidden tab discard stale OCR', (
    tester,
  ) async {
    final requests = <Uri>[];
    final capture = Completer<List<String>?>();
    await tester.pumpWidget(screen(() => capture.future, requests));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('miaugic-card-scan')));
    await tester.pump();
    await tester.pumpWidget(
      screen(() => capture.future, requests, active: false),
    );
    capture.complete(['Sol Ring']);
    await tester.pumpAndSettle();
    expect(find.text('Conferir carta fotografada'), findsNothing);
    expect(requests, isEmpty);
    await tester.pumpWidget(screen(() async => null, requests));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('miaugic-card-scan')));
    await tester.pumpAndSettle();
    expect(find.text('Conferir carta fotografada'), findsNothing);
    expect(requests, isEmpty);
  });
  testWidgets('distinguishes camera image failure from empty OCR', (
    tester,
  ) async {
    final requests = <Uri>[];
    await tester.pumpWidget(
      screen(() async => throw PlatformException(code: 'image'), requests),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('miaugic-card-scan')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'A câmera não entregou uma foto legível. Digite o nome da carta.',
      ),
      findsOneWidget,
    );
    expect(requests, isEmpty);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(screen(() async => [], requests));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('miaugic-card-scan')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Nenhum texto legível na foto. Aproxime a câmera do título ou digite o nome da carta.',
      ),
      findsOneWidget,
    );
    expect(requests, isEmpty);
  });
}
