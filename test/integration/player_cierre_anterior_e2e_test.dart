import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit, NativePlayer;
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'player_e2e_support.dart';
import 'vod_server_support.dart';

// Se sale de una película y se abre otra mientras la anterior aún no ha
// soltado el motor (mpv tarda en cerrar, o no contesta). media_kit atiende a
// todos los reproductores por una sola cola: aquí la ocupa la prueba el tiempo
// que tardaría ese cierre. Con el libmpv de verdad.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  bool hay(String s) => find.textContaining(s).evaluate().isNotEmpty;
  const avisoCierre = 'anterior aún se está cerrando';
  const avisoMotor = 'tardando en prepararse';
  const reiniciar = 'Reiniciar la app';
  bool aviso() => hay(avisoCierre) || hay(avisoMotor);

  /// Lo que suelta el motor, si la prueba lo tiene ocupado.
  void Function()? suelta;

  /// Abre con el motor ocupado hasta que se llame a [suelta].
  Future<void> ocupado(PeliculaDePrueba p) async {
    final libre = Completer<void>();
    unawaited(NativePlayer.lock.synchronized(() => libre.future));
    suelta = () {
      if (!libre.isCompleted) libre.complete();
    };
    await p.abre(motorLibre: false);
  }

  void prueba(String nombre, Future<void> Function(WidgetTester) cuerpo) =>
      testWidgets(nombre, (t) async {
        try {
          await cuerpo(t);
        } finally {
          suelta?.call(); // si no, tampoco este podría cerrarse
          suelta = null;
          await disposePlayerCleanly(t);
        }
      }, timeout: const Timeout(Duration(seconds: 180)));

  prueba('el anterior tarda 3 s en cerrarse: esta abre sin error ni aviso',
      (t) async {
    final p = PeliculaDePrueba(t);
    await ocupado(p);
    var error = false, avisa = false;
    bool mira() {
      error |= p.error();
      avisa |= aviso();
      return false;
    }

    await p.hasta(mira, 3);
    expect(p.peticiones, 0, reason: 'aún no ha podido pedir nada');
    suelta!();
    await p.hasta(() => mira() || p.posicion.inSeconds >= 2, 30);
    expect(p.posicion.inSeconds, greaterThanOrEqualTo(2));
    expect(error, isFalse);
    expect(avisa, isFalse, reason: 'dentro del plazo no se dice nada');
    expect(hay('Intentar de nuevo'), isFalse);
  });

  prueba('tarda 15 s: lo dice, no da error, y abre sola al liberarse',
      (t) async {
    final p = PeliculaDePrueba(t);
    await ocupado(p);
    PlayerState.closeStarted(); // hay un reproductor anterior cerrándose
    var error = false;
    bool mira() {
      error |= p.error();
      return false;
    }

    await p.hasta(mira, 8);
    expect(aviso(), isFalse, reason: 'a los 8 s todavía es una carga normal');
    expect(hay('Reintentar'), isFalse);
    await p.hasta(mira, 7);
    expect(hay(avisoCierre), isTrue, reason: 'pasado el tope dice lo que pasa');
    expect(hay(reiniciar), isTrue, reason: 'y lo que se puede hacer');
    expect(error, isFalse, reason: 'no es un fallo del proveedor');
    expect(hay('Intentar de nuevo'), isFalse);
    expect(hay('Reintentar'), isFalse);
    expect(p.peticiones, 0);
    suelta!();
    await p.hasta(() => mira() || p.posicion.inSeconds >= 2, 30);
    expect(p.posicion.inSeconds, greaterThanOrEqualTo(2), reason: 'abre sola');
    expect(aviso(), isFalse, reason: 'y el aviso se quita');
    expect(hay(reiniciar), isFalse);
    expect(error, isFalse);
    expect(p.peticiones, 1, reason: 'una sola apertura');
  });

  prueba(
      'el motor no atiende nunca y no hay cierre anterior: aviso neutro, sin '
      'error ni reintentos', (t) async {
    final p = PeliculaDePrueba(t);
    await ocupado(p);
    var error = false;
    await p.hasta(() {
      error |= p.error();
      return false;
    }, 60);
    expect(hay(avisoMotor), isTrue);
    expect(hay(avisoCierre), isFalse, reason: 'no había ningún vídeo anterior');
    expect(hay(reiniciar), isTrue);
    expect(error, isFalse, reason: 'nunca «no se pudo abrir»');
    expect(hay('Intentar de nuevo'), isFalse);
    expect(hay('Reintentar'), isFalse, reason: 'no hay nada que reintentar');
    expect(p.peticiones, 0, reason: 'ni una petición al proveedor');
  });

  prueba(
      'a mitad: un corte con el motor ocupado no reintenta contra él, lo dice '
      'y sigue en su punto al liberarse', (t) async {
    final p = PeliculaDePrueba(t, pausaMs: 90);
    await p.abre();
    await p.hasta(() => p.posicion.inSeconds >= 4, 30);
    expect(p.posicion.inSeconds, greaterThanOrEqualTo(4));
    final corte = p.posicion;
    // El motor deja de atender y, con eso, se corta lo que se veía.
    final libre = Completer<void>();
    unawaited(NativePlayer.lock.synchronized(() => libre.future));
    suelta = () {
      if (!libre.isCompleted) libre.complete();
    };
    p.guion.addAll([500, 500, 500]); // el reenganche de mpv no basta
    p.corta = true;
    await p.hasta(() => p.abiertas == 0, 10);
    p.corta = false;
    var error = false, boton = false, avisa = false;
    bool mira() {
      error |= p.error();
      boton |= hay('Reintentar') || hay('Intentar de nuevo');
      avisa |= aviso();
      return false;
    }

    await p.hasta(mira, 25);
    final pedidas = p.peticiones;
    await p.hasta(mira, 20);
    expect(p.peticiones, pedidas, reason: 'no se insiste contra el motor');
    expect(avisa, isTrue, reason: 'se dice que el reproductor no atiende');
    expect(hay(reiniciar), isTrue);
    expect(error, isFalse);
    expect(boton, isFalse, reason: 'ningún «Reintentar», ni tapado ni a la vista');
    suelta!();
    await p.hasta(
        () => mira() || p.posicion >= corte + const Duration(seconds: 6), 60);
    expect(p.posicion, greaterThanOrEqualTo(corte + const Duration(seconds: 6)));
    expect(aviso(), isFalse);
    expect(error, isFalse);
    // Lo que estaba en cola no sale en ráfaga al liberarse.
    expect(p.peticiones - pedidas, lessThanOrEqualTo(4));
    expect(p.simultaneas, 1);
  });

  prueba(
      'pantalla de error con el motor ocupado: «Intentar de nuevo» no queda '
      'muerto; lo dice, deja reiniciar y reintenta al liberarse', (t) async {
    final p = PeliculaDePrueba(t, pausaMs: 90);
    await p.abre();
    await p.hasta(() => p.posicion.inSeconds >= 4, 30);
    final corte = p.posicion;
    final libre = Completer<void>();
    unawaited(NativePlayer.lock.synchronized(() => libre.future));
    suelta = () {
      if (!libre.isCompleted) libre.complete();
    };
    p.guion.addAll([500, 500, 500]);
    p.corta = true;
    await p.hasta(() => p.abiertas == 0, 10);
    p.corta = false;
    // La reapertura ya espera al motor; y, encima, una pantalla de error.
    await p.hasta(() => false, 7);
    expect(aviso(), isFalse, reason: 'aún dentro del plazo');
    final estado = t.state(find.byType(PlayerWidget)) as dynamic;
    // ignore: avoid_dynamic_calls
    estado.setState(() => estado.hasError = true);
    await t.pump();
    expect(find.text('Intentar de nuevo'), findsOneWidget);
    final pedidas = p.peticiones;
    await t.tap(find.text('Intentar de nuevo'));
    await t.pump();
    expect(aviso(), isTrue, reason: 'dice por qué no reintenta');
    expect(hay(reiniciar), isTrue);
    await p.hasta(() => false, 5);
    expect(p.peticiones, pedidas, reason: 'sin reintentos contra el motor');
    suelta!();
    await p.hasta(() => p.posicion >= corte + const Duration(seconds: 6), 60);
    expect(p.posicion, greaterThanOrEqualTo(corte + const Duration(seconds: 6)));
    expect(p.error(), isFalse, reason: 'el reintento pedido se hizo');
    expect(aviso(), isFalse);
  });
}
