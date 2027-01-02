import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';

/// Propiedades de la fusión entre aparatos, con datos al azar (semilla fija):
/// da igual el orden, repetir no cambia nada y no se pierde lo que nadie borró.

String _show(SyncRecord r) => jsonEncode({
      'at': r.at,
      'data': r.data,
      'del': r.del,
      'rev': r.rev,
    });

String _showAll(SyncRecords all) => jsonEncode({
      for (final k in all.keys.toList()..sort()) k: _show(all[k]!),
    });

SyncRecord _record(Random rnd) {
  // Pocas fechas distintas: los empates tienen que salir a menudo.
  int time() => rnd.nextInt(4) == 0 ? 0 : 1 + rnd.nextInt(6);
  final hasData = rnd.nextInt(5) != 0;
  final del = rnd.nextBool() ? time() : 0;
  if (!hasData) {
    return SyncRecord(del: del == 0 ? 1 + rnd.nextInt(6) : del);
  }
  return SyncRecord(
    at: time(),
    data: {'v': rnd.nextInt(3)},
    del: del,
    rev: rnd.nextInt(3) == 0 ? time() : 0,
  );
}

SyncRecords _records(Random rnd) => {
      for (var i = 0; i < 6; i++)
        if (rnd.nextBool()) 'k$i': _record(rnd),
    };

/// Un aparato de mentira: lo que tiene, lo que recuerda y lo que publicó.
class _Device {
  Map<String, SyncLocalItem> current = {};
  SyncMemory memory = const SyncMemory();
  SyncRecords published = const {};
  final journal = <String, int>{};

  void set(String key, int value, int now) =>
      current[key] = (data: {'v': value}, at: now);

  void remove(String key, int now) {
    if (current.remove(key) != null) journal[key] = now;
  }

  void sync(Iterable<_Device> others, int now) {
    final seen = observeLocal(
      previous: memory,
      current: current,
      now: now,
      removed: (k) => journal[k],
    );
    final theirs = [for (final o in others) o.published];
    final merged = withoutOldTombstones(
        mergeRecords([seen.records, ...theirs]), theirs, now);
    final changes =
        changesToApply(merged: merged, local: seen, current: current);
    changes.forEach((key, r) {
      if (r.isAlive) {
        current[key] = (data: r.data!, at: r.at);
      } else {
        current.remove(key);
      }
    });
    memory = memoryAfter(
      merged: merged,
      local: seen,
      changes: changes,
      applied: changes.keys.toSet(),
    );
    published = memory.records;
    journal.clear();
  }
}

void main() {
  group('fusión de un elemento', () {
    test('conmutativa: da igual quién llega primero', () {
      final rnd = Random(1);
      for (var i = 0; i < 5000; i++) {
        final a = _record(rnd), b = _record(rnd);
        expect(_show(mergeRecord(a, b)), _show(mergeRecord(b, a)),
            reason: '${_show(a)} · ${_show(b)}');
      }
    });

    test('asociativa: da igual cómo se agrupen tres aparatos', () {
      final rnd = Random(2);
      for (var i = 0; i < 5000; i++) {
        final a = _record(rnd), b = _record(rnd), c = _record(rnd);
        expect(
          _show(mergeRecord(mergeRecord(a, b), c)),
          _show(mergeRecord(a, mergeRecord(b, c))),
          reason: '${_show(a)} · ${_show(b)} · ${_show(c)}',
        );
      }
    });

    test('idempotente: repetir una fusión no cambia nada', () {
      final rnd = Random(3);
      for (var i = 0; i < 5000; i++) {
        final a = _record(rnd), b = _record(rnd);
        final ab = mergeRecord(a, b);
        expect(_show(mergeRecord(a, a)), _show(a));
        expect(_show(mergeRecord(ab, a)), _show(ab));
        expect(_show(mergeRecord(ab, b)), _show(ab));
        expect(_show(mergeRecord(ab, ab)), _show(ab));
      }
    });

    test('sin pérdidas: ninguna fecha retrocede y el contenido sale de uno '
        'de los dos', () {
      final rnd = Random(4);
      for (var i = 0; i < 5000; i++) {
        final a = _record(rnd), b = _record(rnd);
        final m = mergeRecord(a, b);
        final why = '${_show(a)} · ${_show(b)} → ${_show(m)}';
        expect(m.del, max(a.del, b.del), reason: why);
        expect(m.rev, max(a.rev, b.rev), reason: why);
        if (a.data == null && b.data == null) {
          expect(m.data, isNull, reason: why);
          continue;
        }
        // Si alguno trae contenido, el resultado lo trae, y es el más nuevo.
        expect(m.data, isNotNull, reason: why);
        final newest = [
          if (a.data != null) a.at,
          if (b.data != null) b.at,
        ].reduce(max);
        expect(m.at, newest, reason: why);
        expect(
          [
            if (a.data != null && a.at == newest) jsonEncode(a.data),
            if (b.data != null && b.at == newest) jsonEncode(b.data),
          ],
          contains(jsonEncode(m.data)),
          reason: why,
        );
        // Solo un borrado posterior a todo lo demás lo deja sin vida.
        expect(m.isAlive, max(newest, m.rev) >= m.del, reason: why);
      }
    });

    test('un borrado nunca vence a un cambio o a una vuelta posteriores', () {
      final rnd = Random(5);
      for (var i = 0; i < 5000; i++) {
        final a = _record(rnd), b = _record(rnd);
        final m = mergeRecord(a, b);
        for (final r in [a, b]) {
          if (r.data != null && r.stamp >= max(a.del, b.del)) {
            expect(m.isAlive, isTrue,
                reason: '${_show(a)} · ${_show(b)} → ${_show(m)}');
          }
        }
      }
    });

    test('lo que se escribe en el archivo se lee igual', () {
      final rnd = Random(6);
      for (var i = 0; i < 5000; i++) {
        final r = _record(rnd);
        final back =
            SyncRecord.tryParse(jsonDecode(jsonEncode(r.toJson())));
        expect(back, isNotNull, reason: _show(r));
        expect(back!.isAlive, r.isAlive, reason: _show(r));
        expect(back.del, r.del, reason: _show(r));
        if (r.isAlive) expect(_show(back), _show(r));
        // Lo borrado viaja sin su contenido.
        if (!r.isAlive) expect(back.data, isNull, reason: _show(r));
      }
    });
  });

  group('fusión de varios aparatos', () {
    test('cualquier orden, cualquier agrupación y con repeticiones: el mismo '
        'resultado, sin perder claves', () {
      final rnd = Random(7);
      for (var i = 0; i < 1500; i++) {
        final devices = [for (var d = 0; d < 2 + rnd.nextInt(4); d++) _records(rnd)];
        final expected = _showAll(mergeRecords(devices));
        final shuffled = [...devices, ...devices]..shuffle(rnd);
        expect(_showAll(mergeRecords(shuffled)), expected);
        final cut = rnd.nextInt(devices.length + 1);
        expect(
          _showAll(mergeRecords([
            mergeRecords(devices.sublist(0, cut)),
            mergeRecords(devices.sublist(cut)),
          ])),
          expected,
        );
        expect(
          mergeRecords(devices).keys.toSet(),
          {for (final d in devices) ...d.keys},
        );
      }
    });

    test('fusionar con lo ya fusionado no cambia nada', () {
      final rnd = Random(8);
      for (var i = 0; i < 1500; i++) {
        final a = _records(rnd), b = _records(rnd);
        final ab = mergeRecords([a, b]);
        expect(_showAll(mergeRecords([ab, a, b, ab])), _showAll(ab));
      }
    });
  });

  group('aparatos simulados', () {
    // El último gesto del usuario sobre cada elemento, en cualquier aparato,
    // es lo que acaba en todos: ni se pierde un cambio ni vuelve un borrado.
    // Única salvedad, a favor de no perder: si al borrar algo otro aparato
    // tenía un cambio suyo aún sin sincronizar, ese cambio puede sobrevivir
    // (la app no guarda cuándo se volvió a añadir, solo cuándo se sincronizó).
    for (final devices in [2, 3, 4]) {
      test('$devices aparatos, gestos y sincronizaciones al azar', () {
        for (var seed = 0; seed < 150; seed++) {
          final rnd = Random(seed * 31 + devices);
          final all = [for (var i = 0; i < devices; i++) _Device()];
          final truth = <String, int?>{};
          // Valores puestos en cada aparato desde su última sincronización.
          final unsynced = [for (var i = 0; i < devices; i++) <String, int>{}];
          // Por elemento borrado: lo que podía sobrevivir a ese borrado.
          final excused = <String, Set<int>>{};
          var now = 1000000, value = 0;
          String trace = '';
          for (var step = 0; step < 60; step++) {
            now += 5000 + rnd.nextInt(60000);
            final d = all[rnd.nextInt(devices)];
            final i = all.indexOf(d);
            final key = 'k${rnd.nextInt(5)}';
            switch (rnd.nextInt(5)) {
              case 0 || 1:
                d.set(key, ++value, now);
                truth[key] = value;
                unsynced[i][key] = value;
                excused.remove(key);
                trace += ' $i:set($key=$value)';
              case 2:
                // Solo se borra en los demás lo que este aparato ya había
                // sincronizado alguna vez (ver el test de más abajo).
                if (d.current.containsKey(key) &&
                    d.memory.records.containsKey(key)) {
                  d.remove(key, now);
                  truth[key] = null;
                  unsynced[i].remove(key);
                  excused[key] = {
                    for (final u in unsynced)
                      if (u[key] case final v?) v,
                  };
                  trace += ' $i:del($key)';
                }
              default:
                d.sync(all.where((o) => o != d), now);
                unsynced[i].clear();
                trace += ' $i:sync';
            }
          }
          // Rondas hasta que nadie tenga nada que decir.
          for (var round = 0; round < 4; round++) {
            for (final d in [...all]..shuffle(rnd)) {
              now += 5000;
              d.sync(all.where((o) => o != d), now);
            }
          }
          Map<String, Object?> contents(_Device d) => {
                for (final k in d.current.keys.toList()..sort())
                  k: d.current[k]!.data['v'],
              };
          for (final d in all) {
            final why = 'semilla $seed, aparato ${all.indexOf(d)}:$trace';
            expect(contents(d), contents(all.first),
                reason: 'todos acaban igual · $why');
            final has = contents(d);
            truth.forEach((key, value) {
              if (value != null) {
                expect(has[key], value, reason: 'cambio perdido · $why');
              } else if (has[key] != null) {
                // Vuelve el elemento, con el contenido más reciente que haya.
                expect(excused[key], isNotEmpty,
                    reason: 'borrado que vuelve ($key) · $why');
              }
            });
          }
          // Y en reposo nadie publica nada distinto.
          final before = [for (final d in all) _showAll(d.published)];
          for (final d in all) {
            now += 5000;
            d.sync(all.where((o) => o != d), now);
          }
          expect([for (final d in all) _showAll(d.published)], before,
              reason: 'semilla $seed:$trace');
        }
      });
    }

    test('quitar algo que este aparato nunca llegó a sincronizar se queda '
        'en casa: no borra la copia que otro tenía', () {
      final a = _Device(), b = _Device();
      a.set('peli', 1, 10000);
      a.sync([b], 20000);
      b.set('peli', 2, 30000);
      b.remove('peli', 40000);
      b.sync([a], 50000);
      a.sync([b], 60000);
      expect(a.current['peli']!.data['v'], 1);
      expect(b.current['peli']!.data['v'], 1);
    });

    test('añadir, quitar, volver a añadir y volver a quitar sin sincronizar '
        'entre medias: el último borrado llega a los demás', () {
      final a = _Device(), b = _Device();
      a.set('peli', 1, 10000);
      a.sync([b], 20000);
      b.sync([a], 30000);
      b.remove('peli', 40000);
      b.sync([a], 50000);
      // A aún no lo sabe y la vuelve a ver; su vuelta sube después.
      a.set('peli', 2, 60000);
      a.sync([b], 70000);
      expect(a.current.containsKey('peli'), isTrue);
      // B la vuelve a añadir y a quitar antes de sincronizar.
      b.set('peli', 3, 80000);
      b.remove('peli', 90000);
      b.sync([a], 100000);
      a.sync([b], 110000);
      expect(a.current.containsKey('peli'), isFalse);
      expect(b.current.containsKey('peli'), isFalse);
    });

    test('dos aparatos a la vez: cada uno lee lo viejo del otro y aun así '
        'acaban igual', () {
      final a = _Device(), b = _Device();
      a.set('peli', 1, 10000);
      b.set('serie', 2, 20000);
      // Los dos leen antes de que el otro publique.
      final emptyA = _Device(), emptyB = _Device();
      a.sync([emptyB], 30000);
      b.sync([emptyA], 30000);
      a.sync([b], 40000);
      b.sync([a], 40000);
      expect(a.current.keys.toSet(), {'peli', 'serie'});
      expect(b.current.keys.toSet(), {'peli', 'serie'});
    });

    test('reloj atrasado un día: su cambio posterior no se pierde si el otro '
        'no tocó ese título', () {
      final a = _Device(), b = _Device();
      a.set('peli', 1, 100000000);
      a.sync([b], 100000000);
      b.sync([a], 100005000);
      // B anota con su reloj atrasado; al sincronizar, la hora compartida lo
      // acota por abajo con lo que ya se conocía.
      b.set('peli', 2, 100005000 - 86400000);
      b.sync([a], 100010000);
      a.sync([b], 100015000);
      expect(b.current['peli']!.data['v'], 1,
          reason: 'una fecha anterior a lo conocido no pisa: se repone');
      expect(a.current['peli']!.data['v'], 1);
    });
  });

  group('lo que viene de fuera se acota solo (SyncRecord.tryParse)', () {
    /// Anidado [levels] veces, construido sin recursión.
    Object deep(int levels, {bool list = false}) {
      Object value = 1;
      for (var i = 0; i < levels; i++) {
        value = list ? <dynamic>[value] : <String, dynamic>{'a': value};
      }
      return value;
    }

    const good = {'t': 1, 'n': 'Título', 'p': 2400000, 'd': 6000000};
    final extremeTimes = <Object?>[
      -1,
      -9223372036854775808,
      9223372036854775807,
      SyncRecord.maxTime + 1,
      1.5,
      double.infinity,
      double.nan,
      '5',
      true,
      <int>[1],
      <String, dynamic>{},
    ];

    test('fechas: solo enteros entre 0 y el año 2100', () {
      for (final field in ['a', 'x', 'r']) {
        for (final value in extremeTimes) {
          expect(
            SyncRecord.tryParse({'a': 5, 'd': good, 'x': 0, 'r': 0, field: value}),
            isNull,
            reason: '$field = $value',
          );
        }
        for (final value in [0, 1, SyncRecord.maxTime]) {
          expect(
            SyncRecord.tryParse({'a': 5, 'd': good, field: value}),
            isNotNull,
            reason: '$field = $value',
          );
        }
      }
    });

    test('contenido: profundidad, tamaño y tipos', () {
      SyncRecord? parse(Object? d) => SyncRecord.tryParse({'a': 5, 'd': d});
      expect(parse(good), isNotNull);
      // Cabe lo que la app escribe: una ficha de «Mi lista» con su sinopsis.
      expect(parse({'id': 603, 'overview': 'x' * 4000, 'g': [1, 2, 3]}),
          isNotNull);
      expect(parse({'a': deep(SyncRecord.maxDepth - 1)}), isNotNull);
      expect(parse({'a': deep(SyncRecord.maxDepth)}), isNull);
      expect(parse({'a': deep(SyncRecord.maxDepth, list: true)}), isNull);
      // 200 000 niveles: ni desborda la pila ni tarda.
      for (final list in [false, true]) {
        expect(parse({'a': deep(200000, list: list)}), isNull);
      }
      expect(parse({'a': 'x' * (SyncRecord.maxTextLength + 1)}), isNull);
      expect(parse({'x' * (SyncRecord.maxTextLength + 1): 1}), isNull);
      expect(parse({'a': List.filled(SyncRecord.maxNodes + 1, 0)}), isNull);
      expect(
          parse({
            for (var i = 0; i <= SyncRecord.maxNodes; i++) 'k$i': i,
          }),
          isNull);
      expect(parse({'a': 9223372036854775807}), isNull);
      expect(parse({'a': double.nan}), isNull);
      expect(parse({'a': double.infinity}), isNull);
      expect(parse({'a': <dynamic, dynamic>{1: 2}}), isNull);
      expect(parse({'a': DateTime(2026)}), isNull);
      expect(parse('texto'), isNull);
      expect(parse(<dynamic>[1]), isNull);
    });

    test('claves: texto, no vacío y de tamaño razonable', () {
      expect(SyncRecord.validKey('fuente|7'), isTrue);
      expect(SyncRecord.validKey('k' * SyncRecord.maxKeyLength), isTrue);
      expect(SyncRecord.validKey('k' * (SyncRecord.maxKeyLength + 1)), isFalse);
      expect(SyncRecord.validKey(''), isFalse);
      expect(SyncRecord.validKey(7), isFalse);
      expect(SyncRecord.validKey(null), isFalse);
    });

    test('propiedad: con cualquier mezcla de valores extremos, o no es un '
        'registro o es uno con el que fusionar y escribir no falla', () {
      final values = <Object? Function(Random)>[
        (r) => r.nextInt(1 << 31),
        (r) => extremeTimes[r.nextInt(extremeTimes.length)],
        (r) => SyncRecord.maxTime - r.nextInt(3) + 1,
        (r) => null,
        (r) => good,
        (r) => deep(r.nextInt(12)),
        (r) => deep(1 + r.nextInt(12), list: true),
        (r) => deep(50000 + r.nextInt(1000)),
        (r) => 'x' * r.nextInt(3),
        (r) => {'n': 'x' * (SyncRecord.maxTextLength - 2 + r.nextInt(5))},
        (r) => {'l': List.filled(SyncRecord.maxNodes - 3 + r.nextInt(5), 0)},
        (r) => {'v': r.nextBool() ? double.nan : -9223372036854775808},
        (r) => <dynamic, dynamic>{r.nextInt(3): 1},
      ];
      var accepted = 0;
      for (var seed = 0; seed < 400; seed++) {
        final r = Random(seed);
        Object? any() => values[r.nextInt(values.length)](r);
        // La mitad de los campos, válidos: así lo extremo se mezcla con
        // registros que por lo demás pasarían.
        final raw = <String, dynamic>{
          for (final field in ['a', 'd', 'x', 'r', 'otro'])
            if (r.nextInt(4) > 0)
              field: r.nextBool()
                  ? (field == 'd' ? good : r.nextInt(1 << 31))
                  : any(),
        };
        final SyncRecord? record;
        try {
          record = SyncRecord.tryParse(raw);
        } catch (e) {
          fail('semilla $seed: $e');
        }
        if (record == null) continue;
        accepted++;
        for (final t in [record.at, record.del, record.rev]) {
          expect(t, inInclusiveRange(0, SyncRecord.maxTime), reason: '$seed');
        }
        // Lo aceptado se puede comparar, fusionar, escribir y volver a leer.
        final other = SyncRecord(at: 7, data: const {'v': 1}, del: 3);
        final merged = mergeRecord(record, other);
        expect(mergeRecord(other, record).toJson(), merged.toJson());
        final again = SyncRecord.tryParse(jsonDecode(jsonEncode(merged.toJson())));
        expect(again?.toJson(), merged.toJson(), reason: '$seed');
      }
      expect(accepted, greaterThan(20), reason: 'la prueba no ejercita nada');
    });
  });

  group('ajustes al juntarse dos aparatos', () {
    SyncObservation see(Map<String, dynamic> data, SyncMemory memory) =>
        observeLocal(
          previous: memory,
          current: {'tema': (data: data, at: null)},
          now: 1000,
          firstSeenAt: 1,
        );

    test('lo que ninguno ha cambiado no se mezcla: cada uno conserva lo suyo, '
        'pasada tras pasada, y un cambio de verdad sí llega', () {
      // El desempate (alfabético) daría la razón al otro.
      const mine = {'v': 'claro'}, theirs = {'v': 'oscuro'};
      var memory = const SyncMemory();
      final other = {'tema': const SyncRecord(at: 1, data: theirs)};
      for (var pass = 0; pass < 3; pass++) {
        final local = see(mine, memory);
        final merged = mergeRecords([local.records, other]);
        final kept = <String>{};
        final changes = changesToApply(
          merged: merged,
          local: local,
          current: {'tema': (data: mine, at: null)},
          firstSeenAt: 1,
          kept: kept,
        );
        expect(changes, isEmpty, reason: 'pasada $pass');
        expect(kept, {'tema'});
        memory = memoryAfter(
          merged: merged,
          local: local,
          changes: {for (final k in kept) k: merged[k]!},
          applied: const {},
        );
        expect(memory.records['tema']!.data, mine,
            reason: 'lo de aquí no pasa por un cambio nuevo');
        expect(memory.records['tema']!.at, 1);
      }
      // El otro lo cambia de verdad: ahora sí.
      final changed = {'tema': const SyncRecord(at: 900, data: theirs)};
      final local = see(mine, memory);
      final changes = changesToApply(
        merged: mergeRecords([local.records, changed]),
        local: local,
        current: {'tema': (data: mine, at: null)},
        firstSeenAt: 1,
      );
      expect(changes['tema']!.data, theirs);
    });

    test('sin esa regla (historial, favoritos) el empate se sigue resolviendo',
        () {
      const mine = {'v': 'a'}, theirs = {'v': 'b'};
      final local = observeLocal(
        previous: const SyncMemory(),
        current: {'k': (data: mine, at: 5)},
        now: 1000,
      );
      final changes = changesToApply(
        merged: mergeRecords([
          local.records,
          {'k': const SyncRecord(at: 5, data: theirs)},
        ]),
        local: local,
        current: {'k': (data: mine, at: 5)},
      );
      expect(changes['k']!.data, theirs);
    });
  });

  test('fechas de otro aparato más allá de «ahora + un día» no son un registro',
      () {
    const now = 1800000000000;
    const day = 24 * 60 * 60 * 1000;
    for (final field in ['a', 'x', 'r']) {
      Map<String, dynamic> raw(int t) =>
          {'a': now, 'd': const {'v': 1}, field: t};
      expect(SyncRecord.tryParse(raw(now + day), latest: now + day), isNotNull,
          reason: field);
      expect(SyncRecord.tryParse(raw(now + day + 1), latest: now + day), isNull,
          reason: field);
      expect(
          SyncRecord.tryParse(raw(4070908800000), latest: now + day), isNull,
          reason: '$field en 2099');
    }
  });
}
