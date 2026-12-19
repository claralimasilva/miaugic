import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Android keeps only the visible Mesão screen on', (tester) async {
    const channel = MethodChannel('com.clara.miaugic/mesao_window');
    final requests = <bool>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setKeepScreenOn') {
        requests.add(call.arguments as bool);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(const MiaugicApp());
    await tester.pumpAndSettle();
    expect(requests, [true]);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Regras'),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, [true, false]);

    // Landscape always shows the table, even with Regras selected in portrait.
    tester.view.physicalSize = const Size(800, 360);
    await tester.pumpAndSettle();
    expect(requests, [true, false, true]);

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(requests, [true, false, true, false]);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Mesão'),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, [true, false, true, false, true]);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(requests, [true, false, true, false, true, false]);
  });
}
