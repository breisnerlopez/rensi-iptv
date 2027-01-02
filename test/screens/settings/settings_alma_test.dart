// Ajustes de verdad, en la TV y solo con el mando: a «Tu año» se llega por
// Apariencia; al juego, con OK cinco veces sobre la versión. Al volver, el
// foco está donde estaba. Apagado, la versión es una fila de información.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/alma/juegos/acomodador/juego_acomodador.dart';
import 'package:rensi_iptv/alma/sala.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/alma/tu_anio_screen.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/parental_service.dart';

import '../../alma/cero_impacto.dart';
import 'settings_harness.dart';

const _todo = AlmaSwitches(detalles: true, sorpresas: true, juegos: true);

/// Que el aviso («Sigue pulsando…») se vaya solo.
Future<void> _sinAvisos(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await settle(tester);
}

void main() {
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    AlmaSwitches.debugSet(_todo);
  });
  tearDown(() async {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    ParentalService.instance.relock();
    SettingsRegistry.debugReset();
    SettingsAppFrame.overscan.value = 0;
    RensiDisplay.instance.debugSet();
    await tearDownHarness();
  });

  testWidgets('Apariencia › «Tu año» abre el resumen; ATRÁS vuelve a su fila',
      (tester) async {
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Apariencia');
    await downTo(tester, 'Tu año');
    expect(find.byType(TuAnioScreen), findsNothing,
        reason: 'no existe hasta que se abre');
    await ok(tester);
    await letDataIn(tester);
    expect(find.byType(TuAnioScreen), findsOneWidget);
    // Sin historial sembrado: lo dice, con «Cerrar» enfocado.
    expect(find.text('Aún no hay nada que contar'), findsOneWidget);
    expectFocused();
    await systemBack(tester);
    expect(find.byType(TuAnioScreen), findsNothing);
    expect(focusedLabel(), 'Tu año');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ayuda y acerca de › Versión: OK cinco veces abre «El Acomodador»; '
      'ATRÁS vuelve a la versión', (tester) async {
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Ayuda y acerca de');
    await downTo(tester, 'Versión de la app');
    expectSinJuegos(tester);
    for (var i = 0; i < salaToques; i++) {
      await ok(tester);
    }
    await letDataIn(tester);
    expect(find.byType(JuegoAcomodador), findsOneWidget);
    expect(find.text('El Acomodador'), findsOneWidget);
    expectFocused();
    await systemBack(tester);
    expect(find.byType(JuegoAcomodador), findsNothing);
    expectSinJuegos(tester);
    expect(focusedLabel(), 'Versión de la app');
    await _sinAvisos(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('con los juegos apagados, OK sobre la versión no hace nada',
      (tester) async {
    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true, sorpresas: true));
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Ayuda y acerca de');
    await downTo(tester, 'Versión de la app');
    for (var i = 0; i < 8; i++) {
      await ok(tester);
    }
    await settle(tester);
    expect(find.byType(JuegoAcomodador), findsNothing);
    expect(find.text('Sigue pulsando…'), findsNothing);
    expect(focusedLabel(), 'Versión de la app');
  });

  testWidgets('los tres interruptores y «Tu año» están en «Pequeños '
      'detalles», y apagar los detalles quita «Tu año»', (tester) async {
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Apariencia');
    for (final fila in [
      'Tu año',
      'Detalles sobre lo que ves',
      'Sorpresas escondidas',
      'Juegos de la sala de atrás',
    ]) {
      await downTo(tester, fila);
    }
    await downTo(tester, 'Juegos de la sala de atrás');
    await up(tester, times: 2);
    expect(focusedLabel(), 'Detalles sobre lo que ves');
    await ok(tester); // apagar
    await letDataIn(tester);
    expect(AlmaSwitches.now.detalles, isFalse);
    expect(find.text('Tu año'), findsNothing);
    expectFocused();
  });
}
