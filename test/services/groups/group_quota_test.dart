import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/groups/group_quota.dart';

void main() {
  group('día de cuota (hora del Pacífico)', () {
    test('en invierno cambia a las 08:00 UTC', () {
      expect(GroupQuotaDay.of(DateTime.utc(2027, 1, 11, 7, 59)), '2027-01-10');
      expect(GroupQuotaDay.of(DateTime.utc(2027, 1, 11, 8)), '2027-01-11');
      expect(GroupQuotaDay.renewalAfter(DateTime.utc(2027, 1, 10, 20)),
          DateTime.utc(2027, 1, 11, 8));
    });

    test('en verano cambia a las 07:00 UTC', () {
      expect(GroupQuotaDay.of(DateTime.utc(2027, 7, 1, 6, 59)), '2027-06-30');
      expect(GroupQuotaDay.of(DateTime.utc(2027, 7, 1, 7)), '2027-07-01');
      expect(GroupQuotaDay.renewalAfter(DateTime.utc(2027, 7, 1, 12)),
          DateTime.utc(2027, 7, 2, 7));
    });

    test('las noches del cambio de hora', () {
      // 14 de marzo de 2027, segundo domingo: empieza el horario de verano.
      expect(GroupQuotaDay.renewalAfter(DateTime.utc(2027, 3, 13, 20)),
          DateTime.utc(2027, 3, 14, 8));
      expect(GroupQuotaDay.renewalAfter(DateTime.utc(2027, 3, 14, 20)),
          DateTime.utc(2027, 3, 15, 7));
      // 7 de noviembre de 2027, primer domingo: termina.
      expect(GroupQuotaDay.renewalAfter(DateTime.utc(2027, 11, 6, 20)),
          DateTime.utc(2027, 11, 7, 7));
      expect(GroupQuotaDay.renewalAfter(DateTime.utc(2027, 11, 7, 20)),
          DateTime.utc(2027, 11, 8, 8));
    });

    test('la renovación siempre es posterior, a menos de 25 horas y en otro '
        'día de cuota', () {
      var at = DateTime.utc(2026, 12, 30);
      for (var i = 0; i < 24 * 400; i++) {
        final next = GroupQuotaDay.renewalAfter(at);
        expect(next.isAfter(at), isTrue, reason: '$at');
        expect(
            next.difference(at), lessThanOrEqualTo(const Duration(hours: 25)),
            reason: '$at');
        expect(GroupQuotaDay.of(next), isNot(GroupQuotaDay.of(at)),
            reason: '$at');
        at = at.add(const Duration(hours: 1));
      }
    });

    test('da igual en qué zona esté el aparato', () {
      final utc = DateTime.utc(2027, 1, 11, 7, 59);
      expect(GroupQuotaDay.of(utc.toLocal()), GroupQuotaDay.of(utc));
    });

    test('el reintento llega después de la renovación, repartido', () {
      final at = DateTime.utc(2027, 1, 10, 20);
      final seen = <DateTime>{};
      for (var seed = 0; seed < 50; seed++) {
        final retry = GroupQuotaDay.retryAfter(at, Random(seed));
        final late = retry.difference(DateTime.utc(2027, 1, 11, 8));
        expect(late, greaterThanOrEqualTo(const Duration(minutes: 5)));
        expect(late, lessThan(const Duration(minutes: 25)));
        seen.add(retry);
      }
      expect(seen.length, greaterThan(40));
    });
  });

  group('gasto y presupuesto', () {
    test('suma en el día y empieza de cero en otro', () {
      var u = const GroupUsage();
      u = u.plus('2027-01-10', reads: 3);
      u = u.plus('2027-01-10', reads: 2, writes: 1);
      expect([u.reads, u.writes], [5, 1]);
      expect(u.on('2027-01-11').reads, 0);
      u = u.plus('2027-01-11', writes: 4);
      expect([u.day, u.reads, u.writes], ['2027-01-11', 0, 4]);
      expect(GroupUsage.parse(u.toJson()).writes, 4);
      expect(GroupUsage.parse('basura').reads, 0);
    });

    test('lo automático para en el presupuesto; lo pedido, en el tope', () {
      const b = GroupBudget();
      expect(b.allowsAuto(const GroupUsage(reads: 49)), isTrue);
      expect(b.allowsAuto(const GroupUsage(reads: 50)), isFalse);
      expect(b.allowsRead(const GroupUsage(reads: 149)), isTrue);
      expect(b.allowsRead(const GroupUsage(reads: 150)), isFalse);
      expect(b.allowsAutoWrite(const GroupUsage(writes: 8)), isFalse);
      expect(b.allowsWrite(const GroupUsage(writes: 23)), isTrue);
      expect(b.allowsWrite(const GroupUsage(writes: 24)), isFalse);
    });
  });
}
