// La fila de un interruptor de «Detalles con alma» en Ajustes: al cambiarlo
// refresca lo que leen las pantallas; si no se pudo guardar, avisa y no
// refresca nada.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:rensi_iptv/screens/settings/registry/external_entries.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_entry.dart';
import 'package:rensi_iptv/screens/settings/settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoGuarda extends SettingsStore {
  @override
  Future<bool> write(String name, Object value) async => false;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AlmaSwitches.debugSet(AlmaSwitches.off);
  });
  tearDown(() => AlmaSwitches.debugSet(AlmaSwitches.off));

  Future<BuildContext> pantalla(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: const Scaffold(body: Text('ajustes')),
    ));
    return tester.element(find.text('ajustes'));
  }

  testWidgets('al cambiarlo se guarda y se refresca AlmaSwitches.now',
      (tester) async {
    final context = await pantalla(tester);
    final fila = almaEntry(almaDetalles) as ToggleEntry;
    final store = SettingsStore();
    await tester.runAsync(() async {
      await AlmaSwitches.read();
      expect(AlmaSwitches.now.detalles, isTrue);
      await fila.onChanged(context, store, false);
    });
    await tester.pump();
    expect(AlmaSwitches.now.detalles, isFalse);
    final loc = AppLocalizations.of(context)!;
    expect(find.text(loc.aju_bad_value), findsNothing);
    expect(fila.title(loc), loc.alma_set_details);
  });

  testWidgets('si no se pudo guardar, avisa y no refresca nada',
      (tester) async {
    final context = await pantalla(tester);
    final fila = almaEntry(almaDetalles) as ToggleEntry;
    await tester.runAsync(() async {
      await AlmaSwitches.read();
      await fila.onChanged(context, _NoGuarda(), false);
    });
    await tester.pump();
    expect(AlmaSwitches.now.detalles, isTrue);
    expect(find.text(AppLocalizations.of(context)!.aju_bad_value),
        findsOneWidget);
    // Que el aviso se vaya solo, para no dejar su temporizador pendiente.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}
