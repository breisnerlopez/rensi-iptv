// «No se carga nada hasta abrir», en ejecución: la app de prueba arranca hasta
// Inicio, sin historial, con los interruptores ENCENDIDOS y APAGADOS, y se
// compara. Nada de `lib/alma` crea temporizadores, ni deja motores de
// fotogramas, oyentes o imágenes de más.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart' show MovieDetail;
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/player_state.dart';

import '../navigation/nav_harness.dart';
import 'cero_impacto.dart';

// ignore: invalid_use_of_protected_member
bool _oyentes(ChangeNotifier n) => n.hasListeners;

/// Para mirar el árbol con Inicio ya pintado y antes de desmontarlo.
VoidCallback? reconstruido;

/// Lo que queda tras arrancar hasta Inicio.
class _Foto {
  /// Temporizadores creados mientras se pintaba, con la pila de quien los creó.
  final timers = <({bool periodico, String pila})>[];
  late int motores, imagenes;
  late bool oyeBloqueo, oyeIncognito;

  Iterable<String> get deAlma => [
        for (final t in timers)
          if (t.pila.contains('package:rensi_iptv/alma/')) t.pila,
      ];
  int get periodicos => timers.where((t) => t.periodico).length;
}

Widget _inicio([List<WatchHistory> historial = const []]) => HomeShell(
      playlist: fakePlaylist,
      sections: AppSection.values,
      onSearch: () {},
      onDownloads: () {},
      pageBuilder: (_, s) => s != AppSection.home
          ? const SizedBox()
          : RedesignHome(
              movieCategories: const [],
              seriesCategories: const [],
              continueWatching: historial,
              onOpen: (_) {},
              onPlay: (_) {},
              onResume: (_) {},
              onRemove: (_) {},
              onSeeAll: (_) {},
              onSeeAllContinue: () {},
            ),
    );

Future<_Foto> _arranca(WidgetTester tester, AlmaSwitches interruptores,
    {List<WatchHistory> historial = const []}) async {
  // Lo que la franja ya averiguó en otra pasada no se vuelve a preguntar.
  MovieDetail.forget();
  AlmaSwitches.debugSet(interruptores);
  // Inicio los relee de las preferencias en su carga: que digan lo mismo.
  await almaDetalles.write(interruptores.detalles);
  await almaHuevos.write(interruptores.sorpresas);
  await almaJuegos.write(interruptores.juegos);
  final foto = _Foto();
  await runZoned(
    () async {
      await pumpAt(tester, _inicio(historial), tv960);
      if (historial.isNotEmpty) {
        // La base contesta en tiempo real (el veredicto del saludo).
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 200));
        }
        reconstruido?.call();
      }
      await tester.pump(const Duration(seconds: 30)); // Inicio en reposo
    },
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, d, f) {
        foto.timers.add((periodico: false, pila: '${StackTrace.current}'));
        return parent.createTimer(zone, d, f);
      },
      createPeriodicTimer: (self, parent, zone, d, f) {
        foto.timers.add((periodico: true, pila: '${StackTrace.current}'));
        return parent.createPeriodicTimer(zone, d, f);
      },
    ),
  );
  foto
    ..motores = tester.binding.transientCallbackCount
    ..imagenes = imageCache.currentSize + imageCache.pendingImageCount
    ..oyeBloqueo = _oyentes(AppLock.locked as ChangeNotifier)
    ..oyeIncognito = _oyentes(PlayerState.incognito);
  expectSinJuegos(tester);
  // Desmontar, para que la siguiente pasada arranque de cero.
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  return foto;
}

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(() async {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    await tearDownHarness();
  });

  const todo = AlmaSwitches(detalles: true, sorpresas: true, juegos: true);

  testWidgets(
      'hasta Inicio, sin historial y con los detalles encendidos: ningún '
      'temporizador, motor, oyente ni imagen de lib/alma', (tester) async {
    final apagado = await _arranca(tester, AlmaSwitches.off);
    final encendido = await _arranca(tester, todo);

    expect(encendido.deAlma, isEmpty,
        reason: 'lib/alma creó un temporizador al arrancar:\n'
            '${encendido.deAlma.join('\n---\n')}');
    expect(apagado.deAlma, isEmpty);
    // La medida ve de verdad los temporizadores del arranque (los del
    // armazón y de Inicio); si no viera ninguno, lo de arriba no probaría nada.
    expect(apagado.timers, isNotEmpty);
    // Encender los interruptores no cambia lo que queda vivo.
    expect(encendido.periodicos, apagado.periodicos,
        reason: 'temporizadores periódicos creados hasta Inicio');
    expect(encendido.timers.length, apagado.timers.length,
        reason: 'temporizadores creados hasta Inicio');
    expect(encendido.motores, apagado.motores,
        reason: 'motores de fotogramas vivos con Inicio en reposo');
    expect(encendido.imagenes, apagado.imagenes, reason: 'caché de imágenes');
    expect(encendido.oyeBloqueo, apagado.oyeBloqueo,
        reason: 'oyentes de AppLock.locked');
    expect(encendido.oyeIncognito, apagado.oyeIncognito,
        reason: 'oyentes de PlayerState.incognito');
  });

  testWidgets(
      'hasta Inicio CON algo a medias: el saludo y la hora de fin no crean '
      'temporizadores, motores ni oyentes, ni repintan Inicio de más',
      (tester) async {
    await harnessDb.insertPlaylist(fakePlaylist);
    final historial = [
      WatchHistory(
        playlistId: fakePlaylist.id,
        contentType: ContentType.vod,
        streamId: 'm',
        title: 'Faros del norte',
        imagePath: 'http://img/c.jpg',
        watchDuration: const Duration(minutes: 30),
        totalDuration: const Duration(minutes: 64),
        lastWatched: DateTime(2026),
      ),
    ];
    var inicios = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is RedesignHome) inicios++;
    };
    addTearDown(() {
      debugOnRebuildDirtyWidget = null;
      reconstruido = null;
    });

    var detalles = -1;
    reconstruido = () => detalles = find.byType(AlmaVisible).evaluate().length;
    // Una pasada en balde: el descubrimiento solo programa su arranque la
    // primera vez que se abre Inicio en el proceso, con o sin detalles.
    await _arranca(tester, AlmaSwitches.off, historial: historial);
    inicios = 0;
    final apagado =
        await _arranca(tester, AlmaSwitches.off, historial: historial);
    final sinAlma = inicios;
    expect(detalles, 0, reason: 'apagado no se monta ningún detalle');

    inicios = 0;
    final encendido = await _arranca(tester, todo, historial: historial);
    expect(detalles, 1, reason: 'encendido, el saludo sí sale (34 min)');
    expect(inicios, sinAlma,
        reason: 'reconstrucciones de RedesignHome hasta Inicio en reposo');

    expect(encendido.deAlma, isEmpty);
    expect(encendido.periodicos, apagado.periodicos);
    expect(encendido.timers.length, apagado.timers.length,
        reason: 'temporizadores creados hasta Inicio');
    expect(encendido.motores, apagado.motores);
    expect(encendido.imagenes, apagado.imagenes);
    expect(encendido.oyeBloqueo, apagado.oyeBloqueo);
    expect(encendido.oyeIncognito, apagado.oyeIncognito);
  });

  testWidgets('sin historial no hay ningún detalle que decir', (tester) async {
    AlmaSwitches.debugSet(todo);
    await pumpAt(tester, _inicio(), tv960);
    expect(find.byType(AlmaVisible), findsNothing);
    expectSinJuegos(tester);
  });

  testWidgets('la medida ve los temporizadores de quien sí los crea',
      (tester) async {
    // Control: si el recorrido de zonas dejara de ver los temporizadores, la
    // prueba de arriba pasaría en falso.
    final vistos = <bool>[];
    late Timer t;
    runZoned(
      () => t = Timer.periodic(const Duration(minutes: 1), (_) {}),
      zoneSpecification: ZoneSpecification(
        createPeriodicTimer: (self, parent, zone, d, f) {
          vistos.add(true);
          return parent.createPeriodicTimer(zone, d, f);
        },
      ),
    );
    t.cancel();
    expect(vistos, [true]);
  });
}
