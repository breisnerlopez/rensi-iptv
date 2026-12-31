// Tabla contexto × tecla × pulsación (plan §4.3 y §5.12): falla si queda una
// celda sin declarar o si un valor de fábrica no tiene sentido en su contexto.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/builtin_actions.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/player_remote_actions.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';

import '../widgets/player/controls/fake_controls_delegate.dart';

void main() {
  test('todo contexto tiene su tabla', () {
    expect(factoryBindings.keys.toSet(), RemoteContext.values.toSet());
  });

  for (final context in RemoteContext.values) {
    group('tabla ${context.name}', () {
      final table = factoryBindings[context]!;

      test('declara todas las teclas del catálogo y ninguna más', () {
        expect(table.keys.toSet(), RemoteKeys.known.toSet());
      });

      test('cada celda resuelve a una acción válida en el contexto', () {
        final bindings = KeyBindings();
        for (final key in RemoteKeys.known) {
          for (final press in KeyPress.values) {
            final action = bindings.actionOf(context, key, press);
            if (context == RemoteContext.text) continue;
            // Global puede declarar acciones de navegación (MENU).
            if (context == RemoteContext.global) continue;
            expect(
              action.validIn(context) || action == RensiAction.none,
              isTrue,
              reason: '${context.name} ${key.id} ${press.name} → $action',
            );
          }
        }
      });

      test('ninguna flecha ni dígito declara acción larga', () {
        for (final e in table.entries) {
          if (e.key.acceptsLong) continue;
          expect(e.value.long, RensiAction.none, reason: e.key.id);
        }
      });
    });
  }

  test('valores de fábrica del mando de referencia (§4.3)', () {
    const n = RemoteContext.navigation;
    const v = RemoteContext.vodPlayer;
    const l = RemoteContext.livePlayer;
    const g = RemoteContext.guide;
    const s = KeyPress.short;
    const h = KeyPress.long;
    final expected = <(RemoteContext, RemoteKey, KeyPress), RensiAction>{
      (n, RemoteKeys.ok, s): RensiAction.activate,
      (n, RemoteKeys.ok, h): RensiAction.contextMenu,
      (n, RemoteKeys.menu, s): RensiAction.contextMenu,
      (n, RemoteKeys.menu, h): RensiAction.goSearch,
      (n, RemoteKeys.channelUp, s): RensiAction.pageUp,
      (n, RemoteKeys.channelDown, s): RensiAction.pageDown,
      (n, RemoteKeys.guide, s): RensiAction.goGuide,
      (n, RemoteKeys.liveTv, s): RensiAction.lastLiveChannel,
      (n, RemoteKeys.star, s): RensiAction.toggleMyList,
      (n, RemoteKeys.back, h): RensiAction.goHome,
      (v, RemoteKeys.ok, s): RensiAction.togglePlay,
      (v, RemoteKeys.ok, h): RensiAction.showOptions,
      (v, RemoteKeys.up, s): RensiAction.showTransport,
      (v, RemoteKeys.down, s): RensiAction.showOptions,
      (v, RemoteKeys.left, s): RensiAction.seekBack,
      (v, RemoteKeys.right, s): RensiAction.seekForward,
      (v, RemoteKeys.channelUp, s): RensiAction.nextEpisode,
      (v, RemoteKeys.channelDown, s): RensiAction.previousEpisode,
      (v, RemoteKeys.guide, s): RensiAction.audioPicker,
      (v, RemoteKeys.menu, s): RensiAction.showOptions,
      (v, RemoteKeys.star, s): RensiAction.toggleMyList,
      (v, RemoteKeys.back, h): RensiAction.closePlayer,
      (l, RemoteKeys.ok, s): RensiAction.showBanner,
      (l, RemoteKeys.ok, h): RensiAction.toggleMyList,
      (l, RemoteKeys.up, s): RensiAction.channelUp,
      (l, RemoteKeys.channelDown, s): RensiAction.channelDown,
      (l, RemoteKeys.left, s): RensiAction.channelList,
      (l, RemoteKeys.guide, s): RensiAction.channelList,
      (l, RemoteKeys.right, s): RensiAction.lastChannel,
      (g, RemoteKeys.ok, h): RensiAction.contextMenu,
      for (final c in [n, v, l, g]) ...{
        (c, RemoteKeys.back, s): RensiAction.back,
        for (final app in [
          RemoteKeys.netflix,
          RemoteKeys.youtube,
          RemoteKeys.primeVideo,
          RemoteKeys.disneyPlus,
        ])
          (c, app, s): RensiAction.none,
      },
    };
    final bindings = KeyBindings();
    expected.forEach((cell, action) {
      expect(bindings.actionOf(cell.$1, cell.$2, cell.$3), action,
          reason: '$cell');
    });
  });

  group('identidad de las teclas', () {
    test('no hay códigos ni identificadores repetidos', () {
      final codes = [
        for (final k in RemoteKeys.known)
          if (k.code != null) k.code,
      ];
      expect(codes.toSet().length, codes.length);
      expect({for (final k in RemoteKeys.known) k.id}.length,
          RemoteKeys.known.length);
    });

    test('códigos medidos en el mando real', () {
      expect(RemoteKey.fromAndroid(265, 0), RemoteKeys.netflix);
      expect(RemoteKey.fromAndroid(172, 362), RemoteKeys.guide);
    });

    // Flutter entrega así las que no conoce: plano Android | código.
    KeyEvent event(int code, int scan) => KeyDownEvent(
          physicalKey: kAndroidToPhysicalKey[scan] ??
              PhysicalKeyboardKey(0x1100000000 | (scan == 0 ? code : scan)),
          logicalKey: kAndroidToLogicalKey[code] ??
              LogicalKeyboardKey(0x1100000000 | code),
          timeStamp: Duration.zero,
        );

    test('nativo y Flutter identifican igual cualquier tecla de Android', () {
      for (var code = 1; code <= 320; code++) {
        expect(RemoteKey.fromEvent(event(code, 0)),
            RemoteKey.fromAndroid(code, 0),
            reason: 'KEYCODE $code');
      }
    });

    test('una tecla sin KEYCODE se distingue por su código de exploración', () {
      final a = RemoteKey.fromEvent(event(0, 745));
      expect(a, RemoteKey.fromAndroid(0, 745));
      expect(a, isNot(RemoteKey.fromAndroid(0, 746)));
      // También si Flutter le conoce tecla física.
      final scan = kAndroidToPhysicalKey.keys.first;
      expect(RemoteKey.fromEvent(event(0, scan)),
          RemoteKey.fromAndroid(0, scan));
    });

    test('parse ida y vuelta; rechaza basura', () {
      for (final id in ['guide', 'k291', 's745', 'l61']) {
        expect(RemoteKey.parse(id)?.id, id);
      }
      expect(RemoteKey.parse('k172'), RemoteKeys.guide);
      for (final id in ['', 'k', 'k-1', 'kabc', 's0', 'x12', 'guía']) {
        expect(RemoteKey.parse(id), isNull, reason: id);
      }
    });

    test('OK y ATRÁS aceptan sus variantes', () {
      for (final code in [23, 66, 160, 96]) {
        expect(RemoteKey.fromAndroid(code, 0), RemoteKeys.ok);
      }
      for (final code in [4, 111]) {
        expect(RemoteKey.fromAndroid(code, 0), RemoteKeys.back);
      }
    });
  });

  test('toda acción que se ofrece tiene quien la ejecute', () {
    // Las del reproductor de TV las registra su puente mientras está abierto.
    final player = TvPlayerController(delegate: FakeControlsDelegate());
    final detach = PlayerRemoteActions.attach(player);
    addTearDown(() {
      detach();
      player.dispose();
    });
    // Las registra cada pantalla mientras está montada: se prueban sobre la
    // pantalla real en remote_bridges_test y remote_consumers_test.
    const onScreens = {
      RensiAction.goMovies, RensiAction.goSeries, RensiAction.goLive, //
      RensiAction.goGuide, RensiAction.goMyList, RensiAction.goSettings,
      RensiAction.markWatched, RensiAction.listStart, RensiAction.listEnd,
      RensiAction.jumpToLetter, RensiAction.sortFilter, RensiAction.toggleView,
      RensiAction.guideNow, RensiAction.guideNextDay,
      RensiAction.guidePreviousDay,
    };
    const info = RemoteContextInfo(RemoteContext.livePlayer);
    for (final a in RensiAction.values) {
      if (!a.assignable || a == RensiAction.none) continue;
      if (RemoteActions.awaitingConsumer.containsKey(a)) continue;
      if (onScreens.contains(a)) continue;
      expect(
        RemoteActions.syntheticKeyOf(a) != null ||
            builtinActions.containsKey(a) ||
            RemoteActions.canRunDirectly(a, info),
        isTrue,
        reason: '$a se ofrece y no hace nada: impleméntala o añádela a '
            'RemoteActions.awaitingConsumer',
      );
    }
  });
}
