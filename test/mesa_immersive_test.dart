import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('com.clara.miaugic/mesao_window');

void main() {
  testWidgets(
    'Android table toggles immersive bars with orientation, dialog and IME',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetViewInsets);
      final sent = <bool>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        expect(call.method, 'setImmersive');
        sent.add(call.arguments as bool);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

      await tester.pumpWidget(const MiaugicApp());
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      expect(find.byType(NavigationBar), findsOneWidget);

      tester.view.physicalSize = const Size(800, 360);
      tester.view.padding = const FakeViewPadding(left: 30);
      tester.view.viewPadding = const FakeViewPadding(left: 30);
      await tester.pumpAndSettle();
      expect(sent, [true]);
      expect(find.byType(NavigationBar), findsNothing);
      final edgeSeat = find.byKey(const ValueKey('seat-orientation-1'));
      expect(tester.getRect(edgeSeat).left, greaterThanOrEqualTo(30));

      await tester.tap(find.byTooltip('Opções da mesa'));
      await tester.pumpAndSettle();
      expect(sent, [true, false]);
      await tester.tap(find.text('Configurar mesa'));
      await tester.pumpAndSettle();
      expect(sent, [true, false]);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(sent, [true, false, true]);

      tester.view.viewInsets = const FakeViewPadding(bottom: 140);
      await tester.pumpAndSettle();
      expect(sent, [true, false, true, false]);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(sent, [true, false, true, false, true]);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.resetPadding();
      tester.view.resetViewPadding();
      await tester.pumpAndSettle();
      expect(sent, [true, false, true, false, true, false]);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: kIsWeb,
  );

  testWidgets('iOS and desktop do not call Android window channel', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 360);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final messenger = tester.binding.defaultBinaryMessenger;
    var androidCalls = 0;
    messenger.setMockMethodCallHandler(_channel, (_) async {
      androidCalls++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(const MiaugicApp());
    await tester.pumpAndSettle();
    expect(androidCalls, 0);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await tester.pumpWidget(const MiaugicApp(key: ValueKey('desktop')));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(androidCalls, 0);
  });
}
