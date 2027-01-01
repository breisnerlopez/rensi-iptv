import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/services/backup/backup_restorer.dart';
import 'package:rensi_iptv/services/backup/device_fit.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';

/// Carpeta de datos temporal para `path_provider`.
Directory mockSupportDirectory({bool autoDelete = true}) {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('rensi_backup');
  if (autoDelete) addTearDown(() => dir.deleteSync(recursive: true));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (_) async => dir.path,
  );
  return dir;
}

/// Un aparato simulado: base de datos en memoria, ajustes, almacenamiento
/// seguro y carpeta de datos propia.
class BackupEnv {
  late AppDatabase db;
  late Directory support;
  late Future<DeviceVideoFacts?> Function() _facts;
  late bool Function() _expectsFacts;

  Future<void> setUp() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    support = mockSupportDirectory(autoDelete: false);
    DeviceModel.override = 'Hisense 65';
    BackupRestorer.debugScheduleReminder = (_) async => true;
    // Aquí no hay aparato al que preguntar; cada prueba pone el suyo.
    _facts = DeviceFit.facts;
    _expectsFacts = DeviceFit.expectsFacts;
    DeviceFit.facts = () async => null;
    DeviceFit.expectsFacts = () => false;
    await getIt.reset();
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    await wipe();
  }

  Future<void> tearDown() async {
    DeviceModel.override = null;
    BackupRestorer.debugScheduleReminder = null;
    BackupRestorer.debugStep = null;
    DeviceFit.facts = _facts;
    DeviceFit.expectsFacts = _expectsFacts;
    PrefsRegistry.debugReset();
    PlaylistService.invalidateCache();
    await getIt.reset();
    await db.close();
    support.deleteSync(recursive: true);
  }

  /// Como `pm clear`: nada de lo anterior queda.
  Future<void> wipe() async {
    PlaylistService.invalidateCache();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    for (final table in db.allTables) {
      await db.delete(table).go();
    }
    final points = Directory('${support.path}/restore-points');
    if (points.existsSync()) points.deleteSync(recursive: true);
  }

  /// Todo lo que guarda el aparato, para comparar dos estados.
  Future<Map<String, Object?>> dump({bool backupOnly = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final secrets = await SecretPref.storage.readAll();
    return {
      for (final k in prefs.getKeys().toList()..sort())
        // Cuándo se restauró no es parte del estado que se compara.
        if (!k.startsWith('backup_restore'))
          if (!backupOnly || (PrefsRegistry.find(k)?.scope.travels ?? false))
          'pref $k': prefs.get(k),
      for (final k in secrets.keys.toList()..sort()) 'secret $k': secrets[k],
      for (final table in db.allTables)
        'table ${table.actualTableName}': [
          for (final row in await db
              .customSelect('SELECT * FROM "${table.actualTableName}" '
                  'ORDER BY 1, 2, 3')
              .get())
            row.data,
        ],
    };
  }
}
