import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';
import 'package:miaugic/main.dart';
import 'package:miaugic/miaugic_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  return a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
}

void main() {
  test('all typography roles use the bundled Miau families in both modes', () {
    for (final brightness in Brightness.values) {
      final original = miauTheme(brightness, palette: MiauPalette.original);
      final actual = miaugicTheme(brightness);
      final theme = actual.textTheme;
      for (final heading in [
        theme.displayLarge,
        theme.displayMedium,
        theme.displaySmall,
        theme.headlineLarge,
        theme.headlineMedium,
        theme.headlineSmall,
        theme.titleLarge,
        theme.titleMedium,
        theme.titleSmall,
      ]) {
        expect(heading?.fontFamily, 'packages/miau_sdk/Quicksand');
      }
      for (final label in [
        theme.bodyLarge,
        theme.bodyMedium,
        theme.bodySmall,
        theme.labelLarge,
        theme.labelMedium,
        theme.labelSmall,
      ]) {
        expect(label?.fontFamily, 'packages/miau_sdk/Nunito');
      }
      expect(theme.bodyLarge?.fontSize, original.textTheme.bodyLarge?.fontSize);
      expect(
        theme.titleMedium?.fontWeight,
        original.textTheme.titleMedium?.fontWeight,
      );
      expect(theme.titleLarge?.color, original.textTheme.titleLarge?.color);
    }
  });

  testWidgets('both licensed fonts are available in the package asset bundle', (
    tester,
  ) async {
    for (final font in ['Quicksand', 'Nunito']) {
      final file = await rootBundle.load(
        'packages/miau_sdk/assets/fonts/$font.ttf',
      );
      expect(file.lengthInBytes, greaterThan(0));
      final license = await rootBundle.loadString(
        'packages/miau_sdk/assets/fonts/$font-OFL.txt',
      );
      expect(license, contains('SIL OPEN FONT LICENSE'));
    }
  });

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
      expect(
        actual.textTheme.titleMedium?.fontFamily,
        'packages/miau_sdk/Quicksand',
      );
      expect(
        actual.textTheme.bodyMedium?.fontFamily,
        'packages/miau_sdk/Nunito',
      );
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
