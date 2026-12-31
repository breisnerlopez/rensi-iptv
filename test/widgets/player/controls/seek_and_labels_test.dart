import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations_es.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/player_key_map.dart';
import 'package:rensi_iptv/widgets/player/controls/seek_accumulator.dart';
import 'package:rensi_iptv/widgets/player/controls/track_labels.dart';

void main() {
  final es = AppLocalizationsEs();

  group('SeekAccumulator', () {
    const pos = Duration(minutes: 10), dur = Duration(hours: 1);
    var now = DateTime(2026);
    setUp(() => now = DateTime(2026));

    bool step(SeekAccumulator s, bool forward, {bool repeat = false, Duration after = const Duration(milliseconds: 150)}) {
      now = now.add(after);
      return s.step(forward: forward, position: pos, duration: dur, now: now, repeat: repeat);
    }

    test('cada pulsación suma 10 s sobre el destino, no sobre la posición', () {
      final s = SeekAccumulator();
      step(s, true);
      step(s, true);
      step(s, true);
      expect(s.offset, const Duration(seconds: 30));
      step(s, false);
      expect(s.target, pos + const Duration(seconds: 20));
    });

    test('mantener pulsado acelera', () {
      final s = SeekAccumulator();
      step(s, true);
      final offsets = <int>[s.offset.inSeconds];
      for (var i = 0; i < 60; i++) {
        if (step(s, true, repeat: true)) offsets.add(s.offset.inSeconds);
      }
      final steps = {
        for (var i = 1; i < offsets.length; i++) offsets[i] - offsets[i - 1],
      };
      expect(steps, containsAll([10, 30, 60]));
    });

    test('no se sale del vídeo', () {
      final s = SeekAccumulator();
      for (var i = 0; i < 80; i++) {
        step(s, false);
      }
      expect(s.target, Duration.zero);
      s.clear();
      expect(s.isActive, isFalse);
      for (var i = 0; i < 400; i++) {
        step(s, true);
      }
      expect(s.target! < dur, isTrue);
      expect(s.target! > dur - const Duration(minutes: 1), isTrue);
    });
  });

  test('mantener la tecla frena a 30 s del final; pulsar sí llega', () {
    final s = SeekAccumulator();
    var now = DateTime(2026);
    void press({bool repeat = false}) {
      now = now.add(const Duration(milliseconds: 100));
      s.step(
          forward: true,
          position: const Duration(minutes: 1),
          duration: const Duration(minutes: 10),
          now: now,
          repeat: repeat);
    }

    press();
    for (var i = 0; i < 60; i++) {
      press(repeat: true);
    }
    expect(s.target, const Duration(minutes: 9, seconds: 30));
    press();
    expect(s.target, const Duration(minutes: 9, seconds: 59));
    press(repeat: true);
    expect(s.target, const Duration(minutes: 9, seconds: 59),
        reason: 'ni retrocede');
  });

  group('etiquetas', () {
    test('nombre de episodio de los paneles', () {
      final a = parseEpisodeName('Mi serie - S02E05 - La carta');
      expect((a.series, a.season, a.episode, a.title), ('Mi serie', 2, 5, 'La carta'));
    });

    test('valor de la ficha de audio y de subtítulos', () {
      const s = PlayerSnapshot(
        kind: PlayerContentKind.movie,
        itemId: 'x',
        title: 't',
        audioTracks: [
          PlayerTrack(id: 'auto'),
          PlayerTrack(id: '1', language: 'spa', channels: 6),
          PlayerTrack(id: '2', language: 'eng', channels: 2),
        ],
        resolvedAudioId: '2',
      );
      // Con «Auto», la pista que eligió el motor, no la primera.
      expect(audioValue(s, es), 'English · ${es.rep_stereo}');
      expect(subtitleValue(s, es), isNotEmpty);
    });

    test('reloj de la línea de tiempo', () {
      expect(formatClock(const Duration(seconds: 65)), '01:05');
      expect(formatClock(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    });
  });

  group('mapa de teclas', () {
    PlayerAction? tap(PlayerKeyContext c, LogicalKeyboardKey k) =>
        defaultPlayerKeyResolver(c, k)?.tap;
    PlayerAction? hold(PlayerKeyContext c, LogicalKeyboardKey k) =>
        defaultPlayerKeyResolver(c, k)?.hold;

    test('OK, Enter e Intro numérico son la misma tecla', () {
      for (final k in [LogicalKeyboardKey.select, LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter]) {
        expect(tap(PlayerKeyContext.vod, k), PlayerAction.playPause);
        expect(hold(PlayerKeyContext.vod, k), PlayerAction.showOptions);
        expect(tap(PlayerKeyContext.live, k), PlayerAction.showOptions);
        expect(hold(PlayerKeyContext.live, k), PlayerAction.toggleFavorite);
      }
    });

    test('teclas que solo traen algunos mandos', () {
      for (final c in PlayerKeyContext.values) {
        expect(tap(c, LogicalKeyboardKey.colorF0Red), PlayerAction.audioPicker);
        expect(tap(c, LogicalKeyboardKey.colorF1Green), PlayerAction.subtitlePicker);
        expect(tap(c, LogicalKeyboardKey.colorF2Yellow), PlayerAction.toggleFavorite);
        expect(tap(c, LogicalKeyboardKey.colorF3Blue), PlayerAction.streamInfo);
        expect(tap(c, LogicalKeyboardKey.browserFavorites), PlayerAction.toggleFavorite);
        expect(tap(c, LogicalKeyboardKey.mediaPlay), PlayerAction.play);
        expect(tap(c, LogicalKeyboardKey.mediaPause), PlayerAction.pause);
      }
      expect(tap(PlayerKeyContext.live, LogicalKeyboardKey.mediaLast), PlayerAction.lastChannel);
    });
  });
}
