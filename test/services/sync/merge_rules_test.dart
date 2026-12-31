import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';

SyncRecord r(int at, String v, {int del = 0, int rev = 0}) =>
    SyncRecord(at: at, data: {'v': v}, del: del, rev: rev);
SyncLocalItem item(String v, [int? at]) => (data: {'v': v}, at: at);

void main() {
  group('fusión', () {
    test('contenido más reciente, y a igual fecha el mismo en todos', () {
      for (final (a, b, want) in [
        (r(1, 'a'), r(2, 'b'), 'b'),
        (r(3, 'a'), r(2, 'b'), 'a'),
        (r(2, 'x'), r(2, 'b'), 'x'),
        (const SyncRecord(del: 9), r(2, 'b'), 'b'),
      ]) {
        expect(mergeRecord(a, b).data!['v'], want);
        expect(mergeRecord(b, a).data!['v'], want);
      }
    });

    test('borrar, volver a añadir y cambiar después', () {
      expect(mergeRecord(r(5, 'a'), const SyncRecord(del: 9)).isAlive, isFalse);
      expect(mergeRecord(r(10, 'a'), const SyncRecord(del: 9)).isAlive, isTrue);
      expect(
          mergeRecord(r(5, 'a', rev: 10), const SyncRecord(del: 9)).isAlive,
          isTrue);
      expect(mergeRecord(r(5, 'a', rev: 10), const SyncRecord(del: 11)).isAlive,
          isFalse);
    });

    test('el orden, los grupos y repetir no cambian el resultado', () {
      final random = Random(7);
      SyncRecord any() => SyncRecord(
            at: random.nextInt(5),
            data: random.nextInt(4) == 0
                ? null
                : {'v': 'abc'[random.nextInt(3)]},
            del: random.nextInt(5),
            rev: random.nextInt(5),
          );
      String show(SyncRecord x) => '${x.at} ${x.data} ${x.del} ${x.rev}';
      for (var i = 0; i < 3000; i++) {
        // Sin contenido no hay fecha de contenido.
        SyncRecord ok(SyncRecord x) =>
            x.data == null ? SyncRecord(del: x.del, rev: x.rev) : x;
        final a = ok(any()), b = ok(any()), c = ok(any());
        expect(show(mergeRecord(a, b)), show(mergeRecord(b, a)));
        expect(show(mergeRecord(a, mergeRecord(b, c))),
            show(mergeRecord(mergeRecord(a, b), c)));
        expect(show(mergeRecord(a, a)), show(a));
      }
    });
  });

  SyncObservation observe(
    SyncRecords known,
    Map<String, SyncLocalItem> current, {
    int now = 100000,
    Map<String, int> ignored = const {},
    Set<String> pending = const {},
    int? removedAt,
    bool unavailable = false,
    bool restored = false,
    int? firstSeenAt,
  }) =>
      observeLocal(
        previous:
            SyncMemory(records: known, ignored: ignored, pending: pending),
        current: current,
        now: now,
        removed: (_) => removedAt,
        unavailable: (_) => unavailable,
        restored: restored,
        firstSeenAt: firstSeenAt,
      );

  group('lo que hay en el aparato', () {
    test('sin cambios conserva la fecha; con ellos, la propia o la de ahora',
        () {
      final o = observe({
        'a': r(5, 'x'),
        'b': r(5, 'x'),
        'c': r(5, 'x'),
      }, {
        'a': item('x'),
        'b': item('y'),
        'c': item('y', 70000),
        'd': item('z', 60000),
      });
      expect(o.records.map((k, v) => MapEntry(k, v.at)),
          {'a': 5, 'b': 100000, 'c': 70000, 'd': 60000});
    });

    test('el redondeo a segundos no es un cambio', () {
      final o = observe({'a': r(5500, 'x')}, {'a': item('y', 5000)});
      expect(o.records['a']!.data!['v'], 'x');
      final m = mergeRecords([o.records]);
      expect(
          changesToApply(
              merged: m, local: o, current: {'a': item('y', 5000)}),
          isEmpty);
    });

    test('una fecha del futuro se acota', () {
      expect(observe({}, {'a': item('x', 999999999)}).records['a']!.at, 100000);
    });

    test('un contenido más viejo que el conocido se repone', () {
      final current = {'a': item('viejo', 1000)};
      final o = observe({'a': r(50000, 'nuevo')}, current);
      final changes = changesToApply(
          merged: mergeRecords([o.records]), local: o, current: current);
      expect(changes['a']!.data!['v'], 'nuevo');
    });

    test('faltar NO es borrar: ni uno ni todos', () {
      final known = {for (var i = 0; i < 10; i++) 'k$i': r(5, 'x')};
      final o = observe(known, {'k0': item('x')});
      expect(o.records.values.where((x) => !x.isAlive), isEmpty);
      expect(o.ignored, hasLength(9));
      // Aquí no vuelve solo…
      final merged = mergeRecords([o.records, known]);
      final current = {'k0': item('x')};
      expect(changesToApply(merged: merged, local: o, current: current),
          isEmpty);
      // …salvo que en otro aparato cambie.
      final touched = mergeRecords([merged, {'k3': r(200000, 'y')}]);
      expect(
          changesToApply(merged: touched, local: o, current: current).keys,
          ['k3']);
      expect(
          changesToApply(
              merged: touched, local: o, current: current, returns: false),
          isEmpty);
    });

    test('borrar a propósito deja lápida; volver a añadir la vence', () {
      final gone = observe({'a': r(5, 'x')}, {}, removedAt: 90000);
      expect(gone.records['a']!.isAlive, isFalse);
      expect(gone.records['a']!.del, 90000);
      expect(gone.records['a']!.toJson(), {'x': 90000},
          reason: 'lo borrado no deja su título en Drive');
      final again =
          observe(gone.records, {'a': item('x', 10)}, now: 90000);
      expect(again.records['a']!.isAlive, isTrue);
    });

    test('lo que trae una copia restaurada vence a los borrados', () {
      final o = observe({'a': r(5, 'x')}, {'a': item('x', 5)}, restored: true);
      expect(
          mergeRecord(o.records['a']!, const SyncRecord(del: 99999)).isAlive,
          isTrue);
      // Sin restaurar, el borrado de otro aparato sí llega.
      final p = observe({'a': r(5, 'x')}, {'a': item('x', 5)});
      expect(
          mergeRecord(p.records['a']!, const SyncRecord(del: 99999)).isAlive,
          isFalse);
    });

    test('con la fuente sin catálogo se espera, y se pone cuando se puede',
        () {
      final o = observe({'a': r(5, 'x')}, {}, unavailable: true);
      expect(o.pending, {'a'});
      final merged = mergeRecords([o.records]);
      final changes = changesToApply(merged: merged, local: o, current: {});
      expect(changes.keys, ['a']);
      final m = memoryAfter(
          merged: merged, local: o, changes: changes, applied: {});
      expect(m.pending, {'a'});
      // La siguiente vez la fuente ya está, y sigue sin tomarse por quitado.
      final later = observe(m.records, {}, pending: m.pending);
      expect(later.ignored, isEmpty);
    });

    test('las lápidas caducan a los 180 días, si nadie conserva lo borrado',
        () {
      const day = 86400000;
      const dead = {'a': SyncRecord(del: 1)};
      SyncRecords after(int days, [SyncRecords other = const {}]) =>
          withoutOldTombstones(dead, [other], days * day);
      expect(after(179), hasLength(1));
      expect(after(181), isEmpty);
      expect(after(181, dead), isEmpty);
      // El archivo de un aparato que ya no se usa lo haría volver.
      expect(after(999, {'a': r(1, 'x')}), hasLength(1));
    });

    test('lo que cada aparato rellena a su manera no es un cambio', () {
      final current = {'a': item('mío')};
      final o = observeLocal(
        previous: SyncMemory(records: {'a': r(5, 'suyo')}),
        current: current,
        now: 1000,
        same: (_, __) => true,
      );
      expect(o.records['a']!.at, 5);
      expect(
          changesToApply(
            merged: {'a': r(900, 'otro')},
            local: o,
            current: current,
            same: (_, __) => true,
          ),
          isEmpty);
    });

    test('un aparato nuevo adopta los ajustes, no los impone', () {
      final current = {'idioma': item('en')};
      final mine = observe({}, current, firstSeenAt: 1);
      for (final other in [r(500, 'es'), r(1, 'es')]) {
        final merged = mergeRecords([mine.records, {'idioma': other}]);
        final changes =
            changesToApply(merged: merged, local: mine, current: current);
        expect(changes['idioma']!.data!['v'], 'es');
      }
    });
  });

  test('registros dañados se descartan uno a uno', () {
    for (final bad in [
      'x',
      {'a': 'x'},
      {'a': 1, 'd': 3},
      {'a': 1},
      {'x': -5},
    ]) {
      expect(SyncRecord.tryParse(bad), isNull, reason: '$bad');
    }
    expect(SyncRecord.tryParse({'x': 1})!.isAlive, isFalse);
  });
}
