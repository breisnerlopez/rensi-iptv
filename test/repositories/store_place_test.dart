// El ajuste «Dónde guardar el retroceso»: lo que se guarda,
// lo que viaja y lo que dice su línea en Ajustes.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/playback/timeshift/live_store.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const gb = 1024 * 1024 * 1024;

  test('de fábrica, automático; un valor que no existe no se guarda', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await storePlace.read(), 'auto');
    expect(StorePref.parse(await storePlace.read()), StorePref.auto);
    await storePlace.write('usb');
    expect(StorePref.parse(await storePlace.read()), StorePref.usb);
    SharedPreferences.setMockInitialValues({'store_place': 'nube'});
    expect(StorePref.parse(await storePlace.read()), StorePref.auto);
    expect(StorePref.parse('internal'), StorePref.internal);
  });

  test('viaja en la copia, y solo vuelve al mismo modelo de aparato', () {
    final key = PrefsRegistry.find('store_place')!;
    expect(key.scope, PrefScope.backupPerModel);
    expect(key.scope.travels, isTrue);
    // Lo único que se guarda es una de tres palabras.
    expect(StorePref.values.map((p) => p.name), ['auto', 'internal', 'usb']);
    // Lo de pruebas no viaja.
    expect(PrefsRegistry.find('qa_store')!.scope.travels, isFalse);
    expect(PrefsRegistry.find('qa_store_cap_mb')!.scope.travels, isFalse);
  });

  test('la línea de Ajustes dice dónde se guarda de verdad y por qué', () {
    final l = lookupAppLocalizations(const Locale('es'));
    String line(StoreStatus? s) => storeStatusLabel(l, s);
    expect(line(null), l.alm_help);
    expect(
        line(const StoreStatus(
            kind: StoreKind.usb, label: 'Kingston', freeBytes: 52 * gb)),
        'Guardando en: USB «Kingston» (52,0 GB libres)');
    expect(
        line(const StoreStatus(
            kind: StoreKind.usb,
            label: 'Kingston',
            freeBytes: 52 * gb,
            holes: false)),
        'Guardando en: USB «Kingston» (52,0 GB libres). En el mismo canal, '
        'lo guardado empieza de nuevo cada cierto tiempo.');
    expect(line(const StoreStatus(kind: StoreKind.internal)),
        'Guardando en: memoria interna');
    expect(
        line(const StoreStatus(kind: StoreKind.internal, why: StoreWhy.noUsb)),
        'Guardando en: memoria interna. No hay ningún USB conectado.');
    expect(
        line(const StoreStatus(
            kind: StoreKind.internal, why: StoreWhy.usbSlow)),
        'Guardando en: memoria interna. El USB escribe demasiado despacio.');
    expect(
        line(const StoreStatus(
            kind: StoreKind.internal, why: StoreWhy.usbSmall)),
        contains('poco espacio'));
    expect(line(const StoreStatus(kind: StoreKind.internal, adopted: true)),
        'Guardando en: almacenamiento USB (adoptado)');
    expect(
        line(const StoreStatus(
            kind: StoreKind.memory, why: StoreWhy.usbFailed)),
        'Sin guardar en disco: solo se puede retroceder el último minuto. '
        'El USB falló o se sacó.');
    expect(line(const StoreStatus(kind: StoreKind.memory, why: StoreWhy.slow)),
        contains('demasiado despacio'));
    expect(
        line(const StoreStatus(kind: StoreKind.memory, why: StoreWhy.failed)),
        contains('falló al escribir'));
  });

  test('sin USB con «Almacenamiento USB» elegido: el aviso dice la verdad '
      '(se guarda en la interna), no que quede un minuto', () {
    final l = lookupAppLocalizations(const Locale('es'));
    expect(l.alm_no_usb,
        'No hay USB conectado: el retroceso se guarda en la memoria interna.');
    expect(l.alm_no_usb, isNot(contains('minuto')));
  });

  test('los textos existen en los 10 idiomas', () {
    for (final code in ['ar', 'de', 'en', 'es', 'fr', 'hi', 'pt', 'ru', 'tr', 'zh']) {
      final l = lookupAppLocalizations(Locale(code));
      for (final text in [
        l.alm_title, l.alm_auto, l.alm_internal, l.alm_usb, l.alm_help,
        l.alm_now_usb('X', '1'), l.alm_now_internal, l.alm_now_adopted,
        l.alm_now_memory, l.alm_why_no_usb, l.alm_why_usb_small,
        l.alm_why_usb_slow, l.alm_why_usb_failed, l.alm_why_slow,
        l.alm_why_failed, l.alm_usb_rotates, l.alm_rotated, l.alm_lost,
        l.alm_slow, l.alm_no_usb, //
      ]) {
        expect(text.trim(), isNotEmpty, reason: code);
      }
      expect(l.alm_now_usb('Pen', '52'), allOf(contains('Pen'), contains('52')));
      expect(l.alm_now_because('A', 'B'), allOf(contains('A'), contains('B')));
    }
  });
}
