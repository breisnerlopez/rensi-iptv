// «Tu año»: se recorre con el mando, respeta los interruptores y el bloqueo,
// no se corta en ningún idioma y al cerrarla no queda nada.
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/screens/alma/tu_anio_screen.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../alma/alma2_harness.dart';
import '../../alma/cero_impacto.dart';

AlmaVisto _peli(String titulo, DateTime at, {int min = 100}) => AlmaVisto(
      key: 'p|$titulo',
      title: titulo,
      at: at,
      watched: Duration(minutes: min),
      finishedAt: at,
      genres: const ['Drama'],
    );

AlmaVisto _ep(String serie, DateTime at) => AlmaVisto(
      key: 's|$serie',
      title: serie,
      at: at,
      serie: true,
      watched: const Duration(minutes: 40),
      finishedAt: at,
      genres: const ['Intriga'],
    );

final _filas = [
  _peli('Una película con un título bastante largo para una fila',
      DateTime(2026, 1, 10, 22)),
  _peli('Beta', DateTime(2026, 3, 14, 3, 12), min: 90),
  for (var i = 0; i < 4; i++) _ep('Gama', DateTime(2026, 3, 15, 16 + i)),
  _ep('Gama', DateTime(2026, 3, 16, 20)),
  _peli('Épsilon', DateTime(2026, 12, 31, 23, 30), min: 120),
  _peli('Vieja', DateTime(2025, 1, 2, 21), min: 80),
  // Con esta son diez terminados: el mínimo para que haya resumen.
  _peli('Otra vieja', DateTime(2025, 1, 20, 21), min: 80),
];

final _ahora = DateTime(2027, 1, 2, 21);

const _todo = AlmaSwitches(detalles: true, sorpresas: true, juegos: true);

Widget _pantalla({List<AlmaVisto>? filas, void Function()? alCargar}) =>
    TuAnioScreen(
      load: (now, sorpresas) async {
        alCargar?.call();
        return AlmaAnioDatos.preparar(filas ?? _filas, now,
            sorpresas: sorpresas);
      },
      now: () => _ahora,
    );

Finder _periodo(int year, [int month = 0]) =>
    find.byKey(ValueKey('f:anio:$year:$month'));

void main() {
  setUp(() {
    AlmaSwitches.debugSet(_todo);
    AppLock.set(false);
  });
  tearDown(() {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    AppLock.set(false);
  });

  testWidgets('TV: empieza en el año más reciente, con su resumen',
      (tester) async {
    await montar(tester, _pantalla());
    final loc = textos(tester);
    expect(find.text(loc.anio_title), findsOneWidget);
    expect(focoEn(tester, _periodo(2026)), isTrue);
    // Cifras del año.
    expect(find.text(loc.anio_figures.toUpperCase()), findsOneWidget);
    expect(
        find.descendant(
            of: find.widgetWithText(RensiListRow, loc.movies),
            matching: find.text('3')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.widgetWithText(RensiListRow, loc.anio_episodes),
            matching: find.text('5')),
        findsOneWidget);
    // 100 + 90 + 5×40 + 120 min = 8 h 30 min, con su rótulo al lado.
    expect(
        find.descendant(
            of: find.widgetWithText(RensiListRow, loc.anio_time),
            matching: find.text('8 h 30 min')),
        findsOneWidget);
    // Lo que las cifras no saben va con ellas; y las barras dicen qué son.
    expect(find.text(loc.anio_note), findsOneWidget);
    expect(find.text(loc.anio_months), findsOneWidget);
    expect(find.text('Gama'), findsWidgets);
    // Pasada la placa del foco, nada se anima ni queda esperando.
    await tester.pumpAndSettle();
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: al pasar por un periodo, el resumen lo acompaña',
      (tester) async {
    await montar(tester, _pantalla());
    final loc = textos(tester);
    final fechas = MaterialLocalizations.of(
        tester.element(find.byType(TuAnioScreen)));
    await pulsar(tester, abajo);
    expect(focoEn(tester, _periodo(2026, 12)), isTrue);
    // Diciembre: una sola película.
    expect(
        find.descendant(
            of: find.widgetWithText(RensiListRow, loc.movies),
            matching: find.text('1')),
        findsOneWidget);
    expect(find.text(loc.anio_episodes), findsNothing);
    expect(find.text(fechas.formatMonthYear(DateTime(2026, 12))),
        findsNWidgets(2), reason: 'la fila del periodo y la cabecera');
    await pulsar(tester, abajo);
    expect(focoEn(tester, _periodo(2026, 3)), isTrue);
    await tester.scrollUntilVisible(find.text(loc.anio_marathon), 120,
        scrollable: find.byType(Scrollable).last);
    expect(find.text('Gama · ${fechas.formatShortMonthDay(DateTime(2026, 3, 15))}'),
        findsOneWidget);
    await pulsar(tester, arriba, veces: 2);
    expect(focoEn(tester, _periodo(2026)), isTrue);
    expect(find.text('8 h 30 min'), findsOneWidget);
  });

  testWidgets('TV: DERECHA entra en el resumen, se recorre hasta el final y '
      'IZQUIERDA vuelve; el foco nunca se pierde', (tester) async {
    await montar(tester, _pantalla());
    final loc = textos(tester);
    await pulsar(tester, derecha);
    expectConFoco();
    expect(focoEn(tester, _periodo(2026)), isFalse);
    expect(focoEn(tester, find.widgetWithText(RensiListRow, loc.movies)),
        isTrue);
    // Con la primera cifra enfocada, la nota que la acompaña está a la vista.
    expect(tester.getRect(find.text(loc.anio_note)).top, greaterThanOrEqualTo(0));
    // Hasta la última fila: la lista se desplaza con el foco.
    for (var i = 0; i < 30; i++) {
      await pulsar(tester, abajo);
      expectConFoco();
    }
    expect(focoEn(tester, find.widgetWithText(RensiListRow, loc.sor_owl)),
        isTrue,
        reason: 'la última parada es la última sorpresa');
    expect(tester.getRect(find.text(loc.sor_owl)).bottom, lessThan(540));
    await pulsar(tester, izquierda);
    expectConFoco();
    expect(
        focoEn(tester, find.byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('f:anio:'))),
        isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('las sorpresas: lo más antiguo del historial y la última sesión '
      'de búhos', (tester) async {
    await montar(tester, _pantalla());
    final loc = textos(tester);
    await tester.scrollUntilVisible(find.text(loc.sor_owl), 200,
        scrollable: find.byType(Scrollable).last);
    expect(find.text(loc.sor_first), findsOneWidget);
    expect(find.textContaining('Vieja · '), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Beta · .* · 3:12$')), findsOneWidget);
    expect(find.byType(AlmaVisible), findsOneWidget);
  });

  testWidgets('con «Sorpresas escondidas» apagado, ni una', (tester) async {
    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
    await montar(tester, _pantalla());
    final loc = textos(tester);
    await tester.scrollUntilVisible(find.textContaining(loc.anio_local), 200,
        scrollable: find.byType(Scrollable).last);
    expect(find.text(loc.sor_title.toUpperCase()), findsNothing);
    expect(find.text(loc.sor_owl), findsNothing);
    expect(find.byType(AlmaVisible), findsNothing);
  });

  testWidgets('con los detalles apagados no se lee el historial ni se enseña '
      'nada', (tester) async {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    var cargas = 0;
    await montar(tester, _pantalla(alCargar: () => cargas++));
    final loc = textos(tester);
    expect(cargas, 0);
    expect(find.text(loc.anio_empty_title), findsOneWidget);
    expect(find.text('Gama'), findsNothing);
    await tester.pumpAndSettle();
    expectAlmaApagada(tester);
  });

  testWidgets('si la app se cierra con PIN con esto abierto, calla',
      (tester) async {
    await montar(tester, _pantalla());
    expect(find.text('Gama'), findsWidgets);
    AppLock.set(true);
    await pulsar(tester, abajo);
    expect(find.text('Gama'), findsNothing);
    expect(find.text(textos(tester).anio_empty_title), findsOneWidget);
  });

  testWidgets('sin historial: lo dice, con «Cerrar» enfocado, y OK sale',
      (tester) async {
    await montar(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => _pantalla(filas: const []))),
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await pulsar(tester, ok);
    await tester.pumpAndSettle();
    final loc = AppLocalizations.of(
        tester.element(find.byType(TuAnioScreen)))!;
    expect(find.text(loc.anio_empty_title), findsOneWidget);
    expect(
        find.text('${loc.anio_empty('10')} ${loc.anio_private}'), findsOneWidget);
    expectConFoco();
    await pulsar(tester, ok);
    await tester.pumpAndSettle();
    expect(find.byType(TuAnioScreen), findsNothing);
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
  });

  testWidgets('todo se calcula UNA vez, al abrir: moverse por los periodos no '
      'vuelve a leer ni a calcular', (tester) async {
    AlmaSwitches.debugSet(_todo);
    var cargas = 0;
    AlmaAnioDatos? datos;
    await montar(
      tester,
      TuAnioScreen(
        load: (now, sorpresas) async {
          cargas++;
          return datos = AlmaAnioDatos.preparar(_filas, now,
              sorpresas: sorpresas);
        },
        now: () => _ahora,
      ),
    );
    for (var i = 0; i < 4; i++) {
      await pulsar(tester, abajo);
    }
    for (var i = 0; i < 4; i++) {
      await pulsar(tester, arriba);
    }
    expect(cargas, 1);
    // Lo que se enseña es lo que se guardó al cargar, no otro cálculo.
    expect(datos!.resumen(2026)!.movies, 3);
    expect(datos!.resumen(2026, 3)!.episodes, 5);
    expect(datos!.resumen(2024), isNull);
    expect(datos!.sorpresas.first!.row.title, 'Vieja');
    expect(datos!.sorpresas.milestone, 0);
    expect(
        AlmaAnioDatos.preparar(_filas, _ahora, sorpresas: false)
            .sorpresas
            .first,
        isNull);
  });

  testWidgets('con menos de diez terminados no hay cifras: «Aún es pronto», '
      'con «Cerrar» enfocado', (tester) async {
    await montar(tester, _pantalla(filas: _filas.take(9).toList()));
    final loc = textos(tester);
    expect(find.text(loc.anio_empty_title), findsOneWidget);
    expect(
        find.text('${loc.anio_empty('10')} ${loc.anio_private}'), findsOneWidget);
    expect(find.text(loc.anio_figures.toUpperCase()), findsNothing);
    expect(find.byType(RensiListRow), findsNothing);
    expect(focoEn(tester, find.widgetWithText(RensiButton, loc.dis_close)),
        isTrue);
    expect(AlmaAnioDatos.minimo, 10);
    expect(
        AlmaAnioDatos.preparar(_filas.take(9).toList(), _ahora, sorpresas: true)
            .periods,
        isEmpty);
    expect(
        AlmaAnioDatos.preparar(_filas, _ahora, sorpresas: true).periods,
        isNotEmpty);
  });

  group('con PIN', () {
    late BuildContext puerta;
    Future<void> montarPuerta(WidgetTester tester) => montar(
        tester,
        Builder(builder: (c) {
          puerta = c;
          return const Scaffold();
        }));

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });
    tearDown(() async {
      FlutterSecureStorage.setMockInitialValues({});
      ParentalService.instance.relock();
    });

    testWidgets('sin PIN configurado, «Tu año» se abre sin preguntar',
        (tester) async {
      await montarPuerta(tester);
      abrirTuAnio(puerta);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump();
      expect(find.byType(RensiModalFocus), findsNothing);
      expect(find.byType(TuAnioScreen), findsOneWidget);
    });

    testWidgets('con PIN, lo pide antes de abrir; sin darlo no se abre ni se '
        'lee nada', (tester) async {
      await tester.runAsync(() => ParentalService.instance.setPin('1234'));
      ParentalService.instance.relock();
      await montarPuerta(tester);
      final abierta = abrirTuAnio(puerta);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.byType(RensiModalFocus), findsOneWidget);
      expect(find.byType(TuAnioScreen), findsNothing);
      Navigator.of(tester.element(find.byType(RensiModalFocus))).pop();
      await tester.pumpAndSettle();
      await abierta;
      expect(find.byType(TuAnioScreen), findsNothing);
    });

    testWidgets('con el PIN recién dado (gracia) entra, como el resto de la '
        'app', (tester) async {
      // `setPin` deja la sesión desbloqueada.
      await tester.runAsync(() => ParentalService.instance.setPin('1234'));
      expect(ParentalService.instance.isUnlocked, isTrue);
      await montarPuerta(tester);
      abrirTuAnio(puerta);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.pump();
      expect(find.byType(RensiModalFocus), findsNothing);
      expect(find.byType(TuAnioScreen), findsOneWidget);
    });
  });

  group('al volver de segundo plano', () {
    late BuildContext puerta;
    Future<void> abrir(WidgetTester tester) async {
      await montar(
          tester,
          Builder(builder: (c) {
            puerta = c;
            return const Scaffold();
          }));
      Navigator.of(puerta).push<void>(
          MaterialPageRoute(builder: (_) => _pantalla()));
      await tester.pumpAndSettle();
      expect(find.byType(TuAnioScreen), findsOneWidget);
    }

    Future<void> irYVolver(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });
    tearDown(() {
      FlutterSecureStorage.setMockInitialValues({});
      ParentalService.instance.relock();
    });

    testWidgets('con la gracia del PIN vencida, «Tu año» se cierra',
        (tester) async {
      await tester.runAsync(() => ParentalService.instance.setPin('1234'));
      await abrir(tester);
      await irYVolver(tester);
      expect(find.byType(TuAnioScreen), findsOneWidget,
          reason: 'dentro de la gracia sigue abierta');
      ParentalService.instance.relock(); // la gracia vence
      await irYVolver(tester);
      expect(find.byType(TuAnioScreen), findsNothing);
      expect(find.text('Gama'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sin PIN configurado, sigue abierta', (tester) async {
      await abrir(tester);
      await irYVolver(tester);
      expect(find.byType(TuAnioScreen), findsOneWidget);
    });
  });

  testWidgets('si leer el historial falla, no rompe: lo trata como vacío',
      (tester) async {
    await montar(tester,
        TuAnioScreen(load: (_, __) async => throw StateError('base cerrada')));
    expect(find.text(textos(tester).anio_empty_title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('móvil: los periodos son una tira; tocar uno cambia el resumen',
      (tester) async {
    await montar(tester, _pantalla(), size: movil);
    final loc = textos(tester);
    expect(find.widgetWithText(AppBar, loc.anio_title), findsOneWidget);
    expect(find.text('8 h 30 min'), findsOneWidget);
    await tester.tap(_periodo(2026, 12));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.widgetWithText(RensiListRow, loc.movies),
            matching: find.text('1')),
        findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining(loc.anio_note), 300,
        scrollable: find.byType(Scrollable).last);
    expect(tester.takeException(), isNull);
  });

  testWidgets('10 idiomas, TV y móvil, letra normal y grande: nada se corta '
      'ni se desborda', (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      for (final (size, letra) in [(tv, 1.0), (tv, 1.3), (movil, 1.0), (movil, 1.3)]) {
        final caso = '${locale.languageCode} $size ×$letra';
        await montar(tester, _pantalla(), size: size, locale: locale, letra: letra);
        final loc = textos(tester);
        final rotulos = {
          loc.anio_title, loc.anio_figures.toUpperCase(), loc.anio_time,
          loc.anio_top.toUpperCase(), loc.anio_months, loc.anio_note,
          loc.anio_moments.toUpperCase(), loc.anio_last,
          loc.anio_marathon, loc.anio_best_month,
          '${loc.anio_local} ${loc.anio_private}',
          loc.sor_title.toUpperCase(), loc.sor_first,
          loc.sor_owl, loc.movies, loc.anio_episodes, loc.series_plural,
        };
        final lista = find.byType(Scrollable).last;
        var vistos = <String>{};
        for (var i = 0; i < 12; i++) {
          expect(tester.takeException(), isNull, reason: caso);
          expect(cortados(tester, rotulos), isEmpty, reason: caso);
          for (final r in rotulos) {
            if (find.text(r).evaluate().isNotEmpty) vistos.add(r);
          }
          await tester.drag(lista, const Offset(0, -220));
          await tester.pump();
        }
        expect(vistos, containsAll(rotulos), reason: caso);
        if (locale.languageCode == 'ar') {
          expect(Directionality.of(tester.element(find.byType(TuAnioScreen))),
              TextDirection.rtl);
        }
      }
    }
  });

  testWidgets('al cerrarla no queda nada: ni motores ni detalles',
      (tester) async {
    await montar(tester, _pantalla());
    await montar(tester, const Scaffold(body: Text('fuera')));
    await tester.pumpAndSettle();
    expect(find.byType(TuAnioScreen), findsNothing);
    expectAlmaApagada(tester);
  });
}
