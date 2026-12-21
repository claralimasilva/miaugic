import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miaugic/scryfall_set_glyphs.dart';

void main() {
  test(
    'exact set lookup deduplicates and caches the verified symbol',
    () async {
      final requests = <Uri>[];
      final glyphs = ScryfallSetGlyphs(
        get: (uri) async {
          requests.add(uri);
          if (uri.host == 'api.scryfall.com') {
            return http.Response(
              jsonEncode({
                'object': 'set',
                'code': 'trc',
                'icon_svg_uri': 'https://svgs.scryfall.io/sets/trc.svg?1234',
              }),
              200,
            );
          }
          return http.Response('<svg viewBox="0 0 16 16"></svg>', 200);
        },
      );
      final results = await Future.wait([
        glyphs.resolve('TRC'),
        glyphs.resolve('trc'),
      ]);
      expect(results.first, isNotEmpty);
      expect(results.last, results.first);
      expect(await glyphs.resolve('TRC'), results.first);
      expect(requests.length, 2);
      expect(requests.first.path, '/sets/trc');
      expect(requests.last.path, '/sets/trc.svg');
    },
  );

  test(
    'incorrect code and non-exact SVG always give neutral fallback',
    () async {
      for (final fixture in [
        ('different-code', 'https://svgs.scryfall.io/sets/trc.svg'),
        ('trc', 'https://svgs.scryfall.io/sets/not-trc.svg'),
        ('trc', 'https://example.test/sets/trc.svg'),
      ]) {
        var requests = 0;
        final glyphs = ScryfallSetGlyphs(
          get: (_) async {
            requests++;
            return http.Response(
              jsonEncode({
                'object': 'set',
                'code': fixture.$1,
                'icon_svg_uri': fixture.$2,
              }),
              200,
            );
          },
        );
        expect(await glyphs.resolve('TRC'), isNull);
        expect(requests, 1);
      }
    },
  );
}
