import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/parental_service.dart';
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

Widget _home(List<WatchHistory> watching,
        {bool h24 = true, double scale = 1}) =>
    Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            alwaysUse24HourFormat: h24, textScaler: TextScaler.linear(scale)),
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
  // Como al arrancar la app: ya leídos, y encendidos de fábrica.
  AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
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

bool _cut(WidgetTester t) => t
    .renderObject<RenderParagraph>(
        find.descendant(of: _hello, matching: find.byType(RichText)))
    .didExceedMaxLines;

HomeHello _verdict(WatchHistory h,
        {String? category = 'c',
        HomeFilter? filter,
        bool locked = false,
        bool incognito = false}) =>
    HomeHello.of(
        h,
        category,
        AlmaPrivacy(filter ?? HomeFilter.debug(),
            appLocked: () => locked, incognito: () => incognito));

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(_prepare);
  tearDown(() async {
    debugOnRebuildDirtyWidget = null;
    PlayerState.incognito.value = false;
    AlmaSwitches.debugSet(AlmaSwitches.off);
    await tearDownHarness();
  });

  group('la frase (función pura)', () {
    setUp(() => AlmaSwitches.debugSet(const AlmaSwitches(detalles: true)));
    final h = _watch('m'); // quedan 34 min
    final two =
        _watch('m', seen: Duration.zero, total: const Duration(hours: 2));

    test('un saludo por franja horaria; sin azar y sin hora', () {
      String? at(int hour) => homeHello(
          _alma('es', DateTime(2027, 1, 5, hour)), h, null, _verdict(h));
      expect(at(9), 'Buenos días. Te da tiempo a acabar $_title');
      expect(at(7), startsWith('Buenos días. '));
      expect(at(11), startsWith('Buenos días. '));
      expect(at(12), startsWith('Buenas tardes. '));
      expect(at(19), startsWith('Buenas tardes. '));
      expect(at(20), startsWith('Buenas noches. '));
      expect(at(0), startsWith('Buenas noches. '));
      expect(at(22), at(22));
      // La hora exacta ya la da la franja: aquí no hay otra.
      expect(at(22), isNot(contains(RegExp(r'\d'))));
    });

    test('regla sobria: de noche si acaba antes de la 1:00, o quedando 45 min '
        'o menos; el resto del día calla', () {
      String? at(WatchHistory w, int hour, [int minute = 0]) => homeHello(
          _alma('es', DateTime(2027, 1, 5, hour, minute)), w, null,
          _verdict(w));
      // Dos horas por delante.
      expect(at(two, 10), isNull);
      expect(at(two, 19, 59), isNull);
      expect(at(two, 20), isNotNull); // acaba 22:00
      expect(at(two, 22, 59), isNotNull); // acaba 0:59
      expect(at(two, 23), isNull); // acaba 1:00: ya no da tiempo
      expect(at(two, 0, 10), isNull); // acaba 2:10
      // 50 minutos.
      final fifty =
          _watch('m', seen: Duration.zero, total: const Duration(minutes: 50));
      expect(at(fifty, 0, 5), isNotNull); // acaba 0:55
      expect(at(fifty, 0, 10), isNull); // acaba 1:00
      expect(at(fifty, 0, 31), isNull); // ya no es la franja
      expect(at(fifty, 15), isNull);
      // 45 o menos: de día y hasta las 0:30.
      final short =
          _watch('m', seen: Duration.zero, total: const Duration(minutes: 45));
      expect(at(short, 15), 'Buenas tardes. Te da tiempo a acabar $_title');
      // …pero solo de 7:00 a 0:30: de madrugada calla.
      expect(at(short, 7), isNotNull);
      expect(at(short, 0, 30), isNotNull);
      expect(at(short, 0, 31), isNull);
      expect(at(short, 3), isNull);
      expect(at(short, 6, 59), isNull);
      expect(
          at(_watch('m', seen: Duration.zero, total: const Duration(minutes: 46)),
              15),
          isNull);
    });

    test('12 h y 24 h en la hora de fin', () {
      expect(watchEnds(_alma('en', _night, h24: false), h), 'Ends at 10:34 PM');
      expect(watchEnds(_alma('en', _night), h), 'Ends at 22:34');
      expect(watchEnds(_alma('es', _night), h), 'Termina a las 22:34');
      expect(homeHello(_alma('en', _night, h24: false), h, null, _verdict(h)),
          'Good evening. You have time to finish $_title');
    });

    test('calla sin dato seguro: sin duración o ya acabado', () {
      String? of(WatchHistory w) =>
          homeHello(_alma('es', _night), w, null, _verdict(w));
      expect(of(_watch('m', total: null)), isNull);
      expect(of(_watch('m', total: Duration.zero)), isNull);
      expect(of(_watch('m', seen: const Duration(minutes: 64))), isNull);
      expect(of(h), isNotNull);
    });

    test('calla apagado, y mientras no se sabe de quién se puede hablar', () {
      final a = _alma('es', _night);
      expect(homeHello(a, h, null, null), isNull);
      AlmaSwitches.debugSet(AlmaSwitches.off);
      expect(homeHello(a, h, null, _verdict(h)), isNull);
      expect(watchEnds(a, h), isNull);
      AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
      expect(watchEnds(a, h), 'Termina a las 22:34');
      expect(watchEnds(a, _watch('m', total: null)), isNull);
    });

    test('el veredicto es de una fila: otra lista, otro tipo u otro id no '
        'valen', () {
      final a = _alma('es', _night);
      final p = AlmaPrivacy(HomeFilter.debug(),
          appLocked: () => false, incognito: () => false);
      expect(homeHello(a, h, null, HomeHello('p1', ContentType.vod, 'm', 'c', p)),
          isNotNull);
      expect(homeHello(a, h, null, HomeHello('p2', ContentType.vod, 'm', 'c', p)),
          isNull);
      expect(
          homeHello(
              a, h, null, HomeHello('p1', ContentType.series, 'm', 'c', p)),
          isNull);
      expect(homeHello(a, h, null, HomeHello('p1', ContentType.vod, 'n', 'c', p)),
          isNull);
    });

    test('app bloqueada o incógnito en marcha: nada', () {
      final a = _alma('es', _night);
      expect(homeHello(a, h, null, _verdict(h, locked: true)), isNull);
      expect(homeHello(a, h, null, _verdict(h, incognito: true)), isNull);
    });

    test('título protegido, de adultos, sin carátula o sin categoría: no se '
        'nombra; y en el teléfono, nunca', () {
      final a = _alma('es', _night);
      const sin = 'Buenas noches. Te da tiempo a acabar tu película';
      expect(
          homeHello(a, h, null,
              _verdict(h, filter: HomeFilter.debug(locked: {'c'}))),
          sin);
      expect(
          homeHello(a, h, null,
              _verdict(h, filter: HomeFilter.debug(hidden: {'c'}))),
          sin);
      expect(
          homeHello(a, h, null,
              _verdict(h, filter: HomeFilter.debug(adult: {'p1|vod|c'}))),
          sin);
      expect(homeHello(a, h, null, _verdict(h, category: null)), sin);
      final bare = _watch('m', image: null);
      expect(homeHello(a, bare, null, _verdict(bare)), sin);
      final adult = _watch('m', title: 'XXX Hardcore 3');
      expect(homeHello(a, adult, null, _verdict(adult)), sin);
      expect(homeHello(a, h, null, _verdict(h), named: false), sin);
    });

    test('de una serie se nombra la serie y se acaba el episodio', () {
      final a = _alma('es', _night);
      final e = _watch('e3', title: 'El faro', series: 's');
      expect(homeHello(a, e, const EpisodeLabel(1, 3, 'Faros'), _verdict(e)),
          'Buenas noches. Te da tiempo a acabar el episodio de Faros');
      // Sin saber la serie, el título suelto del episodio no se usa.
      expect(homeHello(a, e, null, _verdict(e)),
          'Buenas noches. Te da tiempo a acabar tu episodio');
      expect(
          homeHello(a, e, const EpisodeLabel(1, 3, 'Faros'),
              _verdict(e, filter: HomeFilter.debug(locked: {'c'}))),
          endsWith('acabar tu episodio'));
    });

    test('los 10 idiomas dan una frase entera, con y sin título', () {
      for (final l in AppLocalizations.supportedLocales) {
        final a = _alma(l.languageCode, _night);
        final con = homeHello(a, h, null, _verdict(h))!;
        final sin = homeHello(a, h, null, _verdict(h, category: null))!;
        expect(con, contains(_title), reason: '$l');
        expect(sin, isNot(contains(_title)), reason: '$l');
        expect(con, startsWith(a.loc.greeting_evening), reason: '$l');
        expect('$con$sin', isNot(contains('{')), reason: '$l');
      }
    });
  });

  test('con el PIN cerrado, lo protegido no llega a «Seguir viendo» (el '
      'saludo habla solo de lo que se ve)', () async {
    await harnessDb.insertVodStreams(
        [_movie('m', _title, category: 'z'), _movie('n', 'Libre')]);
    await UserPreferences.setLockedCategories(['z']);
    final rows = [_watch('m'), _watch('n', title: 'Libre')];
    // Sin PIN puesto se ve todo (y el saludo no lo nombra: prueba de TV).
    expect((await (await HomeFilter.load()).watched('p1', rows)).length, 2);
    await ParentalService.instance.setPin('1234');
    ParentalService.instance.relock();
    addTearDown(ParentalService.instance.relock);
    final shown = await (await HomeFilter.load()).watched('p1', rows);
    expect([for (final h in shown) h.streamId], ['n']);
  });

  group('TV', () {
    _at(_night, 'encendido: la franja del enfocado dice cuándo acaba, y el '
        'saludo, sin repetir hora, nombra lo que se puede nombrar', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home([_watch('m')]), tv960);
      await _still(t);
      expect(_stripText(t), contains('Quedan 34 min · Termina a las 22:34'));
      expect(_helloText(t), 'Buenas noches. Te da tiempo a acabar $_title');
      // Una línea entera dentro de la cabecera de la fila: no mueve nada.
      expect(t.getSize(_hello).height, lessThan(27));
      expect(_cut(t), isFalse);
      expect(find.byType(AlmaVisible), findsOneWidget);
      expect(t.takeException(), isNull);
      // Lo lee el lector con su tarjeta, no suelto.
      expect(
          find.bySemanticsLabel('$_title, Quedan 34 min, Termina a las 22:34'),
          findsOneWidget);
      await _close(t);
    });

    _at(_night, 'apagado: exactamente como antes', (t) async {
      AlmaSwitches.debugSet(AlmaSwitches.off);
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

    testWidgets('encender los detalles no repinta Inicio ni una vez más',
        (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      var builds = 0;
      Future<int> start(bool on) async {
        AlmaSwitches.debugSet(
            on ? const AlmaSwitches(detalles: true) : AlmaSwitches.off);
        builds = 0;
        debugOnRebuildDirtyWidget = (e, _) {
          if (e.widget is RedesignHome) builds++;
        };
        await withClock(Clock.fixed(_night), () async {
          await pumpAt(t, _home([_watch('m')]), tv960);
          await _still(t);
          expect(_hello, on ? findsOneWidget : findsNothing);
          // Volver de segundo plano tampoco.
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await _still(t);
        });
        debugOnRebuildDirtyWidget = null;
        final n = builds;
        await _close(t);
        return n;
      }

      final off = await start(false);
      final on = await start(true);
      expect(off, greaterThan(0));
      expect(on, off, reason: 'reconstrucciones de RedesignHome');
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

    _at(DateTime(2027, 1, 5, 15), 'a media tarde y con dos horas por delante: '
        'calla, y la franja sigue dando la hora', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(
          t,
          _home([
            _watch('m', seen: Duration.zero, total: const Duration(hours: 2)),
          ]),
          tv960);
      await _still(t);
      expect(_hello, findsNothing);
      expect(_stripText(t), contains('Quedan 2 h · Termina a las 17:00'));
      await _close(t);
    });

    _at(DateTime(2027, 1, 5, 3), 'de madrugada, aunque queden 34 min: sin '
        'saludo, y la franja sigue dando la hora', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home([_watch('m')]), tv960);
      await _still(t);
      expect(_hello, findsNothing);
      expect(_stripText(t), contains('Quedan 34 min · Termina a las 3:34'));
      await _close(t);
    });

    _at(_night, 'categoría con candado (sin PIN: la tarjeta se ve): el saludo '
        'no la nombra', (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await UserPreferences.setLockedCategories(['c']);
      await pumpAt(t, _home([_watch('m')]), tv960);
      await _still(t);
      expect(_helloText(t), 'Buenas noches. Te da tiempo a acabar tu película');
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
      expect(_stripText(t), contains('Ends at 10:34 PM'));
      expect(_helloText(t), 'Good evening. You have time to finish $_title');
      await _close(t);
    });

    testWidgets('Inicio quieto: al mover el foco con el reloj ya corrido, la '
        'hora de fin es la de ahora y el saludo calla si ya no da tiempo; el '
        'foco va por donde iba', (t) async {
      var now = _night;
      await withClock(Clock(() => now), () async {
        await harnessDb
            .insertVodStreams([_movie('m', _title), _movie('n', 'Otra')]);
        await pumpAt(
            t,
            _home([
              _watch('m',
                  seen: Duration.zero, total: const Duration(hours: 2)),
              _watch('n', title: 'Otra', seen: const Duration(minutes: 4)),
            ]),
            tv960);
        await _still(t);
        expect(focusedKey(), 'f:home:continue:m');
        expect(_helloText(t), contains(_title)); // acaba a las 0:00
        expect(_stripText(t), contains('Termina mañana a las 0:00'));

        now = DateTime(2027, 1, 5, 23, 30); // ahora acabaría a la 1:30
        await key(t, kRight);
        await _still(t);
        expect(focusedKey(), 'f:home:continue:n');
        expect(_stripText(t), contains('Queda 1 h · Termina mañana a las 0:30'));
        expect(_hello, findsNothing);
        expect(find.byType(AlmaVisible), findsNothing);

        await key(t, kLeft);
        await _still(t);
        expect(focusedKey(), 'f:home:continue:m');
        expect(_stripText(t), contains('Termina mañana a la 1:30'));
        expect(t.takeException(), isNull);
      });
      await _close(t);
    });

    for (final l in AppLocalizations.supportedLocales) {
      _at(_night, 'cabe entero en $l; con un título larguísimo, una línea y '
          'sin desbordes', (t) async {
        await harnessDb.insertVodStreams([_movie('m', _title)]);
        await pumpAt(t, _home([_watch('m')], h24: false), tv960, locale: l);
        await _still(t);
        expect(_helloText(t), contains(_title));
        expect(_cut(t), isFalse);
        expect(t.takeException(), isNull);
        await _close(t);

        const long = 'Una película con un título larguísimo que no cabe en '
            'ninguna parte del televisor ni del teléfono por más que se '
            'estire la pantalla de lado a lado';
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
    _at(_night, 'el destacado dice cuándo acaba y saluda sin título (va '
        'debajo)', tv: false, (t) async {
      await harnessDb.insertVodStreams([_movie('m', _title)]);
      await pumpAt(t, _home([_watch('m')]), phone390);
      await _still(t);
      final hero = find.byKey(const ValueKey('home_hero'));
      expect(
          find.descendant(
              of: hero,
              matching: find.text('Quedan 34 min · Termina a las 22:34')),
          findsOneWidget);
      expect(_helloText(t), 'Buenas noches. Te da tiempo a acabar tu película');
      expect(_cut(t), isFalse);
      expect(find.descendant(of: hero, matching: find.text(_title)),
          findsOneWidget);
      expect(t.takeException(), isNull);
      await _close(t);
    });

    _at(_night, 'apagado: como antes', tv: false, (t) async {
      AlmaSwitches.debugSet(AlmaSwitches.off);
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
      for (final series in [false, true]) {
        _at(DateTime(2027, 1, 5, 15), 'el saludo se lee entero en $l, 12 h y '
            'letra grande (${series ? 'episodio' : 'película'})', tv: false,
            (t) async {
          const long = 'Una película con un título larguísimo que no cabe';
          await harnessDb.insertVodStreams([_movie('m', long)]);
          await pumpAt(
              t,
              _home([_watch('m', title: long, series: series ? 's' : null)],
                  h24: false, scale: 1.15),
              phone390,
              locale: l);
          await _still(t);
          expect(_hello, findsOneWidget);
          expect(_cut(t), isFalse, reason: _helloText(t));
          expect(t.takeException(), isNull);
          await _close(t);

          // A ×1,3 el carril de «Seguir viendo» del teléfono ya desborda 3 px
          // sin estos detalles (con ellos apagados también): aquí solo se
          // mira que el saludo siga entero.
          await pumpAt(
              t,
              _home([_watch('m', title: long, series: series ? 's' : null)],
                  h24: false, scale: 1.3),
              phone390,
              locale: l);
          await _still(t);
          t.takeException();
          expect(_cut(t), isFalse, reason: _helloText(t));
          await _close(t);
        });
      }
    }
  });
}
