import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/open/open_failure.dart';
import 'package:rensi_iptv/playback/open/vod_recovery.dart';
import 'package:rensi_iptv/utils/player_error_handler.dart';

void main() {
  group('VodRecovery', () {
    test('tras un corte espera 2, 4, 8, 15 y 30 s, cada 30 s durante 5 min y '
        'después cada 2 min', () {
      final esperas = [
        for (var n = 0; n < 20; n++) VodRecovery.wait(n).inSeconds
      ];
      expect(esperas.take(5), [2, 4, 8, 15, 30]);
      expect(esperas.skip(5).take(10), List.filled(10, 30));
      expect(esperas.skip(15), List.filled(5, 120));
      expect(VodRecovery.wait(100000).inSeconds, 120);
      expect(VodRecovery.wait(-1).inSeconds, 2);
    });

    test('una caída de un día entero no pasa de unas 750 aperturas', () {
      var t = 0, n = 0;
      while (t < 24 * 3600) {
        t += VodRecovery.wait(n).inSeconds;
        n++;
      }
      expect(n, lessThan(750));
      // Y las preguntas al servidor, una de cada tres.
      final preguntas = [
        for (var f = 1; f <= n; f++)
          if (VodRecovery.shouldAsk(wasPlaying: true, failures: f, asked: true))
            f
      ];
      expect(preguntas.take(3), [2, 5, 8]);
      expect(preguntas.length, lessThan(n ~/ 3 + 2));
    });

    test('¿acabó de verdad?', () {
      const h = Duration(hours: 1);
      VodEnd fin(Duration en, [Duration total = h]) =>
          VodRecovery.endOf(en, total);
      expect(fin(const Duration(minutes: 20)), VodEnd.cut);
      expect(fin(const Duration(minutes: 56, seconds: 59)), VodEnd.cut);
      // Cerca del final, pero no en él: se comprueba.
      expect(fin(const Duration(minutes: 58)), VodEnd.doubtful);
      expect(fin(const Duration(minutes: 59, seconds: 50)), VodEnd.doubtful);
      expect(fin(const Duration(minutes: 59, seconds: 56)), VodEnd.real);
      expect(fin(h), VodEnd.real);
      // Un corto: los últimos 30 s tampoco se dan por buenos sin más.
      expect(fin(const Duration(seconds: 20), const Duration(seconds: 40)),
          VodEnd.doubtful);
      expect(fin(const Duration(seconds: 5), const Duration(seconds: 40)),
          VodEnd.cut);
      // Sin saber cuánto dura o hasta dónde se vio no hay cómo dudar.
      expect(VodRecovery.endOf(null, h), VodEnd.real);
      expect(fin(const Duration(minutes: 5), Duration.zero), VodEnd.real);
    });

    test('el servidor contesta bien: solo con un 2xx', () {
      for (final e in [200, 206]) {
        expect(VodRecovery.answersWell(e), isTrue);
      }
      for (final e in [null, 301, 403, 404, 500, 503]) {
        expect(VodRecovery.answersWell(e), isFalse);
      }
    });

    test('lo que se estaba viendo no tiene tope; lo que no abre, cuatro', () {
      expect(VodRecovery.limit(wasPlaying: true), isNull);
      expect(VodRecovery.limit(wasPlaying: false), 4);
    });

    test('el aviso grande llega pasado el corte corto (25 s), no antes', () {
      var hasta = 0; // cuándo falla la última reapertura «discreta»
      for (var n = 0; n < VodRecovery.quietTries; n++) {
        hasta += VodRecovery.wait(n).inSeconds;
      }
      expect(hasta, inInclusiveRange(26, 45));
    });

    test('un fallo suelto no se pregunta: a la segunda', () {
      for (final viendo in [true, false]) {
        expect(
            VodRecovery.shouldAsk(
                wasPlaying: viendo, failures: 1, asked: false),
            isFalse);
        expect(
            VodRecovery.shouldAsk(
                wasPlaying: viendo, failures: 2, asked: false),
            isTrue);
      }
    });

    test('al abrir se pregunta una vez; tras un corte, una de cada tres', () {
      expect(
          VodRecovery.shouldAsk(wasPlaying: false, failures: 3, asked: true),
          isFalse);
      expect([
        for (var f = 1; f <= 12; f++)
          if (VodRecovery.shouldAsk(wasPlaying: true, failures: f, asked: true))
            f
      ], [2, 5, 8, 11]);
    });

    test('«no deja» tras un corte se confirma dos veces; lo demás, una', () {
      expect(
          VodRecovery.refusalsToStop(OpenFailure.refused, wasPlaying: true), 2);
      expect(
          VodRecovery.refusalsToStop(OpenFailure.missing, wasPlaying: true), 1);
      for (final f in [OpenFailure.refused, OpenFailure.missing]) {
        expect(VodRecovery.refusalsToStop(f, wasPlaying: false), 1);
      }
    });

    test('solo lo pasajero se reintenta', () {
      for (final estado in [null, 500, 502, 503, 429, 408, 200, 206]) {
        expect(VodRecovery.after(OpenFailure.of(estado)), VodStep.retry,
            reason: '$estado');
      }
      for (final estado in [401, 403, 404, 410]) {
        expect(VodRecovery.after(OpenFailure.of(estado)), VodStep.stop,
            reason: '$estado');
      }
    });
  });

  group('PlayerErrorHandler con la espera de un corte', () {
    const noAbre = 'Failed to open x';

    test('sin tope y con las esperas de VodRecovery: 20 min reintentando', () {
      fakeAsync((async) {
        final h = PlayerErrorHandler();
        final a = <int>[];
        final errores = <String>[];
        void falla() => h.handleError(noAbre, () {
              a.add(async.elapsed.inSeconds);
              falla(); // la reapertura vuelve a fallar en el acto
            }, errores.add,
                maxRetries: PlayerErrorHandler.unlimited,
                after: VodRecovery.wait(h.retries));
        falla();
        async.elapse(const Duration(minutes: 20));
        expect(a.take(7), [2, 6, 14, 29, 59, 89, 119]);
        // 59 s + diez de 30 s = 359 s; después, cada 2 min.
        expect(a[14], 359);
        expect(a.length, 15 + (20 * 60 - 359) ~/ 120);
        expect(errores, isEmpty, reason: 'nunca se rinde');
        expect(h.hasPending, isTrue);
        h.reset();
        expect(h.retries, 0);
        expect(h.hasPending, isFalse);
      });
    });

    test('sin «after» todo sigue como antes: 1, 2, 4, 8 y se rinde', () {
      fakeAsync((async) {
        final h = PlayerErrorHandler();
        final a = <int>[];
        final errores = <String>[];
        void falla() => h.handleError(noAbre, () {
              a.add(async.elapsed.inSeconds);
              falla();
            }, errores.add, maxRetries: 4);
        falla();
        async.elapse(const Duration(minutes: 2));
        expect(a, [1, 3, 7, 15]);
        expect(errores, hasLength(1));
      });
    });
  });
}
