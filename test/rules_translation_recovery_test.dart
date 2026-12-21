import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/official_rules_page.dart';
import 'package:miaugic/rules_translation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('preparation uses the native pair without precheck', () async {
    const channel = MethodChannel('com.clara.miaugic/rules_translation');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await MiaugicRulesTranslation.prepareModels();
    expect(calls.single.method, 'prepare');
    expect(calls.single.arguments, isNull);
  });

  testWidgets('precheck failure permits explicit offline preparation', (tester) async {
    final rule = IndexedOfficialRule('701.34', 'Proliferate');
    var checks = 0;
    var downloads = 0;
    var translated = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OfficialRuleTrail(
            original: rule,
            index: {rule.id: rule},
            models: (
              ready: () async {
                checks++;
                throw PlatformException(code: 'offline-check');
              },
              download: () async {
                downloads++;
              },
            ),
            translate: (_) async {
              translated++;
              return 'Proliferar';
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('EN'));
    await tester.pumpAndSettle();
    expect(find.text('Proliferate'), findsOneWidget);
    expect(downloads, 0);
    expect(translated, 0);
    await tester.tap(find.text('Preparar português por Wi-Fi'));
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(downloads, 1);
    expect(translated, 1);
    expect(find.text('Proliferar'), findsOneWidget);
  });
}
