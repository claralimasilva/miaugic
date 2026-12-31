import 'card_functional_roles.dart';
import 'deck_improvements.dart';
import 'deck_library.dart';
import 'mesa_card_art.dart';

/// Copies observed in one area. Unknown is not zero; there is no target
/// count, suitability score or measurement of commander synergy here.
class DeckObservedCount {
  const DeckObservedCount({required this.copies, required this.unknown});

  final int copies;
  final int unknown;
  bool get confirmedAbsent => copies == 0 && unknown == 0;

  DeckObservedCount operator +(DeckObservedCount other) => DeckObservedCount(
    copies: copies + other.copies,
    unknown: unknown + other.unknown,
  );
}

class DeckFunctionCoverage {
  const DeckFunctionCoverage({
    required this.main,
    required this.commander,
    required this.reserve,
  });

  final DeckObservedCount main, commander, reserve;

  /// Commander copies are included exactly once. Reserve is never active.
  DeckObservedCount get active => main + commander;
}

class DeckRecommendationCue {
  const DeckRecommendationCue({
    required this.cue,
    required this.coverage,
    required this.commanderMentionsTheme,
    required this.commanderProvidesEstimatedRole,
  });

  final MesaImprovementCue cue;
  final DeckFunctionCoverage coverage;
  final bool commanderMentionsTheme;
  final bool commanderProvidesEstimatedRole;
}

/// A category describes a single query. Null selection means Todas, not
/// "make a separate request for every term". The terms are constants from
/// the existing Scryfall cue allowlist, never the deck's raw Oracle text.
class DeckRecommendationQuery {
  DeckRecommendationQuery._(Iterable<MesaImprovementCue> cues)
    : cues = List.unmodifiable(cues),
      terms = List.unmodifiable(
        {for (final cue in cues) ...cue.terms}.toList()..sort(),
      );

  final List<MesaImprovementCue> cues;
  final List<String> terms;

  String get cacheKey =>
      (cues.map((cue) => cue.name).toList()..sort()).join('+');

  /// Reuse the existing fixed-URL Scryfall transport: one query and one page.
  /// The transport must still check legalities, paper, Oracle ID and colors.
  String get oracleDisjunction =>
      terms.map((term) => 'fo:"$term"').join(' OR ');

  bool matches(MesaCardArt card) {
    final roles = estimatedRoles(card);
    return cues.any(
      (cue) => cue.role == null
          ? matchesImprovementCue(card, cue)
          : roles?.contains(cue.role) == true,
    );
  }
}

class DeckRecommendationPlan {
  DeckRecommendationPlan._({
    required this.deck,
    required this.commander,
    required List<DeckRecommendationCue> cues,
    required Map<String, DeckFunctionCoverage> functions,
  }) : cues = List.unmodifiable(cues),
       functions = Map.unmodifiable(functions);

  final LocalDeck deck;
  final MesaCardArt? commander;
  final List<DeckRecommendationCue> cues;

  /// Includes every display role, even if the current search cue enum has
  /// no safe filter for that role. Do not invent a search query for it.
  final Map<String, DeckFunctionCoverage> functions;

  List<String>? get commanderColors {
    final primary = commander?.analysisMetadata?.colorIdentity;
    if (deck.partnerRowId == null) return primary;
    final partner = deck.commanders
        .where((row) => row.id == deck.partnerRowId)
        .firstOrNull
        ?.card
        .analysisMetadata
        ?.colorIdentity;
    if (primary == null || partner == null) return null;
    return List.unmodifiable([
      for (final color in ['W', 'U', 'B', 'R', 'G'])
        if (primary.contains(color) || partner.contains(color)) color,
    ]);
  }

  bool get canSearch =>
      commander?.oracleId != null &&
      commanderColors != null &&
      hasConfirmedDeckIdentities(deck) &&
      cues.isNotEmpty;

  DeckRecommendationQuery? query([MesaImprovementCue? selected]) {
    if (!canSearch) return null;
    final selectedCues = [
      for (final item in cues)
        if (selected == null || item.cue == selected) item.cue,
    ];
    if (selectedCues.isEmpty) return null;
    return DeckRecommendationQuery._(selectedCues);
  }

  /// Prefer up to three categories with direct commander evidence or
  /// confirmed absence in the active deck. Unknown coverage is not a gap.
  DeckRecommendationQuery? recommendedQuery() {
    if (!canSearch) return null;
    final recommended = cues
        .where(
          (item) =>
              item.commanderMentionsTheme ||
              item.commanderProvidesEstimatedRole ||
              item.coverage.active.confirmedAbsent,
        )
        .take(3)
        .map((item) => item.cue)
        .toList();
    return recommended.isEmpty ? null : DeckRecommendationQuery._(recommended);
  }

  /// Candidates must come from the existing improvementPage transport,
  /// which verifies paper availability and legal Commander status on the
  /// wire. MesaImprovementCard deliberately lacks those flags afterward;
  /// this method is not a replacement for the transport's safety checks.
  /// Preserve provider ordering and collapse duplicate Oracle IDs even
  /// when several categories match the same card.
  List<MesaImprovementCard> matches({
    required DeckRecommendationQuery query,
    required List<MesaImprovementCard> candidates,
    int? maximumUsdCents,
  }) {
    final colors = commanderColors;
    if (!canSearch ||
        colors == null ||
        !query.cues.every((cue) => cues.any((item) => item.cue == cue)) ||
        (maximumUsdCents != null && maximumUsdCents < 0)) {
      return const [];
    }
    final seen = {
      for (final row in [...deck.cards, ...deck.sideboard])
        if (row.card.oracleId case final id?) id,
    };
    return List.unmodifiable([
      for (final item in candidates)
        if (item.card.oracleId != null &&
            item.card.analysisMetadata?.colorIdentity != null &&
            item.card.analysisMetadata!.colorIdentity!.every(colors.contains) &&
            hasCompatibleFetchTarget(item.card, colors) &&
            query.matches(item.card) &&
            (maximumUsdCents == null ||
                (item.usdCents != null &&
                    item.usdCents! >= 0 &&
                    item.usdCents! <= maximumUsdCents)) &&
            seen.add(item.card.oracleId!))
          item,
    ]);
  }
}

bool? _roleEvidence(DeckCard row, List<String>? roles, String role) {
  if (roles != null) return roles.contains(role);
  // Lands with known front type have no automatic roles in the existing
  // classifier. If a manual assignment supplies a role, the getter above
  // takes precedence, including an explicitly empty list.
  final type = row.card.typeLine;
  if (type != null && isLandCard({'type_line': type})) return false;
  return null;
}

bool? _cueEvidence(DeckCard row, MesaImprovementCue cue) {
  if (row.card.oracleMetadata == null) return null;
  return matchesImprovementCue(row.card, cue);
}

DeckObservedCount _count(
  Iterable<DeckCard> rows,
  bool? Function(DeckCard) evidence,
) {
  var copies = 0;
  var unknown = 0;
  for (final row in rows) {
    final match = evidence(row);
    if (match == true) {
      copies += row.quantity;
    } else if (match == null) {
      unknown += row.quantity;
    }
  }
  return DeckObservedCount(copies: copies, unknown: unknown);
}

/// Use only the existing local snapshots. A caller may supply metadata
/// explicitly retrieved for the same Oracle ID; no network request is made
/// here and no persisted deck is changed.
DeckRecommendationPlan planDeckRecommendations(
  LocalDeck deck, {
  MesaCardArt? confirmedCommander,
}) {
  final row = deck.commander;
  final current = row?.card;
  final commander =
      current?.oracleId != null &&
          confirmedCommander?.oracleId == current?.oracleId
      ? confirmedCommander
      : current;

  DeckFunctionCoverage coverage(bool? Function(DeckCard) evidence) =>
      DeckFunctionCoverage(
        main: _count(
          deck.cards.where((entry) => !deck.commanderRowIds.contains(entry.id)),
          evidence,
        ),
        commander: _count(
          deck.cards.where((entry) => deck.commanderRowIds.contains(entry.id)),
          evidence,
        ),
        reserve: _count(deck.sideboard, evidence),
      );

  // Classify once per row, not once per role; all statistics and ordering
  // reuse the same result (including the existing manual override getter).
  final rolesByRow = {
    for (final row in [...deck.cards, ...deck.sideboard])
      row: row.functionalRoles,
  };
  final functions = {
    for (final role in cardDisplayRoleKeys)
      role: coverage((row) => _roleEvidence(row, rolesByRow[row], role)),
  };
  final filtered = <DeckRecommendationCue>[];
  if (commander != null && row != null) {
    final leaderCards = [
      commander,
      for (final leader in deck.commanders)
        if (leader.id != row.id) leader.card,
    ];
    final commanderRoles = {
      ...?(rolesByRow[row] ?? estimatedRoles(commander)),
      for (final leader in deck.commanders)
        if (leader.id != row.id) ...?rolesByRow[leader],
    };
    for (final cue in {
      for (final leader in leaderCards) ...commanderImprovementCues(leader),
    }) {
      final role = cue.role;
      final provided = role != null && commanderRoles.contains(role);
      filtered.add(
        DeckRecommendationCue(
          cue: cue,
          coverage: role == null
              ? coverage((row) => _cueEvidence(row, cue))
              : functions[role]!,
          commanderMentionsTheme: role == null,
          commanderProvidesEstimatedRole: provided,
        ),
      );
    }
  }
  // Theme evidence first, then an observed commander role. Within each
  // group, show fewer observed copies first, with uncertain coverage
  // after completely known coverage. This is not a prescribed target.
  int priority(DeckRecommendationCue value) => value.commanderMentionsTheme
      ? 0
      : value.commanderProvidesEstimatedRole
      ? 1
      : 2;
  filtered.sort((a, b) {
    final group = priority(a).compareTo(priority(b));
    if (group != 0) return group;
    final known = (a.coverage.active.unknown > 0 ? 1 : 0).compareTo(
      b.coverage.active.unknown > 0 ? 1 : 0,
    );
    if (known != 0) return known;
    final count = a.coverage.active.copies.compareTo(b.coverage.active.copies);
    return count != 0 ? count : a.cue.index.compareTo(b.cue.index);
  });
  return DeckRecommendationPlan._(
    deck: deck,
    commander: commander,
    cues: filtered,
    functions: functions,
  );
}
