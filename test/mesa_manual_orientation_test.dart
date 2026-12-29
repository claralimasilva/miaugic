import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _window = MethodChannel('com.clara.miaugic/mesao_window');

void main() {
  testWidgets(
    'manual landscape opens and leaves the same table without sensor rotation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final orientations = <List<Object?>>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientations.add(List<Object?>.from(call.arguments as List));
        }
        return null;
      });
      messenger.setMockMethodCallHandler(_window, (_) async => null);
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(_window, null));

      await tester.pumpWidget(const MiaugicApp());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player-plus-1')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('player-life-1'))).data,
        '41',
      );

      await tester.tap(find.byTooltip('Opções da mesa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tela cheia horizontal'));
      await tester.pumpAndSettle();
      expect(orientations.last, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byTooltip('Opções da mesa'), findsOneWidget);

      // Simulate the native window rotating only after the request.
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Opções da mesa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Voltar para tela normal'));
      await tester.pumpAndSettle();
      expect(orientations.last, ['DeviceOrientation.portraitUp']);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('player-life-1'))).data,
        '41',
      );

      // A physical rotation or ignored platform request doesn't re-enter
      // fullscreen while the explicit normal screen is selected.
      await tester.tap(find.byTooltip('Opções da mesa'));
      await tester.pumpAndSettle();
      final landscape = find.text('Tela cheia horizontal');
      expect(landscape, findsOneWidget);
      Navigator.of(tester.element(landscape)).pop();
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cartas'));
      await tester.pumpAndSettle();
      expect(orientations.last, isEmpty);

      // Natural rotation is restored outside the explicit table mode.
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Opções da mesa'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(orientations.last, ['DeviceOrientation.portraitUp']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(orientations.last, isEmpty);
      expect(tester.takeException(), isNull);
    },
    skip: kIsWeb,
  );
}
