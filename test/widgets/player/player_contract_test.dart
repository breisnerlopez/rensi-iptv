// Lo que el reproductor promete a quien lo abre: punto de arranque, receptor
// explícito, cómo acabó y control parental al cambiar de canal.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/playlist_content_state.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';
import 'package:rensi_iptv/widgets/player/player_result.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_channel_selector_widget.dart';

import '../../helpers/player/player_bench.dart';

ContentItem _canal(int n, String categoria, {int? numero}) => ContentItem(
  'http://panel.invalid/canal$n.ts',
  'Canal $n',
  '',
  ContentType.liveStream,
  liveStream: LiveStream(
    streamId: 'http://panel.invalid/canal$n.ts',
    name: 'Canal $n',
    streamIcon: '',
    categoryId: categoria,
    number: numero,
    epgChannelId: '',
    playlistId: 'm',
  ),
);

void main() {
  setUpAll(PlayerBench.prepara);

  group('posición de arranque y receptor', () {
    testReproductor('0 es «desde el principio», y no convierte en receptor', (
      b,
    ) async {
      final p = pelicula();
      await WatchHistoryService().saveWatchHistory(
        WatchHistory(
          playlistId: 'm',
          contentType: p.contentType,
          streamId: p.id,
          lastWatched: DateTime(2026),
          title: p.name,
          watchDuration: const Duration(minutes: 20),
          totalDuration: const Duration(hours: 1),
        ),
      );
      await b.abre(p, desdeMs: 0);
      expect(b.motor.ordenes.first, 'open pelicula.mkv @0s');
      final s = b.controlesTv!.controller.snap;
      expect(s.canFavorite, isTrue);
      expect(s.canExitAtEnd, isTrue);
    });

    testReproductor('el receptor se declara', (b) async {
      b.receptor = true;
      await b.abre(pelicula());
      final s = b.controlesTv!.controller.snap;
      expect(s.canFavorite, isFalse);
      expect(s.canExitAtEnd, isFalse);
    });
  });

  testReproductor('número de canal: el del proveedor; si no lo da, la posición',
      (b) async {
    final cola = [
      _canal(1, 'c', numero: 501),
      _canal(2, 'c', numero: 2), // no es el segundo de nadie más
      _canal(3, 'c'),
    ];
    await b.reproduce(cola[2], cola: cola);
    final d = b.controlesTv!.controller.delegate;
    expect([for (final e in d.queueEntries()) e.displayNumber], [501, 2, 3]);
    expect(d.queueIndexOfNumber(501), 0);
    expect(d.queueIndexOfNumber(1), isNull, reason: 'ese puesto es el 501');
    await b.pulsa(Tecla.dos);
    await b.pulsa(Tecla.ok);
    expect(PlayerState.currentContent?.name, 'Canal 2');
  });

  group('cómo acabó', () {
    void alFinal(PlayerBench b) {
      b.motor.emitePosicion(const Duration(hours: 1));
      b.motor.emiteCompletado(true);
      b.motor.emitePlaying(false);
    }

    for (final tv in [true, false]) {
      testReproductor('hasta el final (${tv ? 'TV' : 'teléfono'}): una vez', (
        b,
      ) async {
        final avisos = <PlayerResult>[];
        b.alAcabar = avisos.add;
        await b.reproduce(pelicula());
        alFinal(b);
        await b.avanza(const Duration(seconds: 2));
        expect(avisos.single.end, PlayerEnd.completed);
        expect(avisos.single.position, const Duration(hours: 1));
      }, tv: tv);

      testReproductor('un corte (${tv ? 'TV' : 'teléfono'}) es error de red', (
        b,
      ) async {
        final avisos = <PlayerResult>[];
        b.alAcabar = avisos.add;
        await b.reproduce(pelicula());
        b.motor.emiteCompletado(true);
        b.motor.emitePlaying(false);
        await b.avanza(const Duration(seconds: 2));
        expect(avisos.single.end, PlayerEnd.networkError);
        expect(avisos.single.position, const Duration(minutes: 10));
        expect(avisos.single.duration, const Duration(hours: 1));
        expect(b.fuera, isFalse, reason: 'quien lo abrió decide');
      }, tv: tv);
    }

    testReproductor('la ruta tipada devuelve el resultado', (b) async {
      b.rutaTipada = true;
      await b.reproduce(pelicula());
      alFinal(b);
      await b.avanza(const Duration(seconds: 2));
      expect(b.fuera, isTrue);
      expect((b.devuelto as PlayerResult).end, PlayerEnd.completed);
    });

    testReproductor('salir a medias: cerrado por el usuario', (b) async {
      final avisos = <PlayerResult>[];
      b
        ..alAcabar = avisos.add
        ..rutaTipada = true;
      await b.reproduce(pelicula());
      await b.pulsa(Tecla.atras);
      await b.asienta();
      expect(b.fuera, isTrue);
      expect(avisos.single.end, PlayerEnd.closedByUser);
      expect(
        (b.devuelto as PlayerResult).position,
        const Duration(minutes: 10),
      );
    });

    testReproductor('salir tras un corte conserva el motivo', (b) async {
      b.rutaTipada = true;
      await b.reproduce(pelicula());
      b.motor.emiteCompletado(true);
      b.motor.emitePlaying(false);
      await b.avanza(const Duration(seconds: 1));
      while (!b.fuera) {
        await b.pulsa(Tecla.atras);
      }
      await b.asienta();
      expect((b.devuelto as PlayerResult).end, PlayerEnd.networkError);
    });

    testReproductor('un archivo que el motor no entiende no es la red', (
      b,
    ) async {
      final avisos = <PlayerResult>[];
      b.alAcabar = avisos.add;
      await b.reproduce(pelicula());
      b.motor.emiteError('Failed to recognize file format.');
      await b.asienta();
      expect(avisos.single.end, PlayerEnd.playbackError);
    });

    testReproductor('teléfono: ATRÁS del sistema también avisa', (b) async {
      final avisos = <PlayerResult>[];
      b.alAcabar = avisos.add;
      await b.reproduce(pelicula());
      await b.pulsa(Tecla.atras);
      await b.pulsa(Tecla.atras);
      expect(b.fuera, isTrue);
      expect(avisos.single.end, PlayerEnd.closedByUser);
    }, tv: false);

    testReproductor('con otro episodio detrás no es un final', (b) async {
      final avisos = <PlayerResult>[];
      b.alAcabar = avisos.add;
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      alFinal(b);
      b.motor.avanzaSolo(1);
      await b.asienta();
      expect(avisos, isEmpty);
    });
  });

  group('control parental', () {
    late List<String> pedidas;
    late bool acierta;
    Completer<void>? espera;
    setUp(() {
      pedidas = [];
      acierta = false;
      espera = null;
      PlayerCategoryGate.accessOf = (id) => switch (id) {
        'bloqueada' => CategoryAccess.locked,
        'oculta' => CategoryAccess.hidden,
        _ => CategoryAccess.open,
      };
      PlayerCategoryGate.unlock = (_, id) async {
        pedidas.add(id);
        await espera?.future;
        return acierta;
      };
    });
    tearDown(() {
      PlayerCategoryGate.accessOf = null;
      PlayerCategoryGate.unlock = null;
      PlaylistContentState.liveCategories = [];
      PlaylistContentState.liveStreamsByCategory = {};
    });

    final cola = [
      _canal(1, 'libre'),
      _canal(2, 'oculta'),
      _canal(3, 'bloqueada'),
      _canal(4, 'bloqueada'),
    ];

    Future<void> sube(PlayerBench b) async {
      await b.pulsa(Tecla.canalMas);
      await b.avanza(const Duration(milliseconds: 400));
    }

    testReproductor('CH▲ salta la oculta; sin PIN se queda donde estaba', (
      b,
    ) async {
      await b.reproduce(cola[0], cola: cola);
      await sube(b);
      expect(pedidas, ['bloqueada']);
      expect(b.motor.ordenes, isEmpty);
      expect(PlayerState.currentContent?.name, 'Canal 1');
      expect(b.controlesTv!.controller.bannerIndex, 0);
    });

    testReproductor('con PIN entra, y dentro no se vuelve a pedir', (b) async {
      acierta = true;
      await b.reproduce(cola[0], cola: cola);
      await sube(b);
      expect(b.motor.ordenes.toSet(), {'open canal3.ts'});
      await sube(b);
      expect(b.motor.ordenes, contains('open canal4.ts'));
      expect(pedidas, hasLength(1));
      await sube(b); // da la vuelta: al 1, libre
      expect(PlayerState.currentContent?.name, 'Canal 1');
      await sube(b);
      expect(pedidas, hasLength(2), reason: 'al volver, otra vez');
    });

    testReproductor('si falla la pregunta no entra, y se puede volver a pedir',
        (b) async {
      PlayerCategoryGate.unlock = (_, id) async {
        pedidas.add(id);
        throw StateError('sin almacén');
      };
      await b.reproduce(cola[0], cola: cola);
      await sube(b);
      await sube(b);
      expect(pedidas, hasLength(2));
      expect(b.motor.ordenes, isEmpty);
      expect(PlayerState.currentContent?.name, 'Canal 1');
    });

    testReproductor('con la pregunta abierta, otra orden no abre otra', (
      b,
    ) async {
      espera = Completer();
      await b.reproduce(cola[0], cola: cola);
      await b.emite('player_content_item_index_changed', 2);
      await b.emite('player_content_item_index_changed', 3);
      expect(pedidas, hasLength(1));
      espera!.complete();
      await b.asienta();
      expect(b.motor.ordenes, isEmpty);
    });

    testReproductor('la oculta no sale en la lista ni por su número', (
      b,
    ) async {
      await b.reproduce(cola[0], cola: cola);
      final d = b.controlesTv!.controller.delegate;
      expect(
        [for (final e in d.queueEntries()) e.title],
        ['Canal 1', 'Canal 3', 'Canal 4'],
      );
      expect(d.queueIndexOfNumber(2), isNull);
      // Ni aunque llegue la orden por otra vía.
      await b.emite('player_content_item_index_changed', 1);
      expect(b.motor.ordenes, isEmpty);
      expect(pedidas, isEmpty);
    });

    testReproductor('selector del teléfono: oculta fuera, bloqueada con PIN', (
      b,
    ) async {
      b.usaXtream();
      Category cat(String id) => Category(
        categoryId: id,
        categoryName: 'Cat $id',
        parentId: 0,
        playlistId: 'm',
        type: CategoryType.live,
      );
      PlaylistContentState.liveCategories = [
        cat('libre'), cat('oculta'), cat('bloqueada'), //
      ];
      PlaylistContentState.liveStreamsByCategory = {
        'libre': [cola[0]],
        'oculta': [cola[1]],
        'bloqueada': [cola[2], cola[3]],
      };
      PlayerCategoryGate.enter(null);
      PlayerState.currentContent = ContentItem(
        'x',
        'Suelto',
        '',
        ContentType.liveStream,
      );
      await b.t.pumpWidget(
        b.app(Scaffold(body: VideoChannelSelectorWidget(queue: cola))),
      );
      await b.t.tap(find.byIcon(Icons.list));
      await b.asienta();
      expect(find.text('Cat libre'), findsOneWidget);
      expect(find.text('Cat oculta'), findsNothing);
      await b.t.tap(find.text('Cat bloqueada'));
      await b.asienta();
      expect(pedidas, ['bloqueada']);
      expect(find.text('Canal 3'), findsNothing);
      expect(find.text('Cat bloqueada'), findsOneWidget);
      acierta = true;
      await b.t.tap(find.text('Cat bloqueada'));
      await b.asienta();
      expect(find.text('Canal 3'), findsOneWidget);
      VideoChannelSelectorWidget.hideOverlay();
      await b.asienta();
    }, tv: false);
  });
}
