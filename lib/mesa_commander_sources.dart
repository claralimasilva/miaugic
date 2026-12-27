import 'dart:math' as math;

/// A commander is identified independently of artwork/name or UI settings.
/// Seat indexes are zero-based. The first commander keeps the old numeric key,
/// so saved tables and undo snapshots do not need to be rewritten.
class MesaCommanderSource {
  const MesaCommanderSource(this.seat, {this.isPartner = false})
    : assert(seat >= 0);

  final int seat;
  final bool isPartner;

  String get key => isPartner ? '$seat:2' : '$seat';

  static MesaCommanderSource? tryParse(String key) {
    final isPartner = key.endsWith(':2');
    final seat = int.tryParse(
      isPartner ? key.substring(0, key.length - 2) : key,
    );
    if (seat == null || seat < 0) return null;
    final source = MesaCommanderSource(seat, isPartner: isPartner);
    return source.key == key ? source : null;
  }
}

/// The app reduces the table by removing seats from the end. Both commanders
/// from each removed seat go away, without touching damage from surviving seats.
Map<String, int> filterMesaCommanderDamage(
  Map<String, int> damage,
  int seatCount,
) => {
  for (final entry in damage.entries)
    if (MesaCommanderSource.tryParse(entry.key) case final source?)
      if (source.seat < seatCount) entry.key: entry.value,
};

/// Commander damage is compared per source, never added between partners.
int maxMesaCommanderDamage(Map<String, int> damage) {
  var highest = 0;
  for (final entry in damage.entries) {
    if (MesaCommanderSource.tryParse(entry.key) != null) {
      highest = math.max(highest, entry.value);
    }
  }
  return highest;
}

/// Combat damage from a single commander is lethal at 21, independently of life.
bool hasLethalMesaCommanderDamage(Map<String, int> damage) =>
    maxMesaCommanderDamage(damage) >= 21;

typedef MesaCommanderDamageEdit = ({
  Map<String, int> damage,
  int before,
  int after,
  int life,
});

/// Computes the source damage and related life change in one transaction.
/// A correction only restores life for the damage actually removed; damage
/// never goes negative. Returns null for a no-op and does not mutate input.
MesaCommanderDamageEdit? adjustMesaCommanderDamage({
  required Map<String, int> damage,
  required MesaCommanderSource source,
  required int life,
  required int delta,
}) {
  final before = damage[source.key] ?? 0;
  final after = math.max(0, before + delta);
  if (after == before) return null;
  final updated = {...damage};
  if (after == 0) {
    updated.remove(source.key);
  } else {
    updated[source.key] = after;
  }
  return (
    damage: updated,
    before: before,
    after: after,
    life: life - (after - before),
  );
}
