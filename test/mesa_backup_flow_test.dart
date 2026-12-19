import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the trophy can export saved wins through Android', (
    tester,
  ) async {
    var exported = <String, dynamic>{};
    const channel = MethodChannel('com.clara.miaugic/results_backup');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'createDocument');
      exported = jsonDecode(call.arguments as String) as Map<String, dynamic>;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'miaugic.mesao.v1': jsonEncode({
        'table': {
          'startingLife': 40,
          'players': [
            {'life': 40, 'poison': 0, 'damage': <String, int>{}},
            {'life': 40, 'poison': 0, 'damage': <String, int>{}},
          ],
        },
        'results': [
          {
            'id': 'mesa-6',
            'playedAt': '2026-12-18T20:05:00.000Z',
            'playerNames': ['Clara', 'João'],
            'winnerSeat': 0,
          },
        ],
      }),
    });

    await tester.pumpWidget(const MiaugicApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Resultados das partidas'));
    await tester.pumpAndSettle();
    expect(find.text('Clara ganhou'), findsOneWidget);
    final export = find.widgetWithText(TextButton, 'Exportar vitórias');
    await tester.ensureVisible(export);
    await tester.tap(export);
    await tester.pumpAndSettle();

    expect(exported['format'], 'miaugic.match-results');
    expect((exported['results'] as List).single['winnerSeat'], 0);
    expect(exported.containsKey('table'), isFalse);
    expect(
      find.text('Cópia de vitórias salva no arquivo escolhido.'),
      findsOneWidget,
    );
  });
}
