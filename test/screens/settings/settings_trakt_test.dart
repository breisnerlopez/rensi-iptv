import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/screens/settings/trakt_settings_card.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';

import 'settings_harness.dart';

/// La tarjeta de Trakt, activada en `external_entries.dart`, dentro de Ajustes.
/// En su propio archivo: `TraktService.instance` se carga una vez por proceso.
void main() {
  setUpAll(loadFonts);
  tearDown(tearDownHarness);

  testWidgets('TV: sale en Cuentas y se recorre con el mando', (tester) async {
    await setUpHarness();
    await tester.runAsync(TraktService.instance.load);
    expect(TraktService.instance.status, isNot(TraktStatus.loading));

    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Cuentas');
    expect(find.byType(TraktSettingsCard), findsOneWidget);
    expectFocused();
    expect(
        primary.ancestors.any((n) => n.debugLabel == 'ajustes:fila:trakt'),
        isTrue,
        reason: 'es lo primero de la sección: ${focusedInfo()}');
    final row = primary.rect;
    expect(row.width, greaterThan(400));
    expect(row.bottom, lessThanOrEqualTo(540 - 24));
    await shot(tester, 'ajustes_trakt_tv.png');
    await downTo(tester, 'Clave de TMDb');
    await left(tester);
    expect(focusedLabel(), 'Cuentas');
    expect(tester.takeException(), isNull);

  });

  testWidgets('teléfono: sale en Cuentas, sin desbordes', (tester) async {
    await setUpHarness(tv: false);
    await tester.runAsync(TraktService.instance.load);
    await pumpScreen(tester, const SettingsScreen(), size: phoneSize);
    await letDataIn(tester);
    await tester.tap(find.text('Cuentas'));
    await settle(tester);
    expect(find.byType(TraktSettingsCard), findsOneWidget);
    await shot(tester, 'ajustes_trakt_movil.png');
    expect(tester.takeException(), isNull);
  });
}
