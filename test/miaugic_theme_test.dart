import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';
import 'package:miaugic/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  return a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
}

void main() {
  testWidgets('Miaugic uses the original SDK palette in both modes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MiaugicApp());
    await tester.pumpAndSettle();

    void expectPalette(Brightness brightness) {
      final context = tester.element(find.byType(NavigationBar));
      final actual = Theme.of(context);
      final expected = miauTheme(brightness, palette: MiauPalette.original);
      expect(actual.brightness, brightness);
      expect(actual.primaryColor, expected.primaryColor);
      expect(actual.scaffoldBackgroundColor, expected.scaffoldBackgroundColor);
      expect(actual.cardTheme.color, expected.cardTheme.color);
      expect(actual.colorScheme.primary, expected.colorScheme.primary);
      expect(actual.colorScheme.surface, expected.colorScheme.surface);
      expect(
        actual.navigationBarTheme.indicatorColor,
        expected.navigationBarTheme.indicatorColor,
      );
      expect(
        _contrast(actual.colorScheme.onSurface, actual.colorScheme.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(
          actual.colorScheme.onSurface,
          actual.colorScheme.surfaceContainerHigh,
        ),
        greaterThanOrEqualTo(4.5),
      );
    }

    expectPalette(Brightness.light);
    await tester.tap(find.byKey(const ValueKey('player-plus-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tema escuro'));
    await tester.pumpAndSettle();
    expectPalette(Brightness.dark);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('player-life-1'))).data,
      '41',
    );
    await tester.tap(find.byTooltip('Tema claro'));
    await tester.pumpAndSettle();
    expectPalette(Brightness.light);
  });
}
