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
  // TextStyle.copyWith retains its package unless explicitly replaced.
  // Pass the bare family and package separately to avoid a doubled prefix.
  const headings = 'Quicksand';
  const body = 'Nunito';
  const package = 'miau_sdk';
  return text.copyWith(
    displayLarge: text.displayLarge?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    displayMedium: text.displayMedium?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    displaySmall: text.displaySmall?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    headlineLarge: text.headlineLarge?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    headlineMedium: text.headlineMedium?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    headlineSmall: text.headlineSmall?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    titleLarge: text.titleLarge?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    titleMedium: text.titleMedium?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    titleSmall: text.titleSmall?.copyWith(
      fontFamily: headings,
      package: package,
    ),
    bodyLarge: text.bodyLarge?.copyWith(fontFamily: body, package: package),
    bodyMedium: text.bodyMedium?.copyWith(fontFamily: body, package: package),
    bodySmall: text.bodySmall?.copyWith(fontFamily: body, package: package),
    labelLarge: text.labelLarge?.copyWith(fontFamily: body, package: package),
    labelMedium: text.labelMedium?.copyWith(fontFamily: body, package: package),
    labelSmall: text.labelSmall?.copyWith(fontFamily: body, package: package),
  );
}
