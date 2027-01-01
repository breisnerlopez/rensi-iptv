import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';

import '../support/escenario_directo.dart';

// El retroceso en directo con los mandos de la TV de verdad: pausa, volver
// atrás, volver al directo y lo que queda en disco.
void main() {
  escenario(
      'retroceso',
      'retroceso en directo: pausa (la imagen se queda y al seguir va por '
          'detrás), volver atrás dentro de lo guardado, volver al directo sin '
          'reabrir el canal, una sola conexión todo el rato y nada en disco '
          'al cerrar', (t, r) async {
    expect(await liveShiftLevel.readOrNull(), isNull,
        reason: 'de fábrica: encendido, 15 min');
    final p = ProveedorSimulado(rafaga: 14);
    final d = CanalSimulado(t, p);
    await d.empieza();
    final raiz = d.raiz;
    final mandos =
        t.widget<TvPlayerControls>(find.byType(TvPlayerControls)).controller;
    LiveShift? estado() => mandos.delegate.liveShift.value;
    List<File> archivos() => raiz
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.lengthSync() > 0)
        .toList();

    await d.mira(8, listo: () => estado() != null);
    expect(estado(), isNotNull, reason: 'el retroceso está en marcha');
    expect(estado()!.atLive, isTrue);
    expect(estado()!.inMemory, isFalse, reason: 'guarda en disco');
    expect(await d.texto('cache-on-disk'), 'yes');
    expect(archivos(), hasLength(1), reason: 'un archivo de caché, con datos');

    final reloj = Stopwatch()..start();
    final total = dura(1);
    var vueltas = 0;
    do {
      vueltas++;
      await d.mira(largo ? 60 : 2.5);
      // 1. Pausa: la imagen se queda donde está; el canal sigue entrando.
      final bytesAntes = p.bytes;
      mandos.togglePause();
      d.enPausa = true;
      final parada = await d.mira(largo ? 30 : 4.5);
      expect(parada.avance, lessThanOrEqualTo(0.3), reason: 'en pausa');
      expect(p.bytes, greaterThan(bytesAntes),
          reason: 'en pausa se sigue guardando el directo');
      expect(d.reintentando(), isFalse, reason: 'una pausa no es una avería');
      mandos.togglePause();
      d.enPausa = false;
      final sigue = await d.mira(3);
      expect(sigue.avance, greaterThan(1.5), reason: 'sigue desde ahí');
      d.seVe(sigue);
      expect(estado()!.atLive, isFalse);
      expect(estado()!.behind.inSeconds,
          inInclusiveRange(largo ? 25 : 3, largo ? 40 : 8),
          reason: 'va por detrás lo que duró la pausa');

      // 2. Atrás, dentro de lo guardado (lo que haya: lleva poco abierto).
      final antes = d.posicion;
      final detras = estado()!.behind;
      final hay = estado()!.available;
      expect(hay.inSeconds, greaterThanOrEqualTo(7),
          reason: 'hay guardado para volver atrás');
      final destino = Duration(seconds: hay.inSeconds.clamp(7, largo ? 120 : 12));
      mandos.delegate.shiftTo(destino);
      final atras = await d.mira(4.5);
      expect(d.posicion, lessThan(antes + const Duration(seconds: 3)),
          reason: 'la imagen ha vuelto atrás');
      expect(estado()!.behind, greaterThan(detras + const Duration(seconds: 1)));
      expect(estado()!.behind.inSeconds,
          inInclusiveRange(destino.inSeconds - 3, destino.inSeconds + 4));
      expect(atras.parada, lessThanOrEqualTo(2.5), reason: 'y se ve');
      r['atras'] = '${detras.inSeconds} s → ${estado()!.behind.inSeconds} s '
          '(de ${hay.inSeconds} s guardados)';

      // 3. Al directo otra vez, sin reabrir el canal.
      mandos.delegate.goLive();
      final directo = await d.mira(5);
      expect(estado()!.atLive, isTrue, reason: 'de vuelta en el directo');
      expect(directo.parada, lessThanOrEqualTo(2.5));
      d.seVe(await d.mira(2));
      expect(d.recargas, 0, reason: 'sin reabrir el canal');
      expect(p.conexiones, 1, reason: 'con la misma conexión de siempre');
      expect(p.maxALaVez, 1);
      expect(d.error(), isFalse);
    } while (reloj.elapsedMilliseconds < total * 1000);

    // Lo que ocupa. El archivo de mpv solo crece; lo anterior a la ventana
    // (15 min) se le devuelve al disco por trozos.
    final archivo = archivos().single;
    final escrito = archivo.lengthSync();
    var ocupa = -1;
    try {
      final s = Process.runSync('stat', ['-c', '%b %B', archivo.path]);
      final n = '${s.stdout}'.trim().split(' ').map(int.parse).toList();
      ocupa = n[0] * n[1];
    } catch (_) {}
    r.addAll({
      ...d.cuenta(),
      'vueltas': vueltas,
      'escrito_mb': (escrito / 1048576 * 10).round() / 10,
      'ocupa_mb': ocupa < 0 ? '—' : (ocupa / 1048576 * 10).round() / 10,
      'disponible_s': estado()!.available.inSeconds,
    });
    final minutos = p.segundos / 60;
    if (minutos > 18 && ocupa >= 0) {
      // Pasada la ventana (y su holgura), el disco no guarda todo lo escrito.
      final porMinuto = escrito / minutos;
      expect(ocupa, lessThan(escrito - porMinuto),
          reason: 'recorte de disco: se libera lo anterior a la ventana');
      expect(ocupa, lessThan(porMinuto * 17.5));
      expect(estado()!.available.inMinutes, inInclusiveRange(13, 15));
    }
    // Cierra: ni conexiones ni nada en disco (lo comprueba `termina`).
    await d.termina();
  });
}
