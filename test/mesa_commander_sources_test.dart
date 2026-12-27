import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/mesa_commander_sources.dart';

void main() {
  test('21 combat damage is lethal from one commander only', () {
    expect(hasLethalMesaCommanderDamage({'0': 12, '1': 9}), isFalse);
    expect(hasLethalMesaCommanderDamage({'0': 11, '0:2': 10}), isFalse);
    expect(hasLethalMesaCommanderDamage({'0': 20, '1': 20}), isFalse);
    expect(hasLethalMesaCommanderDamage({'0': 21}), isTrue);
    expect(hasLethalMesaCommanderDamage({'0:2': 22}), isTrue);
    expect(hasLethalMesaCommanderDamage({'invalid': 21}), isFalse);
    final edit = adjustMesaCommanderDamage(
      damage: {'0': 21, '0:2': 20},
      source: const MesaCommanderSource(0),
      life: 7,
      delta: -1,
    )!;
    expect(edit.life, 8);
    expect(hasLethalMesaCommanderDamage(edit.damage), isFalse);
  });

  test(
    'keys preserve all legacy primary counters and distinguish partners',
    () {
      const primary = MesaCommanderSource(0);
      const partner = MesaCommanderSource(0, isPartner: true);
      expect(primary.key, '0');
      expect(partner.key, '0:2');
      final parsedPrimary = MesaCommanderSource.tryParse('3')!;
      final parsedPartner = MesaCommanderSource.tryParse('3:2')!;
      expect(parsedPrimary.seat, 3);
      expect(parsedPrimary.isPartner, isFalse);
      expect(parsedPartner.seat, 3);
      expect(parsedPartner.isPartner, isTrue);
      for (final malformed in [
        '',
        '0x2',
        '-1',
        '1:3',
        ' 2',
        '02',
        '2\n',
        '2:2x',
      ]) {
        expect(
          MesaCommanderSource.tryParse(malformed),
          isNull,
          reason: malformed,
        );
      }
    },
  );

  test('removing a seat removes both its counters without touching others', () {
    const damage = {'0': 5, '0:2': 7, '1': 3, '2': 8, '2:2': 19, 'stale': 30};
    expect(filterMesaCommanderDamage(damage, 2), {'0': 5, '0:2': 7, '1': 3});
    expect(filterMesaCommanderDamage(damage, 0), isEmpty);
    expect(damage['2:2'], 19);
  });

  test('a partner edit changes the correct source and life together', () {
    const partner = MesaCommanderSource(1, isPartner: true);
    const old = {'1': 12, '1:2': 11};
    final edit = adjustMesaCommanderDamage(
      damage: old,
      source: partner,
      life: 17,
      delta: 1,
    )!;
    expect(edit.damage, {'1': 12, '1:2': 12});
    expect(edit.before, 11);
    expect(edit.after, 12);
    expect(edit.life, 16);
    expect(maxMesaCommanderDamage(edit.damage), 12);
    expect(old, {'1': 12, '1:2': 11});
  });

  test('a correction returns only the life actually deducted', () {
    const primary = MesaCommanderSource(1);
    final edit = adjustMesaCommanderDamage(
      damage: {'1': 2, '1:2': 19},
      source: primary,
      life: 10,
      delta: -6,
    )!;
    expect(edit.damage, {'1:2': 19});
    expect((edit.before, edit.after, edit.life), (2, 0, 12));
    expect(
      adjustMesaCommanderDamage(
        damage: edit.damage,
        source: primary,
        life: edit.life,
        delta: -1,
      ),
      isNull,
    );
  });
}
