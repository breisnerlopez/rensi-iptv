// «Sin destripes», la pantalla: se juega con cruceta y OK, ATRÁS pausa y sale,
// la marca se guarda en el aparato, parado no pinta y al salir no queda nada.
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/juegos/acomodador/juego_acomodador.dart';
import 'package:rensi_iptv/alma/juegos/acomodador/motor.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../alma2_harness.dart';
import '../cero_impacto.dart';

const _semilla = 1;

Widget _juego({List<String> titulos = const ['Uno', 'Dos']}) =>
    JuegoAcomodador(semilla: _semilla, titulos: () async => titulos);

/// Una pantalla con un botón que abre el juego, como hará la sala.
Widget _conPuerta() => Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => _juego())),
            child: const Text('puerta'),
          ),
        ),
      ),
    );

/// Pasan [segundos] de partida, fotograma a fotograma.
Future<void> _corre(WidgetTester tester, double segundos) async {
  final n = (segundos * 60).round();
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(microseconds: 16667));
  }
}

bool get _pintando => SchedulerBinding.instance.transientCallbackCount > 0;

Finder _dice(String etiqueta) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == etiqueta);

AppLocalizations _loc(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(JuegoAcomodador)))!;

/// La primera salida abierta desde la casilla de salida, como tecla.
(Rumbo, dynamic) _salida() {
  final r = Motor(semilla: _semilla).lab.salidas(9, 5).first;
  return (
    r,
    switch (r) {
      Rumbo.arriba => arriba,
      Rumbo.abajo => abajo,
      Rumbo.izquierda => izquierda,
      Rumbo.derecha => derecha,
    }
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('portada: nombre, reglas, «Jugar» enfocado y nada pintándose',
      (tester) async {
    await montar(tester, _juego());
    final loc = _loc(tester);
    expect(find.text(loc.jue_name), findsOneWidget);
    expect(find.text(loc.jue_tagline), findsOneWidget);
    expect(find.text(loc.jue_rules), findsOneWidget);
    expect(find.text(loc.jue_rules_touch), findsNothing);
    expect(focoEn(tester, find.widgetWithText(RensiButton, loc.jue_play)),
        isTrue);
    expect(find.textContaining(loc.jue_best), findsNothing,
        reason: 'sin marca guardada no se enseña');
    await tester.pumpAndSettle(); // la placa del foco
    expect(_pintando, isFalse);
    // Ni imágenes ni nada que cargar.
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('OK empieza; la cruceta mueve el acomodador y suma puntos',
      (tester) async {
    await montar(tester, _juego());
    final loc = _loc(tester);
    await pulsar(tester, ok);
    expect(find.text('${loc.jue_level('1')} · Uno'), findsOneWidget);
    expect(_dice('${loc.jue_score}: 0, ×1'), findsOneWidget);
    expect(_dice('${loc.jue_signal}: 3'), findsOneWidget);
    expect(_dice('${loc.jue_buffers}: 1'), findsOneWidget);
    expect(_pintando, isTrue);

    final (_, tecla) = _salida();
    await tester.sendKeyEvent(tecla);
    await _corre(tester, 0.3);
    expect(_dice('${loc.jue_score}: 1, ×1'), findsOneWidget);
    expectConFoco();
    expect(tester.takeException(), isNull);
  });

  testWidgets('OK jugando gasta un silencio', (tester) async {
    await montar(tester, _juego());
    final loc = _loc(tester);
    await pulsar(tester, ok);
    await _corre(tester, 0.1);
    await tester.sendKeyEvent(ok);
    await _corre(tester, 0.1);
    expect(_dice('${loc.jue_buffers}: 0'), findsOneWidget);
    // Sin silencios, OK no hace nada (ni rompe).
    await tester.sendKeyEvent(ok);
    await _corre(tester, 0.1);
    expect(_dice('${loc.jue_buffers}: 0'), findsOneWidget);
  });

  testWidgets('ATRÁS jugando pausa (y deja de pintar); «Seguir» continúa',
      (tester) async {
    await montar(tester, _conPuerta());
    await pulsar(tester, ok);
    await tester.pumpAndSettle();
    await pulsar(tester, ok); // Jugar
    final loc = _loc(tester);
    await _corre(tester, 0.2);
    expect(_pintando, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    expect(find.byType(JuegoAcomodador), findsOneWidget,
        reason: 'ATRÁS jugando no saca del juego');
    expect(find.text(loc.jue_paused), findsOneWidget);
    await tester.pumpAndSettle(); // la placa del foco del botón
    expect(_pintando, isFalse, reason: 'en pausa no se pinta nada');
    expect(
        focoEn(tester, find.widgetWithText(RensiButton, loc.dia_continue)),
        isTrue);
    // En pausa la cruceta ya no mueve el acomodador: recorre los botones.
    await pulsar(tester, derecha);
    expectConFoco();
    await pulsar(tester, izquierda);

    await pulsar(tester, ok); // Seguir
    expect(find.text(loc.jue_paused), findsNothing);
    expect(_pintando, isTrue);
    final (_, tecla) = _salida();
    await tester.sendKeyEvent(tecla);
    await _corre(tester, 0.3);
    expect(_dice('${loc.jue_score}: 1, ×1'), findsOneWidget);
  });

  testWidgets('ATRÁS en pausa sale; no queda nada y el foco vuelve a la puerta',
      (tester) async {
    await montar(tester, _conPuerta());
    await pulsar(tester, ok);
    await tester.pumpAndSettle();
    await pulsar(tester, ok);
    await _corre(tester, 0.2);
    await tester.binding.handlePopRoute(); // pausa
    await tester.pump();
    await tester.binding.handlePopRoute(); // salir
    await tester.pumpAndSettle();
    expect(find.byType(JuegoAcomodador), findsNothing);
    expectSinJuegos(tester);
    expect(_pintando, isFalse);
    expect(focoEn(tester, find.widgetWithText(TextButton, 'puerta')), isTrue);
  });

  testWidgets('ATRÁS en la portada sale sin más', (tester) async {
    await montar(tester, _conPuerta());
    await pulsar(tester, ok);
    await tester.pumpAndSettle();
    expect(find.byType(JuegoAcomodador), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(JuegoAcomodador), findsNothing);
    expectSinJuegos(tester);
  });

  testWidgets('sin pilas: fin, marca guardada en el aparato y «Jugar» otra vez',
      (tester) async {
    await montar(tester, _juego());
    final loc = _loc(tester);
    await pulsar(tester, ok);
    final (_, tecla) = _salida();
    await tester.sendKeyEvent(tecla);
    // Después, quieto: los destripes acaban llegando tres veces.
    for (var i = 0; i < 400 && find.text(loc.jue_over).evaluate().isEmpty; i++) {
      await _corre(tester, 0.5);
    }
    expect(find.text(loc.jue_over), findsOneWidget);
    await tester.pumpAndSettle();
    expect(_pintando, isFalse, reason: 'acabada la partida no se pinta');
    expect(find.textContaining('${loc.jue_best}: '), findsOneWidget);
    expect(
        focoEn(tester, find.widgetWithText(RensiButton, loc.jue_play)), isTrue);
    late int guardada;
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      guardada = await almaAcomodadorRecord.read();
    });
    expect(guardada, greaterThanOrEqualTo(1));
    expect(find.text('${loc.jue_score}: $guardada'), findsOneWidget);

    await pulsar(tester, ok); // Otra vez
    expect(find.text(loc.jue_over), findsNothing);
    expect(_dice('${loc.jue_score}: 0, ×1'), findsOneWidget);
    expect(_dice('${loc.jue_signal}: 3'), findsOneWidget);
    expect(_pintando, isTrue);
  });

  testWidgets('la mejor marca guardada sale en la portada', (tester) async {
    SharedPreferences.setMockInitialValues({'alma_acomodador_record': 1230});
    await tester.runAsync(() async {
      await almaAcomodadorRecord.read();
    });
    await montar(tester, _juego());
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    final loc = _loc(tester);
    expect(find.text('${loc.jue_best}: 1230'), findsOneWidget);
  });

  testWidgets('sin títulos (o si falla al leerlos), palabras propias',
      (tester) async {
    await montar(
        tester,
        JuegoAcomodador(
            semilla: _semilla,
            titulos: () async => throw StateError('sin base')));
    await pulsar(tester, ok);
    final loc = _loc(tester);
    expect(find.text('${loc.jue_level('1')} · ${Motor.neutros.first}'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('si la app se va al fondo, la partida se pausa sola',
      (tester) async {
    await montar(tester, _juego());
    await pulsar(tester, ok);
    await _corre(tester, 0.1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    await tester.pump();
    expect(find.text(_loc(tester).jue_paused), findsOneWidget);
    await tester.pumpAndSettle();
    expect(_pintando, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text(_loc(tester).jue_paused), findsOneWidget,
        reason: 'no se reanuda sola');
  });

  testWidgets('al tacto: deslizar mueve, tocar gasta un silencio y hay botón de '
      'pausa', (tester) async {
    await montar(tester, _juego(), size: movilApaisado);
    final loc = _loc(tester);
    expect(find.text(loc.jue_rules_touch), findsOneWidget);
    await tester.ensureVisible(find.widgetWithText(RensiButton, loc.jue_play));
    await tester.tap(find.widgetWithText(RensiButton, loc.jue_play));
    await tester.pump();
    await tester.pump();
    final (rumbo, _) = _salida();
    final tablero = find.byType(CustomPaint).last;
    await tester.drag(
        tablero, Offset(rumbo.dx * 60.0, rumbo.dy * 60.0),
        warnIfMissed: false);
    await _corre(tester, 0.3);
    expect(_dice('${loc.jue_score}: 1, ×1'), findsOneWidget);
    await tester.tap(tablero, warnIfMissed: false);
    await _corre(tester, 0.1);
    expect(_dice('${loc.jue_buffers}: 0'), findsOneWidget);
    await tester.tap(find.byIcon(RensiIcons.pause));
    await tester.pump();
    await tester.pump();
    expect(find.text(loc.jue_paused), findsOneWidget);
    await tester.pumpAndSettle();
    expect(_pintando, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('en la TV no hay botón de pausa: es ATRÁS', (tester) async {
    await montar(tester, _juego());
    await pulsar(tester, ok);
    expect(find.byIcon(RensiIcons.pause), findsNothing);
  });

  testWidgets('el tablero cabe entero: TV, móvil de pie y apaisado',
      (tester) async {
    for (final size in [tv, movil, movilApaisado, const Size(1280, 720)]) {
      await montar(tester, _juego(), size: size);
      final jugar = find.widgetWithText(RensiButton, _loc(tester).jue_play);
      await tester.ensureVisible(jugar);
      await tester.tap(jugar);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$size');
      final pistas = tester.getRect(find.byType(CustomPaint).last);
      expect(pistas.width / pistas.height, closeTo(19 / 11, 0.01),
          reason: '$size: casillas cuadradas');
      expect(pistas.left, greaterThanOrEqualTo(0));
      expect(pistas.right, lessThanOrEqualTo(size.width));
      expect(pistas.bottom, lessThanOrEqualTo(size.height));
      if (size == tv) {
        expect(pistas.width / 19, greaterThanOrEqualTo(36),
            reason: 'casillas que se ven a tres metros');
      }
    }
  });

  testWidgets('10 idiomas: portada, pausa y marcador no se cortan ni se '
      'desbordan', (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      for (final (size, letra) in [
        (tv, 1.0),
        (tv, 1.3),
        (movil, 1.3),
        (movilApaisado, 1.0),
      ]) {
        final caso = '${locale.languageCode} $size ×$letra';
        await montar(tester, _juego(), size: size, locale: locale, letra: letra);
        final loc = _loc(tester);
        final rotulos = [
          loc.jue_name, loc.jue_tagline, loc.jue_rules, loc.jue_rules_touch,
          loc.jue_play, loc.exit_confirm_action, loc.jue_paused,
          loc.dia_continue, '${loc.jue_score}: 0',
        ];
        expect(tester.takeException(), isNull, reason: caso);
        expect(cortados(tester, rotulos), isEmpty, reason: caso);
        // «Jugar» está a la vista (con letra grande la portada se desplaza
        // hasta él: tiene el foco) y empieza la partida.
        final jugar = find.widgetWithText(RensiButton, loc.jue_play);
        await tester.pumpAndSettle();
        if (size != tv) {
          await tester.ensureVisible(jugar);
          await tester.pumpAndSettle();
        }
        final caja = tester.getRect(jugar);
        expect(caja.top >= 0 && caja.bottom <= size.height, isTrue,
            reason: '$caso: «Jugar» fuera de la pantalla ($caja)');
        if (size == tv) {
          expect(focoEn(tester, jugar), isTrue, reason: caso);
          await pulsar(tester, ok);
        } else {
          await tester.tap(jugar);
        }
        await tester.pump();
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump();
        expect(find.text(loc.jue_paused), findsOneWidget, reason: caso);
        expect(tester.takeException(), isNull, reason: caso);
        expect(cortados(tester, rotulos), isEmpty, reason: caso);
      }
    }
  });

  testWidgets('al quitarlo del árbol suelta todo', (tester) async {
    await montar(tester, _juego());
    await pulsar(tester, ok);
    await _corre(tester, 0.2);
    expect(_pintando, isTrue);
    await montar(tester, const Scaffold(body: Text('fuera')));
    await tester.pumpAndSettle();
    expectSinJuegos(tester);
    expect(_pintando, isFalse);
  });
}
