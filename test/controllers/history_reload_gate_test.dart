import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/history_reload_gate.dart';
import 'package:rensi_iptv/services/player_state.dart';

void main() {
  test('sin reproductor, cada cambio recarga al momento', () {
    var loads = 0;
    final gate =
        HistoryReloadGate(() => loads++, playing: ValueNotifier(false));
    gate.changed();
    gate.changed();
    expect(loads, 2);
    expect(gate.pending, isFalse);
    gate.dispose();
  });

  test('con un reproductor encima no recarga: una sola vez al cerrarse', () {
    fakeAsync((async) {
      var loads = 0;
      final playing = ValueNotifier(true);
      final gate = HistoryReloadGate(() => loads++, playing: playing);
      // Cinco minutos de película: un guardado cada 20 s.
      for (var i = 0; i < 15; i++) {
        gate.changed();
        async.elapse(const Duration(seconds: 20));
      }
      expect(loads, 0);
      expect(gate.pending, isTrue);
      playing.value = false;
      expect(loads, 0, reason: 'no dentro del cierre del reproductor');
      async.flushTimers();
      expect(loads, 1);
      expect(gate.pending, isFalse);
      async.elapse(const Duration(minutes: 1));
      expect(loads, 1, reason: 'no queda nada mirando');
      gate.dispose();
    });
  });

  test('el guardado al salir, ya sin reproductor, recarga una vez y no dos', () {
    fakeAsync((async) {
      var loads = 0;
      final playing = ValueNotifier(true);
      final gate = HistoryReloadGate(() => loads++, playing: playing);
      gate.changed();
      playing.value = false;
      gate.changed(); // el último guardado llega con el reproductor ya cerrado
      expect(loads, 1);
      async.elapse(const Duration(seconds: 5));
      expect(loads, 1);
      gate.dispose();
    });
  });

  test('sin cambios mientras se veía, al cerrar no recarga', () {
    fakeAsync((async) {
      var loads = 0;
      final playing = ValueNotifier(true);
      final gate = HistoryReloadGate(() => loads++, playing: playing);
      playing.value = false;
      async.elapse(const Duration(seconds: 5));
      expect(loads, 0);
      gate.dispose();
    });
  });

  test('al desmontar el Inicio, lo apuntado se olvida', () {
    fakeAsync((async) {
      var loads = 0;
      final playing = ValueNotifier(true);
      final gate = HistoryReloadGate(() => loads++, playing: playing);
      gate.changed();
      gate.dispose();
      playing.value = false;
      async.elapse(const Duration(seconds: 5));
      expect(loads, 0);
    });
  });

  test('al saltar de un título a otro (cierra y abre) sigue apuntada', () {
    fakeAsync((async) {
      var loads = 0;
      final playing = ValueNotifier(true);
      final gate = HistoryReloadGate(() => loads++, playing: playing);
      gate.changed();
      playing.value = false;
      playing.value = true; // el siguiente, antes de que corra nada
      async.elapse(const Duration(seconds: 5));
      expect(loads, 0);
      expect(gate.pending, isTrue);
      playing.value = false;
      async.flushTimers();
      expect(loads, 1);
      gate.dispose();
    });
  });

  test('de fábrica mira PlayerState.isPlayerActive', () {
    fakeAsync((async) {
      var loads = 0;
      final before = PlayerState.isPlayerActive;
      PlayerState.isPlayerActive = true;
      final gate = HistoryReloadGate(() => loads++);
      gate.changed();
      async.elapse(const Duration(seconds: 2));
      expect(loads, 0);
      PlayerState.isPlayerActive = false;
      async.flushTimers();
      expect(loads, 1);
      gate.dispose();
      PlayerState.isPlayerActive = before;
    });
  });
}
