import 'dart:collection';

import 'card_functional_roles.dart';
import 'deck_library.dart';

enum DeckAnalysisArea { main, commander, reserve }

enum DeckAnalysisColor {
  white,
  blue,
  black,
  red,
  green,
  colorless,
  multicolor,
  unknown,
}

const deckAnalysisColorLabels = {
  DeckAnalysisColor.white: 'Branco',
  DeckAnalysisColor.blue: 'Azul',
  DeckAnalysisColor.black: 'Preto',
  DeckAnalysisColor.red: 'Vermelho',
  DeckAnalysisColor.green: 'Verde',
  DeckAnalysisColor.colorless: 'Incolor',
  DeckAnalysisColor.multicolor: 'Multicolorida',
  DeckAnalysisColor.unknown: 'Indisponível',
};

const deckAnalysisAreaLabels = {
  DeckAnalysisArea.main: 'Principal',
  DeckAnalysisArea.commander: 'Comandante',
  DeckAnalysisArea.reserve: 'Reserva',
};

const deckAnalysisRoleLabels = {
  'ramp': 'Ramp',
  'draw': 'Compra de cartas',
  'counter': 'Anulação',
  'removal': 'Remoção',
  'wipe': 'Remoção global',
  'tutor': 'Tutor',
  'protect': 'Proteção',
  'recursion': 'Recursão',
  'gravehate': 'Controle de cemitério',
  'discard': 'Descarte',
  'tokens': 'Fichas',
  'burn': 'Dano direto',
  'lifegain': 'Ganho de vida',
  'wheel': 'Renovação de mão',
  'cost': 'Redução de custo',
  'stax': 'Stax',
  'win': 'Vitória / finalização',
  'evasion': 'Evasão',
  'combat_control': 'Controle de combate',
  'pump': 'Fortalecimento',
  'copy': 'Cópia e duplicação',
  'opponent_access': 'Acesso a cartas adversárias',
  'selection': 'Seleção de cartas',
};

String deckAnalysisRoleLabel(String role) =>
    deckAnalysisRoleLabels[role] ?? role;

const _cardTypes = {
  'Artifact': 'Artefato',
  'Battle': 'Batalha',
  'Creature': 'Criatura',
  'Enchantment': 'Encantamento',
  'Instant': 'Mágica instantânea',
  'Kindred': 'Tribal',
  'Tribal': 'Tribal',
  'Land': 'Terreno',
  'Planeswalker': 'Planeswalker',
  'Sorcery': 'Feitiço',
  'Dungeon': 'Masmorra',
  'Conspiracy': 'Conspiração',
  'Plane': 'Plano',
  'Phenomenon': 'Fenômeno',
  'Scheme': 'Esquema',
  'Vanguard': 'Vanguarda',
};

const deckAnalysisUnknownType = 'Indisponível';

Set<String> _frontTypes(String? typeLine) {
  if (typeLine == null) return {};
  final front = typeLine.split('//').first.split(RegExp(r'\s+[—–-]\s+')).first;
  return front.split(RegExp(r'\s+')).where(_cardTypes.containsKey).toSet();
}

DeckAnalysisColor _cardColor(List<String>? colors) {
  if (colors == null) return DeckAnalysisColor.unknown;
  if (colors.isEmpty) return DeckAnalysisColor.colorless;
  if (colors.length > 1) return DeckAnalysisColor.multicolor;
  return switch (colors.single) {
    'W' => DeckAnalysisColor.white,
    'U' => DeckAnalysisColor.blue,
    'B' => DeckAnalysisColor.black,
    'R' => DeckAnalysisColor.red,
    'G' => DeckAnalysisColor.green,
    _ => DeckAnalysisColor.unknown,
  };
}

class DeckAnalysisEntry {
  const DeckAnalysisEntry(this.row, this.area);

  final DeckCard row;
  final DeckAnalysisArea area;
  int get quantity => row.quantity;
}

class DeckManaBin {
  DeckManaBin(this.manaValue, Map<DeckAnalysisColor, int> counts)
    : counts = Map.unmodifiable(counts);

  final double manaValue;
  final Map<DeckAnalysisColor, int> counts;
  int get quantity => counts.values.fold(0, (sum, count) => sum + count);
}

/// Counts are copies, not distinct rows. Types/colors use exclusive buckets;
/// estimated functional roles are overlapping by design.
class DeckAnalysisSummary {
  DeckAnalysisSummary._({
    required this.total,
    required this.lands,
    required this.knownNonlandMana,
    required this.unknownMana,
    required this.meanMana,
    required this.unknownRoles,
    required this.noEstimatedRole,
    required Map<String, int> types,
    required Map<DeckAnalysisColor, int> colors,
    required List<DeckManaBin> curve,
    required Map<String, List<DeckAnalysisEntry>> roleCards,
  }) : types = Map.unmodifiable(types),
       colors = Map.unmodifiable(colors),
       curve = List.unmodifiable(curve),
       roleCards = Map.unmodifiable({
         for (final entry in roleCards.entries)
           entry.key: List<DeckAnalysisEntry>.unmodifiable(entry.value),
       });

  final int total, lands, knownNonlandMana, unknownMana;
  final double? meanMana;
  final int unknownRoles, noEstimatedRole;
  final Map<String, int> types;
  final Map<DeckAnalysisColor, int> colors;
  final List<DeckManaBin> curve;
  final Map<String, List<DeckAnalysisEntry>> roleCards;

  int roleCount(String role) => (roleCards[role] ?? const <DeckAnalysisEntry>[])
      .fold(0, (sum, entry) => sum + entry.quantity);
}

class DeckAnalysis {
  DeckAnalysis._(this.active, this.main, this.commander, this.reserve);

  /// All non-reserve copies, commander included exactly once.
  final DeckAnalysisSummary active;
  final DeckAnalysisSummary main;
  final DeckAnalysisSummary commander;
  final DeckAnalysisSummary reserve;
}

DeckAnalysis analyzeDeck(LocalDeck deck) {
  final active = [
    for (final row in deck.cards)
      DeckAnalysisEntry(
        row,
        deck.commanderRowIds.contains(row.id)
            ? DeckAnalysisArea.commander
            : DeckAnalysisArea.main,
      ),
  ];
  return DeckAnalysis._(
    _summarize(active),
    _summarize(active.where((entry) => entry.area == DeckAnalysisArea.main)),
    _summarize(
      active.where((entry) => entry.area == DeckAnalysisArea.commander),
    ),
    _summarize([
      for (final row in deck.sideboard)
        DeckAnalysisEntry(row, DeckAnalysisArea.reserve),
    ]),
  );
}

DeckAnalysisSummary _summarize(Iterable<DeckAnalysisEntry> entries) {
  var total = 0;
  var lands = 0;
  var knownMana = 0;
  var unknownMana = 0;
  var weightedMana = 0.0;
  var unknownRoles = 0;
  var noEstimatedRole = 0;
  final types = <String, int>{};
  final colors = <DeckAnalysisColor, int>{};
  final curve = SplayTreeMap<double, Map<DeckAnalysisColor, int>>();
  final roleCards = {
    for (final role in cardDisplayRoleKeys) role: <DeckAnalysisEntry>[],
  };
  for (final entry in entries) {
    final row = entry.row;
    final quantity = entry.quantity;
    total += quantity;

    // Never analyze the alternate artwork's metadata instead of the card.
    final card = row.card;
    final front = _frontTypes(card.typeLine);
    final typeLabel = front.isEmpty
        ? deckAnalysisUnknownType
        : _cardTypes.keys
              .where(front.contains)
              .map((type) => _cardTypes[type]!)
              .toSet()
              .join(' + ');
    types.update(
      typeLabel,
      (count) => count + quantity,
      ifAbsent: () => quantity,
    );

    final meta = card.analysisMetadata;
    final color = _cardColor(meta?.colors);
    final mana = meta?.manaValue;
    colors.update(color, (count) => count + quantity, ifAbsent: () => quantity);
    if (front.contains('Land')) {
      lands += quantity;
    } else if (front.isEmpty || mana == null) {
      // Even with a catalog mana value, an unknown type cannot establish
      // whether that value belongs in the nonland average.
      unknownMana += quantity;
    } else {
      knownMana += quantity;
      weightedMana += mana * quantity;
      curve
          .putIfAbsent(mana, () => <DeckAnalysisColor, int>{})
          .update(color, (count) => count + quantity, ifAbsent: () => quantity);
    }

    // Lands are already counted above and intentionally have no automatic
    // functional roles. Do not report them as unclassified or missing Oracle.
    if (front.contains('Land') && row.manualRoles == null) continue;
    final roles = row.functionalRoles;
    if ((front.isEmpty && row.manualRoles == null) || roles == null) {
      unknownRoles += quantity;
    } else if (roles.isEmpty) {
      noEstimatedRole += quantity;
    } else {
      for (final role in roles.toSet()) {
        roleCards[role]?.add(entry);
      }
    }
  }
  return DeckAnalysisSummary._(
    total: total,
    lands: lands,
    knownNonlandMana: knownMana,
    unknownMana: unknownMana,
    meanMana: knownMana == 0 ? null : weightedMana / knownMana,
    unknownRoles: unknownRoles,
    noEstimatedRole: noEstimatedRole,
    types: types,
    colors: colors,
    curve: [
      for (final entry in curve.entries) DeckManaBin(entry.key, entry.value),
    ],
    roleCards: roleCards,
  );
}
