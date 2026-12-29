import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/main.dart';
import 'package:miaugic/mesa_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder _seat(int number) => find.byKey(ValueKey('seat-orientation-$number'));
Finder _life(int number) => find.byKey(ValueKey('player-life-$number'));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'catalog layouts contain exactly their declared nonoverlapping seats',
    () {
      for (final entry in mesaLayouts.entries) {
        final options = entry.value;
        expect(options.length, greaterThan(1));
        expect(options.first.id, 'default');
        expect(
          options.map((option) => option.id).toSet().length,
          options.length,
        );
        for (final layout in options) {
          final rects = [
            for (final seat in layout.seats)
              Rect.fromLTWH(seat.x, seat.y, seat.width, seat.height),
          ];
          expect(rects.length, entry.key, reason: layout.label);
          for (var i = 0; i < rects.length; i++) {
            final rect = rects[i].deflate(.000001);
            expect(rect.left, isNonNegative);
            expect(rect.top, isNonNegative);
            expect(rect.right, lessThanOrEqualTo(1));
            expect(rect.bottom, lessThanOrEqualTo(1));
            expect(
              rects
                  .skip(i + 1)
                  .any((other) => rect.overlaps(other.deflate(.000001))),
              isFalse,
            );
          }
        }
      }
      expect(mesaLayoutFor(2, 'wide-top').id, 'default');
    },
  );

  testWidgets(
    'pick and persist a board without losing scores or hiding controls on rotate',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      Future<void> show() async {
        await tester.pumpWidget(const MiaugicApp());
        await tester.pumpAndSettle();
      }

      await show();
      expect(
        tester.getRect(_seat(1)).width,
        closeTo(tester.getRect(_seat(2)).width, 1),
      );
      await _tap(tester, find.byKey(const ValueKey('player-plus-1')));
      await _tap(tester, find.byTooltip('Opções da mesa'));
      await _tap(tester, find.text('Configurar mesa'));
      await _tap(tester, find.text('Disposição dos jogadores'));
      expect(find.text('Disposição · 4 jogadores'), findsOneWidget);
      final top = find.byKey(const ValueKey('mesa-layout-wide-top'));
      await _tap(tester, top);
      expect(tester.widget<ChoiceChip>(top).selected, isTrue);
      await _tap(tester, find.byType(DropdownButtonFormField<MesaFacing>));
      await _tap(tester, find.text('Todos à direita (90°)').hitTestable());
      await _tap(tester, find.text('Escolher disposição'));
      await _tap(tester, find.text('Aplicar'));

      expect(
        tester.getRect(_seat(1)).width,
        greaterThan(tester.getRect(_seat(2)).width * 2.5),
      );
      expect(tester.widget<RotatedBox>(_seat(2)).quarterTurns, 1);
      expect(tester.widget<Text>(_life(1)).data, '41');
      expect(tester.widget<Text>(_life(2)).data, '40');

      tester.view.physicalSize = const Size(800, 360);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(
        tester.getRect(_seat(1)).width,
        greaterThan(tester.getRect(_seat(2)).width * 2.5),
      );
      expect(tester.widget<RotatedBox>(_seat(2)).quarterTurns, 1);
      await _tap(tester, find.byTooltip('Opções da mesa'));
      await _tap(tester, find.text('Configurar mesa'));
      await _tap(tester, find.text('Disposição dos jogadores'));
      expect(tester.widget<ChoiceChip>(top).selected, isTrue);
      expect(find.byType(FilledButton).hitTestable(), findsWidgets);
      await _tap(tester, find.text('Escolher disposição'));
      await _tap(tester, find.text('Aplicar'));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(360, 800);
      await show();
      expect(
        tester.getRect(_seat(1)).width,
        greaterThan(tester.getRect(_seat(2)).width * 2.5),
      );
      expect(tester.widget<RotatedBox>(_seat(2)).quarterTurns, 1);
      expect(tester.widget<Text>(_life(1)).data, '41');
      await _tap(tester, find.byTooltip('Desfazer'));
      expect(tester.widget<Text>(_life(1)).data, '40');
      expect(tester.widget<RotatedBox>(_seat(2)).quarterTurns, 1);
    },
    skip: kIsWeb,
  );
}
