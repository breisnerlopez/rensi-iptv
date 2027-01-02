import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit, NativePlayer;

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
  const aviso = 'anterior aún se está cerrando';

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
      avisa |= hay(aviso);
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
    var error = false;
    await p.hasta(() {
      error |= p.error();
      return false;
    }, 8);
    expect(hay(aviso), isFalse, reason: 'a los 8 s todavía es una carga normal');
    await p.hasta(() {
      error |= p.error();
      return false;
    }, 7);
    expect(hay(aviso), isTrue, reason: 'pasado el tope se dice lo que pasa');
    expect(error, isFalse, reason: 'no es un fallo del proveedor');
    expect(hay('Intentar de nuevo'), isFalse);
    expect(p.peticiones, 0);
    suelta!();
    await p.hasta(() {
      error |= p.error();
      return p.posicion.inSeconds >= 2;
    }, 30);
    expect(p.posicion.inSeconds, greaterThanOrEqualTo(2), reason: 'abre sola');
    expect(hay(aviso), isFalse, reason: 'y el aviso se quita');
    expect(error, isFalse);
    expect(p.peticiones, 1, reason: 'una sola apertura');
  });

  prueba('no se cierra nunca: el aviso se queda, sin error ni reintentos',
      (t) async {
    final p = PeliculaDePrueba(t);
    await ocupado(p);
    var error = false;
    await p.hasta(() {
      error |= p.error();
      return false;
    }, 60);
    expect(hay(aviso), isTrue);
    expect(error, isFalse, reason: 'nunca «no se pudo abrir»');
    expect(hay('Intentar de nuevo'), isFalse);
    expect(hay('Reintentar'), isFalse, reason: 'no hay nada que reintentar');
    expect(p.peticiones, 0, reason: 'ni una petición al proveedor');
  });
}
