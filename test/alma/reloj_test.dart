// Los relojes del reproductor (`lib/alma/reloj.dart`): frases puras con reloj
// inyectado. Cada una tiene su «cuándo NO sale».
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

String _h24(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

String _h12(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

Future<Alma> _alma(DateTime now,
        {String lang = 'es', String Function(DateTime) hora = _h24}) async =>
    Alma(
      loc: await AppLocalizations.delegate.load(Locale(lang)),
      hora: hora,
      now: () => now,
    );

const _m = Duration(minutes: 1);

void main() {
  setUp(() => AlmaSwitches.debugSet(const AlmaSwitches(detalles: true)));
  tearDown(() => AlmaSwitches.debugSet(AlmaSwitches.off));

  test('con los detalles apagados, ninguna frase', () async {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    final a = await _alma(DateTime(2027, 1, 5, 22, 0));
    expect(a.pauseEnd(_m * 30), isNull);
    expect(a.finishAt(_m * 30, speed: 1.25), isNull);
    expect(a.speedEnd('1,25×', _m * 30, speed: 1.25), isNull);
    expect(a.sleepAt(_m * 30), isNull);
    expect(a.sleepAtEnd(_m * 30), isNull);
    expect(a.nextEpisode(_m * 43), isNull);
  });

  test('la una: «a la 1:05», no «a las 1:05»', () async {
    final a = await _alma(DateTime(2027, 1, 5, 0, 5));
    expect(a.pauseEnd(_m * 60), 'Si sigues ahora, acabas a la 1:05');
    expect(a.finishAt(_m * 60, speed: 1), 'Acabas a la 1:05');
    expect(a.speedEnd('Normal', _m * 60, speed: 1),
        'Normal · acabas a la 1:05');
    expect(a.sleepAt(_m * 60), 'Se apaga a la 1:05');
    expect(a.nextEpisode(_m * 60), 'Siguiente: 1 h · acabarías a la 1:05');
    expect(a.sleepAt(_m * 600), 'Se apaga a las 10:05');
    final noche = await _alma(DateTime(2027, 1, 5, 23, 30));
    expect(noche.pauseEnd(_m * 95),
        'Si sigues ahora, acabas mañana a la 1:05');
  });

  group('al pausar', () {
    test('«Si sigues ahora, acabas a las…»', () async {
      final a = await _alma(DateTime(2027, 1, 5, 22, 0));
      expect(a.pauseEnd(_m * 107), 'Si sigues ahora, acabas a las 23:47');
    });

    test('un minuto después en pausa, la hora se ha movido un minuto',
        () async {
      var now = DateTime(2027, 1, 5, 22, 0);
      final a = Alma(
        loc: await AppLocalizations.delegate.load(const Locale('es')),
        hora: _h24,
        now: () => now,
      );
      expect(a.pauseEnd(_m * 30), endsWith('22:30'));
      now = now.add(_m);
      expect(a.pauseEnd(_m * 30), endsWith('22:31'));
    });

    test('cambio de día: «mañana»', () async {
      final a = await _alma(DateTime(2027, 1, 5, 23, 30));
      expect(a.pauseEnd(_m * 42),
          'Si sigues ahora, acabas mañana a las 0:12');
      // Fin de año.
      final fin = await _alma(DateTime(2026, 12, 31, 23, 50));
      expect(fin.pauseEnd(_m * 20), contains('mañana a las 0:10'));
    });

    test('respeta la velocidad', () async {
      final a = await _alma(DateTime(2027, 1, 5, 20, 0));
      expect(a.pauseEnd(_m * 120, speed: 2), endsWith('a las 21:00'));
      expect(a.pauseEnd(_m * 120, speed: 0.5), contains('mañana a las 0:00'));
      // Con una velocidad imposible no hay hora de fiar.
      expect(a.pauseEnd(_m * 120, speed: 0), isNull);
      expect(a.pauseEnd(_m * 120, speed: double.nan), isNull);
    });

    test('sin duración (o ya acabado) no dice nada', () async {
      final a = await _alma(DateTime(2027, 1, 5, 20, 0));
      expect(a.pauseEnd(Duration.zero), isNull);
      expect(a.pauseEnd(-_m), isNull);
      // Acabaría pasado mañana: no es un dato de fiar.
      expect(a.pauseEnd(const Duration(hours: 60)), isNull);
    });
  });

  group('velocidad', () {
    test('cada velocidad, su hora', () async {
      final a = await _alma(DateTime(2027, 1, 5, 22, 0));
      const left = Duration(minutes: 100);
      expect(a.finishAt(left, speed: 1), 'Acabas a las 23:40');
      expect(a.finishAt(left, speed: 1.25), 'Acabas a las 23:20');
      expect(a.finishAt(left, speed: 2), 'Acabas a las 22:50');
      expect(a.finishAt(left, speed: 0.5), 'Acabas mañana a la 1:20');
      expect(a.speedEnd('1,25×', left, speed: 1.25),
          '1,25× · acabas a las 23:20');
      expect(a.speedEnd('0,5×', left, speed: 0.5),
          '0,5× · acabas mañana a la 1:20');
    });

    test('sin duración no dice nada', () async {
      final a = await _alma(DateTime(2027, 1, 5, 22, 0));
      expect(a.finishAt(Duration.zero, speed: 1.5), isNull);
      expect(a.speedEnd('1,5×', Duration.zero, speed: 1.5), isNull);
    });
  });

  group('temporizador de apagado', () {
    test('«Se apaga a las…» corre con el reloj, también de un día a otro',
        () async {
      final a = await _alma(DateTime(2027, 1, 5, 23, 45));
      expect(a.sleepAt(_m * 15), 'Se apaga a las 0:00');
      expect(a.sleepAt(_m * 45), 'Se apaga a las 0:30');
      expect(a.sleepAt(Duration.zero), isNull);
    });

    test('al acabar el vídeo: solo la hora, con la velocidad', () async {
      final a = await _alma(DateTime(2027, 1, 5, 22, 0));
      expect(a.sleepAtEnd(_m * 107), '23:47');
      expect(a.sleepAtEnd(_m * 100, speed: 2), '22:50');
      expect(a.sleepAtEnd(Duration.zero), isNull);
    });
  });

  group('siguiente episodio', () {
    test('duración y hora, contando lo que queda del actual', () async {
      final a = await _alma(DateTime(2027, 1, 5, 23, 47, 30));
      expect(
        a.nextEpisode(_m * 43, remaining: const Duration(seconds: 30)),
        'Siguiente: 43 min · acabarías mañana a las 0:31',
      );
      final pronto = await _alma(DateTime(2027, 1, 5, 21, 0));
      expect(pronto.nextEpisode(_m * 43),
          'Siguiente: 43 min · acabarías a las 21:43');
      expect(pronto.nextEpisode(const Duration(minutes: 94)),
          'Siguiente: 1 h 34 min · acabarías a las 22:34');
      // La velocidad acorta los dos tramos.
      expect(pronto.nextEpisode(_m * 40, remaining: _m * 20, speed: 2),
          'Siguiente: 40 min · acabarías a las 21:30');
    });

    test('sin duración del siguiente no dice nada', () async {
      final a = await _alma(DateTime(2027, 1, 5, 21, 0));
      expect(a.nextEpisode(null), isNull);
      expect(a.nextEpisode(Duration.zero, remaining: _m), isNull);
      // Un resto negativo (posición pasada del final) cuenta como cero.
      expect(a.nextEpisode(_m * 43, remaining: -_m), endsWith('21:43'));
    });
  });

  test('12 horas: la hora va entera, con su AM/PM', () async {
    final a = await _alma(DateTime(2027, 1, 5, 22, 0), lang: 'en', hora: _h12);
    expect(a.pauseEnd(_m * 107), 'If you resume now, you finish at 11:47 PM');
    expect(a.pauseEnd(_m * 130),
        'If you resume now, you finish tomorrow at 12:10 AM');
    expect(a.finishAt(_m * 100, speed: 1.25), 'You finish at 11:20 PM');
    expect(a.sleepAt(_m * 150), 'Turns off at 12:30 AM');
    expect(a.nextEpisode(_m * 43),
        'Next: 43 min · you would finish at 10:43 PM');
  });

  test('los 10 idiomas: frase entera, con su hora y sin marcadores sueltos',
      () async {
    for (final l in AppLocalizations.supportedLocales) {
      final a = await _alma(DateTime(2027, 1, 5, 23, 30),
          lang: l.languageCode, hora: _h12);
      final frases = [
        a.pauseEnd(_m * 10),
        a.pauseEnd(_m * 42),
        a.finishAt(_m * 10, speed: 1.25),
        a.finishAt(_m * 90, speed: 0.5),
        a.speedEnd('1.25×', _m * 10, speed: 1.25),
        a.speedEnd('1.25×', _m * 90, speed: 1.25),
        a.sleepAt(_m * 15),
        a.nextEpisode(_m * 20),
        a.nextEpisode(_m * 43),
      ];
      for (final f in frases) {
        expect(f, isNotNull, reason: '$l');
        expect(f, matches(RegExp(r'\d{1,2}:\d{2} [AP]M')), reason: '$l · $f');
        expect(f, isNot(contains('{')), reason: '$l · $f');
        expect(f!.trim(), f, reason: '$l · $f');
      }
      // Hoy y mañana no se dicen igual.
      expect(frases[0], isNot(frases[1]!.replaceAll('12:12 AM', '11:40 PM')),
          reason: '$l');
    }
  });
}
