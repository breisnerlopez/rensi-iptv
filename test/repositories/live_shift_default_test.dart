// El retroceso en directo viene ENCENDIDO (15 min): qué le pasa a quien ya
// tenía la app, a quien lo apagó a mano y a las copias de seguridad.
import 'dart:convert';

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/backup/backup_env.dart';

void main() {
  final env = BackupEnv();
  setUp(env.setUp);
  tearDown(env.tearDown);

  test('instalación nueva: encendido, 15 min', () async {
    expect(await liveShiftLevel.read(), 1);
    expect(await liveShiftMinutes(), 15);
  });

  test('ya tenía la app y NUNCA tocó el ajuste (sin clave guardada): queda '
      'encendido', () async {
    // Lo que tiene una instalación anterior: otros ajustes, este no.
    SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('live_shift_level'), isFalse);
    expect(await liveShiftMinutes(), 15);
    // Leerlo no lo guarda: sigue siendo «de fábrica».
    expect(prefs.containsKey('live_shift_level'), isFalse);
  });

  test('lo puso a mano en «Apagado» (0 guardado): se respeta', () async {
    SharedPreferences.setMockInitialValues({'live_shift_level': 0});
    expect(await liveShiftLevel.read(), 0);
    expect(await liveShiftMinutes(), 0);
  });

  test('en el reproductor táctil (sin controles de retroceso) «de fábrica» '
      'no guarda nada; lo elegido a mano sí', () async {
    expect(await liveShiftMinutes(withRemote: false), 0);
    expect(await liveShiftMinutes(), 15);
    await liveShiftLevel.write(2);
    expect(await liveShiftMinutes(withRemote: false), 30);
  });

  test('eligió 30 o 60 min: sigue con lo suyo', () async {
    await liveShiftLevel.write(3);
    expect(await liveShiftMinutes(), 60);
  });

  test('un valor guardado que no existe: de fábrica', () async {
    SharedPreferences.setMockInitialValues({'live_shift_level': 9});
    expect(await liveShiftMinutes(), 15);
  });

  test('Ajustes dice por qué guarda menos en este aparato (y solo entonces)',
      () {
    final loc = lookupAppLocalizations(const Locale('es'));
    final subtitle = liveShiftLevel.setting!.subtitle!;
    addTearDown(() => liveShiftLimit.value = null);
    liveShiftLimit.value = null;
    expect(subtitle(loc), loc.ret_setting_help);
    liveShiftLimit.value = LiveShiftLimit.noSpace;
    expect(subtitle(loc), contains('queda poco espacio'));
    liveShiftLimit.value = LiveShiftLimit.noPunch;
    expect(subtitle(loc), contains('no permite guardar más'));
  });

  group('copia de seguridad', () {
    test('«Apagado» a mano viaja en la copia y se respeta al restaurar',
        () async {
      await liveShiftLevel.write(0);
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      expect(await liveShiftMinutes(), 15);
      await BackupService.importBackupBytes(bytes);
      expect(await liveShiftLevel.readOrNull(), 0);
      expect(await liveShiftMinutes(), 0);
    });

    test('quien no lo tocó no lleva la clave: su copia es «de fábrica»',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('theme_mode', 'dark');
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      await BackupService.importBackupBytes(bytes);
      expect(await liveShiftLevel.readOrNull(), isNull);
      expect(await liveShiftMinutes(), 15);
    });

    Future<void> restoreOld() =>
        BackupService.importBackupBytes(utf8.encode(jsonEncode({
          'schemaVersion': 1,
          'settings': {'theme_mode': 'dark'},
        })));

    test('copia antigua (de antes de existir el ajuste) en una instalación '
        'limpia: de fábrica, encendido', () async {
      await restoreOld();
      expect(await liveShiftLevel.readOrNull(), isNull);
      expect(await liveShiftMinutes(), 15);
    });

    test('copia antigua sin modelo, sobre un aparato que lo tenía apagado a '
        'mano: no dice nada de este aparato, se respeta el «Apagado»',
        () async {
      await liveShiftLevel.write(0);
      await restoreOld();
      expect(await liveShiftMinutes(), 0);
    });

    test('depende del aparato: en otro modelo el «Apagado» no se impone, y '
        'vuelve al regresar al suyo', () async {
      await liveShiftLevel.write(0);
      final fromTv = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = 'Pixel 9';
      await BackupService.importBackupBytes(fromTv);
      expect(await liveShiftMinutes(), 15);
      final fromPhone = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = 'Hisense 65';
      await BackupService.importBackupBytes(fromPhone);
      expect(await liveShiftMinutes(), 0);
    });
  });
}
