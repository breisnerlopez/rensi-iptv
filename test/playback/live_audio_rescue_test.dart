import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_audio_choice.dart';
import 'package:rensi_iptv/playback/live_audio_rescue.dart';

void main() {
  late int reopened;
  late LiveAudioReading now;
  late LiveAudioRescue rescue;

  /// Un canal que se ve: cada segundo avanzan la imagen y el sonido.
  var runs = true;
  void tick(FakeAsync async, int seconds) {
    for (var i = 0; i < seconds * 10; i++) {
      async.elapse(const Duration(milliseconds: 100));
      if (runs && now.playing && !now.buffering) {
        now = (
          position: now.position + const Duration(milliseconds: 100),
          audioPts: (now.audioPts ?? 0) + 0.1,
          cache: now.cache,
          playing: true,
          buffering: false,
          reopening: now.reopening,
          hasAudio: now.hasAudio,
        );
      }
    }
  }

  LiveAudioReading with_({
    double? cache,
    bool? playing,
    bool? buffering,
    bool? reopening,
  }) =>
      (
        position: now.position,
        audioPts: now.audioPts,
        cache: cache ?? now.cache,
        playing: playing ?? now.playing,
        buffering: buffering ?? now.buffering,
        reopening: reopening ?? now.reopening,
        hasAudio: now.hasAudio,
      );

  setUp(() {
    reopened = 0;
    runs = true;
    now = (
      position: const Duration(seconds: 30),
      audioPts: 30.0,
      cache: 12.0,
      playing: true,
      buffering: false,
      reopening: false,
      hasAudio: true,
    );
    rescue = LiveAudioRescue(read: () async => now, reopen: () => reopened++);
  });

  test('si todo sigue, no hace nada y deja de mirar al primer latido', () {
    fakeAsync((async) {
      rescue.arm();
      tick(async, 2);
      expect(rescue.armed, isFalse);
      tick(async, 20);
      expect(reopened, 0);
    });
  });

  test('colgado con datos por delante: reabre una vez, a los 5 s, y no más',
      () {
    fakeAsync((async) {
      rescue.arm();
      runs = false;
      tick(async, 4);
      expect(reopened, 0);
      async.elapse(const Duration(milliseconds: 1100));
      expect(reopened, 1);
      expect(rescue.limit, const Duration(seconds: 5));
      // Sigue colgado: ya no es cosa suya (lo lleva el vigilante del directo).
      tick(async, 60);
      expect(reopened, 1);
      expect(rescue.armed, isFalse);
    });
  });

  test('suena pero la imagen no avanza (o al revés): también reabre', () {
    fakeAsync((async) {
      rescue.arm();
      for (var i = 0; i < 6; i++) {
        async.elapse(const Duration(seconds: 1));
        now = (
          position: now.position,
          audioPts: now.audioPts! + 1,
          cache: 12.0,
          playing: true,
          buffering: false,
          reopening: false,
          hasAudio: true,
        );
      }
      expect(reopened, 1);
    });
  });

  test('en pausa, cargando, sin datos o con otra apertura: lo deja', () {
    for (final change in [
      () => with_(playing: false), // pausa del usuario
      () => with_(buffering: true), // búfer lento
      () => with_(cache: 0.2), // el servidor no manda: vigilante del directo
      () => with_(reopening: true), // su reintento ya está en marcha
    ]) {
      fakeAsync((async) {
        reopened = 0;
        runs = false;
        rescue.arm();
        tick(async, 2);
        now = change();
        tick(async, 30);
        expect(reopened, 0);
        expect(rescue.armed, isFalse);
        now = with_(
            playing: true, buffering: false, cache: 12, reopening: false);
      });
    }
  });

  test('otra elección empieza la cuenta de nuevo', () {
    fakeAsync((async) {
      runs = false;
      rescue.arm();
      tick(async, 4);
      rescue.arm();
      tick(async, 4);
      expect(reopened, 0);
      tick(async, 2);
      expect(reopened, 1);
    });
  });

  test('un canal sin sonido: basta con que avance la imagen', () {
    fakeAsync((async) {
      now = (
        position: now.position,
        audioPts: null,
        cache: 12.0,
        playing: true,
        buffering: false,
        reopening: false,
        hasAudio: false,
      );
      rescue.arm();
      for (var i = 0; i < 10; i++) {
        async.elapse(const Duration(seconds: 1));
        now = (
          position: now.position + const Duration(seconds: 1),
          audioPts: null,
          cache: 12.0,
          playing: true,
          buffering: false,
          reopening: false,
          hasAudio: false,
        );
      }
      expect(reopened, 0);
      expect(rescue.armed, isFalse);
    });
  });

  test('dos elecciones solapadas no dejan un temporizador huérfano', () {
    fakeAsync((async) {
      runs = false;
      // La lectura tarda: la segunda llamada llega con la primera a medias.
      final slow = LiveAudioRescue(
          read: () async {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return now;
          },
          reopen: () => reopened++);
      slow.arm();
      async.elapse(const Duration(milliseconds: 100));
      slow.arm();
      async.elapse(const Duration(seconds: 1));
      expect(async.periodicTimerCount, 1);
      slow.cancel();
      expect(async.periodicTimerCount, 0);
      tick(async, 30);
      expect(reopened, 0);
    });
  });

  test('«Automático» es la predeterminada del canal o, sin ella, la primera',
      () {
    expect(autoAudioTrackId(const []), isNull);
    expect(
        autoAudioTrackId(const [(id: '1', isDefault: false), (id: '2', isDefault: false)]),
        '1');
    expect(
        autoAudioTrackId(const [(id: '1', isDefault: false), (id: '2', isDefault: true)]),
        '2');
  });
}
