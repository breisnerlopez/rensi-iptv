import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';
import 'package:rensi_iptv/services/groups/group_scheduler.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root, this.calls);
  final String root;
  final List<String> calls;

  @override
  Future<String?> getApplicationSupportPath() async {
    calls.add('fichero');
    return root;
  }

  @override
  Future<String?> getApplicationDocumentsPath() async {
    calls.add('fichero');
    return root;
  }
}

/// Quien no usa grupos (la app compilada sin el servicio) no paga nada por
/// ellos al arrancar: ni almacén seguro, ni fichero, ni servicio creado.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final calls = <String>[];
  late Directory root;
  late PathProviderPlatform before;

  setUp(() async {
    calls.clear();
    root = Directory.systemTemp.createTempSync('grupos-arranque');
    before = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path, calls);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, (call) async {
      calls.add('almacén seguro');
      return null;
    });
    SharedPreferences.setMockInitialValues({});
    GroupService.debugInstance = null;
    // Con base de datos: si el servicio llegara a crearse, cargaría.
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<AppDatabase>(createTestDatabase());
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, null);
    PathProviderPlatform.instance = before;
    GroupService.debugInstance = null;
    await GetIt.instance<AppDatabase>().close();
    await GetIt.instance.reset();
    root.deleteSync(recursive: true);
  });

  test('sin servicio configurado, el arranque no toca almacén seguro ni '
      'fichero ni crea el servicio', () async {
    expect((await GroupConfig.load()).isConfigured, isFalse,
        reason: 'los tests se compilan sin los valores del servicio');
    await GroupScheduler.startForApp();
    expect(GroupScheduler.app, isNull);
    expect(calls, isEmpty);

    // La prueba tiene dientes: crear el servicio sí lee las dos cosas.
    await GroupService.instance();
    expect(calls, containsAll(['almacén seguro', 'fichero']));
  });
}
