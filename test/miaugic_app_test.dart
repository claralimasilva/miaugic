import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('looking up an official rule does not reset the table', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MiaugicApp());
    await tester.pumpAndSettle();
    final life = find.byKey(const ValueKey('player-life-1'));
    expect(tester.widget<Text>(life).data, '40');
    await tester.tap(find.byKey(const ValueKey('player-plus-1')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(life).data, '41');

    await tester.tap(find.byTooltip('Consultar regras'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('miaugic-rules-search')),
      'trample',
    );
    await tester.pumpAndSettle();
    expect(find.text('Atropelar'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Mesão'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(life).data, '41');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mobile rotation reveals just the table and restores rules state',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const MiaugicApp());
      await tester.pumpAndSettle();
      final plus = find.byKey(const ValueKey('player-plus-1'));
      final life = find.byKey(const ValueKey('player-life-1'));
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(life).data, '41');

      await tester.tap(find.byTooltip('Consultar regras'));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('miaugic-rules-search'));
      await tester.enterText(search, 'trample');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      expect(find.text('Atropelar'), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget);

      tester.view.physicalSize = const Size(800, 360);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(AppBar), findsNothing);
      expect(search, findsNothing);
      expect(tester.widget<Text>(life).data, '41');
      final panel = tester.getRect(
        find.byKey(const ValueKey('seat-orientation-1')),
      );
      final number = tester.getRect(life);
      expect(number.center.dx, closeTo(panel.center.dx, .1));
      expect(number.center.dy, closeTo(panel.center.dy, .1));
      expect(number.height, greaterThan(panel.height * .60));
      for (final marker in ['poison', 'commander']) {
        final shortcut = find.byKey(ValueKey('player-$marker-1'));
        expect(shortcut, findsOneWidget);
        expect(tester.getRect(shortcut).overlaps(number), isFalse);
      }

      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(life).data, '42');
      await tester.tap(find.byTooltip('Opções da mesa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Desfazer'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(life).data, '41');

      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        2,
      );
      expect(find.text('Atropelar'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Mesão'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(life).data, '41');
      await tester.tap(find.byTooltip('Opções da mesa'));
      await tester.pumpAndSettle();
      expect(find.text('Tela cheia horizontal'), findsOneWidget);
      expect(find.text('Voltar para tela normal'), findsNothing);
      expect(find.text('Configurar mesa'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: kIsWeb,
  );

  testWidgets('system back returns to Meus decks before leaving Decks', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final deck = LocalDeck.create('Deck de teste');
    SharedPreferences.setMockInitialValues({
      DeckLibrary.storageKey: DeckLibrary.encode([deck]),
    });
    await tester.pumpWidget(const MiaugicApp());
    await tester.pumpAndSettle();

    final navigation = find.byType(NavigationBar);
    int tab() => tester.widget<NavigationBar>(navigation).selectedIndex;
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Decks'));
    await tester.pumpAndSettle();
    final decksTab = tab();
    await tester.tap(find.text(deck.name));
    await tester.pumpAndSettle();
    expect(find.text('Adicionar carta'), findsOneWidget);

    await back();
    expect(tab(), decksTab);
    expect(find.text('Adicionar carta'), findsNothing);
    expect(find.text('Novo deck'), findsOneWidget);

    await tester.tap(find.text('Minha coleção'));
    await tester.pumpAndSettle();
    expect(find.text('Adicionar carta à coleção'), findsOneWidget);

    await back();
    expect(tab(), decksTab);
    expect(find.text('Adicionar carta à coleção'), findsNothing);
    expect(find.text('Novo deck'), findsOneWidget);

    await back();
    expect(tab(), 1);
    expect(find.text('Novo deck').hitTestable(), findsNothing);
  });

  testWidgets('wide desktop retains navigation and rules', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MiaugicApp());
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Regras'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('miaugic-rules-search')), findsOneWidget);
  });
}
