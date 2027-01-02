import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'card_commander_facts.dart';
import 'mesa_ligamagic.dart';

const mesaArtNotice =
    'Miaugic é conteúdo de fã não oficial, permitido pela Política de Conteúdo '
    'de Fãs. Não aprovado nem endossado pela Wizards. Partes dos materiais '
    'utilizados são propriedade da Wizards of the Coast. ©Wizards of the Coast LLC.';

final _artPath = RegExp(
  r'^/art_crop/(?:front|back)/[0-9a-f]/[0-9a-f]/[0-9a-f-]{36}\.jpg$',
);

bool _trustedArt(Uri? uri) =>
    uri != null &&
    uri.scheme == 'https' &&
    uri.authority == 'cards.scryfall.io' &&
    !uri.hasFragment &&
    (uri.query.isEmpty || RegExp(r'^\d{1,16}$').hasMatch(uri.query)) &&
    _artPath.hasMatch(uri.path);

Uri? _catalogImage(Object? value, String rendition) {
  if (value is! String || value.length > 240) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.authority != 'cards.scryfall.io' ||
      uri.hasFragment ||
      (uri.query.isNotEmpty && !RegExp(r'^\d{1,16}$').hasMatch(uri.query))) {
    return null;
  }
  final parts = uri.pathSegments;
  if (parts.length != 5 ||
      parts[0] != rendition ||
      (parts[1] != 'front' && parts[1] != 'back') ||
      parts[2].length != 1 ||
      parts[3].length != 1 ||
      !parts[4].endsWith('.jpg')) {
    return null;
  }
  final id = parts[4].substring(0, parts[4].length - 4);
  if (_catalogUuid(id) != id || id[0] != parts[2] || id[1] != parts[3]) {
    return null;
  }
  return uri;
}

bool _trustedSource(Uri uri) =>
    uri.scheme == 'https' &&
    uri.authority == 'scryfall.com' &&
    !uri.hasFragment &&
    uri.path.startsWith('/card/');

final _uuidPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

String? _catalogUuid(Object? value) {
  if (value is! String || value.length != 36) return null;
  final uuid = value.toLowerCase();
  return _uuidPattern.hasMatch(uuid) ? uuid : null;
}

String? _catalogType(Object? value) {
  if (value is! String || value.length > 240 || value.trim().isEmpty) {
    return null;
  }
  return value.trim();
}

/// Bounded canonical Oracle text, not localized printed text. An absent or
/// invalid snapshot stays unknown; partial faces are never classified.
class CardOracleMetadata {
  const CardOracleMetadata._(this.text, this.faces);

  final String? text;
  final List<String> faces;

  static bool _valid(Object? value) =>
      value is String &&
      value.length <= 4096 &&
      !RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(value);

  static CardOracleMetadata? fromJson(Object? value, {String? typeLine}) {
    if (value is! Map) return null;
    final text = value['oracle_text'];
    if (text != null && !_valid(text)) return null;
    final rawFaces = value['card_faces'];
    final faces = <String>[];
    if (rawFaces != null) {
      if (rawFaces is! List || rawFaces.length > 8) return null;
      for (final face in rawFaces) {
        if (face is! Map || !_valid(face['oracle_text'])) return null;
        faces.add(face['oracle_text'] as String);
      }
    }
    // A combined type describes the expected faces. Never classify only
    // one half or use top-level text as a substitute for missing faces.
    if (typeLine != null && typeLine.contains('//')) {
      final types = typeLine.split('//');
      if (types.any((type) => type.trim().isEmpty) ||
          faces.length != types.length) {
        return null;
      }
    }
    if (text == null && faces.isEmpty) return null;
    final length =
        (text is String ? text.length : 0) +
        faces.fold<int>(0, (sum, face) => sum + face.length);
    if (length > 8192) return null;
    return CardOracleMetadata._(text as String?, List.unmodifiable(faces));
  }

  Map<String, dynamic> toJson() => {
    if (text != null) 'oracle_text': text,
    if (faces.isNotEmpty)
      'card_faces': [
        for (final face in faces) {'oracle_text': face},
      ],
  };
}

/// Optional snapshot of catalog statistics, never inferred from Oracle text.
class CardAnalysisMetadata {
  const CardAnalysisMetadata._(this.manaValue, this.colors, this.colorIdentity);

  final double? manaValue;
  final List<String>? colors;
  final List<String>? colorIdentity;

  static const _colors = {'W', 'U', 'B', 'R', 'G'};

  static List<String>? _readColors(Object? value) {
    if (value is! List ||
        value.length > _colors.length ||
        value.any((color) => color is! String || !_colors.contains(color)) ||
        value.toSet().length != value.length) {
      return null;
    }
    return List<String>.unmodifiable(value.cast<String>());
  }

  static CardAnalysisMetadata? fromJson(Object? value) {
    if (value is! Map) return null;
    final raw = value['cmc'];
    // Finite numeric values only; the generous cap guards corrupted snapshots.
    final mana = raw is num && raw.isFinite && raw >= 0 && raw <= 100000
        ? raw.toDouble()
        : null;
    // Double-faced cards can omit top-level colors. For transform and
    // modal DFCs use the documented characteristics of the front face.
    final faces = value['card_faces'];
    final front =
        (value['layout'] == 'transform' || value['layout'] == 'modal_dfc') &&
            faces is List &&
            faces.isNotEmpty &&
            faces.first is Map
        ? faces.first as Map
        : null;
    final colors =
        _readColors(value['colors']) ??
        (front == null ? null : _readColors(front['colors']));
    final identity = _readColors(value['color_identity']);
    if (mana == null && colors == null && identity == null) return null;
    return CardAnalysisMetadata._(mana, colors, identity);
  }

  Map<String, Object> toJson() => {
    if (manaValue case final value?) 'cmc': value,
    if (colors case final value?) 'colors': value,
    if (colorIdentity case final value?) 'color_identity': value,
  };
}

/// A related token is keyed by Scryfall printing UUID, not its display name.
class CardTokenReference {
  const CardTokenReference._(
    this.id,
    this.name,
    this.type,
    this.thumbnail,
    this.preview,
    this.oracleText,
  );

  final String id, name, type;
  final Uri? thumbnail, preview;
  final String? oracleText;

  static CardTokenReference? fromJson(Object? value) {
    if (value is! Map || value['component'] != 'token') return null;
    final id = _catalogUuid(value['id']);
    final name = value['name'];
    final type = _catalogType(value['type_line']);
    if (id == null ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 180 ||
        type == null) {
      return null;
    }
    Uri? image(Object? raw, String rendition) {
      final result = _catalogImage(raw, rendition);
      return result?.pathSegments.last == '$id.jpg' ? result : null;
    }

    final text = value['oracle_text'];
    return CardTokenReference._(
      id,
      name.trim(),
      type,
      image(value['thumbnail'], 'small'),
      image(value['preview'], 'normal'),
      CardOracleMetadata._valid(text) ? text as String : null,
    );
  }

  static List<CardTokenReference>? parse(Object? raw) {
    if (raw is! List || raw.length > 128) return null;
    final tokens = <String, CardTokenReference>{};
    for (final item in raw) {
      if (item is! Map) return null;
      final component = item['component'];
      if (component is! String ||
          !(const {
            'token',
            'meld_part',
            'meld_result',
            'combo_piece',
          }).contains(component)) {
        return null;
      }
      if (component != 'token') continue;
      final token = fromJson(item);
      if (token == null) return null;
      final old = tokens[token.id];
      if (old != null && (old.name != token.name || old.type != token.type)) {
        return null;
      }
      tokens[token.id] = token;
    }
    if (tokens.length > 32) return null;
    return List.unmodifiable(tokens.values);
  }

  // Full Scryfall cards omit all_parts when they have no related parts.
  // Local legacy snapshots omit tokenReferences and remain unknown.
  static Object? catalogJson(Map row) =>
      row.containsKey('all_parts') ? row['all_parts'] : const [];

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'type_line': type,
    'component': 'token',
    if (thumbnail != null) 'thumbnail': thumbnail.toString(),
    if (preview != null) 'preview': preview.toString(),
    if (oracleText != null) 'oracle_text': oracleText!,
  };

  bool get hasDetails => thumbnail != null && preview != null;

  /// Only exact requested token printings are accepted. No URL is inferred.
  static CardTokenReference? fromCatalogCard(Map row) {
    if (row['object'] != 'card' ||
        (row['layout'] != 'token' && row['layout'] != 'double_faced_token')) {
      return null;
    }
    final faces = row['card_faces'];
    final front = faces is List && faces.isNotEmpty && faces.first is Map
        ? faces.first as Map
        : row;
    final images = (row['image_uris'] ?? front['image_uris']);
    if (images is! Map) return null;
    final token = fromJson({
      'component': 'token',
      'id': row['id'],
      'name': row['name'],
      'type_line': row['type_line'],
      'thumbnail': images['small'],
      'preview': images['normal'],
      'oracle_text': row['oracle_text'] ?? front['oracle_text'],
    });
    return token?.hasDetails == true ? token : null;
  }
}

class MesaCardArt {
  const MesaCardArt._(
    this.name,
    this.artist,
    this.image,
    this.source,
    this.catalogName,
    this.editionName,
    this.oracleId,
    this.typeLine,
    this.cardThumbnail,
    this.cardPreview,
    this.oracleMetadata,
    this.analysisMetadata, {
    this.commanderFacts,
    this.tokenReferences,
  });

  static MesaCardArt? fromJson(Object? value) {
    if (value case {
      'name': final String name,
      'artist': final String artist,
      'image': final String image,
      'source': final String source,
    }) {
      final art = Uri.tryParse(image);
      final card = Uri.tryParse(source);
      if (_trustedArt(art) &&
          card != null &&
          _trustedSource(card) &&
          name.trim().isNotEmpty &&
          name.length <= 180 &&
          artist.trim().isNotEmpty &&
          artist.length <= 180) {
        final row = value as Map;
        final canonical = row['catalogName'];
        final edition = row['editionName'];
        final type = _catalogType(row['typeLine']);
        return MesaCardArt._(
          name.trim(),
          artist.trim(),
          art!,
          card,
          canonical is String &&
                  canonical.trim().isNotEmpty &&
                  canonical.length <= 180
              ? canonical.trim()
              : name.trim(),
          edition is String &&
                  edition.trim().isNotEmpty &&
                  edition.length <= 180
              ? edition.trim()
              : null,
          _catalogUuid(row['oracleId']),
          type,
          _catalogImage(row['cardThumbnail'], 'small'),
          _catalogImage(row['cardPreview'], 'normal'),
          CardOracleMetadata.fromJson(row['oracleMetadata'], typeLine: type),
          CardAnalysisMetadata.fromJson(row['analysisMetadata']),
          commanderFacts: CardCommanderFacts.fromJson(row['commanderFacts']),
          tokenReferences: CardTokenReference.parse(row['tokenReferences']),
        );
      }
    }
    return null;
  }

  final String name, artist, catalogName;
  final String? editionName, oracleId, typeLine;
  final Uri image, source;
  final Uri? cardThumbnail, cardPreview;
  final CardOracleMetadata? oracleMetadata;
  final CardAnalysisMetadata? analysisMetadata;
  final CardCommanderFacts? commanderFacts;
  final List<CardTokenReference>? tokenReferences;

  Map<String, Object> toJson() => {
    'name': name,
    if (catalogName != name) 'catalogName': catalogName,
    if (editionName case final edition?) 'editionName': edition,
    if (oracleId case final oracle?) 'oracleId': oracle,
    if (typeLine case final type?) 'typeLine': type,
    'artist': artist,
    'image': image.toString(),
    'source': source.toString(),
    if (cardThumbnail case final thumbnail?)
      'cardThumbnail': thumbnail.toString(),
    if (cardPreview case final preview?) 'cardPreview': preview.toString(),
    if (oracleMetadata case final metadata?)
      'oracleMetadata': metadata.toJson(),
    if (analysisMetadata case final metadata?)
      'analysisMetadata': metadata.toJson(),
    if (commanderFacts case final facts?) 'commanderFacts': facts.toJson(),
    if (tokenReferences case final tokens?)
      'tokenReferences': [for (final token in tokens) token.toJson()],
  };

  bool get needsAnalysisMetadata =>
      typeLine == null ||
      analysisMetadata?.manaValue == null ||
      analysisMetadata?.colors == null ||
      analysisMetadata?.colorIdentity == null;

  // Fill missing facts, never replace the chosen printing, art or identity.
  MesaCardArt withCatalogAnalysis(MesaCardArt confirmed) {
    if (oracleId == null &&
        confirmed.oracleId == null &&
        source == confirmed.source &&
        catalogName == confirmed.catalogName &&
        tokenReferences != null &&
        confirmed.tokenReferences != null &&
        _sameTokenPrinting(confirmed)) {
      return withTokenDetails({
        for (final token in confirmed.tokenReferences!) token.id: token,
      });
    }
    if (confirmed.oracleId == null ||
        (oracleId != null && oracleId != confirmed.oracleId)) {
      return this;
    }
    final oldPath = source.pathSegments;
    final newPath = confirmed.source.pathSegments;
    final exactPrinting =
        oldPath.length >= 3 &&
        newPath.length >= 3 &&
        oldPath[0] == 'card' &&
        newPath[0] == 'card' &&
        oldPath[1] == newPath[1] &&
        oldPath[2] == newPath[2];
    if (oracleId == null &&
        (!exactPrinting ||
            catalogName.toLowerCase() != confirmed.catalogName.toLowerCase())) {
      return this;
    }
    final old = analysisMetadata;
    final fresh = confirmed.analysisMetadata;
    final type = typeLine ?? confirmed.typeLine;
    final mana = old?.manaValue ?? fresh?.manaValue;
    final colors = old?.colors ?? fresh?.colors;
    final identity = old?.colorIdentity ?? fresh?.colorIdentity;
    final facts =
        commanderFacts ??
        (_sameTokenPrinting(confirmed) ? confirmed.commanderFacts : null);
    final oracle =
        oracleMetadata ??
        (type == confirmed.typeLine ? confirmed.oracleMetadata : null);
    final freshTokens = confirmed.tokenReferences;
    final oldTokens = tokenReferences;
    final tokens = !_sameTokenPrinting(confirmed) || freshTokens == null
        ? oldTokens
        : oldTokens == null
        ? freshTokens
        : _mergeTokenDetails(oldTokens, freshTokens);
    if (facts == commanderFacts &&
        oracle == oracleMetadata &&
        identical(tokens, tokenReferences) &&
        type == typeLine &&
        mana == old?.manaValue &&
        colors == old?.colors &&
        identity == old?.colorIdentity) {
      return this;
    }
    return MesaCardArt._(
      name,
      artist,
      image,
      source,
      catalogName,
      editionName,
      oracleId,
      type,
      cardThumbnail,
      cardPreview,
      oracle,
      mana == null && colors == null && identity == null
          ? null
          : CardAnalysisMetadata._(mana, colors, identity),
      commanderFacts: facts,
      tokenReferences: tokens,
    );
  }

  // Enrich only the missing metadata; preserve the selected printing and art.
  MesaCardArt withOracleMetadata(CardOracleMetadata metadata) => MesaCardArt._(
    name,
    artist,
    image,
    source,
    catalogName,
    editionName,
    oracleId,
    typeLine,
    cardThumbnail,
    cardPreview,
    metadata,
    analysisMetadata,
    commanderFacts: commanderFacts,
    tokenReferences: tokenReferences,
  );

  // A same-set/collector route alone is insufficient across languages.
  // Require the full canonical source path and a verified image UUID.
  bool _sameTokenPrinting(MesaCardArt confirmed) {
    final left = _catalogImage(image.toString(), 'art_crop');
    final right = _catalogImage(confirmed.image.toString(), 'art_crop');
    if (left == null ||
        right == null ||
        left.pathSegments.last != right.pathSegments.last) {
      return false;
    }
    final oldRoute = source.pathSegments;
    final newRoute = confirmed.source.pathSegments;
    return oldRoute.length >= 4 &&
        oldRoute.length == newRoute.length &&
        oldRoute.indexed.every((entry) => entry.$2 == newRoute[entry.$1]);
  }

  static List<CardTokenReference> _mergeTokenDetails(
    List<CardTokenReference> old,
    List<CardTokenReference> fresh,
  ) {
    final map = {for (final token in fresh) token.id: token};
    final next = [
      for (final token in old)
        if (!token.hasDetails &&
            map[token.id]?.hasDetails == true &&
            map[token.id]!.name == token.name &&
            map[token.id]!.type == token.type)
          map[token.id]!
        else
          token,
    ];
    for (var i = 0; i < old.length; i++) {
      if (!identical(old[i], next[i])) return List.unmodifiable(next);
    }
    return old;
  }

  MesaCardArt withTokenDetails(Map<String, CardTokenReference> details) {
    final old = tokenReferences;
    if (old == null) return this;
    final next = _mergeTokenDetails(old, details.values.toList());
    if (identical(old, next)) return this;
    return MesaCardArt._(
      name,
      artist,
      image,
      source,
      catalogName,
      editionName,
      oracleId,
      typeLine,
      cardThumbnail,
      cardPreview,
      oracleMetadata,
      analysisMetadata,
      commanderFacts: commanderFacts,
      tokenReferences: List.unmodifiable(next),
    );
  }
}

class MesaArtSearchProblem implements Exception {
  const MesaArtSearchProblem(this.message);
  final String message;
}

/// Closed search choices: no raw Scryfall syntax from user input.
enum MesaImprovementCue {
  tokens('Fichas', ['token']),
  counters('Marcadores +1/+1', ['+1/+1 counter']),
  graveyard('Cemitério', ['graveyard']),
  artifacts('Artefatos', ['artifact']),
  enchantments('Encantamentos', ['enchantment']),
  spells('Instantâneas/feitiços', ['instant', 'sorcery']),
  sacrifice('Sacrifício', ['sacrifice']),
  life('Ganho de vida', ['gain life', 'gains life']),
  mill('Mill', ['mill']),
  discard('Descarte', ['discard']),
  creature('Criaturas', ['creature']),
  landfall('Entrada de terrenos', ['landfall', 'land enters']),
  ramp('Função: Ramp', ['add', 'land card', 'treasure'], role: 'ramp'),
  draw('Função: Compra', ['draw'], role: 'draw'),
  removal('Função: Remoção', ['destroy', 'exile', 'return'], role: 'removal'),
  counter('Função: Anulação', ['counter target'], role: 'counter'),
  protect('Função: Proteção', [
    'protection',
    'hexproof',
    'indestructible',
  ], role: 'protect'),
  recursion('Função: Recursão', ['graveyard'], role: 'recursion'),
  evasion('Função: Evasão', [
    'flying',
    'shadow',
    'menace',
    'fear',
    'intimidate',
    'skulk',
    'horsemanship',
    'islandwalk',
    'swampwalk',
    'mountainwalk',
    'forestwalk',
    'plainswalk',
    "can't be blocked",
  ], role: 'evasion'),
  combatControl('Função: Controle de combate', [
    'tap',
    'goad',
    "can't attack",
    "can't block",
    "doesn't untap",
  ], role: 'combat_control'),
  pump('Função: Fortalecimento', [
    '+1/+1',
    'counter',
    'gets',
    'get',
    'exalted',
    'prowess',
    'megamorph',
  ], role: 'pump'),
  copy('Função: Cópia e duplicação', [
    'copy',
    'copies',
    'additional time',
    'triggers twice',
  ], role: 'copy'),
  opponentAccess('Função: Acesso a cartas adversárias', [
    'you may cast',
    'you may play',
    'you can cast',
    'you can play',
    'cast it',
    'play it',
    'cast that card',
    'play that card',
  ], role: 'opponent_access'),
  selection('Função: Seleção de cartas', [
    'scry',
    'surveil',
    'look at the top',
    'reveal the top',
  ], role: 'selection'),
  win('Função: Vitória / finalização', ['you win the game'], role: 'win');

  const MesaImprovementCue(this.label, this.terms, {this.role});
  final String label;
  final List<String> terms;
  final String? role;
}

class MesaImprovementCard {
  const MesaImprovementCard(this.card, this.usdCents);
  final MesaCardArt card;
  // Scryfall nonfoil price of the returned printing; never a BRL price.
  final int? usdCents;
}

class MesaImprovementPage {
  MesaImprovementPage(List<MesaImprovementCard> cards, this.hasMore)
    : cards = List.unmodifiable(cards);
  final List<MesaImprovementCard> cards;
  final bool hasMore;
}

/// Do not infer zero from an unavailable price.
int? parseScryfallUsdCents(Object? value) {
  if (value is! String || value.length > 16) return null;
  final match = RegExp(r'^(\d{1,9})(?:\.(\d{1,2}))?$').firstMatch(value);
  if (match == null || match.end != value.length) return null;
  final cents = (match.group(2) ?? '').padRight(2, '0');
  return int.parse(match.group(1)!) * 100 + int.parse(cents);
}

enum CommanderCatalogSection { staples, gameChangers, banned }

class MesaArtSearch {
  MesaArtSearch({
    Future<http.Response> Function(Uri, Map<String, String>)? get,
    DateTime Function()? now,
    Future<void> Function(Duration)? delay,
  }) : _get = get ?? _fetch,
       _now = now ?? DateTime.now,
       _delay = delay ?? ((duration) => Future<void>.delayed(duration));

  final Future<http.Response> Function(Uri, Map<String, String>) _get;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;
  static const _searchInterval = Duration(milliseconds: 550);
  final _cache = <String, ({DateTime at, List<MesaCardArt> cards})>{};
  final _printingsPageCache =
      <String, ({DateTime at, List<MesaCardArt> cards, bool hasMore})>{};
  final _commanderCatalogCache =
      <
        String,
        ({DateTime at, List<MesaCardArt> cards, bool hasMore, int? totalCards})
      >{};
  Future<List<MesaCardArt>>? _pending;
  bool _improvementPending = false;
  final _improvementCache =
      <String, ({DateTime at, MesaImprovementPage page})>{};
  String? _pendingKey;
  DateTime? _nextRequest;
  final _suggestionCache = <String, ({DateTime at, List<String> names})>{};
  final _suggesting = <String, Future<List<String>>>{};
  final _localizedNames = <String, ({String printed, String canonical})>{};
  final _ambiguousNames = <String>{};

  void _rememberLocalizedName(String printed, String canonical) {
    final key = printed.toLowerCase();
    if (key == canonical.toLowerCase() || _ambiguousNames.contains(key)) return;
    final previous = _localizedNames[key];
    if (previous != null && previous.canonical != canonical) {
      _localizedNames.remove(key);
      if (_ambiguousNames.length < 128) _ambiguousNames.add(key);
      return;
    }
    _localizedNames[key] = (printed: printed, canonical: canonical);
    if (_localizedNames.length > 128) {
      _localizedNames.remove(_localizedNames.keys.first);
    }
  }

  List<String>? cachedCardSuggestions(String text) {
    final key = text.trim().toLowerCase();
    if (key.runes.length < 3) return null;
    final local = _localizedNames.entries
        .where((entry) => entry.key.startsWith(key))
        .map((entry) => entry.value.printed)
        .take(5)
        .toList();
    if (local.isNotEmpty) return local;
    final hit = _suggestionCache.remove(key);
    if (hit == null ||
        _now().difference(hit.at) >= const Duration(minutes: 20)) {
      return null;
    }
    _suggestionCache[key] = hit;
    return hit.names;
  }

  Future<List<String>> suggestCardNames(
    String text, {
    bool Function()? stillCurrent,
  }) async {
    final name = text.trim();
    if (name.runes.length < 3 ||
        name.runes.length > 80 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
      return const [];
    }
    final key = name.toLowerCase();
    final now = _now();
    if (cachedCardSuggestions(text) case final names?) return names;
    if (_suggesting.isNotEmpty && !_suggesting.containsKey(key)) {
      try {
        await _suggesting.values.first;
      } catch (_) {
        // An unavailable autocomplete request does not block the next query.
      }
      if (stillCurrent?.call() == false) return const [];
      return suggestCardNames(text, stillCurrent: stillCurrent);
    }
    final pending = _suggesting[key];
    if (pending != null) {
      try {
        return await pending;
      } catch (_) {
        return const [];
      }
    }
    if (_pending != null ||
        _improvementPending ||
        (_nextRequest?.difference(now) ?? Duration.zero) > _searchInterval) {
      return const [];
    }
    final future = _autocomplete(name, stillCurrent: stillCurrent);
    _suggesting[key] = future;
    try {
      final names = await future;
      if (stillCurrent?.call() == false) return const [];
      _suggestionCache[key] = (at: _now(), names: names);
      if (_suggestionCache.length > 16) {
        _suggestionCache.remove(_suggestionCache.keys.first);
      }
      return names;
    } catch (_) {
      return const [];
    } finally {
      _suggesting.remove(key);
    }
  }

  Uri _portugueseSearch(
    String name, {
    bool catalog = true,
  }) => Uri.https('api.scryfall.com', '/cards/search', {
    'q': '"$name" lang:pt${catalog ? '' : ' (is:commander OR t:planeswalker)'}',
    'unique': 'cards',
    'include_multilingual': 'true',
  });

  Future<List<String>> _autocomplete(
    String name, {
    bool Function()? stillCurrent,
  }) async {
    final deadline = _nextRequest;
    final delay = deadline?.difference(_now()) ?? Duration.zero;
    if (delay > _searchInterval) return const [];
    if (delay > Duration.zero) {
      await _delay(delay);
      if (stillCurrent?.call() == false ||
          _pending != null ||
          _improvementPending ||
          (_nextRequest != deadline &&
              (_nextRequest?.isAfter(_now()) ?? false))) {
        return const [];
      }
    }
    _nextRequest = _now().add(_searchInterval);
    final uri = Uri.https('api.scryfall.com', '/cards/autocomplete', {
      'q': name,
    });
    final response = await _get(uri, const {
      'User-Agent':
          'Miaugic/0.1 (Magic life counter; github.com/claralimasilva/miaugic)',
      'Accept': 'application/json;q=0.9,*/*;q=0.8',
    }).timeout(const Duration(seconds: 5));
    if (response.statusCode == 429) {
      final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
      _nextRequest = _now().add(Duration(seconds: math.max(60, wait)));
      throw const MesaArtSearchProblem('Scryfall pediu uma pausa.');
    }
    if (response.statusCode != 200 || response.bodyBytes.length > 96 * 1024) {
      throw const MesaArtSearchProblem('Sugestões indisponíveis.');
    }
    final result = jsonDecode(utf8.decode(response.bodyBytes));
    if (result case {'object': 'catalog', 'data': final List values}) {
      final english = List<String>.unmodifiable(
        values
            .whereType<String>()
            .map((name) => name.trim())
            .where((name) => name.isNotEmpty && name.length <= 120)
            .toSet()
            .take(5),
      );
      final key = name.toLowerCase();
      if ((name.runes.length < 4 && english.isNotEmpty) ||
          english.any((match) => match.toLowerCase().startsWith(key)) ||
          name.contains(RegExp(r'["\\]')) ||
          stillCurrent?.call() == false) {
        return english;
      }
      // Autocomplete may miss Portuguese names. The official search API
      // supports a quoted name in a specified printed language.
      await _delay(_searchInterval);
      if (stillCurrent?.call() == false ||
          _pending != null ||
          _improvementPending ||
          (_nextRequest?.isAfter(_now()) ?? false)) {
        return english;
      }
      try {
        _nextRequest = _now().add(_searchInterval);
        final portuguese = await _search(
          _portugueseSearch(name),
          exactName: name,
          requiredLanguage: 'pt',
          timeout: const Duration(seconds: 5),
        );
        final translated = <String, String>{
          for (final card in portuguese)
            if (card.name.toLowerCase().contains(key))
              card.catalogName: card.name,
        };
        if (translated.isNotEmpty && stillCurrent?.call() != false) {
          // A confirmed exact Portuguese spelling outranks unrelated
          // English autocomplete guesses. Keep other relevant translations
          // as choices, rather than silently selecting one.
          final hasExact = translated.values.any(
            (printed) => printed.toLowerCase() == key,
          );
          return List<String>.unmodifiable(
            {...translated.values, if (!hasExact) ...english}.take(5),
          );
        }
      } catch (_) {
        // Preserve normal suggestions if the localized catalog is unavailable.
      }
      return english;
    }
    throw const MesaArtSearchProblem('Sugestões inválidas.');
  }

  static Future<http.Response> _fetch(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final client = http.Client();
    try {
      final response = await client
          .send(
            http.Request('GET', uri)
              ..followRedirects = false
              ..headers.addAll(headers),
          )
          .timeout(const Duration(seconds: 8));
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 8),
      )) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) {
          throw const MesaArtSearchProblem(
            'Resposta do catálogo muito grande.',
          );
        }
        bytes.addAll(chunk);
      }
      return http.Response.bytes(
        bytes,
        response.statusCode,
        headers: response.headers,
      );
    } finally {
      client.close();
    }
  }

  Future<List<MesaCardArt>> printings(MesaCardArt card) {
    final id = card.oracleId;
    if (id == null) {
      throw const MesaArtSearchProblem('Identidade da carta não confirmada.');
    }
    return search(card.catalogName, catalog: true, printingOracleId: id);
  }

  /// Fetches a single additional page of printings for the exact same
  /// oracle_id through the fixed Scryfall host. Never follows next_page URLs.
  Future<({List<MesaCardArt> cards, bool hasMore})> printingsPage(
    MesaCardArt card, {
    int page = 1,
  }) async {
    final id = card.oracleId;
    if (id == null || _catalogUuid(id) != id) {
      throw const MesaArtSearchProblem('Identidade da carta não confirmada.');
    }
    if (page < 1 || page > 20) {
      return const (cards: <MesaCardArt>[], hasMore: false);
    }
    if (_pending != null || _improvementPending) {
      throw const MesaArtSearchProblem('Já há uma busca em andamento.');
    }
    final name = card.catalogName
        .trim()
        .replaceAll(RegExp(r'[\x00-\x1f"\\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (name.runes.length < 2 || name.runes.length > 80) {
      throw const MesaArtSearchProblem('Identidade da carta não confirmada.');
    }
    final key = 'printings:$id:$page:${name.toLowerCase()}';
    final now = _now();
    final cached = _printingsPageCache.remove(key);
    if (cached != null &&
        now.difference(cached.at).abs() < const Duration(minutes: 20)) {
      _printingsPageCache[key] = cached;
      return (cards: cached.cards, hasMore: cached.hasMore);
    }
    final waitUntil = _nextRequest;
    final initialWait = waitUntil?.difference(_now()) ?? Duration.zero;
    if (initialWait > const Duration(seconds: 2)) {
      throw const MesaArtSearchProblem('Aguarde antes de buscar novamente.');
    }
    if (initialWait > Duration.zero) {
      await _delay(initialWait);
      if (_nextRequest != waitUntil &&
          (_nextRequest?.isAfter(_now()) ?? false)) {
        throw const MesaArtSearchProblem('Aguarde antes de buscar novamente.');
      }
    }
    final uri = Uri.https('api.scryfall.com', '/cards/search', {
      'q': '!"$name" unique:prints game:paper',
      'unique': 'prints',
      'order': 'released',
      'dir': 'desc',
      'page': '$page',
    });
    _nextRequest = _now().add(_searchInterval);
    final response = await _get(uri, const {
      'User-Agent': 'Miaugic/1.0 (https://github.com/claralimasilva/miaugic)',
      'Accept': 'application/json;q=0.9,*/*;q=0.8',
    }).timeout(const Duration(seconds: 12));
    if (response.statusCode == 429) {
      final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
      _nextRequest = _now().add(Duration(seconds: math.max(60, wait)));
      throw const MesaArtSearchProblem(
        'Scryfall pediu uma pausa. Tente mais tarde.',
      );
    }
    if (response.statusCode == 404) {
      return const (cards: <MesaCardArt>[], hasMore: false);
    }
    if (response.statusCode != 200) {
      throw const MesaArtSearchProblem(
        'Não foi possível consultar o Scryfall.',
      );
    }
    if (response.bodyBytes.length > 2 * 1024 * 1024) {
      throw const MesaArtSearchProblem('Resposta do catálogo muito grande.');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map ||
        decoded['object'] != 'list' ||
        decoded['data'] is! List) {
      throw const MesaArtSearchProblem('Resposta inválida do Scryfall.');
    }
    final hasMore = decoded['has_more'] == true && page < 20;
    final rows = decoded['data'] as List;
    final cards = <MesaCardArt>[];
    final seen = <Uri>{};
    for (final row in rows) {
      if (row is! Map || row['scryfall_uri'] is! String) continue;
      if (_catalogUuid(row['oracle_id']) != id) continue;
      final uris = row['image_uris'];
      final faces = row['card_faces'];
      final face = faces is List && faces.isNotEmpty && faces.first is Map
          ? faces.first as Map
          : null;
      final images = uris is Map
          ? uris
          : (face != null && face['image_uris'] is Map
                ? face['image_uris'] as Map
                : null);
      if (images == null) continue;
      final art = MesaCardArt.fromJson({
        'name': row['printed_name'] ?? row['name'],
        'artist': row['artist'] ?? '',
        'image': images['art_crop'] ?? images['normal'] ?? images['small'],
        'cardPreview': images['normal'] ?? images['large'],
        'cardThumbnail': images['small'],
        'source': row['scryfall_uri'],
        'catalogName': row['name'],
        'editionName': row['set_name'],
        'oracleId': row['oracle_id'],
        'typeLine': row['type_line'],
        'analysisMetadata': row,
        'tokenReferences': CardTokenReference.catalogJson(row),
      });
      if (art != null && seen.add(art.source)) cards.add(art);
    }
    final result = List<MesaCardArt>.unmodifiable(cards);
    _printingsPageCache[key] = (at: _now(), cards: result, hasMore: hasMore);
    if (_printingsPageCache.length > 12) {
      _printingsPageCache.remove(_printingsPageCache.keys.first);
    }
    return (cards: result, hasMore: hasMore);
  }

  static const _allowedColors = {'W', 'U', 'B', 'R', 'G', 'C'};
  static const _allowedTypes = {
    'creature',
    'instant',
    'sorcery',
    'artifact',
    'enchantment',
    'planeswalker',
    'land',
  };

  /// Queries Commander Staples (ordered by EDHREC popularity), Game Changers,
  /// or Banned cards from the fixed Scryfall host with 20-minute caching.
  Future<({List<MesaCardArt> cards, bool hasMore, int? totalCards})>
  commanderCatalog(
    CommanderCatalogSection section, {
    int page = 1,
    String? colorFilter,
    String? typeFilter,
    String? query,
  }) async {
    if (page < 1 || page > 20) {
      return const (cards: <MesaCardArt>[], hasMore: false, totalCards: null);
    }
    if (_pending != null || _improvementPending) {
      throw const MesaArtSearchProblem('Já há uma busca em andamento.');
    }
    final color = colorFilter != null && _allowedColors.contains(colorFilter)
        ? colorFilter
        : null;
    final type = typeFilter != null && _allowedTypes.contains(typeFilter)
        ? typeFilter
        : null;
    final cleanQuery = (query ?? '')
        .trim()
        .replaceAll(RegExp(r'[\x00-\x1f"\\:]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleanQuery.runes.length > 80) {
      throw const MesaArtSearchProblem('Busca muito longa.');
    }
    final key =
        '${section.name}:$page:${color ?? ''}:${type ?? ''}:${cleanQuery.toLowerCase()}';
    final now = _now();
    final cached = _commanderCatalogCache.remove(key);
    if (cached != null &&
        now.difference(cached.at).abs() < const Duration(minutes: 20)) {
      _commanderCatalogCache[key] = cached;
      return (
        cards: cached.cards,
        hasMore: cached.hasMore,
        totalCards: cached.totalCards,
      );
    }
    final waitUntil = _nextRequest;
    final initialWait = waitUntil?.difference(_now()) ?? Duration.zero;
    if (initialWait > const Duration(seconds: 2)) {
      throw const MesaArtSearchProblem('Aguarde antes de buscar novamente.');
    }
    if (initialWait > Duration.zero) {
      await _delay(initialWait);
      if (_nextRequest != waitUntil &&
          (_nextRequest?.isAfter(_now()) ?? false)) {
        throw const MesaArtSearchProblem('Aguarde antes de buscar novamente.');
      }
    }
    final baseQuery = switch (section) {
      CommanderCatalogSection.staples => 'legal:commander game:paper',
      CommanderCatalogSection.gameChangers => 'is:gamechanger game:paper',
      CommanderCatalogSection.banned => 'banned:commander game:paper',
    };
    final parts = <String>[
      baseQuery,
      if (color != null) 'id:$color',
      if (type != null) 't:$type',
      if (cleanQuery.isNotEmpty) cleanQuery,
    ];
    final uri = Uri.https('api.scryfall.com', '/cards/search', {
      'q': parts.join(' '),
      'order': section == CommanderCatalogSection.banned ? 'name' : 'edhrec',
      'page': '$page',
    });
    _nextRequest = _now().add(_searchInterval);
    final response = await _get(uri, const {
      'User-Agent': 'Miaugic/1.0 (https://github.com/claralimasilva/miaugic)',
      'Accept': 'application/json;q=0.9,*/*;q=0.8',
    }).timeout(const Duration(seconds: 12));
    if (response.statusCode == 429) {
      final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
      _nextRequest = _now().add(Duration(seconds: math.max(60, wait)));
      throw const MesaArtSearchProblem(
        'Scryfall pediu uma pausa. Tente mais tarde.',
      );
    }
    if (response.statusCode == 404) {
      return const (cards: <MesaCardArt>[], hasMore: false, totalCards: 0);
    }
    if (response.statusCode != 200) {
      throw const MesaArtSearchProblem(
        'Não foi possível consultar o Scryfall.',
      );
    }
    if (response.bodyBytes.length > 2 * 1024 * 1024) {
      throw const MesaArtSearchProblem('Resposta do catálogo muito grande.');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map ||
        decoded['object'] != 'list' ||
        decoded['data'] is! List) {
      throw const MesaArtSearchProblem('Resposta inválida do Scryfall.');
    }
    final hasMore = decoded['has_more'] == true && page < 20;
    final totalCards = decoded['total_cards'] is int
        ? decoded['total_cards'] as int
        : null;
    final rows = decoded['data'] as List;
    final cards = <MesaCardArt>[];
    final seen = <Uri>{};
    for (final row in rows) {
      if (row is! Map || row['scryfall_uri'] is! String) continue;
      final uris = row['image_uris'];
      final faces = row['card_faces'];
      final face = faces is List && faces.isNotEmpty && faces.first is Map
          ? faces.first as Map
          : null;
      final images = uris is Map
          ? uris
          : (face != null && face['image_uris'] is Map
                ? face['image_uris'] as Map
                : null);
      if (images == null) continue;
      final art = MesaCardArt.fromJson({
        'name': row['printed_name'] ?? row['name'],
        'artist': row['artist'] ?? '',
        'image': images['art_crop'] ?? images['normal'] ?? images['small'],
        'cardPreview': images['normal'] ?? images['large'],
        'cardThumbnail': images['small'],
        'source': row['scryfall_uri'],
        'catalogName': row['name'],
        'editionName': row['set_name'],
        'oracleId': row['oracle_id'],
        'typeLine': row['type_line'],
        'analysisMetadata': row,
        'oracleMetadata': row,
        'tokenReferences': CardTokenReference.catalogJson(row),
      });
      if (art != null && seen.add(art.source)) cards.add(art);
    }
    final result = List<MesaCardArt>.unmodifiable(cards);
    _commanderCatalogCache[key] = (
      at: _now(),
      cards: result,
      hasMore: hasMore,
      totalCards: totalCards,
    );
    if (_commanderCatalogCache.length > 16) {
      _commanderCatalogCache.remove(_commanderCatalogCache.keys.first);
    }
    return (cards: result, hasMore: hasMore, totalCards: totalCards);
  }

  Future<List<MesaCardArt>> search(
    String text, {
    bool catalog = false,
    bool includeOracleText = false,
    String? printingOracleId,
  }) async {
    if (printingOracleId != null &&
        (!catalog || _catalogUuid(printingOracleId) != printingOracleId)) {
      throw const MesaArtSearchProblem('Identidade da carta não confirmada.');
    }
    final name = text
        .trim()
        .replaceAll(RegExp(r'[\x00-\x1f"\\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (name.runes.length < 2 || name.runes.length > 80) {
      throw const MesaArtSearchProblem('Digite de 2 a 80 caracteres do nome.');
    }
    final retainOracle =
        printingOracleId == null && catalog && includeOracleText;
    final scope = printingOracleId != null
        ? 'printings:$printingOracleId'
        : (retainOracle ? 'catalog-oracle' : (catalog ? 'catalog' : 'art'));
    final key = '$scope:${name.toLowerCase()}';
    final now = _now();
    final cached = _cache.remove(key);
    if (cached != null &&
        now.difference(cached.at).abs() < const Duration(minutes: 20)) {
      _cache[key] = cached;
      return cached.cards;
    }
    if (_improvementPending) {
      throw const MesaArtSearchProblem('Já há uma busca em andamento.');
    }
    final pending = _pending;
    if (pending != null) {
      if (_pendingKey == key) return pending;
      throw const MesaArtSearchProblem('Já há uma busca em andamento.');
    }
    // Reserve this manual operation while waiting for an in-flight suggestion.
    // Its response can set a longer Retry-After; never use a stale deadline.
    final suggestion = _suggesting.values.firstOrNull;
    final future = () async {
      if (suggestion != null) {
        try {
          await suggestion;
        } catch (_) {
          // The suggestion's cooldown (including 429) is checked below.
        }
      }
      final requestNow = _now();
      final waitUntil = _nextRequest;
      final initialWait = waitUntil != null && requestNow.isBefore(waitUntil)
          ? waitUntil.difference(requestNow)
          : Duration.zero;
      if (initialWait > _searchInterval) {
        final wait = math.max(1, (initialWait.inMilliseconds / 1000).ceil());
        throw MesaArtSearchProblem(
          'Aguarde $wait s antes de buscar novamente.',
        );
      }

      final catalogName = catalog
          ? _localizedNames[name.toLowerCase()]?.canonical ?? name
          : name;
      final safeName = catalogName.replaceAll(RegExp(r'["\\]'), ' ');
      final uri = Uri.https('api.scryfall.com', '/cards/search', {
        'q': catalog
            ? 'name:"$safeName" (lang:pt OR lang:en)'
            : 'name:"$name" (is:commander OR t:planeswalker) lang:any',
        'unique': printingOracleId == null ? 'cards' : 'prints',
        if (catalog) 'include_multilingual': 'true',
      });
      // A clicked Portuguese suggestion may follow a recent search. Wait only
      // for the normal short interval, not a server Retry-After.
      if (initialWait > Duration.zero) {
        await _delay(initialWait);
        if (_nextRequest != waitUntil &&
            (_nextRequest?.isAfter(_now()) ?? false)) {
          throw const MesaArtSearchProblem(
            'Aguarde antes de buscar novamente.',
          );
        }
      }
      _nextRequest = _now().add(_searchInterval);
      final first = await _search(
        uri,
        exactName: catalog ? name : null,
        retainOracle: retainOracle,
        printingOracleId: printingOracleId,
      );
      if (printingOracleId != null || first.isNotEmpty) return first;

      // One bounded Portuguese lookup, including multilingual printings.
      // Never send another request after a rate limit or network error.
      await _delay(_searchInterval);
      if (_nextRequest?.isAfter(_now()) ?? false) return first;
      _nextRequest = _now().add(_searchInterval);
      final translated = await _search(
        _portugueseSearch(name, catalog: catalog),
        exactName: catalog ? name : null,
        retainOracle: retainOracle,
        requiredLanguage: 'pt',
      );
      if (translated.isNotEmpty || !catalog) return translated;

      // A fuzzy named match is a manual search candidate, not an import
      // confirmation or a printing match. It is never auto-added.
      await _delay(_searchInterval);
      if (_nextRequest?.isAfter(_now()) ?? false) return translated;
      _nextRequest = _now().add(_searchInterval);
      return _search(
        Uri.https('api.scryfall.com', '/cards/named', {'fuzzy': name}),
        exactName: name,
        retainOracle: retainOracle,
        namedCandidate: true,
      );
    }();
    _pending = future;
    _pendingKey = key;
    try {
      final cards = await future;
      _cache[key] = (at: _now(), cards: cards);
      if (_cache.length > 12) _cache.remove(_cache.keys.first);
      return cards;
    } finally {
      _pending = null;
      _pendingKey = null;
    }
  }

  /// A bounded, on-demand suggestion using the same Scryfall search and
  /// throttle as ordinary card lookup. Similarity is approximate, not legality.
  Future<List<MesaCardArt>> similarCards(
    MesaCardArt source, {
    List<String>? commanderColors,
  }) async {
    const types = [
      'creature',
      'planeswalker',
      'instant',
      'sorcery',
      'enchantment',
      'artifact',
      'land',
      'battle',
    ];
    const symbols = ['W', 'U', 'B', 'R', 'G'];
    final identity = commanderColors ?? source.analysisMetadata?.colorIdentity;
    final oracle = source.oracleId;
    final front =
        source.typeLine
            ?.split('//')
            .first
            .split(RegExp(r'\s+[—–-]\s+'))
            .first
            .toLowerCase()
            .split(RegExp(r'\s+')) ??
        const <String>[];
    final type = types.where(front.contains).firstOrNull;
    if (oracle == null ||
        identity == null ||
        type == null ||
        identity.any((color) => !symbols.contains(color)) ||
        identity.toSet().length != identity.length) {
      throw const MesaArtSearchProblem(
        'Dados insuficientes para buscar cartas parecidas.',
      );
    }
    final colors = symbols.where(identity.contains).join().toLowerCase();
    final key = 'similar:$oracle:$type:$colors';
    final now = _now();
    final cached = _cache.remove(key);
    if (cached != null &&
        now.difference(cached.at).abs() < const Duration(minutes: 20)) {
      _cache[key] = cached;
      return cached.cards;
    }
    if (_pending != null || _improvementPending || _suggesting.isNotEmpty) {
      throw const MesaArtSearchProblem('Já há uma busca em andamento.');
    }
    if (_nextRequest?.isAfter(now) ?? false) {
      throw const MesaArtSearchProblem('Aguarde antes de buscar novamente.');
    }
    final query =
        'id<=${colors.isEmpty ? 'c' : colors} t:$type legal:commander game:paper -is:funny lang:en';
    final uri = Uri.https('api.scryfall.com', '/cards/search', {
      'q': query,
      'unique': 'cards',
      'order': 'edhrec',
    });
    _nextRequest = now.add(_searchInterval);
    Set<String> words(MesaCardArt card) {
      final meta = card.oracleMetadata;
      final text = [meta?.text ?? '', ...?meta?.faces].join(' ').toLowerCase();
      return RegExp(r'\b[a-z]{4,}\b')
          .allMatches(text)
          .map((m) => m.group(0)!)
          .toSet();
    }

    final sourceWords = words(source);
    double score(MesaCardArt card) {
      final overlap = words(card).intersection(sourceWords).length;
      final left = source.analysisMetadata?.manaValue;
      final right = card.analysisMetadata?.manaValue;
      return overlap.toDouble() +
          (left == null || right == null
              ? 0.0
              : math.max(0.0, 5 - (left - right).abs()));
    }

    final future = () async {
      final rows = await _search(
        uri,
        exactName: source.catalogName,
        retainOracle: true,
      );
      final seen = <String>{oracle};
      final valid =
          rows.where((row) {
            final id = row.oracleId;
            final candidateColors = row.analysisMetadata?.colorIdentity;
            final types =
                row.typeLine
                    ?.split('//')
                    .first
                    .toLowerCase()
                    .split(RegExp(r'\s+')) ??
                const <String>[];
            return id != null &&
                candidateColors != null &&
                candidateColors.every(identity.contains) &&
                types.contains(type) &&
                seen.add(id);
          }).toList()..sort((a, b) {
            final compare = score(b).compareTo(score(a));
            return compare == 0
                ? a.catalogName.compareTo(b.catalogName)
                : compare;
          });
      return List<MesaCardArt>.unmodifiable(valid.take(6));
    }();
    _pending = future;
    _pendingKey = key;
    try {
      final result = await future;
      _cache[key] = (at: _now(), cards: result);
      if (_cache.length > 12) _cache.remove(_cache.keys.first);
      return result;
    } finally {
      _pending = null;
      _pendingKey = null;
    }
  }

  /// One manual page through the same fixed API host and request gate.
  /// Never follow next_page URLs received from the catalog.
  Future<MesaImprovementPage> improvementPage({
    required List<String> commanderColors,
    MesaImprovementCue? cue,
    List<MesaImprovementCue>? cues,
    required int page,
    bool refresh = false,
  }) async {
    const symbols = ['W', 'U', 'B', 'R', 'G'];
    if ((cue == null) == (cues == null)) {
      throw const MesaArtSearchProblem('Filtro de melhorias inválido.');
    }
    final selected = cues ?? [cue!];
    if (selected.isEmpty ||
        selected.length > MesaImprovementCue.values.length ||
        selected.toSet().length != selected.length ||
        commanderColors.any((color) => !symbols.contains(color)) ||
        commanderColors.toSet().length != commanderColors.length ||
        page < 1 ||
        page > 500) {
      throw const MesaArtSearchProblem('Filtro de melhorias inválido.');
    }
    final colors = symbols.where(commanderColors.contains).join();
    final identity = colors.isEmpty ? 'c' : colors.toLowerCase();
    final names = selected.map((item) => item.name).toList()..sort();
    final key = '$identity:${names.join('+')}:$page';
    final now = _now();
    final cached = _improvementCache.remove(key);
    if (!refresh &&
        cached != null &&
        now.difference(cached.at).abs() < const Duration(minutes: 20)) {
      _improvementCache[key] = cached;
      return cached.page;
    }
    if (_pending != null || _improvementPending || _suggesting.isNotEmpty) {
      throw const MesaArtSearchProblem('Já há uma busca em andamento.');
    }
    if (_nextRequest?.isAfter(now) ?? false) {
      throw const MesaArtSearchProblem('Aguarde antes de buscar novamente.');
    }
    final allowedTerms = {for (final item in selected) ...item.terms}.toList()
      ..sort();
    final terms = allowedTerms.map((term) => 'fo:"$term"').join(' OR ');
    final uri = Uri.https('api.scryfall.com', '/cards/search', {
      'q': 'commander:$identity legal:edh lang:en ($terms) order:edhrec',
      'unique': 'cards',
      'page': '$page',
    });
    _improvementPending = true;
    _nextRequest = now.add(_searchInterval);
    try {
      final response = await _get(uri, const {
        'User-Agent': 'Miaugic/0.1 (Magic life counter; github.com/claralimasilva/miaugic)',
        'Accept': 'application/json;q=0.9,*/*;q=0.8',
      }).timeout(const Duration(seconds: 12));
      if (response.statusCode == 429) {
        final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
        _nextRequest = _now().add(Duration(seconds: math.max(60, wait)));
        throw const MesaArtSearchProblem(
          'Scryfall pediu uma pausa. Tente mais tarde.',
        );
      }
      if (response.statusCode == 404) return MesaImprovementPage([], false);
      if (response.statusCode != 200 ||
          response.bodyBytes.length > 2 * 1024 * 1024) {
        throw const MesaArtSearchProblem(
          'Não foi possível consultar o Scryfall.',
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded case {
        'object': 'list',
        'data': final List rows,
        'has_more': final bool hasMore,
      }) {
        if (rows.length > 250) {
          throw const MesaArtSearchProblem('Página do catálogo inválida.');
        }
        final cards = <MesaImprovementCard>[];
        final seen = <String>{};
        for (final row in rows) {
          if (row is! Map ||
              row['legalities'] is! Map ||
              (row['legalities'] as Map)['commander'] != 'legal' ||
              row['games'] is! List ||
              !(row['games'] as List).contains('paper')) {
            continue;
          }
          final stats = CardAnalysisMetadata.fromJson(row);
          final rowColors = stats?.colorIdentity;
          final oracle = _catalogUuid(row['oracle_id']);
          if (oracle == null ||
              rowColors == null ||
              !rowColors.every(commanderColors.contains) ||
              seen.contains(oracle)) {
            continue;
          }
          final faces = row['card_faces'];
          final parts = row['image_uris'] is Map
              ? <Object?>[row]
              : faces is List
              ? faces
              : const [];
          for (final part in parts) {
            if (part is! Map || part['image_uris'] is! Map) continue;
            final images = part['image_uris'] as Map;
            final card = MesaCardArt.fromJson({
              'name': row['name'],
              'catalogName': row['name'],
              'artist': part['artist'] ?? row['artist'],
              'source': row['scryfall_uri'],
              'image': images['art_crop'],
              'cardThumbnail': images['small'],
              'cardPreview': images['normal'],
              'editionName': row['set_name'],
              'oracleId': oracle,
              'typeLine': row['type_line'],
              'oracleMetadata': row,
              'analysisMetadata': row,
              'commanderFacts': CardCommanderFacts.fromCatalog(row)?.toJson(),
              'tokenReferences': CardTokenReference.catalogJson(row),
            });
            if (card == null) continue;
            final prices = row['prices'];
            cards.add(
              MesaImprovementCard(
                card,
                parseScryfallUsdCents(prices is Map ? prices['usd'] : null),
              ),
            );
            seen.add(oracle);
            break;
          }
        }
        final result = MesaImprovementPage(cards, hasMore && page < 500);
        _improvementCache[key] = (at: _now(), page: result);
        if (_improvementCache.length > 12) {
          _improvementCache.remove(_improvementCache.keys.first);
        }
        return result;
      }
      throw const MesaArtSearchProblem('Resposta inválida do Scryfall.');
    } finally {
      _improvementPending = false;
    }
  }

  Future<List<MesaCardArt>> _search(
    Uri uri, {
    String? exactName,
    bool retainOracle = false,
    String? printingOracleId,
    String? requiredLanguage,
    bool namedCandidate = false,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final response = await _get(uri, const {
      'User-Agent':
          'Miaugic/0.1 (Magic life counter; github.com/claralimasilva/miaugic)',
      'Accept': 'application/json;q=0.9,*/*;q=0.8',
    }).timeout(timeout);
    if (response.statusCode == 429) {
      final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
      _nextRequest = _now().add(Duration(seconds: math.max(60, wait)));
      throw const MesaArtSearchProblem(
        'Scryfall pediu uma pausa. Tente mais tarde.',
      );
    }
    if (response.statusCode == 404) return const [];
    if (response.statusCode != 200) {
      throw const MesaArtSearchProblem(
        'Não foi possível consultar o Scryfall.',
      );
    }
    if (response.bodyBytes.length > 2 * 1024 * 1024) {
      throw const MesaArtSearchProblem('Resposta do catálogo muito grande.');
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes));
    final List rows;
    if (json is Map &&
        !namedCandidate &&
        json['object'] == 'list' &&
        json['data'] is List) {
      rows = json['data'] as List;
    } else if (json is Map &&
        namedCandidate &&
        json['object'] == 'card' &&
        _catalogUuid(json['oracle_id']) != null) {
      rows = [json];
    } else {
      throw const MesaArtSearchProblem('Resposta inválida do Scryfall.');
    }

    final result = <MesaCardArt>[];
    final exact = <MesaCardArt>[];
    final editions = <Uri>{};
    final match = exactName?.toLowerCase();
    for (final row in rows) {
      if (row is! Map || row['scryfall_uri'] is! String) continue;
      if (requiredLanguage != null && row['lang'] != requiredLanguage) continue;
      if (printingOracleId != null &&
          _catalogUuid(row['oracle_id']) != printingOracleId) {
        continue;
      }
      final faces = row['card_faces'];
      final parts = row['image_uris'] is Map
          ? <Object?>[row]
          : faces is List
          ? faces
          : const [];
      for (final part in parts) {
        if (part is! Map || part['image_uris'] is! Map) continue;
        final art = MesaCardArt.fromJson({
          'name': row['lang'] == 'pt'
              ? part['printed_name'] ??
                    row['printed_name'] ??
                    part['name'] ??
                    row['name']
              : part['name'] ?? row['name'],
          'artist': part['artist'] ?? row['artist'],
          'image': (part['image_uris'] as Map)['art_crop'],
          if (exactName != null) ...{
            'cardThumbnail': (part['image_uris'] as Map)['small'],
            'cardPreview': (part['image_uris'] as Map)['normal'],
          },
          'source': row['scryfall_uri'],
          'catalogName': row['name'],
          if (exactName != null) 'editionName': row['set_name'],
          if (exactName != null) 'oracleId': row['oracle_id'],
          if (exactName != null) 'typeLine': row['type_line'],
          if (retainOracle) 'oracleMetadata': row,
          if (exactName != null) 'analysisMetadata': row,
          if (retainOracle)
            'commanderFacts': CardCommanderFacts.fromCatalog(row)?.toJson(),
          'tokenReferences': CardTokenReference.catalogJson(row),
        });
        if (art == null) continue;
        if (match != null && row['lang'] == 'pt') {
          _rememberLocalizedName(art.name, art.catalogName);
        }
        final limit = printingOracleId != null ? 175 : 8;
        if (match == null) {
          result.add(art);
          if (result.length == limit) return List.unmodifiable(result);
        } else if (editions.add(art.source)) {
          if (art.name.toLowerCase() == match ||
              art.catalogName.toLowerCase() == match) {
            exact.add(art);
          } else if (result.length < limit) {
            result.add(art);
          }
        }
      }
    }
    final limit = printingOracleId != null ? 175 : 8;
    return List.unmodifiable([...exact, ...result].take(limit));
  }
}

class MesaArtBackdrop extends StatelessWidget {
  const MesaArtBackdrop({
    super.key,
    required this.art,
    required this.builder,
    this.partner,
    this.extraDim = false,
  });

  final MesaCardArt art;
  final MesaCardArt? partner;
  final bool extraDim;
  final Widget Function(BuildContext, Widget?) builder;

  Widget _frame(
    MesaCardArt card,
    Widget Function(BuildContext, Widget?) render,
  ) => Image.network(
    card.image.toString(),
    fit: BoxFit.cover,
    cacheWidth: 640,
    excludeFromSemantics: true,
    errorBuilder: (context, _, _) => render(context, null),
    frameBuilder: (context, child, frame, synchronous) =>
        render(context, frame == null && !synchronous ? null : child),
  );

  @override
  Widget build(BuildContext context) {
    Widget render(BuildContext context, Widget? primary, Widget? secondary) =>
        builder(
          context,
          primary == null && secondary == null
              ? null
              : RepaintBoundary(
                  child: IgnorePointer(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (primary != null && secondary != null)
                          Row(
                            children: [
                              Expanded(child: SizedBox.expand(child: primary)),
                              Expanded(
                                child: SizedBox.expand(child: secondary),
                              ),
                            ],
                          )
                        else
                          primary ?? secondary!,
                        ColoredBox(
                          color: extraDim
                              ? const Color(0xea000000)
                              : const Color(0xb8000000),
                        ),
                      ],
                    ),
                  ),
                ),
        );
    final second = partner;
    return _frame(
      art,
      (context, primary) => second == null
          ? render(context, primary, null)
          : _frame(
              second,
              (context, secondary) => render(context, primary, secondary),
            ),
    );
  }
}

/// The drag is in the seat's own coordinates: RotatedBox above this
/// widget transforms both the finger movement and the animated panel.
class MesaArtSwipe extends StatefulWidget {
  const MesaArtSwipe({
    super.key,
    required this.child,
    required this.panel,
    required this.open,
    required this.onSwipe,
  });

  final Widget child, panel;
  final bool open;
  final VoidCallback onSwipe;

  @override
  State<MesaArtSwipe> createState() => _MesaArtSwipeState();
}

class _MesaArtSwipeState extends State<MesaArtSwipe>
    with SingleTickerProviderStateMixin {
  // The life card moves; the four commands are fixed underneath it.
  late final _slide = AnimationController(
    vsync: this,
    lowerBound: -1,
    upperBound: 1,
    value: widget.open ? -1 : 0,
    animationBehavior: AnimationBehavior.preserve,
  );
  double _travel = 1;
  double _distance = 0;
  double _origin = 0;
  double _openDirection = -1;
  bool _pointerCanceled = false;

  @override
  void didUpdateWidget(covariant MesaArtSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open != widget.open) {
      _snap(widget.open ? _openDirection : 0);
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  void _snap(double target) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _slide.value = target;
    } else {
      _slide.animateTo(
        target,
        duration: const Duration(milliseconds: 210),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _start(DragStartDetails details) {
    _pointerCanceled = false;
    _slide.stop();
    _distance = 0;
    _origin = _slide.value;
  }

  void _update(DragUpdateDetails details) {
    _distance += details.delta.dy;
    final value = widget.open
        ? _openDirection *
              math.max(0.0, _origin.abs() - _distance.abs() / _travel)
        : _origin + _distance / _travel;
    _slide.value = value.clamp(-1.0, 1.0).toDouble();
  }

  void _end(DragEndDetails details) {
    if (_pointerCanceled || _distance.abs() < 20) {
      _cancel();
      return;
    }
    if (!widget.open) {
      _openDirection = _distance < 0 ? -1.0 : 1.0;
    }
    widget.onSwipe();
  }

  void _cancel() => _snap(widget.open ? _openDirection : 0);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      _travel = math.max(1.0, bounds.maxHeight * .78);
      return Listener(
        onPointerCancel: (_) {
          _pointerCanceled = true;
          _cancel();
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onVerticalDragStart: _start,
          onVerticalDragUpdate: _update,
          onVerticalDragEnd: _end,
          onVerticalDragCancel: _cancel,
          child: AnimatedBuilder(
            animation: _slide,
            child: widget.child,
            builder: (context, lifeCard) {
              final offset = _slide.value;
              final moving = offset.abs() > .001;
              final panelReady = widget.open && offset.abs() > .97;
              return ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (moving || widget.open)
                      Align(
                        alignment: offset > 0
                            ? Alignment.topCenter
                            : Alignment.bottomCenter,
                        child: IgnorePointer(
                          ignoring: !panelReady,
                          child: ExcludeSemantics(
                            excluding: !panelReady,
                            child: SizedBox(
                              width: double.infinity,
                              height: _travel,
                              child: widget.panel,
                            ),
                          ),
                        ),
                      ),
                    IgnorePointer(
                      ignoring: moving || widget.open,
                      child: ExcludeSemantics(
                        excluding: widget.open,
                        child: Transform.translate(
                          offset: Offset(0, _travel * offset),
                          child: lifeCard,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
    },
  );
}

class MesaArtSheet extends StatefulWidget {
  const MesaArtSheet({
    super.key,
    required this.search,
    required this.seats,
    required this.selected,
    required this.onSelection,
    required this.partners,
    required this.partnerSeats,
    required this.onPartnerToggle,
    this.ligaPrice,
    this.initialSeat = 0,
    this.initialEditingPartner = false,
  });

  final MesaArtSearch search;
  final LigaPriceLookup? ligaPrice;
  final int seats, initialSeat;
  final bool initialEditingPartner;
  final Map<int, MesaCardArt> selected;
  final Map<int, MesaCardArt> partners;
  final Set<int> partnerSeats;
  final void Function(int, bool) onPartnerToggle;
  final void Function(int, bool, MesaCardArt?) onSelection;

  @override
  State<MesaArtSheet> createState() => _MesaArtSheetState();
}

class _MesaArtSheetState extends State<MesaArtSheet> {
  final _query = TextEditingController();
  late final _selected = {...widget.selected};
  late final _partners = {...widget.partners};
  late final _partnerSeats = {
    ...widget.partnerSeats,
    if (widget.initialEditingPartner) widget.initialSeat,
  };
  late bool _editingPartner = widget.initialEditingPartner;
  late var _seat = widget.initialSeat;
  bool _busy = false, _didSearch = false;
  String? _error;
  List<MesaCardArt> _cards = const [];

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _didSearch = true;
      _cards = const [];
    });
    try {
      final cards = await widget.search.search(_query.text);
      if (mounted) setState(() => _cards = cards);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is MesaArtSearchProblem
              ? error.message
              : 'Sem acesso ao Scryfall. Confira a conexão e tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _apply(MesaCardArt? art) {
    final seat = _seat;
    widget.onSelection(seat, _editingPartner, art);
    final target = _editingPartner ? _partners : _selected;
    setState(() {
      if (art == null) {
        target.remove(seat);
      } else {
        target[seat] = art;
      }
    });
  }

  Future<void> _price(MesaCardArt card) => showDialog<void>(
    context: context,
    builder: (_) => LigaMagicDialog(
      displayName: card.name,
      catalogName: card.catalogName,
      printing: card.source,
      lookup: widget.ligaPrice,
      open: _open,
    ),
  );

  Future<void> _open(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Não foi possível abrir o link.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPartner = _partnerSeats.contains(_seat);
    final current = (_editingPartner ? _partners : _selected)[_seat];
    final insets = MediaQuery.viewInsetsOf(context);
    return FractionallySizedBox(
      heightFactor: .92,
      child: Padding(
        padding: EdgeInsets.only(bottom: insets.bottom),
        child: SafeArea(
          top: false,
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            children: [
              Text(
                'Arte dos jogadores',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (var seat = 0; seat < widget.seats; seat++)
                    ChoiceChip(
                      label: Text('Jogador ${seat + 1}'),
                      selected: _seat == seat,
                      onSelected: (_) => setState(() {
                        _seat = seat;
                        _editingPartner = false;
                      }),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Usar parceiro'),
                subtitle: const Text(
                  'Ativa uma segunda origem de dano de comandante.',
                ),
                value: hasPartner,
                onChanged: (active) {
                  widget.onPartnerToggle(_seat, active);
                  setState(() {
                    if (active) {
                      _partnerSeats.add(_seat);
                    } else {
                      _partnerSeats.remove(_seat);
                      _editingPartner = false;
                    }
                  });
                },
              ),
              if (hasPartner)
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      label: const Text('Principal'),
                      selected: !_editingPartner,
                      onSelected: (_) =>
                          setState(() => _editingPartner = false),
                    ),
                    ChoiceChip(
                      label: const Text('Parceiro'),
                      selected: _editingPartner,
                      onSelected: (_) => setState(() => _editingPartner = true),
                    ),
                  ],
                ),
              if (current != null) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(current.name),
                  subtitle: Text('Arte: ${current.artist} · Scryfall'),
                  trailing: IconButton(
                    tooltip: 'Remover arte',
                    onPressed: () => _apply(null),
                    icon: const Icon(Icons.delete_outline),
                  ),
                  onTap: () => unawaited(_open(current.source)),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('mesa-art-query'),
                controller: _query,
                maxLength: 80,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => unawaited(_search()),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'Nome da carta',
                  hintText: 'Krenko ou Jace',
                  helperText: 'A busca envia o nome digitado ao Scryfall.',
                  helperMaxLines: 2,
                  counterText: '',
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: _busy ? null : _search,
                  icon: const Icon(Icons.search),
                  label: const Text('Buscar carta'),
                ),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_error case final error?) Text(error),
              if (_didSearch && !_busy && _error == null && _cards.isEmpty)
                const Text(
                  'Nenhuma arte encontrada. Tente outro nome em português ou inglês.',
                ),
              for (final card in _cards)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(card.name),
                  subtitle: Text('Arte: ${card.artist} · Scryfall'),
                  trailing: IconButton(
                    tooltip: 'Preço na LigaMagic: ${card.name}',
                    onPressed: () => unawaited(_price(card)),
                    icon: const Icon(Icons.sell_outlined),
                  ),
                  onTap: () => _apply(card),
                ),
              const Divider(),
              const Text(mesaArtNotice),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => unawaited(
                    _open(
                      Uri.https(
                        'company.wizards.com',
                        '/en/legal/fancontentpolicy',
                      ),
                    ),
                  ),
                  child: const Text('Política de conteúdo de fãs'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
