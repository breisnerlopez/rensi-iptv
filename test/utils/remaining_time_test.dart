import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/screens/detail/detail_watch_state.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/utils/remaining_time.dart';

AppLocalizations _loc(String lang) => lookupAppLocalizations(Locale(lang));

String? _caption(String lang, {required int leftSeconds, int total = 7200}) =>
    remainingCaption(_loc(lang), Duration(seconds: total - leftSeconds),
        Duration(seconds: total));

void main() {
  group('cuánto queda', () {
    test('sin duración conocida no se sabe', () {
      expect(remainingMinutes(const Duration(minutes: 5), null), isNull);
      expect(remainingMinutes(const Duration(minutes: 5), Duration.zero),
          isNull);
      expect(remainingMinutes(null, null), isNull);
    });

    test('en el final o más allá no se inventa un resto', () {
      const total = Duration(minutes: 40);
      expect(remainingMinutes(total, total), isNull);
      expect(remainingMinutes(const Duration(minutes: 55), total), isNull);
    });

    test('redondea hacia arriba y nunca da cero', () {
      const total = Duration(minutes: 40);
      int? left(Duration l) => remainingMinutes(total - l, total);
      expect(left(const Duration(milliseconds: 1)), 1);
      expect(left(const Duration(seconds: 20)), 1);
      expect(left(const Duration(seconds: 60)), 1);
      expect(left(const Duration(seconds: 61)), 2);
      expect(left(const Duration(minutes: 34)), 34);
      expect(remainingMinutes(null, total), 40);
      expect(remainingMinutes(const Duration(seconds: -3), total), 40);
    });

    test('el plural lo decide la única cifra; con dos, plural', () {
      expect(splitRemaining(1).plural, 1);
      expect(splitRemaining(34).plural, 34);
      expect(splitRemaining(60), (hours: 1, minutes: 0, plural: 1));
      expect(splitRemaining(120).plural, 2);
      expect(splitRemaining(61), (hours: 1, minutes: 1, plural: 2));
    });
  });

  group('rótulo de la tarjeta', () {
    test('español: queda 1, quedan 2', () {
      expect(_caption('es', leftSeconds: 20), 'Queda 1 min');
      expect(_caption('es', leftSeconds: 60), 'Queda 1 min');
      expect(_caption('es', leftSeconds: 120), 'Quedan 2 min');
      expect(_caption('es', leftSeconds: 3600), 'Queda 1 h');
      expect(_caption('es', leftSeconds: 7200), 'Quedan 2 h');
      expect(_caption('es', leftSeconds: 3660), 'Quedan 1 h 1 min');
      expect(_caption('es', leftSeconds: 0), isNull);
      expect(_caption('es', leftSeconds: -30), isNull);
      expect(remainingCaption(_loc('es'), const Duration(minutes: 3), null),
          isNull);
    });

    test('portugués y ruso concuerdan', () {
      expect(_caption('pt', leftSeconds: 60), 'Falta 1 min');
      expect(_caption('pt', leftSeconds: 300), 'Faltam 5 min');
      expect(_caption('pt', leftSeconds: 3600), 'Falta 1 h');
      // El ruso, invariable en toda la app (tarjeta, ficha y guía dicen igual).
      expect(_caption('ru', leftSeconds: 60), 'Осталось 1 мин');
      expect(_caption('ru', leftSeconds: 21 * 60), 'Осталось 21 мин');
      expect(_caption('ru', leftSeconds: 3600), 'Осталось 1 ч');
      expect(_loc('ru').fic_time_left(1, '1 мин'), 'Осталось 1 мин');
      expect(_loc('ru').epg_minutes_left(1), 'осталось 1 мин');
    });

    test('los diez idiomas: la cifra sale y ninguno dice «0»', () {
      for (final l in AppLocalizations.supportedLocales) {
        final lang = l.languageCode;
        for (final (secs, digits) in [
          (20, ['1']),
          (60, ['1']),
          (120, ['2']),
          (3600, ['1']),
          (3900, ['1', '5']),
        ]) {
          final text = _caption(lang, leftSeconds: secs)!;
          for (final d in digits) {
            expect(text, contains(d), reason: '$lang · $secs s');
          }
          expect(text, isNot(contains('0')), reason: '$lang · $secs s');
          expect(text, isNot(contains('{')), reason: '$lang · $secs s');
        }
      }
    });
  });

  group('fichas', () {
    ({String time, int n}) rest(String lang, Duration left) =>
        formatRemaining(_loc(lang), left);

    test('español: restante / restantes, queda / quedan', () {
      final es = _loc('es');
      var r = rest('es', const Duration(seconds: 20));
      expect(es.fic_time_left(r.n, r.time), '1 min restante');
      expect(es.fic_resume_left(r.n, r.time), 'Reanudar · queda 1 min');
      r = rest('es', const Duration(minutes: 34));
      expect(es.fic_time_left(r.n, r.time), '34 min restantes');
      expect(es.fic_resume_left(r.n, r.time), 'Reanudar · quedan 34 min');
      r = rest('es', const Duration(hours: 1));
      expect(es.fic_time_left(r.n, r.time), '1 h restante');
      r = rest('es', const Duration(minutes: 61));
      expect(es.fic_time_left(r.n, r.time), '1 h 1 min restantes');
      expect(es.fic_resume_left(r.n, r.time), 'Reanudar · quedan 1 h 1 min');
    });

    test('la ficha y la tarjeta redondean igual', () {
      const total = Duration(minutes: 90);
      const position = Duration(minutes: 55, seconds: 20); // quedan 34:40
      final state = WatchState.at(position, total);
      final r = formatRemaining(_loc('es'), state.remaining!);
      expect(r.time, '35 min');
      expect(remainingCaption(_loc('es'), position, total), 'Quedan 35 min');
    });

    test('los diez idiomas llevan el tiempo, en singular y en plural', () {
      for (final l in AppLocalizations.supportedLocales) {
        final loc = _loc(l.languageCode);
        for (final n in [1, 2, 5, 21]) {
          for (final text in [
            loc.fic_time_left(n, 'XX'),
            loc.fic_resume_left(n, 'XX'),
            loc.epg_minutes_left(n),
            loc.nav_remaining_min(n),
            loc.nav_remaining_hours(n),
          ]) {
            expect(text, isNot(contains('{')), reason: '$l · $n');
            expect(text.contains('XX') || text.contains('$n'), isTrue,
                reason: '$l · $n · $text');
          }
        }
      }
      expect(_loc('fr').fic_time_left(1, '1 min'), '1 min restante');
      expect(_loc('fr').fic_time_left(2, '2 min'), '2 min restantes');
      expect(_loc('pt').fic_resume_left(1, '1 min'), 'Retomar · falta 1 min');
      expect(_loc('es').epg_minutes_left(1), 'queda 1 min');
      expect(_loc('es').epg_minutes_left(2), 'quedan 2 min');
      expect(_loc('es').rep_online_left(1), 'Queda 1 descarga');
      expect(_loc('es').rep_online_left(3), 'Quedan 3 descargas');
      expect(_loc('en').rep_online_left(1), '1 download left');
      for (final l in AppLocalizations.supportedLocales) {
        for (final n in [0, 1, 2, 5]) {
          expect(_loc(l.languageCode).rep_online_left(n), contains('$n'));
        }
      }
    });
  });

  group('estado de la ficha', () {
    test('sin duración o pasada del final no hay resto', () {
      expect(
          WatchState.at(const Duration(minutes: 5), Duration.zero).remaining,
          isNull);
      expect(
          WatchState.at(const Duration(minutes: 50), const Duration(minutes: 40))
              .remaining,
          isNull);
      expect(
          WatchState.at(const Duration(minutes: 40), const Duration(minutes: 40))
              .remaining,
          isNull);
      expect(
          WatchState.at(const Duration(minutes: 10), const Duration(minutes: 40))
              .remaining,
          const Duration(minutes: 30));
    });
  });
}
