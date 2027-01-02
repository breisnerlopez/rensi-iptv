// Lo común de las pruebas de «grabar desde hace N min» (cada una en su
// archivo: un reproductor por proceso).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// La carpeta de la prueba (grabaciones en `recordings`, caché en `cache`).
late Directory dir;

/// El ajuste como lo tendría el usuario y el servicio aplicado, como al
/// arrancar la app.
Future<void> prepara(WidgetTester t, Map<String, Object> prefs) async {
  dir = (await t.runAsync(
    () async => Directory.systemTemp.createTempSync('grabar_visto'),
  ))!;
  DvrService.canMuxOverride = false;
  DvrService.instance.debugForgetKeepBack();
  DvrService.instance
    ..internalDirectory = (() async => Directory('${dir.path}/recordings'))
    ..keepBackDirectory = (() async => Directory('${dir.path}/cache'))
    ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
  addTearDown(() {
    LiveRelay.keepBack(
      Duration.zero,
      directory: '',
      maxBytes: 0,
      reserveBytes: 0,
    );
    DvrService.canMuxOverride = null;
    DvrService.instance.debugForgetKeepBack();
    DvrService.instance
      ..internalDirectory = null
      ..keepBackDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  SharedPreferences.setMockInitialValues(prefs);
  // Como al arrancar la app (main): antes de abrir ningún canal.
  await t.runAsync(DvrService.instance.applyKeepBack);
}
