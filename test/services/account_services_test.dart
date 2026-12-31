import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/account_services.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';

import '../integration/harness.dart';
import 'drive/drive_test_support.dart';

/// Trakt y Drive arrancan con la app. En su propio archivo:
/// `TraktService.instance` y `CastTrakt.isConnected` duran lo que el proceso.
void main() {
  setUp(() => setUpHarness());
  tearDown(() async {
    DriveService.debugInstance = null;
    await tearDownHarness();
  });

  Future<DriveService> drive(DriveConfig config) async {
    final s = DriveService(auth: fakeAuth(FakeGoogleDrive(), config: config));
    DriveService.debugInstance = s;
    addTearDown(s.dispose);
    return s;
  }

  test('Trakt engancha la reproducción y el casting; Drive, su copia', () async {
    var asked = 0;
    final trakt = TraktService(
        httpClient: MockClient((_) async {
      asked++;
      return http.Response('{}', 500);
    }));
    TraktService.instance = trakt;
    addTearDown(trakt.dispose);
    final s = await drive(fakeConfig);
    CastTrakt.isConnected = null;

    startAccountServices();
    await pumpEventQueue();

    expect(CastTrakt.isConnected, isNotNull,
        reason: 'TraktService.start(cast:) no se llamó');
    expect(CastTrakt.connected, isFalse, reason: 'sin cuenta no registra');
    expect(s.scheduler.isRunning, isTrue);
    expect(await UserPreferences.getDriveSyncEnabled(), isFalse,
        reason: 'la sincronización sigue apagada');
    expect(asked, 0, reason: 'sin cuenta no se toca la red');
  });

  test('sin identificadores de Google, Drive no arranca nada', () async {
    final s = await drive(const DriveConfig());
    await DriveService.startAutoBackup();
    expect(s.scheduler.isRunning, isFalse);
  });

  test('las dos entradas de la app los arrancan', () {
    for (final entry in ['lib/main.dart', 'lib/main_tv.dart']) {
      final source = File(entry).readAsStringSync();
      final at = source.indexOf(RegExp(r'^  startAccountServices\(\);$',
          multiLine: true));
      expect(at, greaterThan(source.indexOf('await setupServiceLocator();')),
          reason: entry);
      expect(at, lessThan(source.indexOf('runApp(')), reason: entry);
    }
  });
}
