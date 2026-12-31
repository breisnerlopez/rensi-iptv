import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';

SyncRecord r(int at, [String? v]) => SyncRecord(at, v == null ? null : {'v': v});
SyncLocalItem item(String v, [int? at]) => (data: {'v': v}, at: at);

void main() {
  test('gana el más reciente y el resultado no depende del orden', () {
    for (final (a, b, want) in [
      (r(1, 'a'), r(2, 'b'), 'b'),
      (r(3, 'a'), r(2, 'b'), 'a'),
      (r(3), r(2, 'b'), null),
      (r(2), r(3, 'b'), 'b'),
      (r(2), r(2, 'b'), 'b'), // empate: se conserva
      (r(2, 'x'), r(2, 'b'), 'x'),
    ]) {
      final ab = mergeRecords([{'k': a}, {'k': b}])['k']!;
      final ba = mergeRecords([{'k': b}, {'k': a}])['k']!;
      expect(ab.data?['v'], want);
      expect(ba.data?['v'], want);
    }
  });

  SyncObservation observe(
    SyncRecords previous,
    Map<String, SyncLocalItem> current, {
    int now = 1000,
    Map<String, int> ignored = const {},
    bool deletionsTravel = true,
    int? firstSeenAt,
  }) =>
      observeLocal(
        previous: previous,
        current: current,
        now: now,
        ignored: ignored,
        deletionsTravel: deletionsTravel,
        firstSeenAt: firstSeenAt,
      );

  test('sin cambios conserva la fecha; con cambios, la de ahora o la propia',
      () {
    final prev = {'a': r(5, 'x'), 'b': r(5, 'x'), 'c': r(5, 'x')};
    final o = observe(prev, {
      'a': item('x'),
      'b': item('y'),
      'c': item('y', 700),
      'd': item('z'),
    });
    expect(o.records.map((k, v) => MapEntry(k, v.at)),
        {'a': 5, 'b': 1000, 'c': 700, 'd': 1000});
  });

  test('una fecha propia que no avanza no es un cambio (redondeo a segundos)',
      () {
    final o = observe({'a': r(5500, 'x')}, {'a': item('y', 5000)}, now: 9000);
    expect(o.records['a']!.at, 5500);
    expect(o.records['a']!.data!['v'], 'x');
  });

  test('quitar algo deja lápida; volver a ponerlo la vence', () {
    final gone = observe({'a': r(5, 'x')}, {});
    expect(gone.records['a']!.isDeleted, isTrue);
    expect(gone.records['a']!.at, 1000);
    final again = observe(gone.records, {'a': item('x', 10)}, now: 1001);
    expect(again.records['a']!.isDeleted, isFalse);
    expect(again.records['a']!.at, greaterThan(1000));
  });

  test('una caída en masa no borra en los demás, ni vuelve aquí', () {
    final prev = {for (var i = 0; i < 10; i++) 'k$i': r(5, 'x')};
    final o = observe(prev, {'k0': item('x')});
    expect(o.records.values.where((r) => r.isDeleted), isEmpty);
    expect(o.ignored, hasLength(9));
    final merged = mergeRecords([o.records, prev]);
    expect(changesToApply(merged: merged, local: o), isEmpty);
    // Si en otro aparato se toca uno, ese sí vuelve.
    final touched = mergeRecords([merged, {'k3': r(2000, 'y')}]);
    expect(changesToApply(merged: touched, local: o).keys, ['k3']);
  });

  test('vaciar una lista pequeña sí es quitar cada cosa', () {
    final o = observe({'a': r(5, 'x'), 'b': r(5, 'x')}, {});
    expect(o.records.values.every((r) => r.isDeleted), isTrue);
  });

  test('las bajas que no viajan se recuerdan solo aquí', () {
    final o = observe({'a': r(5, 'x')}, {}, deletionsTravel: false);
    expect(o.records, isEmpty);
    expect(o.ignored, {'a': 1000});
  });

  test('las lápidas caducan a los 180 días', () {
    const day = 86400000;
    expect(observe({'a': r(1)}, {}, now: 179 * day).records, hasLength(1));
    expect(observe({'a': r(1)}, {}, now: 181 * day).records, isEmpty);
  });

  test('un aparato nuevo adopta los ajustes, no los impone', () {
    final mine = observe({}, {'idioma': item('en')}, firstSeenAt: 1);
    final merged = mergeRecords([mine.records, {'idioma': r(500, 'es')}]);
    expect(changesToApply(merged: merged, local: mine)['idioma']!.data!['v'],
        'es');
  });

  test('relojes desfasados: las fechas se pasan a un reloj común', () {
    // El otro va una hora adelantado: su cambio «de las 11» fue a las 10.
    const hour = 3600000;
    final other = shiftClock({'k': r(11 * hour, 'viejo')}, -hour);
    final merged = mergeRecords([other, {'k': r(10 * hour + 1, 'nuevo')}]);
    expect(merged['k']!.data!['v'], 'nuevo');
  });

  test('registros dañados se descartan uno a uno', () {
    expect(SyncRecord.tryParse('x'), isNull);
    expect(SyncRecord.tryParse({'a': 'x'}), isNull);
    expect(SyncRecord.tryParse({'a': 1, 'd': 3}), isNull);
    expect(SyncRecord.tryParse({'a': 1})!.isDeleted, isTrue);
  });
}
