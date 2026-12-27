import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/card_image_clipboard.dart';

ui.Image fixture() {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xffff0000), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(4, 5);
  picture.dispose();
  return image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(CardImageClipboard.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('long press sends decoded PNG while tap remains distinct', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      var calls = 0;
      // The tap must not call even a stubbed clipboard channel.
      messenger.setMockMethodCallHandler(CardImageClipboard.channel, (_) async {
        calls++;
        return null;
      });
      final image = (await tester.runAsync(() async => fixture()))!;
      var taps = 0;
      const cardKey = Key('copy-card-fixture');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: GestureDetector(
                onTap: () => taps++,
                child: SizedBox(
                  width: 80,
                  height: 100,
                  child: CardCopyFrame(
                    key: cardKey,
                    image: image,
                    child: RawImage(image: image),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(cardKey));
      expect(taps, 1);
      expect(calls, 0);
      final gesture = tester.widget<GestureDetector>(
        find.descendant(
          of: find.byKey(cardKey),
          matching: find.byType(GestureDetector),
        ),
      );
      await tester.runAsync(() async {
        // Complete and await in one real-async zone. A Completer created in the
        // widget test's fake-async zone will not make progress while runAsync
        // is waiting for the native image encoder and platform channel.
        final copied = Completer<Uint8List>.sync();
        messenger.setMockMethodCallHandler(CardImageClipboard.channel, (
          call,
        ) async {
          calls++;
          expect(call.method, 'copyPng');
          expect(call.arguments, isA<Uint8List>());
          copied.complete(call.arguments as Uint8List);
          return null;
        });
        gesture.onLongPress!();
        final bytes = await copied.future.timeout(const Duration(seconds: 5));
        expect(bytes.take(8), orderedEquals([137, 80, 78, 71, 13, 10, 26, 10]));
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        expect(frame.image.width, 4);
        expect(frame.image.height, 5);
        frame.image.dispose();
        codec.dispose();
      });
      await tester.pump();
      expect(taps, 1);
      expect(calls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      image.dispose();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('unsupported platform and missing frames never copy a URL', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      var calls = 0;
      messenger.setMockMethodCallHandler(CardImageClipboard.channel, (_) async {
        calls++;
        return null;
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: CardCopyFrame(
                key: Key('missing-card-image'),
                image: null,
                child: SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.longPress(find.byKey(const Key('missing-card-image')));
      await tester.pump();
      expect(
        find.text('A imagem ainda não está disponível para copiar.'),
        findsOneWidget,
      );
      expect(calls, 0);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CardCopyFrame(
              key: Key('unsupported-card-image'),
              image: null,
              child: SizedBox(width: 100, height: 100),
            ),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('unsupported-card-image')),
          matching: find.byType(GestureDetector),
        ),
        findsNothing,
      );
      expect(calls, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
