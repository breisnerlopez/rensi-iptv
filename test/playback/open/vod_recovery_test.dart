import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/open/open_failure.dart';
import 'package:rensi_iptv/playback/open/vod_recovery.dart';
import 'package:rensi_iptv/utils/player_error_handler.dart';

void main() {
  group('VodRecovery', () {
    test('tras un corte espera 2, 4, 8, 15 y 30 s, y luego cada 30 s', () {
      expect([for (var n = 0; n < 8; n++) VodRecovery.wait(n).inSeconds],
          [2, 4, 8, 15, 30, 30, 30, 30]);
      expect(VodRecovery.wait(100000).inSeconds, 30);
      expect(VodRecovery.wait(-1).inSeconds, 2);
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

    test('al abrir se pregunta una vez; tras un corte, cada vez', () {
      expect(
          VodRecovery.shouldAsk(wasPlaying: false, failures: 3, asked: true),
          isFalse);
      expect(VodRecovery.shouldAsk(wasPlaying: true, failures: 30, asked: true),
          isTrue);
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
        expect(a.length, 5 + (20 * 60 - 59) ~/ 30);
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
