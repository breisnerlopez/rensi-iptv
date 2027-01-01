import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';

const nav = RemoteContext.navigation;
const vod = RemoteContext.vodPlayer;
const live = RemoteContext.livePlayer;
const short = KeyPress.short;
const long = KeyPress.long;

void main() {
  late KeyBindings b;
  setUp(() => b = KeyBindings(deviceModel: 'Hisense A'));

  group('herencia', () {
    test('Global vale donde el contexto no redefine la tecla', () {
      expect(
        b.assign(
          RemoteContext.global,
          RemoteKeys.netflix,
          short,
          RensiAction.resumeLast,
        ),
        AssignResult.ok,
      );
      final r = b.resolve(vod, RemoteKeys.netflix, short);
      expect(r.action, RensiAction.resumeLast);
      expect(r.source, BindingSource.userGlobal);
    });

    test('el contexto gana a Global', () {
      b.assign(
        RemoteContext.global,
        RemoteKeys.netflix,
        short,
        RensiAction.resumeLast,
      );
      b.assign(vod, RemoteKeys.netflix, short, RensiAction.streamInfo);
      expect(
        b.actionOf(vod, RemoteKeys.netflix, short),
        RensiAction.streamInfo,
      );
      expect(
        b.actionOf(nav, RemoteKeys.netflix, short),
        RensiAction.resumeLast,
      );
      // GUIDE tiene valor de fábrica en VOD: Global no lo pisa.
      b.assign(
        RemoteContext.global,
        RemoteKeys.guide,
        short,
        RensiAction.sleepTimer,
      );
      expect(b.actionOf(vod, RemoteKeys.guide, short), RensiAction.audioPicker);
      expect(b.actionOf(nav, RemoteKeys.guide, short), RensiAction.sleepTimer);
    });
  });

  group('protegidas', () {
    test('cruceta, OK y ATRÁS no se tocan fuera de los reproductores', () {
      for (final c in [nav, RemoteContext.guide, RemoteContext.global]) {
        for (final k in RemoteKeys.known) {
          if (k.group != KeyGroup.core) continue;
          expect(
            b.assign(c, k, short, RensiAction.none),
            AssignResult.protectedKey,
            reason: '${c.name} ${k.id}',
          );
        }
        expect(
          b.assign(c, RemoteKeys.up, long, RensiAction.goSearch),
          AssignResult.protectedKey,
        );
      }
      expect(b.hasUserChanges, isFalse);
    });

    test('OK y ATRÁS mantenidos sí se reasignan', () {
      expect(
        b.assign(nav, RemoteKeys.ok, long, RensiAction.toggleMyList),
        AssignResult.ok,
      );
      expect(
        b.assign(nav, RemoteKeys.back, long, RensiAction.goSearch),
        AssignResult.ok,
      );
    });

    test('Inicio, encendido y volumen nunca', () {
      for (final k in RemoteKeys.neverAssignable) {
        expect(
          b.assign(nav, k, short, RensiAction.goSearch),
          AssignResult.systemKey,
        );
      }
    });

    test('el reproductor conserva siempre cómo volver atrás', () {
      // Con ATRÁS sin función y sin otra tecla, se rechaza y nada cambia.
      expect(
        b.assign(vod, RemoteKeys.back, short, RensiAction.none),
        AssignResult.needsBack,
      );
      expect(b.actionOf(vod, RemoteKeys.back, short), RensiAction.back);
      // Una tecla que no se sabe si llega no cuenta…
      expect(
        b.assign(vod, RemoteKeys.star, short, RensiAction.back),
        AssignResult.ok,
      );
      expect(
        b.assign(vod, RemoteKeys.back, short, RensiAction.none),
        AssignResult.needsBack,
      );
      // …y una que se ha visto llegar, sí.
      expect(
        b.assign(
          vod,
          RemoteKeys.back,
          short,
          RensiAction.none,
          reachable: {RemoteKeys.star},
        ),
        AssignResult.ok,
      );
      // Entonces la estrella pasa a ser intocable.
      expect(
        b.reset(vod, RemoteKeys.star, reachable: {RemoteKeys.star}),
        AssignResult.needsBack,
      );
      expect(b.actionOf(vod, RemoteKeys.star, short), RensiAction.back);
    });

    test('y cómo abrir las opciones', () {
      expect(
        b.assign(vod, RemoteKeys.down, short, RensiAction.none),
        AssignResult.ok,
      );
      expect(
        b.assign(vod, RemoteKeys.ok, long, RensiAction.none),
        AssignResult.needsOptions,
      );
    });

    test('la escritura no es editable', () {
      expect(
        b.assign(
          RemoteContext.text,
          RemoteKeys.star,
          short,
          RensiAction.goSearch,
        ),
        AssignResult.notRemappable,
      );
    });

    test('ni larga en flechas ni acciones de otro contexto', () {
      expect(
        b.assign(vod, RemoteKeys.left, long, RensiAction.goSearch),
        AssignResult.noLongPress,
      );
      expect(
        b.assign(nav, RemoteKeys.star, short, RensiAction.togglePlay),
        AssignResult.invalidAction,
      );
      expect(
        b.assign(nav, RemoteKeys.star, short, RensiAction.moveUp),
        AssignResult.invalidAction,
      );
    });
  });

  group('conflictos', () {
    test('slotsOf dice qué teclas comparten acción', () {
      b.assign(vod, RemoteKeys.star, short, RensiAction.audioPicker);
      expect(
        b.slotsOf(vod, RensiAction.audioPicker),
        containsAll(<KeySlot>[
          (key: RemoteKeys.guide, press: short),
          (key: RemoteKeys.star, press: short),
        ]),
      );
    });

    test('intercambiar mueve las dos acciones', () {
      const a = (key: RemoteKeys.guide, press: short);
      const c = (key: RemoteKeys.star, press: short);
      expect(b.swap(vod, a, c), AssignResult.ok);
      expect(
        b.actionOf(vod, RemoteKeys.guide, short),
        RensiAction.toggleMyList,
      );
      expect(b.actionOf(vod, RemoteKeys.star, short), RensiAction.audioPicker);
      expect(b.swap(vod, a, c), AssignResult.ok);
      expect(b.hasUserChanges, isFalse, reason: 'volver no deja diferencias');
    });

    test('un intercambio imposible no deja nada a medias', () {
      final before = b.encode();
      expect(
        b.swap(
          nav,
          (key: RemoteKeys.star, press: short),
          (key: RemoteKeys.ok, press: short),
        ),
        AssignResult.protectedKey,
      );
      expect(b.encode(), before);
    });
  });

  group('restablecer', () {
    setUp(() {
      b.assign(vod, RemoteKeys.star, short, RensiAction.sleepTimer);
      b.assign(vod, RemoteKeys.star, long, RensiAction.screenMode);
      b.assign(live, RemoteKeys.star, short, RensiAction.sleepTimer);
    });

    test('una pulsación, una tecla, un contexto, todo', () {
      b.reset(vod, RemoteKeys.star, press: short);
      expect(b.actionOf(vod, RemoteKeys.star, short), RensiAction.toggleMyList);
      expect(b.actionOf(vod, RemoteKeys.star, long), RensiAction.screenMode);
      b.reset(vod, RemoteKeys.star);
      expect(b.isCustomized(vod, RemoteKeys.star), isFalse);
      expect(b.isCustomized(live, RemoteKeys.star), isTrue);
      b.resetContext(live);
      expect(b.hasUserChanges, isFalse);
    });

    test('elegir el valor de fábrica no guarda una diferencia', () {
      b.resetAll();
      b.assign(vod, RemoteKeys.guide, short, RensiAction.sleepTimer);
      b.assign(vod, RemoteKeys.guide, short, RensiAction.audioPicker);
      expect(b.hasUserChanges, isFalse);
    });
  });

  group('teclas aprendidas', () {
    final unknown = RemoteKey.fromAndroid(291, 0);

    test('identificada como la estrella hace lo que la estrella', () {
      b.learn(const LearnedKey(id: 'k291', alias: 'star', model: 'Hisense A'));
      expect(b.canonical(unknown), RemoteKeys.star);
      expect(b.actionOf(vod, unknown, short), RensiAction.toggleMyList);
    });

    test('sin nombre es una tecla más', () {
      b.learn(const LearnedKey(id: 'k291', model: 'Hisense A'));
      expect(b.allKeys, contains(unknown));
      expect(
        b.assign(vod, unknown, short, RensiAction.sleepTimer),
        AssignResult.ok,
      );
      b.forget(unknown);
      expect(b.allKeys, isNot(contains(unknown)));
      expect(b.hasUserChanges, isFalse);
    });

    test('en otro televisor queda inactiva hasta confirmarla', () {
      b.learn(const LearnedKey(id: 'k291', model: 'Hisense A'));
      b.assign(vod, unknown, short, RensiAction.sleepTimer);
      b.assign(vod, RemoteKeys.yellow, short, RensiAction.sleepTimer);

      final other = KeyBindings.decode(b.encode(), deviceModel: 'Otra marca');
      expect(other.isActive(unknown), isFalse);
      expect(other.actionOf(vod, unknown, short), RensiAction.none);
      expect(
        other.actionOf(vod, RemoteKeys.yellow, short),
        RensiAction.sleepTimer,
        reason: 'las estándar se aplican solas',
      );

      expect(other.confirm(unknown), isTrue);
      expect(other.actionOf(vod, unknown, short), RensiAction.sleepTimer);
    });

    test('confirmarla en el segundo televisor no la apaga en el primero', () {
      b.learn(const LearnedKey(id: 'k291', alias: 'star', model: 'TV 65'));
      final en55 = KeyBindings.decode(b.encode(), deviceModel: 'TV 55');
      expect(en55.canonical(unknown), unknown);
      expect(en55.confirm(unknown), isTrue);
      expect(en55.confirm(unknown), isFalse, reason: 'ya estaba');
      expect(en55.canonical(unknown), RemoteKeys.star);

      // La copia de la 55 vuelve a la 65: la tecla sigue siendo la estrella.
      final en65 = KeyBindings.decode(en55.encode(), deviceModel: 'TV 65');
      expect(en65.canonical(unknown), RemoteKeys.star);
      expect(en65.learned.single.model, 'TV 65');
      expect(en65.learned.single.also, ['TV 55']);
      // Y en un tercero, que nadie ha confirmado, no.
      expect(
        KeyBindings.decode(
          en55.encode(),
          deviceModel: 'Otro',
        ).isActive(unknown),
        isFalse,
      );
    });

    test('volver a identificarla en otro televisor conserva el primero', () {
      b.learn(const LearnedKey(id: 'k291', alias: 'star', model: 'TV 65'));
      final en55 = KeyBindings.decode(b.encode(), deviceModel: 'TV 55')
        ..learn(
          const LearnedKey(
            id: 'k291',
            alias: 'netflix',
            model: 'TV 55',
            remote: 'RC',
          ),
        );
      expect(en55.canonical(unknown), RemoteKeys.netflix);
      final en65 = KeyBindings.decode(en55.encode(), deviceModel: 'TV 65');
      expect(en65.canonical(unknown), RemoteKeys.netflix);
    });

    test(
      'la lista de televisores de una tecla tiene tope y no admite basura',
      () {
        var key = const LearnedKey(id: 'k291', model: 'TV 0');
        for (var i = 1; i <= 20; i++) {
          key = key.confirmedOn('TV $i');
        }
        expect(key.also, hasLength(LearnedKey.maxAlso));
        expect(key.activeOn('TV 0'), isTrue);
        expect(key.activeOn('TV 20'), isTrue);
        expect(key.activeOn('TV 1'), isFalse, reason: 'los más antiguos salen');

        final read = LearnedKey.fromJson({
          'id': 'k291',
          'model': 'TV 0',
          'also': ['TV 1', 7, '', 'TV 0', 'TV 1', null, 'x' * 200],
        })!;
        expect(read.also, ['TV 1', 'x' * 80]);
        expect(
          LearnedKey.fromJson({'id': 'k291', 'also': 'TV 1'})!.also,
          isEmpty,
        );
        // Una copia de antes de este cambio, sin la lista.
        expect(LearnedKey.fromJson({'id': 'k291', 'model': 'TV 0'})!.toJson(), {
          'id': 'k291',
          'model': 'TV 0',
        });
      },
    );
  });

  group('serialización', () {
    test('ida y vuelta', () {
      b.assign(vod, RemoteKeys.netflix, long, RensiAction.streamInfo);
      b.assign(nav, RemoteKeys.guide, short, RensiAction.none);
      b.learn(
        const LearnedKey(
          id: 's745',
          alias: 'keypad',
          model: 'Hisense A',
          remote: 'RC',
        ),
      );
      final copy = KeyBindings.decode(b.encode(), deviceModel: 'Hisense A');
      expect(copy.encode(), b.encode());
      expect(copy.resolve(nav, RemoteKeys.guide, short).isUser, isTrue);
      expect(copy.canonical(RemoteKey.fromAndroid(0, 745)), RemoteKeys.keypad);
    });

    test('solo viajan las diferencias', () {
      expect((jsonDecode(b.encode()) as Map)['bindings'], isEmpty);
    });

    test('ilegible, de otra versión o de otro tipo → fábrica', () {
      for (final raw in [
        null, '', 'x', '[]', '{}', '{"v":99,"bindings":{}}', '{"v":"1"}', //
      ]) {
        expect(KeyBindings.decode(raw).hasUserChanges, isFalse, reason: '$raw');
        expect(KeyBindings.isValid(raw), isFalse, reason: '$raw');
      }
      expect(KeyBindings.isValid(b.encode()), isTrue);
      expect(KeyBindings.isValid(['a']), isFalse);
    });

    test('descarta lo desconocido y lo prohibido, conserva lo demás', () {
      final read = KeyBindings.decode(
        jsonEncode({
          'v': 1,
          'bindings': {
            'navigation': {
              'ok': {'short': 'none'},
              'star': {'short': 'accionDelFuturo', 'long': 'goSearch'},
              '???': {'short': 'goSearch'},
            },
            'marte': {
              'star': {'short': 'goSearch'},
            },
            'text': {
              'star': {'short': 'goSearch'},
            },
            'guide': 'no es un mapa',
          },
          'learned': [
            'x',
            {'id': 7},
            {'id': 'guide'},
          ],
        }),
      );
      expect(read.actionOf(nav, RemoteKeys.ok, short), RensiAction.activate);
      expect(
        read.actionOf(nav, RemoteKeys.star, short),
        RensiAction.toggleMyList,
      );
      expect(read.actionOf(nav, RemoteKeys.star, long), RensiAction.goSearch);
      expect(read.learned, isEmpty);
    });

    test('un mapa que deja el reproductor sin ATRÁS se repara', () {
      final read = KeyBindings.decode(
        jsonEncode({
          'v': 1,
          'bindings': {
            'vodPlayer': {
              'back': {'short': 'none', 'long': 'none'},
              'star': {'short': 'sleepTimer'},
            },
          },
        }),
      );
      expect(read.actionOf(vod, RemoteKeys.back, short), RensiAction.back);
      expect(
        read.actionOf(vod, RemoteKeys.star, short),
        RensiAction.sleepTimer,
      );
    });
  });
}
