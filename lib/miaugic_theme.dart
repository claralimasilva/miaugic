import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';

/// Both font families are bundled by the pinned Miau SDK (SIL OFL).
/// Explicitly map all Material text roles without changing font sizes,
/// scaling, weights, colors or the platform fallback for missing glyphs.
ThemeData miaugicTheme(Brightness brightness) {
  final base = miauTheme(brightness, palette: MiauPalette.original);
  return base.copyWith(
    textTheme: _typography(base.textTheme),
    primaryTextTheme: _typography(base.primaryTextTheme),
  );
}

TextTheme _typography(TextTheme text) {
  const headings = 'packages/miau_sdk/Quicksand';
  const body = 'packages/miau_sdk/Nunito';
  return text.copyWith(
    displayLarge: text.displayLarge?.copyWith(fontFamily: headings),
    displayMedium: text.displayMedium?.copyWith(fontFamily: headings),
    displaySmall: text.displaySmall?.copyWith(fontFamily: headings),
    headlineLarge: text.headlineLarge?.copyWith(fontFamily: headings),
    headlineMedium: text.headlineMedium?.copyWith(fontFamily: headings),
    headlineSmall: text.headlineSmall?.copyWith(fontFamily: headings),
    titleLarge: text.titleLarge?.copyWith(fontFamily: headings),
    titleMedium: text.titleMedium?.copyWith(fontFamily: headings),
    titleSmall: text.titleSmall?.copyWith(fontFamily: headings),
    bodyLarge: text.bodyLarge?.copyWith(fontFamily: body),
    bodyMedium: text.bodyMedium?.copyWith(fontFamily: body),
    bodySmall: text.bodySmall?.copyWith(fontFamily: body),
    labelLarge: text.labelLarge?.copyWith(fontFamily: body),
    labelMedium: text.labelMedium?.copyWith(fontFamily: body),
    labelSmall: text.labelSmall?.copyWith(fontFamily: body),
  );
}
