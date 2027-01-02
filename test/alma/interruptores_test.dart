// Los tres interruptores: de fábrica, lectura, y viaje en la copia.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/screens/settings/registry/external_entries.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AlmaSwitches.debugSet(AlmaSwitches.off);
  });

  test('mientras nadie lee, todo cuenta como apagado', () {
    expect(AlmaSwitches.now, AlmaSwitches.off);
    expect(AlmaSwitches.now.detalles, isFalse);
  });

  test('de fábrica, los detalles están encendidos', () async {
    final s = await AlmaSwitches.read();
    expect(s.detalles, isTrue);
    expect(almaDetalles.defaultValue, isTrue);
    expect(AlmaSwitches.now, s);
  });

  test('lee lo guardado, interruptor a interruptor', () async {
    await almaDetalles.write(false);
    await almaJuegos.write(false);
    await almaHuevos.write(true);
    final s = await AlmaSwitches.read();
    expect(s.detalles, isFalse);
    expect(s.sorpresas, isTrue);
    expect(s.juegos, isFalse);
  });

  test('los tres viajan en la copia; solo «detalles» tiene fila en Ajustes', () {
    for (final name in ['alma_detalles', 'alma_huevos', 'alma_juegos']) {
      final key = PrefsRegistry.find(name)!;
      expect(key.scope, PrefScope.backup, reason: name);
      expect(key.setting!.section, SettingSection.appearance, reason: name);
    }
    final fila =
        SettingsRegistry.entries.singleWhere((e) => e.id == 'alma_detalles');
    expect(fila.category, SettingsCategory.appearance);
    // Nada a medias: sin sorpresas ni juegos detrás, su fila no se enseña. La
    // única llave es `awaitingConsumer` (external_entries.dart).
    expect(awaitingConsumer, containsAll(['alma_huevos', 'alma_juegos']));
    for (final name in ['alma_huevos', 'alma_juegos']) {
      expect(SettingsRegistry.entries.where((e) => e.id == name), isEmpty,
          reason: name);
    }
  });

  test('ida y vuelta por la copia', () async {
    await almaDetalles.write(false);
    await almaHuevos.write(false);
    final prefs = await SharedPreferences.getInstance();
    final copia = PrefsRegistry.exportValues(prefs);
    expect(copia['alma_detalles'], false);
    expect(copia['alma_huevos'], false);
    await prefs.clear();
    expect((await AlmaSwitches.read()).detalles, isTrue);
    await PrefsRegistry.importValues(prefs, copia);
    final s = await AlmaSwitches.read();
    expect(s.detalles, isFalse);
    expect(s.sorpresas, isFalse);
  });
}
