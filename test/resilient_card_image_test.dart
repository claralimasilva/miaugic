import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/card_image_clipboard.dart';

void main() {
  testWidgets('grid rebuilds respect image backoff and retry limit', (
    tester,
  ) async {
    Widget grid(String id) => Directionality(
      textDirection: TextDirection.ltr,
      child: GridView.count(
        crossAxisCount: 2,
        children: [
          ResilientCardImage(
            url: 'https://example.invalid/$id.png',
            retryEnabled: true,
            errorBuilder: (_, error, stack) => const SizedBox.shrink(),
          ),
        ],
      ),
    );

    final image = find.byType(Image);
    Element current() => tester.element(image);
    Future<void> fail() async {
      final widget = tester.widget<Image>(image);
      widget.errorBuilder!(current(), Exception('offline'), null);
      await tester.pump();
    }

    await tester.pumpWidget(grid('a'));
    for (final delay in [900, 1800]) {
      final before = current();
      await fail();
      for (var i = 0; i < 10; i++) {
        await tester.pumpWidget(grid('a'));
        expect(current(), same(before));
      }
      await tester.pump(Duration(milliseconds: delay - 1));
      expect(current(), same(before));
      await tester.pump(const Duration(milliseconds: 1));
      expect(current(), isNot(same(before)));
    }

    final last = current();
    await fail();
    for (var i = 0; i < 10; i++) {
      await tester.pumpWidget(grid('a'));
      await tester.pump(const Duration(seconds: 3));
      expect(current(), same(last));
    }

    await tester.pumpWidget(grid('b'));
    final next = current();
    expect(next, isNot(same(last)));
    await fail();
    await tester.pump(const Duration(milliseconds: 900));
    expect(current(), isNot(same(next)));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });
}
