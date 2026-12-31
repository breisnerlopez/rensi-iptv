// Capa táctil del reproductor: cada gesto sobre el PlayerWidget real, con el
// motor falso y el lado Android simulado.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/pip_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player/mobile/touch_device.dart';
import 'package:rensi_iptv/widgets/player/mobile/touch_gestures.dart';
import 'package:rensi_iptv/widgets/player/mobile/touch_player_layer.dart';

import '../../helpers/player/player_bench.dart';
import '../../integration/harness.dart' show loadFonts, shot;
import 'characterization/estados.dart';

const _ms = Duration(milliseconds: 1);
const _centro = Offset(195, 300);
const _izquierda = Offset(60, 300);
const _derecha = Offset(330, 300);

class _Android {
  double brillo = 0.5, volumen = 0.4;
  bool? tactil;
  final List<String> llamadas = [];

  void instala(WidgetTester t) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      TouchDevice.channel,
      (c) async {
        switch (c.method) {
          case 'getBrightness':
            return brillo;
          case 'hasTouchscreen':
            return tactil;
          case 'getVolume':
            return volumen;
          case 'setBrightness':
            brillo = c.arguments as double;
          case 'setVolume':
            volumen = c.arguments as double;
        }
        llamadas.add(c.method);
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        TouchDevice.channel,
        null,
      ),
    );
  }
}

void _gesto(
  String n,
  Future<void> Function(PlayerBench b, _Android a) f, {
  Map<String, Object> prefs = const {},
}) => testReproductor(
  n,
  (b) async {
    final a = _Android()..instala(b.t);
    PlayerState.videoFit.value = BoxFit.contain;
    await f(b, a);
  },
  tv: false,
  prefs: prefs,
);

Future<void> _doble(PlayerBench b, Offset p, {int toques = 2}) async {
  for (var i = 0; i < toques; i++) {
    await b.t.tapAt(p);
    await b.t.pump(_ms * 80);
  }
}

/// Arrastra en pasos, como un dedo.
Future<TestGesture> _arrastra(
  PlayerBench b,
  Offset desde,
  Offset cuanto,
) async {
  final g = await b.t.startGesture(desde);
  for (var i = 0; i < 20; i++) {
    await g.moveBy(cuanto / 20);
    await b.t.pump(_ms * 16);
  }
  return g;
}

Duration _posicion(PlayerBench b) => b.motor.state.position;

void main() {
  setUpAll(() async {
    PlayerBench.prepara();
    await loadFonts();
  });

  group('toques', () {
    _gesto('uno enseña las barras, otro las quita y solas se van a los 4 s', (
      b,
      _,
    ) async {
      await peliculaReproduciendo(b);
      expect(b.capas(), isEmpty);
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      expect(b.capas(), ['barra-tactil']);
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      expect(b.capas(), isEmpty);
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      await b.avanza(TouchPlayerLayer.idle);
      expect(b.capas(), isEmpty);
      expect(b.motor.ordenes, isEmpty, reason: 'mirar no toca el vídeo');
    });

    _gesto('en pausa las barras no se van', (b, _) async {
      await peliculaReproduciendo(b);
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      await b.t.tap(find.byTooltip('Pausar'));
      await b.avanza(TouchPlayerLayer.idle * 2);
      expect(b.capas(), ['barra-tactil']);
      await b.t.tap(find.byTooltip('Reproducir'));
      await b.avanza(TouchPlayerLayer.idle + _ms * 100);
      expect(b.capas(), isEmpty);
    });

    _gesto('doble toque: ±10 s, y los siguientes se suman en UN salto', (
      b,
      _,
    ) async {
      await peliculaReproduciendo(b);
      await _doble(b, _derecha, toques: 4);
      expect(find.text('+30 s'), findsOneWidget);
      expect(b.motor.ordenes, isEmpty, reason: 'aún está tocando');
      await b.avanza(_ms * 700);
      expect(b.motor.ordenes, ['seek 630s']);
      await _doble(b, _izquierda);
      await b.avanza(_ms * 700);
      expect(b.motor.ordenes.last, 'seek 620s');
      expect(b.capas(), isEmpty, reason: 'saltar no saca las barras');
    });

    _gesto('doble toque en el centro: pausa', (b, _) async {
      await peliculaReproduciendo(b);
      await _doble(b, _centro);
      await b.asienta();
      expect(b.motor.ordenes, ['alternar']);
    });

    _gesto('doble toque cerca del final no pasa de episodio', (b, _) async {
      await b.reproduce(
        pelicula(),
        posicion: const Duration(minutes: 59, seconds: 55),
      );
      await _doble(b, _derecha, toques: 5);
      await b.avanza(_ms * 700);
      expect(b.motor.ordenes, ['seek 3599s']);
    });

    _gesto('mantener: 2× mientras dura, y vuelve a la velocidad de antes', (
      b,
      _,
    ) async {
      await peliculaReproduciendo(b);
      final g = await b.t.startGesture(_centro);
      await b.avanza(_ms * 600);
      expect(b.motor.ajustes, ['velocidad 2.0']);
      expect(find.text('2×'), findsOneWidget);
      await g.up();
      await b.asienta();
      expect(b.motor.ajustes, ['velocidad 2.0', 'velocidad 1.0']);
      expect(find.text('2×'), findsNothing);
    });
  });

  group('arrastres', () {
    _gesto('horizontal: enseña el destino y salta UNA vez al soltar', (
      b,
      _,
    ) async {
      await peliculaReproduciendo(b);
      final g = await _arrastra(
        b,
        const Offset(100, 300),
        const Offset(200, 0),
      );
      expect(b.motor.ordenes, isEmpty);
      expect(find.textContaining('+'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsWidgets);
      await g.up();
      await b.asienta();
      expect(b.motor.ordenes, hasLength(1));
      // Una hora: de lado a lado, 9 min. 180 px útiles de 390, unos 4 min.
      expect(_posicion(b).inSeconds, inInclusiveRange(600 + 200, 600 + 290));
    });

    _gesto(
      'vertical a la izquierda, brillo; al cerrar vuelve el del teléfono',
      (b, a) async {
        await peliculaReproduciendo(b);
        final g = await _arrastra(b, _izquierda, const Offset(0, 150));
        expect(a.brillo, lessThan(0.35));
        expect(a.volumen, 0.4);
        expect(find.textContaining('%'), findsOneWidget);
        await g.up();
        await b.avanza(_ms * 800);
        expect(find.textContaining('%'), findsNothing);
        await b.cierra();
        expect(a.brillo, -1);
        expect(b.motor.ordenes.where((o) => o.startsWith('seek')), isEmpty);
      },
    );

    _gesto('vertical a la derecha, volumen del teléfono', (b, a) async {
      await peliculaReproduciendo(b);
      final g = await _arrastra(b, _derecha, const Offset(0, -200));
      expect(a.volumen, greaterThan(0.65));
      expect(a.brillo, 0.5);
      await g.up();
      await b.avanza(_ms * 800);
      expect(
        b.motor.ajustes,
        isEmpty,
        reason: 'es el volumen del sistema, no el del reproductor',
      );
    });

    _gesto('desde el borde de arriba manda el sistema', (b, a) async {
      await peliculaReproduciendo(b);
      final g = await _arrastra(b, const Offset(330, 6), const Offset(0, 300));
      await g.up();
      await b.asienta();
      expect(a.llamadas, isNot(contains('setVolume')));
    });

    _gesto(
      'desactivados en Ajustes no hacen nada',
      (b, a) async {
        await peliculaReproduciendo(b);
        for (final (desde, cuanto) in const [
          (_izquierda, Offset(0, 150)),
          (_derecha, Offset(0, 150)),
          (Offset(100, 300), Offset(200, 0)),
        ]) {
          final g = await _arrastra(b, desde, cuanto);
          await g.up();
          await b.asienta();
        }
        expect(a.llamadas, isEmpty);
        expect(b.motor.ordenes, isEmpty);
      },
      prefs: {
        'brightness_gesture': false,
        'volume_gesture': false,
        'seek_gesture': false,
      },
    );

    _gesto('directo: ni doble toque ni arrastre saltan', (b, _) async {
      await directoReproduciendo(b);
      await _doble(b, _derecha);
      await b.avanza(_ms * 700);
      final g = await _arrastra(
        b,
        const Offset(100, 300),
        const Offset(200, 0),
      );
      await g.up();
      await b.asienta();
      expect(b.motor.ordenes, isEmpty);
    });
  });

  group('pellizco', () {
    Future<(TestGesture, TestGesture)> separa(
      PlayerBench b,
      double de,
      double a,
    ) async {
      final g1 = await b.t.startGesture(_centro - Offset(de, 0), pointer: 7);
      final g2 = await b.t.startGesture(_centro + Offset(de, 0), pointer: 8);
      for (var i = 0; i < 15; i++) {
        await g1.moveBy(Offset(-(a - de) / 15, 0));
        await g2.moveBy(Offset((a - de) / 15, 0));
        await b.t.pump(_ms * 16);
      }
      return (g1, g2);
    }

    _gesto('abrir llena, cerrar ajusta, y queda guardado', (b, a) async {
      await peliculaReproduciendo(b);
      var (g1, g2) = await separa(b, 40, 150);
      expect(PlayerState.videoFit.value, BoxFit.cover);
      expect(find.text('Zoom'), findsOneWidget);
      // El dedo que queda no debe mover el volumen ni saltar.
      await g1.up();
      for (var i = 0; i < 10; i++) {
        await g2.moveBy(const Offset(0, 15));
        await b.t.pump(_ms * 16);
      }
      await g2.up();
      await b.asienta();
      expect(await UserPreferences.getVideoFit(), 'cover');
      expect(a.llamadas, isEmpty);
      (g1, g2) = await separa(b, 150, 40);
      expect(PlayerState.videoFit.value, BoxFit.contain);
      await g1.up();
      await g2.up();
      await b.asienta();
      expect(b.motor.ordenes, isEmpty);
    });

    _gesto('un segundo dedo cancela el salto que se estaba buscando', (
      b,
      _,
    ) async {
      await peliculaReproduciendo(b);
      final g1 = await _arrastra(
        b,
        const Offset(100, 300),
        const Offset(120, 0),
      );
      final g2 = await b.t.startGesture(const Offset(60, 300), pointer: 9);
      await b.t.pump(_ms * 16);
      await g1.moveBy(const Offset(60, 0));
      await b.t.pump(_ms * 16);
      await g1.up();
      await g2.up();
      await b.asienta();
      expect(b.motor.ordenes, isEmpty);
    });
  });

  group('barras', () {
    _gesto('la barra de avance salta donde se suelta', (b, _) async {
      await peliculaReproduciendo(b);
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      final r = b.t.getRect(find.byType(Slider));
      await b.t.tapAt(r.center);
      await b.asienta();
      expect(b.motor.ordenes, hasLength(1));
      expect(_posicion(b).inMinutes, inInclusiveRange(29, 31));
      expect(find.textContaining('30:'), findsOneWidget);
    });

    _gesto('ajuste de pantalla: rota y dice cuál es', (b, _) async {
      await peliculaReproduciendo(b);
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      await b.t.tap(find.byTooltip('Ajuste de pantalla: Ajustar'));
      await b.asienta();
      expect(PlayerState.videoFit.value, BoxFit.cover);
      await b.t.tap(find.byTooltip('Ajuste de pantalla: Zoom'));
      await b.asienta();
      expect(PlayerState.videoFit.value, BoxFit.fill);
    });

    for (final (nombre, tamano) in const [
      ('360x800', Size(360, 800)), ('412x915', Size(412, 915)), //
      ('800x1280', Size(800, 1280)), ('800x360', Size(800, 360)),
      ('915x412', Size(915, 412)), ('1280x800', Size(1280, 800)),
    ]) {
      _gesto('$nombre: caben, con objetivos de 48 y fuera de la muesca', (
        b,
        _,
      ) async {
        final e = episodios();
        await b.reproduce(e[0], cola: e);
        b.t.view.physicalSize = tamano * 2;
        b.t.view.padding = const FakeViewPadding(top: 80, left: 60, bottom: 48);
        await b.asienta();
        await b.t.tapAt(tamano.center(Offset.zero) + const Offset(0, 80));
        await b.avanza(_ms * 300);
        expect(b.capas(), ['barra-tactil']);
        final pantalla = Offset.zero & tamano;
        final botones = find.descendant(
          of: find.byType(TouchPlayerLayer),
          matching: find.byType(IconButton),
        );
        expect(botones, findsAtLeastNWidgets(8));
        for (final f in botones.evaluate()) {
          final r = b.t.getRect(find.byWidget(f.widget));
          expect(r.width >= 48 && r.height >= 48, isTrue, reason: '$r');
          expect(r.top >= 40 && r.left >= 30, isTrue, reason: 'muesca: $r');
          expect(
            pantalla.contains(r.bottomRight - const Offset(1, 1)),
            isTrue,
            reason: '$r',
          );
        }
        await shot(b.t, 'movil_reproductor_$nombre.png');
      });
    }
  });

  group('bloqueo', () {
    _gesto('ni gestos ni ATRÁS; se quita con su botón', (b, a) async {
      await peliculaReproduciendo(b);
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      await b.t.tap(find.byTooltip('Bloquear pantalla'));
      await b.asienta();
      expect(b.capas(), isEmpty);
      await b.avanza(TouchPlayerLayer.idle + _ms * 100);
      expect(find.text('Desbloquear'), findsNothing);

      await _doble(b, _derecha);
      final g = await _arrastra(b, _derecha, const Offset(0, -200));
      await g.up();
      await b.avanza(_ms * 700);
      expect(b.motor.ordenes, isEmpty);
      expect(a.llamadas, isEmpty);

      for (var i = 0; i < 3; i++) {
        await b.t.binding.handlePopRoute();
        await b.avanza(_ms * 400);
      }
      expect(b.fuera, isFalse, reason: 'un niño no se sale con ATRÁS');
      expect(b.capas(), isEmpty, reason: 'sin «pulsa atrás de nuevo»');

      await b.t.tap(find.text('Desbloquear'));
      await b.asienta();
      expect(b.capas(), ['barra-tactil']);
    });
  });

  group('giro', () {
    _gesto('girar fija el apaisado y al salir se suelta', (b, _) async {
      final pedidas = <Object?>[];
      b.t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (c) async {
          if (c.method == 'SystemChrome.setPreferredOrientations') {
            pedidas.add(c.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => b.t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await peliculaReproduciendo(b);
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      await b.t.tap(find.byTooltip('Girar pantalla'));
      await b.asienta();
      expect(pedidas.single, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      b.t.view.physicalSize = const Size(844, 390) * 2;
      await b.asienta();
      expect(b.motor.ordenes, isEmpty, reason: 'girar no reabre el vídeo');
      await b.cierra();
      expect(pedidas.last, isEmpty);
    });
  });

  group('imagen en imagen', () {
    void conPip(WidgetTester t, List<MethodCall> out) {
      const canal = MethodChannel('info.breisner.rensi.iptv/pip');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(canal, (
        c,
      ) async {
        out.add(c);
        return c.method == 'isTelevision' ? false : true;
      });
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('info.breisner.rensi.iptv/pip_events'),
        MockStreamHandler.inline(onListen: (_, __) {}),
      );
    }

    _gesto('en la ventana flotante solo queda el vídeo, con sus botones', (
      b,
      a,
    ) async {
      final llamadas = <MethodCall>[];
      PipService.instance.debugForget();
      addTearDown(PipService.instance.debugForget);
      conPip(b.t, llamadas);
      addTearDown(() => PipService.instance.isInPip.value = false);
      await peliculaReproduciendo(b);
      expect(a.llamadas, contains('pipControls'));
      await b.t.tapAt(_izquierda);
      await b.avanza(_ms * 300);
      await b.t.tap(find.byTooltip('Imagen en imagen'));
      await b.asienta();
      expect(llamadas.map((c) => c.method), contains('enterPip'));

      PipService.instance.isInPip.value = true;
      await b.asienta();
      expect(b.capas(), isEmpty);
      Future<void> pulsa(String accion) async {
        await b.t.binding.defaultBinaryMessenger.handlePlatformMessage(
          TouchDevice.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('pipAction', accion),
          ),
          (_) {},
        );
        await b.asienta();
      }

      await pulsa('forward');
      await pulsa('toggle');
      expect(b.motor.ordenes, ['seek 610s', 'alternar']);
      PipService.instance.isInPip.value = false;
      await b.asienta();
      expect(b.motor.ordenes, [
        'seek 610s',
        'alternar',
      ], reason: 'volver no reinicia');
    });
  });

  group('revisión', () {
    Future<void> barras(PlayerBench b) async {
      final s = b.t.view.physicalSize / b.t.view.devicePixelRatio;
      await b.t.tapAt(Offset(s.width * .15, s.height * .5));
      await b.avanza(_ms * 300);
    }

    Future<void> bloquea(PlayerBench b) async {
      await barras(b);
      await b.t.tap(find.byTooltip('Bloquear pantalla'));
      await b.asienta();
    }

    void conPip(PlayerBench b, List<MethodCall> out) {
      PipService.instance.debugForget();
      const canal = MethodChannel('info.breisner.rensi.iptv/pip');
      final m = b.t.binding.defaultBinaryMessenger;
      m.setMockMethodCallHandler(canal, (c) async {
        out.add(c);
        return c.method != 'isTelevision';
      });
      m.setMockStreamHandler(
        const EventChannel('info.breisner.rensi.iptv/pip_events'),
        MockStreamHandler.inline(onListen: (_, __) {}),
      );
      addTearDown(() {
        PipService.instance.debugForget();
        m.setMockMethodCallHandler(canal, null);
      });
    }

    _gesto('un arrastre que cancela el sistema no salta', (b, _) async {
      await peliculaReproduciendo(b);
      final g = await _arrastra(b, _izquierda, const Offset(200, 0));
      await g.cancel();
      await b.avanza(_ms * 900);
      expect(b.motor.ordenes, isEmpty);
      // Y el siguiente gesto, entero, sí.
      final otro = await _arrastra(b, _izquierda, const Offset(200, 0));
      await otro.up();
      await b.avanza(_ms * 900);
      expect(b.motor.ordenes, hasLength(1));
    });

    _gesto('cancelado sobre la línea de tiempo tampoco salta', (b, _) async {
      await peliculaReproduciendo(b);
      await barras(b);
      final barra = b.t.getCenter(find.byType(Slider));
      final g = await _arrastra(b, barra, const Offset(60, 0));
      await g.cancel();
      await b.avanza(_ms * 300);
      expect(b.motor.ordenes, isEmpty);
      final otro = await _arrastra(b, barra, const Offset(60, 0));
      await otro.up();
      await b.avanza(_ms * 300);
      expect(b.motor.ordenes, hasLength(1));
    });

    _gesto('bloqueado no está «Grabar», y vuelve al desbloquear', (b, _) async {
      await directoReproduciendo(b);
      final grabar = find.byIcon(Icons.fiber_manual_record).hitTestable();
      expect(grabar, findsOneWidget);
      await bloquea(b);
      expect(grabar, findsNothing);
      await b.t.tap(find.text('Desbloquear'));
      await b.asienta();
      expect(grabar, findsOneWidget);
    }, prefs: {'dvr_experimental_enabled': true});

    _gesto('bloqueado no está el aviso de siguiente episodio', (b, _) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 40));
      await b.asienta();
      final aviso = find.text('Siguiente episodio');
      expect(aviso.hitTestable(), findsOneWidget);
      await bloquea(b);
      expect(aviso, findsNothing);
      expect(b.motor.ordenes, isEmpty);
    });

    _gesto('bloqueado, un teclado no manda; los auriculares sí', (b, _) async {
      await peliculaReproduciendo(b);
      await bloquea(b);
      for (final k in [
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.enter,
      ]) {
        await b.t.sendKeyEvent(k, platform: 'android');
      }
      await b.avanza(_ms * 900);
      expect(b.motor.ordenes, isEmpty);
      await b.t.sendKeyEvent(
        LogicalKeyboardKey.mediaPlayPause,
        platform: 'android',
      );
      await b.asienta();
      expect(b.motor.ordenes, ['alternar']);
    });

    _gesto('en directo, la duración que crece no reenvía los botones', (
      b,
      a,
    ) async {
      conPip(b, []);
      await directoReproduciendo(b);
      a.llamadas.clear();
      for (var i = 1; i <= 50; i++) {
        b.motor.emiteDuracion(Duration(seconds: 30 + i));
        await b.t.pump(_ms * 20);
      }
      expect(a.llamadas, isEmpty);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(a.llamadas, ['pipControls'], reason: 'la pausa sí cambia');
    });

    for (final s in const [Size(360, 800), Size(390, 844), Size(800, 360)]) {
      _gesto('el aviso de siguiente episodio no tapa la barra a $s', (
        b,
        _,
      ) async {
        b.t.view.physicalSize = s * 2;
        final e = episodios();
        await b.reproduce(e[0], cola: e);
        b.motor.emitePosicion(const Duration(minutes: 59, seconds: 40));
        await b.asienta();
        await barras(b);
        await b.asienta(); // sube en el fotograma siguiente
        final aviso = find.text('Siguiente episodio');
        expect(aviso.hitTestable(), findsOneWidget);
        for (final f in find
            .descendant(
              of: find.byType(TouchPlayerLayer),
              matching: find.byType(IconButton),
            )
            .evaluate()) {
          expect(
            find.byWidget(f.widget).hitTestable(),
            findsOneWidget,
            reason: (f.widget as IconButton).tooltip,
          );
        }
        final alto = b.t.getRect(aviso).top;
        await b.avanza(TouchPlayerLayer.idle + _ms * 100);
        await b.asienta();
        expect(b.t.getRect(aviso).top, greaterThan(alto), reason: 'baja');
      });
    }

    _gesto('todos los botones tienen nombre para TalkBack', (b, _) async {
      final h = b.t.ensureSemantics();
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      await barras(b);
      await expectLater(b.t, meetsGuideline(labeledTapTargetGuideline));
      expect(find.byTooltip('Ajustes del reproductor'), findsOneWidget);
      h.dispose();
    });

    for (final (tactil, arma) in const [(true, true), (false, false)]) {
      _gesto('a 960 de ancho, táctil=$tactil: INICIO flota=$arma', (b, a) async {
        a.tactil = tactil;
        final llamadas = <MethodCall>[];
        conPip(b, llamadas);
        b.t.view.physicalSize = const Size(960, 540) * 2;
        await peliculaReproduciendo(b);
        final pedido = llamadas
            .where((c) => c.method == 'setAutoEnter')
            .map((c) => c.arguments);
        expect(pedido.contains(true), arma);
      });
    }

    _gesto('desmontar la capa con el 2× puesto devuelve la velocidad', (
      b,
      _,
    ) async {
      await peliculaReproduciendo(b);
      final g = await b.t.startGesture(_centro);
      await b.avanza(_ms * 600);
      expect(b.motor.ajustes.last, 'velocidad 2.0');
      await b.cierra();
      expect(b.motor.ajustes.last, 'velocidad 1.0');
      await g.up();
    });
  });

  testReproductor('en TV no se monta nada de esto', (b) async {
    await peliculaReproduciendo(b);
    expect(find.byType(TouchPlayerLayer), findsNothing);
    expect(find.byType(TouchGestures), findsNothing);
  });
}
