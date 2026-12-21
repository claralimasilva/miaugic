import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Resolves only the one quoted printing. An edition that cannot be matched
/// exactly never inherits the icon of the originally displayed card.
class ScryfallSetGlyphs {
  ScryfallSetGlyphs({
    Future<http.Response> Function(Uri)? get,
    DateTime Function()? now,
  }) : _get = get ?? _fetch,
       _now = now ?? DateTime.now;

  static final shared = ScryfallSetGlyphs();
  static final _code = RegExp(r'^[a-z0-9]{2,12}$');
  static const _max = 64 * 1024;
  final Future<http.Response> Function(Uri) _get;
  final DateTime Function() _now;
  final _cache = <String, ({DateTime expires, String? svg})>{};
  final _pending = <String, Future<String?>>{};
  DateTime? _again;

  Future<String?> resolve(String edition) async {
    final code = edition.toLowerCase();
    if (!_code.hasMatch(code)) return null;
    final now = _now();
    final cached = _cache[code];
    if (cached != null && now.isBefore(cached.expires)) return cached.svg;
    final active = _pending[code];
    if (active != null) return active;
    if (_pending.isNotEmpty || (_again?.isAfter(now) ?? false)) return null;

    final request = _load(code);
    _pending[code] = request;
    try {
      final svg = await request;
      if (_cache.length >= 48) _cache.remove(_cache.keys.first);
      _cache[code] = (
        expires: _now().add(
          svg == null ? const Duration(minutes: 5) : const Duration(hours: 12),
        ),
        svg: svg,
      );
      return svg;
    } catch (_) {
      return null;
    } finally {
      _pending.remove(code);
    }
  }

  Future<String?> _load(String code) async {
    _again = _now().add(const Duration(milliseconds: 150));
    final meta = await _get(Uri.https('api.scryfall.com', '/sets/$code'))
        .timeout(const Duration(seconds: 5));
    if (meta.statusCode == 429) {
      _again = _now().add(const Duration(minutes: 1));
    }
    if (meta.statusCode != 200 || meta.bodyBytes.length > _max) return null;
    final data = jsonDecode(utf8.decode(meta.bodyBytes));
    if (data is! Map ||
        data['object'] != 'set' ||
        data['code'] != code ||
        data['icon_svg_uri'] is! String) {
      return null;
    }
    final uri = Uri.tryParse(data['icon_svg_uri'] as String);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.authority != 'svgs.scryfall.io' ||
        uri.hasFragment ||
        uri.path != '/sets/$code.svg' ||
        (uri.hasQuery && !RegExp(r'^\d{1,16}$').hasMatch(uri.query))) {
      return null;
    }
    final response = await _get(uri).timeout(const Duration(seconds: 5));
    if (response.statusCode != 200 || response.bodyBytes.length > _max) {
      return null;
    }
    final svg = utf8.decode(response.bodyBytes);
    if (!svg.contains('<svg') ||
        RegExp(
          r'<!DOCTYPE|<!ENTITY|<script|<foreignObject|\b(?:href|on\w+)\s*=',
          caseSensitive: false,
        ).hasMatch(svg)) {
      return null;
    }
    return svg;
  }

  static Future<http.Response> _fetch(Uri uri) async {
    final client = http.Client();
    try {
      final response = await client
          .send(
            http.Request('GET', uri)
              ..followRedirects = false
              ..headers.addAll(const {
                'User-Agent': 'Miaugic (github.com/claralimasilva/miaugic)',
                'Accept': 'application/json,image/svg+xml;q=0.9',
              }),
          )
          .timeout(const Duration(seconds: 5));
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 5),
      )) {
        if (chunk.length > _max - bytes.length) {
          throw const FormatException('Set icon response too large.');
        }
        bytes.addAll(chunk);
      }
      return http.Response.bytes(bytes, response.statusCode);
    } finally {
      client.close();
    }
  }
}
