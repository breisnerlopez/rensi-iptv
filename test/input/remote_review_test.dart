// Fallos encontrados en la revisión de la rama, como aserciones.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/remote_key_table.dart';
import 'package:rensi_iptv/screens/remote/remote_test_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

void main() {
  final store = RemoteBindingsStore.instance;
  final interceptor = RemoteKeyInterceptor.instance;

  setUp(() async => setUpRemote());

  void install() {
    interceptor.install();
    addTearDown(interceptor.uninstall);
  }

  NavigatorState nav() => appNavigatorKey.currentState!;

  Future<void> openHome(WidgetTester tester) => tester
      .pumpWidget(remoteApp(const Scaffold(body: Text('INICIO'))));

  Future<void> push(WidgetTester tester, Widget page) async {
    nav().push(MaterialPageRoute<void>(builder: (_) => page));
    await tester.pumpAndSettle();
  }

  Widget player({FocusOnKeyEventCallback? onKey}) => RemoteContextScope(
        remoteContext: RemoteContext.vodPlayer,
        child: Focus(
            autofocus: true, onKeyEvent: onKey, child: const Text('VIDEO')),
      );

  /// ATRÁS como lo entrega Android 16: `popRoute` llega siempre, consuma o no la
  /// aplicación la tecla, y antes o después del «soltar».
  Future<void> back16(WidgetTester tester,
      {Duration held = const Duration(milliseconds: 60),
      bool popFirst = true}) async {
    final b = RemoteButton.of(RemoteKeys.back)..down();
    await tester.pump(held);
    if (popFirst) await tester.binding.handlePopRoute();
    b.up();
    if (!popFirst) await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  group('identidad con el mapa de fábrica', () {
    for (final handled in [true, false]) {
      testWidgets(
          handled
              ? 'si un widget usa la tecla, solo cambia ATRÁS mantenido'
              : 'si nadie la usa, solo actúan acciones de fábrica ejecutables',
          (tester) async {
        final diffs = <String>{};
        final allowed = <String>{};
        for (final ctx
            in RemoteContext.values.where((c) => c != RemoteContext.global)) {
          for (final key in RemoteKeys.known.where((k) => k.code != null)) {
            for (final long in [false, true]) {
              final id = '${ctx.name}/${key.id}/${long ? 'larga' : 'corta'}';
              final info = RemoteContextInfo(ctx);
              final text = ctx == RemoteContext.text;
              if (key == RemoteKeys.back) {
                if (long && !text && ctx != RemoteContext.guide) {
                  allowed.add(id);
                }
              } else if (!handled &&
                  !text &&
                  key.group != KeyGroup.core &&
                  !RemoteKeys.neverAssignable.contains(key) &&
                  KeyPress.values.any((p) => RemoteActions.canRunDirectly(
                      store.bindings.actionOf(ctx, key, p), info))) {
                allowed.add(id);
              }
              final runs = <String>[];
              for (final on in [false, true]) {
                final seen = <String>[];
                if (on) interceptor.install();
                await tester.pumpWidget(remoteApp(KeyedSubtree(
                  key: UniqueKey(),
                  child: RemoteContextScope(
                    remoteContext: ctx,
                    child: Focus(
                      autofocus: true,
                      onKeyEvent: (_, e) {
                        seen.add('${e.runtimeType}:${e.logicalKey.keyId}');
                        return handled
                            ? KeyEventResult.handled
                            : KeyEventResult.ignored;
                      },
                      child: const SizedBox.expand(),
                    ),
                  ),
                )));
                await tester.pump();
                final b = RemoteButton.of(key);
                seen.add('d=${b.down()}');
                if (long) {
                  await tester.pump(const Duration(milliseconds: 500));
                  seen.add('r=${b.repeat()}');
                } else {
                  await tester.pump(const Duration(milliseconds: 60));
                }
                seen.add('u=${b.up()}');
                expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty);
                await tester.pump(const Duration(seconds: 3));
                if (on) interceptor.uninstall();
                runs.add(seen.join(','));
              }
              if (runs[0] != runs[1]) diffs.add(id);
            }
          }
        }
        expect(diffs.difference(allowed), isEmpty);
        expect(diffs, isNotEmpty);
        if (handled) {
          expect(diffs, {
            'navigation/back/larga',
            'vodPlayer/back/larga',
            'livePlayer/back/larga',
          }.map((e) => e.replaceFirst('back', RemoteKeys.back.id)).toSet());
        }
      });
    }
  });

  group('ATRÁS en Android 16', () {
    for (final popFirst in [true, false]) {
      final order = popFirst ? 'antes' : 'después';

      testWidgets('mantenido hace solo su acción (eco $order de soltar)',
          (tester) async {
        install();
        var exits = 0;
        await tester.pumpWidget(remoteApp(PopScope(
          canPop: false,
          onPopInvokedWithResult: (_, _) => exits++,
          child: const Scaffold(body: Text('INICIO')),
        )));
        await push(tester, const Scaffold(body: Text('FICHA')));
        await back16(tester,
            held: const Duration(milliseconds: 600), popFirst: popFirst);
        expect(find.text('INICIO'), findsOneWidget);
        expect(exits, 0, reason: 'no debe preguntar además si se quiere salir');
      });

      testWidgets('corto sin cambios sigue cerrando una pantalla (eco $order)',
          (tester) async {
        install();
        await openHome(tester);
        await push(tester, const Scaffold(body: Text('FICHA')));
        await push(tester, const Scaffold(body: Text('REPARTO')));
        await back16(tester, popFirst: popFirst);
        expect(find.text('FICHA'), findsOneWidget);
      });

      testWidgets('cambiado: su acción y nada más (eco $order)',
          (tester) async {
        install();
        // «Atrás» solo puede mudarse a un botón que este mando sepa enviar.
        await store.recordPress(
            RawKeyPress(
                key: RemoteKeys.star,
                keyCode: RemoteKeys.star.code,
                scanCode: null,
                down: true),
            long: false);
        store
          ..assign(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short,
              RensiAction.back)
          ..assign(RemoteContext.vodPlayer, RemoteKeys.back, KeyPress.short,
              RensiAction.togglePlay);
        expect(
            store.bindings.actionOf(
                RemoteContext.vodPlayer, RemoteKeys.back, KeyPress.short),
            RensiAction.togglePlay);
        final seen = <LogicalKeyboardKey>[];
        await openHome(tester);
        await push(tester, player(onKey: (_, e) {
          if (e is KeyDownEvent) seen.add(e.logicalKey);
          return KeyEventResult.handled;
        }));
        await back16(tester, popFirst: popFirst);
        expect(seen, [LogicalKeyboardKey.mediaPlayPause]);
        expect(find.text('VIDEO'), findsOneWidget);
      });
    }

    testWidgets('«Probar mando»: un ATRÁS corto se enseña y no sale',
        (tester) async {
      install();
      tester.useTv();
      await openHome(tester);
      await push(tester, const RemoteTestScreen());
      await back16(tester);
      expect(find.byType(RemoteTestScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      // Mantenerlo termina la escucha, pero no cierra la pantalla.
      await back16(tester, held: const Duration(milliseconds: 600));
      expect(find.byType(RemoteTestScreen), findsOneWidget);
      await back16(tester);
      expect(find.byType(RemoteTestScreen), findsNothing);
    });

    testWidgets('pasado el margen, un «atrás» sin tecla es del usuario',
        (tester) async {
      install();
      var time = DateTime(2026);
      interceptor.now = () => time;
      await openHome(tester);
      await push(tester, const Scaffold(body: Text('FICHA')));
      // Android 12: consumida la larga, no llega ningún eco.
      await tester.hold(RemoteKeys.back);
      await push(tester, const Scaffold(body: Text('FICHA')));
      time = time.add(const Duration(milliseconds: 500));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('FICHA'), findsNothing);
    });
  });

  group('avisos que no dejan salir', () {
    Future<void> openImport(WidgetTester tester, {bool scope = true}) async {
      await openHome(tester);
      await push(tester,
          const Scaffold(body: Focus(autofocus: true, child: Text('DESCARGAS'))));
      const dialog = AlertDialog(title: Text('IMPORTANDO'));
      // Igual que la importación de Descargas.
      showDialog<void>(
        context: nav().context,
        barrierDismissible: false,
        builder: (_) =>
            scope ? const PopScope(canPop: false, child: dialog) : dialog,
      );
      await tester.pumpAndSettle();
    }

    for (final scope in [true, false]) {
      testWidgets('ATRÁS mantenido no quita la importación (PopScope: $scope)',
          (tester) async {
        install();
        await openImport(tester, scope: scope);
        await tester.hold(RemoteKeys.back);
        await tester.pumpAndSettle();
        expect(find.text('IMPORTANDO'), findsOneWidget);
        nav().pop(); // el cierre programado al acabar la copia
        await tester.pumpAndSettle();
        expect(find.text('DESCARGAS'), findsOneWidget);
      });
    }

    testWidgets('ninguna acción pone otra pantalla encima', (tester) async {
      install();
      store.assign(RemoteContext.navigation, RemoteKeys.star, KeyPress.short,
          RensiAction.switchPlaylist);
      await openImport(tester);
      await tester.tapKey(RemoteKeys.star);
      await tester.pumpAndSettle();
      expect(find.text('IMPORTANDO').hitTestable(), findsOneWidget);
      nav().pop();
      await tester.pumpAndSettle();
      expect(find.text('DESCARGAS'), findsOneWidget);
    });

    testWidgets('una pantalla bloqueante intermedia frena la vuelta',
        (tester) async {
      install();
      await openHome(tester);
      await push(
          tester,
          const PopScope(
              canPop: false, child: Scaffold(body: Text('TRABAJANDO'))));
      await push(tester, const Scaffold(body: Text('DETALLE')));
      await tester.hold(RemoteKeys.back);
      await tester.pumpAndSettle();
      expect(find.text('TRABAJANDO'), findsOneWidget);
    });

    testWidgets('«Inicio» sí cierra el reproductor, que pide confirmación',
        (tester) async {
      install();
      store.assign(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short,
          RensiAction.goHome);
      await openHome(tester);
      await push(tester, const Scaffold(body: Text('FICHA')));
      await push(tester, PopScope(canPop: false, child: player()));
      await tester.tapKey(RemoteKeys.star);
      await tester.pumpAndSettle();
      expect(find.text('INICIO'), findsOneWidget);
    });
  });

  testWidgets('cerrar un reproductor que ya está saliendo no cierra Inicio',
      (tester) async {
    install();
    await openHome(tester);
    await push(tester, player(onKey: (_, e) {
      if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.goBack) {
        nav().pop(); // un control que sale al bajar la tecla
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }));
    final b = RemoteButton.of(RemoteKeys.back)..down();
    await tester.pump(const Duration(milliseconds: 20));
    b
      ..repeat() // input keyevent --longpress
      ..up();
    await tester.pumpAndSettle();
    expect(find.text('INICIO'), findsOneWidget);
  });

  for (final threshold in [450, 800]) {
    testWidgets(
        'un reproductor con su propio ATRÁS mantenido ($threshold ms) no cierra '
        'además la ficha', (tester) async {
      install();
      // Como TvPlayerController: cierra su capa al bajar la tecla y mide él
      // también la pulsación, sin mirar si su ruta sigue siendo la actual.
      Timer? hold;
      addTearDown(() => hold?.cancel());
      var exits = 0;
      await openHome(tester);
      await push(tester, const Scaffold(body: Text('FICHA')));
      nav().push(PageRouteBuilder<void>(
        // Televisor lento: la salida sigue en marcha cuando vencería.
        reverseTransitionDuration: const Duration(seconds: 2),
        pageBuilder: (_, _, _) => player(onKey: (_, e) {
          if (e.logicalKey != LogicalKeyboardKey.goBack) {
            return KeyEventResult.ignored;
          }
          if (e is KeyDownEvent) {
            hold = Timer(Duration(milliseconds: threshold), () {
              exits++;
              nav().pop();
            });
          } else if (e is KeyUpEvent) {
            hold?.cancel();
          }
          return KeyEventResult.handled;
        }),
      ));
      await tester.pumpAndSettle();
      final b = RemoteButton.of(RemoteKeys.back)..down();
      await tester.pump(const Duration(milliseconds: 460));
      b.up();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(exits, 0);
      expect(find.text('FICHA'), findsOneWidget);
    });
  }

  testWidgets('panel en el Overlay raíz: ATRÁS mantenido cierra el reproductor',
      (tester) async {
    install();
    await openHome(tester);
    await push(tester, const Scaffold(body: Text('FICHA')));
    await push(tester, player());
    // Como VideoSettingsWidget: OverlayEntry raíz que cierra con ATRÁS al bajar.
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => FocusScope(
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, e) {
            if (e is KeyDownEvent &&
                e.logicalKey == LogicalKeyboardKey.goBack) {
              entry.remove();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Material(
              child: TextButton(
                  autofocus: true,
                  onPressed: () {},
                  child: const Text('PANEL'))),
        ),
      ),
    );
    nav().overlay!.insert(entry);
    await tester.pumpAndSettle();
    final info = RemoteContextInfo.current();
    expect(info.context, RemoteContext.vodPlayer);
    expect(info.onControls, isTrue, reason: 'la cruceta es del panel');
    await tester.hold(RemoteKeys.back);
    await tester.pumpAndSettle();
    expect(find.text('FICHA'), findsOneWidget);
  });

  testWidgets('una larga de fábrica sin dueño no se come la corta',
      (tester) async {
    install();
    final seen = <LogicalKeyboardKey>[];
    store.assign(RemoteContext.livePlayer, RemoteKeys.guide, KeyPress.short,
        RensiAction.togglePlay);
    await tester.pumpWidget(remoteApp(RemoteContextScope(
      remoteContext: RemoteContext.livePlayer,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, e) {
          if (e is KeyDownEvent) seen.add(e.logicalKey);
          return KeyEventResult.handled;
        },
        child: const SizedBox.expand(),
      ),
    )));
    await tester.pump();
    await tester.hold(RemoteKeys.guide);
    expect(seen, [LogicalKeyboardKey.mediaPlayPause]);
  });

  testWidgets('tecla como OK: el reproductor no recibe repeticiones',
      (tester) async {
    install();
    final seen = <Type>[];
    store.assign(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short,
        RensiAction.activate);
    await openHome(tester);
    await push(tester, player(onKey: (_, e) {
      seen.add(e.runtimeType);
      return KeyEventResult.handled;
    }));
    RemoteButton.of(RemoteKeys.star)
      ..down()
      ..repeat()
      ..up();
    await tester.pump();
    expect(seen, [KeyDownEvent, KeyUpEvent]);
  });

  group('mapa escrito por otra vía (copia restaurada)', () {
    Future<SharedPreferences> restore() async {
      store.assign(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short,
          RensiAction.togglePlay);
      await Future<void>.delayed(Duration.zero);
      final other = KeyBindings()
        ..assign(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short,
            RensiAction.sleepTimer);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('remote_bindings_v1', other.encode());
      return prefs;
    }

    RensiAction star(KeyBindings b) =>
        b.actionOf(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short);

    test('refreshIfChanged la recoge', () async {
      await restore();
      await store.refreshIfChanged();
      expect(star(store.bindings), RensiAction.sleepTimer);
    });

    test('un cambio posterior no la pisa y tampoco se pierde', () async {
      final prefs = await restore();
      store
        ..assign(RemoteContext.vodPlayer, RemoteKeys.netflix, KeyPress.short,
            RensiAction.stop)
        ..assign(RemoteContext.vodPlayer, RemoteKeys.info, KeyPress.short,
            RensiAction.togglePlay);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final disk =
          KeyBindings.decode(prefs.getString('remote_bindings_v1'));
      for (final b in [disk, store.bindings]) {
        expect(star(b), RensiAction.sleepTimer);
        expect(
            b.actionOf(RemoteContext.vodPlayer, RemoteKeys.netflix,
                KeyPress.short),
            RensiAction.stop);
        expect(
            b.actionOf(
                RemoteContext.vodPlayer, RemoteKeys.info, KeyPress.short),
            RensiAction.togglePlay);
      }
    });
  });
}
