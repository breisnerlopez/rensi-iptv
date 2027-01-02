import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/player_state.dart';

import 'nav_harness.dart';

/// «Detalles con alma» en Inicio: la hora de fin de lo enfocado en «Seguir
/// viendo» y el saludo útil. Reloj siempre inyectado.

const _title = 'Faros del norte';

WatchHistory _watch(
  String id, {
  String title = _title,
  String? series,
  Duration seen = const Duration(minutes: 30),
  Duration? total = const Duration(minutes: 64),
  String? image = 'http://img/c.jpg',
}) =>
    WatchHistory(
      playlistId: 'p1',
      contentType: series == null ? ContentType.vod : ContentType.series,
      streamId: id,
      seriesId: series,
      title: title,
      imagePath: image,
      watchDuration: seen,
      totalDuration: total,
      lastWatched: DateTime(2026),
    );

VodStream _movie(String id, String name, {String category = 'c'}) => VodStream(
    streamId: id,
    name: name,
    streamIcon: '',
    categoryId: category,
    rating: '7',
    rating5based: 3.5,
    containerExtension: 'mp4',
    playlistId: 'p1',
    createdAt: DateTime(2026));

Widget _home(List<WatchHistory> watching, {bool h24 = true}) => Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: h24),
        child: HomeShell(
          playlist: fakePlaylist,
          sections: AppSection.values,
          onSearch: () {},
          onDownloads: () {},
          pageBuilder: (_, s) => s != AppSection.home
              ? const SizedBox()
              : RedesignHome(
                  movieCategories: const [],
                  seriesCategories: const [],
                  continueWatching: watching,
                  onOpen: (_) {},
                  onPlay: (_) {},
                  onResume: (_) {},
                  onRemove: (_) {},
                ),
        ),
      ),
    );

Future<void> _still(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await _still(t);
  await t.pump(const Duration(seconds: 11));
}

final _strip = find.byKey(const ValueKey('home_context'));
final _hello = find.byKey(const ValueKey('home_hello'));
String _helloText(WidgetTester t) => t.widget<Text>(_hello).data!;
String _stripText(WidgetTester t) => t
    .widgetList<Text>(find.descendant(of: _strip, matching: find.byType(Text)))
    .map((w) => w.data)
    .join(' | ');

Future<void> _prepare({bool tv = true}) async {
  await setUpHarness(tv: tv);
  await UserPreferences.setSetupCardDismissed(true);
  await UserPreferences.setHomeRows(['-recent_movies', '-recent_series']);
  await harnessDb.insertPlaylist(fakePlaylist);
  AppState.currentPlaylist = fakePlaylist;
  AlmaSwitches.debugSet(AlmaSwitches.off);
}

/// Todo el cuerpo con el reloj parado en [now]: lo que se pinta dentro lo usa.
void _at(DateTime now, String name, Future<void> Function(WidgetTester) body,
        {bool tv = true}) =>
    testWidgets(name, (t) async {
      if (!tv) {
        await tearDownHarness();
        await _prepare(tv: false);
      }
      await withClock(Clock.fixed(now), () => body(t));
    });

final _night = DateTime(2027, 1, 5, 22, 0);

Alma _alma(String lang, DateTime now, {bool h24 = true}) => Alma(
      loc: lookupAppLocalizations(Locale(lang)),
      hora: (t) {
        final m = t.minute.toString().padLeft(2, '0');
        if (h24) return '${t.hour}:$m';
        final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
        return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
      },
      now: () => now,
    );

HomeHello _verdict(WatchHistory h,
        {String? category = 'c',
        HomeFilter filter = const HomeFilter.debug(),
        bool locked = false,
        bool incognito = false}) =>
    HomeHello(
        h.streamId,
        category,
        AlmaPrivacy(filter,
            appLocked: () => locked, incognito: () => incognito));

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(_prepare);
  tearDown(() async {
    PlayerState.incognito.value = false;
    AlmaSwitches.debugSet(AlmaSwitches.off);
    await tearDownHarness();
  });

  group('la frase (función pura)', () {
    setUp(() => AlmaSwitches.debugSet(const AlmaSwitches(detalles: true)));
    final h = _watch('m');

    test('una frase por franja horaria, con su saludo; sin azar', () {
      String? at(int hour) => homeHello(
          _alma('es', DateTime(2027, 1, 5, hour)), h, null, _verdict(h));
      expect(at(9),
          'Buenos días. Antes de las 10:00 te da tiempo a acabar $_title');
      expect(at(5), startsWith('Buenos días. '));
      expect(at(11), startsWith('Buenos días. '));
      expect(at(12), startsWith('Buenas tardes. '));
      expect(at(19), startsWith('Buenas tardes. '));
      expect(at(20), startsWith('Buenas noches. '));
      expect(at(4), startsWith('Buenas noches. '));
      // Determinista: la misma hora, la misma frase.
      expect(at(22), at(22));
    });

    test('la hora es verdad: la siguiente en punto o y media, con margen', () {
      String? at(int hour, int minute) => homeHello(
          _alma('es', DateTime(2027, 1, 5, hour, minute)),
          h,
          null,
          _verdict(h));
      // Quedan 34 min.
      expect(at(22, 0), contains('Antes de las 23:00 ')); // acaba 22:34
      expect(at(22, 25), contains('Antes de las 23:00 ')); // acaba 22:59
      expect(at(22, 26), contains('Antes de las 23:30 ')); // acaba 23:00 justo
      expect(at(21, 50), contains('Antes de las 22:30 ')); // acaba 22:24
      expect(at(23, 40), contains('Antes de las 0:30 ')); // ya es mañana
      expect(at(0, 10), contains('Antes de la 1:00 ')); // «la una»
    });

    test('12 h y 24 h', () {
      final v = _verdict(h);
      expect(homeHello(_alma('en', _night, h24: false), h, null, v),
          'Good evening. Before 11:00 PM you have time to finish $_title');
      expect(homeHello(_alma('en', _night), h, null, v),
          'Good evening. Before 23:00 you have time to finish $_title');
      expect(
          homeHello(_alma('es', DateTime(2027, 1, 5, 12, 10), h24: false), h,
              null, v),
          'Buenas tardes. Antes de la 1:00 PM te da tiempo a acabar $_title');
    });

    test('calla sin dato seguro: sin duración, acabado, o más de 4 h', () {
      String? of(WatchHistory w) =>
          homeHello(_alma('es', _night), w, null, _verdict(w));
      expect(of(_watch('m', total: null)), isNull);
      expect(of(_watch('m', total: Duration.zero)), isNull);
      expect(of(_watch('m', seen: const Duration(minutes: 64))), isNull);
      expect(
          of(_watch('m',
              seen: Duration.zero, total: const Duration(hours: 5))),
          isNull);
      expect(of(h), isNotNull);
    });

    test('calla apagado, y mientras no se sabe de quién se puede hablar', () {
      final a = _alma('es', _night);
      expect(homeHello(a, h, null, null), isNull);
      expect(homeHello(a, h, null, _verdict(_watch('otra'))), isNull);
      AlmaSwitches.debugSet(AlmaSwitches.off);
      expect(homeHello(a, h, null, _verdict(h)), isNull);
      expect(watchEnds(a, h), isNull);
      AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
      expect(watchEnds(a, h), 'Termina a las 22:34');
      expect(watchEnds(a, _watch('m', total: null)), isNull);
    });

    test('app bloqueada o incógnito en marcha: nada', () {
      final a = _alma('es', _night);
      expect(homeHello(a, h, null, _verdict(h, locked: true)), isNull);
      expect(homeHello(a, h, null, _verdict(h, incognito: true)), isNull);
    });

    test('título protegido, de adultos, sin carátula o sin categoría: no se '
        'nombra', () {
      final a = _alma('es', _night);
      const sin = 'Buenas noches. Antes de las 23:00 te da tiempo a acabar '
          'tu película';
      expect(
          homeHello(a, h, null,
              _verdict(h, filter: const HomeFilter.debug(locked: {'c'}))),
          sin);
      expect(
          homeHello(a, h, null,
              _verdict(h, filter: const HomeFilter.debug(hidden: {'c'}))),
          sin);
      expect(
          homeHello(a, h, null,
              _verdict(h, filter: const HomeFilter.debug(adult: {'p1|vod|c'}))),
          sin);
      expect(homeHello(a, h, null, _verdict(h, category: null)), sin);
      final bare = _watch('m', image: null);
      expect(homeHello(a, bare, null, _verdict(bare)), sin);
      final adult = _watch('m', title: 'XXX Hardcore 3');
      expect(homeHello(a, adult, null, _verdict(adult)), sin);
    });

    test('de una serie se nombra la serie y se acaba el episodio', () {
      final a = _alma('es', _night);
      final e = _watch('e3', title: 'El faro', series: 's');
      expect(
          homeHello(a, e, const EpisodeLabel(1, 3, 'Faros'), _verdict(e)),
          'Buenas noches. Antes de las 23:00 te da tiempo a acabar el '
          'episodio de Faros');
      // Sin saber la serie, el título suelto del episodio no se usa.
      expect(homeHello(a, e, null, _verdict(e)),
          'Buenas noches. Antes de las 23:00 te da tiempo a acabar tu episodio');
      expect(
          homeHello(a, e, const EpisodeLabel(1, 3, 'Faros'),
              _verdict(e, filter: const HomeFilter.debug(locked: {'c'}))),
          endsWith('acabar tu episodio'));
    });

    test('los 10 idiomas dan una frase entera, con y sin título', () {
      for (final l in AppLocalizations.supportedLocales) {
        final a = _alma(l.languageCode, _night);
        final con = homeHello(a, h, null, _verdict(h))!;
        final sin = homeHello(a, h, null, _verdict(h, category: null))!;
        expect(con, contains(_title), reason: '$l');
        expect(con, contains('23:00'), reason: '$l');
        expect(sin, isNot(contains(_title)), reason: '$l');
        expect(sin, contains('23:00'), reason: '$l');
        expect('$con$sin', isNot(contains('{')), reason: '$l');
      }
    });
  });

  group('TV', () {
    _at(_night, 'encendido: la franja del enfocado dice cuándo acaba, y el '
        'saludo nombra lo que se puede nombrar', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home([_watch('m')]), tv960);
      await _still(t);
      expect(_stripText(t), contains('Quedan 34 min · Termina a las 22:34'));
      expect(_helloText(t),
          'Buenas noches. Antes de las 23:00 te da tiempo a acabar $_title');
      // Una línea dentro de la cabecera de la fila: no mueve nada.
      expect(t.getSize(_hello).height, lessThan(27));
      expect(t.takeException(), isNull);
      // Lo lee el lector con su tarjeta, no suelto.
      expect(
          find.bySemanticsLabel('$_title, Quedan 34 min, Termina a las 22:34'),
          findsOneWidget);
      await _close(t);
    });

    _at(_night, 'apagado: exactamente como antes', (t) async {
      await almaDetalles.write(false);
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home([_watch('m')]), tv960);
      await _still(t);
      expect(_hello, findsNothing);
      expect(find.byType(AlmaVisible), findsNothing);
      expect(_stripText(t), contains('Quedan 34 min'));
      expect(_stripText(t), isNot(contains('Termina')));
      expect(find.bySemanticsLabel('$_title, Quedan 34 min'), findsOneWidget);
      await _close(t);
    });

    _at(_night, 'sin nada a medias no hay saludo', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home(const []), tv960);
      await _still(t);
      expect(_hello, findsNothing);
      expect(find.byType(AlmaVisible), findsNothing);
      expect(find.textContaining('Buenas noches'), findsNothing);
      await _close(t);
    });

    _at(_night, 'categoría con candado (sin PIN: la tarjeta se ve): el saludo '
        'no la nombra', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await UserPreferences.setLockedCategories(['c']);
      await pumpAt(t, _home([_watch('m')]), tv960);
      await _still(t);
      expect(_helloText(t),
          'Buenas noches. Antes de las 23:00 te da tiempo a acabar tu película');
      await _close(t);
    });

    _at(_night, 'título que ya no está en el catálogo: no se nombra',
        (t) async {
      await pumpAt(t, _home([_watch('m')]), tv960);
      await _still(t);
      expect(_helloText(t), endsWith('acabar tu película'));
      await _close(t);
    });

    _at(_night, 'incógnito en marcha: sin saludo', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      PlayerState.incognito.value = true;
      await pumpAt(t, _home([_watch('m')]), tv960);
      await _still(t);
      expect(_hello, findsNothing);
      expect(find.textContaining('Buenas noches'), findsNothing);
      await _close(t);
    });

    _at(_night, '12 h: la hora sale como en el aparato', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home([_watch('m')], h24: false), tv960,
          locale: const Locale('en'));
      await _still(t);
      expect(_stripText(t), contains('10:34 PM'));
      expect(_helloText(t), contains('Before 11:00 PM'));
      await _close(t);
    });

    _at(_night, 'al mover el foco la franja da la hora de la otra tarjeta, y '
        'el foco no cambia por el saludo', (t) async {
      await harnessDb
          .insertVodStreams([_movie('m', _title), _movie('n', 'Otra')]);
      await pumpAt(
          t,
          _home([
            _watch('m'),
            _watch('n', title: 'Otra', seen: const Duration(minutes: 4)),
          ]),
          tv960);
      await _still(t);
      expect(focusedKey(), 'f:home:continue:m');
      await key(t, kRight);
      await _still(t);
      expect(focusedKey(), 'f:home:continue:n');
      expect(_stripText(t), contains('Queda 1 h · Termina a las 23:00'));
      // El saludo sigue hablando de la primera.
      expect(_helloText(t), contains(_title));
      await _close(t);
    });

    for (final l in AppLocalizations.supportedLocales) {
      _at(DateTime(2027, 1, 5, 23, 40), 'sin desbordes en $l, 12 h, título '
          'largo', (t) async {
        const long = 'Una película con un título larguísimo que no cabe en '
            'ninguna parte del televisor ni del teléfono';
        await harnessDb.insertVodStreams([_movie('m', long)]);
        await pumpAt(t, _home([_watch('m', title: long)], h24: false), tv960,
            locale: l);
        await _still(t);
        expect(_hello, findsOneWidget);
        expect(t.getSize(_hello).height, lessThan(27));
        expect(t.takeException(), isNull);
        await _close(t);
      });
    }
  });

  group('teléfono', () {
    _at(_night, 'el destacado dice cuándo acaba y saluda en una línea',
        tv: false, (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home([_watch('m')]), phone390);
      await _still(t);
      final hero = find.byKey(const ValueKey('home_hero'));
      expect(
          find.descendant(
              of: hero,
              matching: find.text('Quedan 34 min · Termina a las 22:34')),
          findsOneWidget);
      expect(_helloText(t),
          'Buenas noches. Antes de las 23:00 te da tiempo a acabar $_title');
      expect(t.takeException(), isNull);
      await _close(t);
    });

    _at(_night, 'apagado: como antes', tv: false, (t) async {
      await almaDetalles.write(false);
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home([_watch('m')]), phone390);
      await _still(t);
      expect(_hello, findsNothing);
      expect(find.byType(AlmaVisible), findsNothing);
      expect(find.textContaining('Termina'), findsNothing);
      expect(find.text('Quedan 34 min'), findsWidgets);
      await _close(t);
    });

    for (final l in AppLocalizations.supportedLocales) {
      _at(DateTime(2027, 1, 5, 23, 40), 'sin desbordes en $l, 12 h', tv: false,
          (t) async {
        const long = 'Una película con un título larguísimo que no cabe';
        await harnessDb.insertVodStreams([_movie('m', long)]);
        await pumpAt(t, _home([_watch('m', title: long)], h24: false), phone390,
            locale: l);
        await _still(t);
        expect(_hello, findsOneWidget);
        expect(t.takeException(), isNull);
        await _close(t);
      });
    }
  });
}
