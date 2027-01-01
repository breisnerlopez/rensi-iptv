import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/backup/restore_preview_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_backup_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_connect_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_library_connect_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_link_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_library_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_pair_screen.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/screens/drive/drive_title_screen.dart';
import 'package:rensi_iptv/screens/settings/drive_settings_card.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_catalog.dart';
import 'package:rensi_iptv/services/drive/drive_consent_server.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../design/design_harness.dart';
import '../../helpers/test_database.dart';
import '../../services/drive/drive_test_support.dart';
import 'memory_stores.dart';

const _down = LogicalKeyboardKey.arrowDown;
const _up = LogicalKeyboardKey.arrowUp;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _ok = LogicalKeyboardKey.select;

/// Servidor de consentimiento sin red.
class _FakeConsentServer extends DriveConsentServer {
  _FakeConsentServer({
    required super.auth,
    required super.texts,
    super.onLink,
  });
  @override
  String get address => 'http://192.168.1.20:41235/drive';
  @override
  String get qrData => '$address?k=$pin';
  @override
  Future<void> start() async {}

  final _granted = Completer<DriveTokens?>();
  @override
  Future<DriveTokens?> get result => _granted.future;

  /// La persona aceptó en su teléfono.
  void accept(DriveTokens tokens) => _granted.complete(tokens);
  @override
  Future<void> stop() async {}
}

/// Averiguar la cuenta falla por algo que no es de Google.
class _BrokenService extends DriveService {
  _BrokenService({required super.auth, super.library});
  @override
  Future<void> onConnected(DriveGrant grant) async =>
      throw StateError('almacén del sistema');
}

/// En TV un campo no se edita hasta pulsar OK (aquí, tocarlo).
Future<void> typeIn(WidgetTester tester, Finder field, String text) async {
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pump();
  await tester.pump();
  await tester.enterText(field, text);
}

void main() {
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late DriveService service;
  late AppDatabase db;

  setUpAll(loadDesignFonts);

  /// El servicio sobre [auth], con almacenes en memoria.
  DriveService newService() => DriveService(
      auth: auth,
      backup: DriveBackup(
        auth: auth,
        device: () async => const DriveDevice(id: 'tv-1', name: 'Hisense 65'),
        retryDelay: Duration.zero,
      ),
      library: DriveLibrary(
        auth: auth,
        store: MemoryIndexStore(),
        retryDelay: Duration.zero,
        tmdbDelay: Duration.zero,
        tmdb: (t, {year, required mediaType}) async =>
            throw const TmdbException(TmdbFailure.noKey, ''),
      ),
      sync: DriveSync(
        auth: auth,
        store: MemorySyncStore(),
        retryDelay: Duration.zero,
        device: () async => const DriveDevice(id: 'tv-1', name: 'Hisense 65'),
      ),
    );


  setUp(() async {
    // Su caché es un futuro, y no avanza fuera de la prueba que lo creó.
    DeviceModel.override = 'Hisense 65';
    addTearDown(() => DeviceModel.override = null);
    resetDriveStorage();
    // La memoria del foco es de toda la app: cada prueba empieza sin ella.
    for (final g in ['secciones', 'resume', 'movies', 'series', 'others']) {
      RensiFocusMemory.forget('drive:$g');
    }
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
    db = createTestDatabase();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    drive = FakeGoogleDrive();
    auth = fakeAuth(drive);
    service = newService();
  });

  tearDown(() async {
    service.scheduler.stop();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Crear y leer copias usa isolates: hace falta tiempo de verdad.
  Future<void> settleReal(WidgetTester tester, bool Function() until) async {
    for (var i = 0; i < 1000 && !until(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(tester);
  }

  Future<void> show(WidgetTester tester, Widget screen, Size surface) async {
    await pumpDesign(tester, screen, surface: surface, raw: true);
    await settle(tester);
    // Que ningún temporizador (toasts, copia automática) quede vivo.
    addTearDown(() => service.scheduler.stop());
  }

  /// Abre la pantalla sobre otra, para las que se cierran solas al terminar.
  Future<void> showPushed(
      WidgetTester tester, Widget screen, Size surface) async {
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context)
              .push<bool>(MaterialPageRoute(builder: (_) => screen)),
          child: const Text('abrir'),
        ),
      ),
      surface,
    );
    await tester.tap(find.text('abrir'));
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  /// Clave del elemento enfocado, para comprobar el recorrido.
  String? focused() {
    String? key;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
      final k = e.widget.key;
      if (k is ValueKey<String> && k.value.startsWith('f:')) {
        key = k.value;
        return false;
      }
      return true;
    });
    return key;
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await press(tester, k);
    await settle(tester);
  }

  Future<void> grantBackup() async {
    await connect(drive, auth, DriveGrant.backup);
    await UserPreferences.setDriveAccountLabel(drive.account);
    await service.refresh();
  }

  Future<void> grantLibrary() async {
    await connect(drive, auth, DriveGrant.library);
    await service.refresh();
  }

  Future<void> seedPlaylist() => PlaylistService.savePlaylist(Playlist(
        id: 'p1',
        name: 'Casa',
        type: PlaylistType.m3u,
        url: 'http://example.org/l.m3u',
        createdAt: DateTime(2026),
      ));

  Future<void> finish(WidgetTester tester) async {
    service.scheduler.stop();
    service.sync.stop();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  }

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    group(name, () {
      testWidgets('conectar: código, QR, otro código y éxito', (tester) async {
        await showPushed(tester, DriveConnectScreen(service: service), surface);
        expect(find.textContaining('ABCD-EFG'), findsOneWidget);
        expect(find.textContaining('www.google.com/device'), findsOneWidget);
        expect(tester.takeException(), isNull);
        final before = drive.log.where((l) => l.contains('device')).length;
        await tester
            .tap(find.byKey(const ValueKey('f:drive-conectar:otro')));
        await settle(tester);
        expect(drive.log.where((l) => l.contains('device')).length,
            before + 1);
        drive.approveDevices();
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
        expect(service.backupConnected, isTrue);
        expect(service.account, drive.account);
        expect(await UserPreferences.getDriveAccountLabel(), drive.account);
        await finish(tester);
      });

      testWidgets('conectar: denegado explica y ofrece salida',
          (tester) async {
        await showPushed(tester, DriveConnectScreen(service: service), surface);
        drive.denyDevices();
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
        expect(find.text('No se dio permiso en Google.'), findsOneWidget);
        await key(tester, _ok); // «Generar otro código» tiene el foco
        expect(find.textContaining('ABCD-EFG'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('copia: respaldar, restaurar con confirmación',
          (tester) async {
        await seedPlaylist();
        await grantBackup();
        var restarted = 0;
        await show(
          tester,
          DriveBackupScreen(service: service, onRestored: () => restarted++),
          surface,
        );
        expect(focused(), 'f:drive-copia:ahora');
        await key(tester, _ok);
        await settleReal(tester,
            () => find.textContaining('Copia más reciente').evaluate().isNotEmpty);
        expect((await service.backup.list()).length, 1);
        expect(find.textContaining('Copia más reciente'), findsOneWidget);

        await key(tester, _down);
        expect(focused(), 'f:drive-copia:restaurar');
        await key(tester, _ok);
        expect(focused(), startsWith('f:drive-restaurar:'));
        expect(find.textContaining('Hisense 65'), findsOneWidget);
        await key(tester, _ok);
        await settleReal(tester,
            () => find.byType(RestorePreviewScreen).evaluate().isNotEmpty);
        // La misma vista previa que las copias de archivo: nada cambia aún.
        expect(find.byType(RestorePreviewScreen), findsOneWidget);
        expect(find.textContaining('Casa'), findsWidgets);
        expect(restarted, 0);
        await back(tester);
        expect(focused(), startsWith('f:drive-restaurar:'));
        await finish(tester);
      });

      testWidgets('copia: avisa de las antiguas con claves y solo limpia al '
          'pulsar', (tester) async {
        PackageInfo.setMockInitialValues(
          appName: 'Rensi',
          packageName: 'info.breisner.rensi.iptv',
          version: '1.0.0',
          buildNumber: '1',
          buildSignature: '',
        );
        await seedPlaylist();
        await grantBackup();
        late final String id;
        await tester.runAsync(() async {
          final client = await service.backup.debugClient();
          id = (await client.upload(
            name: 'rensi-backup-vieja.json',
            bytes: await BackupService.exportBackupBytes(),
            mimeType: 'application/json',
            properties: const {'rensi_kind': 'backup'},
          ))
              .id;
        });
        await show(tester, DriveBackupScreen(service: service), surface);
        final notice = find.text(
            '1 copia antigua de tu Drive contiene las claves de tus listas');
        await settleReal(tester, () => notice.evaluate().isNotEmpty);
        expect(notice, findsOneWidget);
        expect(focused(), 'f:drive-copia:ahora', reason: 'no roba el foco');
        expect(drive.files.containsKey(id), isTrue);
        await key(tester, _up);
        await key(tester, _up);
        expect(focused(), 'f:copia:limpiar');
        await key(tester, _ok);
        await settleReal(tester, () => notice.evaluate().isEmpty);
        expect(notice, findsNothing);
        expect(drive.files.containsKey(id), isFalse);
        final left = drive.files.values
            .singleWhere((f) => f.name == 'rensi-backup-vieja.json');
        expect(utf8.decode(left.bytes), contains('"includesSecrets":false'));
        await finish(tester);
      });

      testWidgets('copia: sin conectar se lee entero lo que no lleva',
          (tester) async {
        for (final locale in AppLocalizations.supportedLocales) {
          await pumpDesign(tester, DriveBackupScreen(service: service),
              surface: surface, raw: true, locale: locale);
          await settle(tester);
          final l = AppLocalizations.of(
              tester.element(find.byType(DriveBackupScreen)))!;
          final text = find.textContaining(l.aju_drive_no_password);
          expect(text, findsOneWidget);
          final paragraph = find.descendant(
              of: text, matching: find.byType(RichText));
          expect(
              tester
                  .renderObject<RenderParagraph>(paragraph)
                  .didExceedMaxLines,
              isFalse,
              reason: '$locale');
          expect(tester.getRect(text).top, greaterThan(0));
          expect(tester.getRect(find.byType(RensiButton)).bottom,
              lessThanOrEqualTo(surface.height),
              reason: '$locale');
        }
        await finish(tester);
      });

      testWidgets('copia: sin conectar, sin espacio y permiso retirado',
          (tester) async {
        await seedPlaylist();
        await show(tester, DriveBackupScreen(service: service), surface);
        expect(find.text('Conectar con Google'), findsOneWidget);
        await grantBackup();
        await settle(tester);
        drive.failures.add((
          '/upload/',
          FakeGoogleDrive.apiError(403, 'storageQuotaExceeded'),
        ));
        await tester
            .tap(find.byKey(const ValueKey('f:drive-copia:ahora')));
        await settleReal(tester,
            () => find.textContaining('No queda espacio').evaluate().isNotEmpty);
        expect(find.textContaining('No queda espacio en tu Drive.'),
            findsWidgets);
        drive.revokeAll();
        await tester
            .tap(find.byKey(const ValueKey('f:drive-copia:ahora')));
        await settleReal(tester, () => !service.backupConnected);
        expect(find.text('Reconectar'), findsWidgets);
        await finish(tester);
      });

      testWidgets('copia: la contraseña se pide dos veces y cifra',
          (tester) async {
        await seedPlaylist();
        await grantBackup();
        await show(tester, DriveBackupScreen(service: service), surface);
        final warning = find.textContaining('Sin contraseña, la copia deja a la vista');
        expect(warning, findsOneWidget);
        expect(await UserPreferences.getDriveBackupAuto(), isFalse);
        await tester
            .ensureVisible(find.byKey(const ValueKey('f:drive-copia:cifrar')));
        await tester
            .tap(find.byKey(const ValueKey('f:drive-copia:cifrar')));
        await settle(tester);
        final a = find.byKey(const ValueKey('f:drive-clave:campo'));
        final b = find.byKey(const ValueKey('f:drive-clave:repetir'));
        final accept = find.byKey(const ValueKey('f:drive-clave:aceptar'));
        await typeIn(tester, a, 'secreta');
        await typeIn(tester, b, 'otra');
        await tester.ensureVisible(accept);
        await tester.tap(accept);
        await settle(tester);
        expect(find.text('Las dos contraseñas no coinciden.'), findsOneWidget);
        await typeIn(tester, b, 'secreta');
        await tester.ensureVisible(accept);
        await tester.tap(accept);
        await settle(tester);
        expect(await auth.store.readPassphrase(), 'secreta');
        expect(warning, findsNothing);
        await finish(tester);
      });

      testWidgets('vídeos: sin conectar y sin carpetas, siempre hay salida',
          (tester) async {
        await show(tester, DriveLibraryScreen(service: service), surface);
        expect(find.text('Conectar con Google'), findsOneWidget);
        await grantLibrary();
        await settle(tester);
        await key(tester, _down);
        expect(find.text('Elegir carpetas'), findsWidgets);
        await finish(tester);
      });

      testWidgets('ajustes: sin identificadores no aparece nada',
          (tester) async {
        final none = DriveService(
          auth: DriveAuth(
              config: const DriveConfig(), client: fakeHttp(drive)),
          library: DriveLibrary(auth: auth, store: MemoryIndexStore()),
        );
        await show(
          tester,
          Scaffold(body: DriveSettingsCard(service: none)),
          surface,
        );
        expect(find.text('GOOGLE DRIVE'), findsNothing);
        await finish(tester);
      });

      testWidgets('ajustes: abre la copia y desvincula tras confirmar',
          (tester) async {
        await grantBackup();
        await show(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: DriveSettingsCard(service: service),
            ),
          ),
          surface,
        );
        expect(find.byKey(const ValueKey('f:ajustes:drive-copia')),
            findsOneWidget);
        await tester
            .tap(find.byKey(const ValueKey('f:ajustes:drive-copia')));
        await settle(tester);
        expect(find.byType(DriveBackupScreen), findsOneWidget);
        await back(tester);
        await tester
            .tap(find.byKey(const ValueKey('f:ajustes:drive-desvincular')));
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('f:dialogo:1')));
        await settle(tester);
        expect(service.isConnected, isFalse);
        expect(drive.log, isNot(contains('POST /revoke')));
        await finish(tester);
      });

      testWidgets('ajustes: retirar en todos avisa antes, con el foco en '
          'Cancelar', (tester) async {
        await grantBackup();
        await show(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: DriveSettingsCard(service: service),
            ),
          ),
          surface,
        );
        final row = find.byKey(const ValueKey('f:ajustes:drive-retirar'));
        await tester.ensureVisible(row);
        await tester.tap(row);
        await settle(tester);
        expect(find.textContaining('todos los demás aparatos'), findsOneWidget);
        expect(focused(), 'f:dialogo:0');
        await tester.tap(find.byKey(const ValueKey('f:dialogo:0')));
        await settle(tester);
        expect(service.isConnected, isTrue);
        await tester.tap(row);
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('f:dialogo:1')));
        await settle(tester);
        expect(service.isConnected, isFalse);
        expect(drive.log, contains('POST /revoke'));
        await finish(tester);
      });
    });
  }

  for (final (name, surface) in [
    ('TV', tvSurface),
    ('teléfono', phoneSurface),
  ]) {
    testWidgets('$name · cliente propio: valida, guarda y se puede quitar',
        (tester) async {
      Future<void> tap(String key) async {
        final f = find.byKey(ValueKey('f:drive-cliente:$key'));
        await tester.ensureVisible(f);
        await tester.tap(f);
        await settle(tester);
      }

      await showPushed(tester, DriveOwnClientScreen(service: service), surface);
      await tap('guardar');
      expect(find.textContaining('Escribe un ID que acabe'), findsOneWidget);
      await typeIn(tester, find.byKey(const ValueKey('f:drive-cliente:id')),
          'yo.apps.googleusercontent.com');
      await typeIn(tester,
          find.byKey(const ValueKey('f:drive-cliente:secreto')), 's3');
      await tap('guardar');
      expect(auth.config.desktopClient.id, startsWith('yo.'));
      expect((await auth.store.readOwnClient())!.secret, 's3');
      await tester.tap(find.text('abrir'));
      await settle(tester);
      await tap('quitar');
      expect(auth.config.desktopClient.id, 'desk');
      await finish(tester);
    });

    testWidgets('$name · sincronización: apagada, se enciende y se ejecuta',
        (tester) async {
      await grantBackup();
      await show(tester, DriveBackupScreen(service: service), surface);
      final preview =
          find.byKey(const ValueKey('f:drive-copia:vista-previa'));
      final toggle = find.byKey(const ValueKey('f:drive-copia:sincronizar'));
      await tester.scrollUntilVisible(preview, 100,
          scrollable: find.byType(Scrollable).first);
      expect(toggle, findsNothing, reason: 'solo con la vista previa');
      expect(find.textContaining('Funciones a prueba'), findsOneWidget);
      await tester.tap(preview);
      await settle(tester);
      await tester.scrollUntilVisible(toggle, 100,
          scrollable: find.byType(Scrollable).first);
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
      expect(find.text('Sincronizar ahora'), findsNothing);
      await tester.tap(toggle);
      await settle(tester);
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse,
          reason: 'sin contraseña no se puede');
      expect(find.textContaining('protege antes las copias'), findsWidgets);
      await service.setSyncEnabled(true);
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse,
          reason: 'tampoco sin pasar por el interruptor');
      await service.setPassphrase('abcd');
      await settle(tester);
      await tester.scrollUntilVisible(toggle, 100,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(toggle);
      await settle(tester);
      expect(await UserPreferences.getDriveSyncEnabled(), isTrue);
      final now =
          find.byKey(const ValueKey('f:drive-copia:sincronizar-ahora'));
      await tester.scrollUntilVisible(now, 100,
          scrollable: find.byType(Scrollable).first);
      expect(now, findsOneWidget);
      await tester.ensureVisible(preview);
      await settle(tester);
      await tester.tap(preview);
      await settle(tester);
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse,
          reason: 'quitar la vista previa la apaga');
      expect(toggle, findsNothing);
      await finish(tester);
    });
  }

  testWidgets('TV · enlace compartido: QR y dirección, sin pedir cuenta',
      (tester) async {
    await show(
      tester,
      DriveLinkScreen(
        service: service,
        createServer: (texts, onLink) =>
            _FakeConsentServer(auth: auth, texts: texts, onLink: onLink),
      ),
      tvSurface,
    );
    expect(find.textContaining('41235/drive'), findsOneWidget);
    expect(focused(), 'f:drive-enlace:cancelar');
    await finish(tester);
  });

  testWidgets('teléfono · enlace compartido: explica y añade',
      (tester) async {
    drive
      ..addFolder('carpeta-publica-1', 'De un amigo')
      ..byLink.add('carpeta-publica-1');
    await showPushed(tester, DriveLinkScreen(service: service), phoneSurface);
    final field = find.byKey(const ValueKey('f:drive-enlace:campo'));
    final add = find.byKey(const ValueKey('f:drive-enlace:anadir'));
    await tester.enterText(field, 'hola');
    await tester.tap(add);
    await settle(tester);
    expect(find.textContaining('Ese no es el enlace'), findsOneWidget);
    await tester.enterText(
        field, 'https://drive.google.com/drive/folders/carpeta-publica-1');
    await tester.tap(add);
    await settle(tester);
    expect(service.library.folders.single.byLink, isTrue);
    expect(service.libraryReady, isTrue);
    await finish(tester);
  });

  testWidgets('TV · permiso de lectura: QR, dirección y código', (tester) async {
    await show(
      tester,
      DriveLibraryConnectScreen(
        service: service,
        createServer: (texts) => _FakeConsentServer(auth: auth, texts: texts),
      ),
      tvSurface,
    );
    expect(find.textContaining('http://192.168.1.20:41235/drive'),
        findsOneWidget);
    expect(focused(), 'f:drive-videos-conectar:cancelar');
    await finish(tester);
  });

  testWidgets('teléfono · permiso de lectura: botón y cancelar',
      (tester) async {
    await show(
      tester,
      DriveLibraryConnectScreen(
        service: service,
        openBrowser: (_) async => false,
      ),
      phoneSurface,
    );
    expect(find.text('Elegir vídeos en Google'), findsOneWidget);
    expect(find.text('Dar lectura de todo mi Drive'), findsOneWidget);
    await finish(tester);
  });

  group('carpetas marcadas en Google con el permiso mínimo', () {
    _FakeConsentServer? server;
    bool? askedFull;

    setUp(() {
      server = null;
      askedFull = null;
      drive
        ..addFolder('pelis', 'Películas')
        ..addFolder('accion', 'Acción', parent: 'pelis');
      void v(String id, String name, String parent) => drive.add(FakeFile(
          id: id, name: name, parents: [parent], bytes: List.filled(2000, 0)));
      v('a1', 'Night Harbor (2019).mkv', 'accion');
      v('a1s', 'Night Harbor (2019).es.srt', 'accion');
      v('p1', 'Ocean Drive (2004).mkv', 'pelis');
      v('suelto', 'Cumpleaños de Ana.mp4', 'root');
    });

    Future<DriveTokens> consent(
        {bool pick = false, List<String> picks = const []}) {
      final r = auth.startConsent('http://127.0.0.1:8976/', pick: pick);
      return auth.finishConsent(
          r, r.readCode('${drive.consent(r.url, picks: picks)}'));
    }

    Future<void> picked(List<String> picks) async {
      await consent(pick: true, picks: picks);
      await service.refresh();
      await service.library.load();
      await service.library.setFolders(const [DriveFolderRef.picked]);
    }

    Widget library() => DriveLibraryScreen(
          service: service,
          onPlay: (_, __) {},
          connectScreen: (fullOnly) {
            askedFull = fullOnly;
            return DriveLibraryConnectScreen(
              service: service,
              fullOnly: fullOnly,
              createServer: (texts) => server = _FakeConsentServer(
                  auth: auth, texts: texts),
            );
          },
        );

    for (final (name, surface) in [
      ('TV', tvSurface),
      ('teléfono', phoneSurface),
    ]) {
      testWidgets('$name · carpeta marcada: se explica y hay botón, nunca un '
          'cero sin salida', (tester) async {
        await picked(['pelis']);
        expect(service.library.videos, isEmpty);
        await show(tester, library(), surface);
        expect(
            find.text(
                'Para ver carpetas enteras, Rensi necesita leer tu Drive'),
            findsOneWidget);
        expect(find.textContaining('Películas'), findsWidgets);
        expect(find.text('Dar lectura de todo mi Drive'), findsOneWidget);
        expect(find.text('Elegir más en Google'), findsOneWidget);
        expect(find.text('No se encontraron vídeos'), findsNothing);
        await finish(tester);
      });
    }

    testWidgets('TV · un paso: OK, aceptar en el teléfono y la carpeta sale '
        'entera, con subcarpetas', (tester) async {
      await picked(['pelis']);
      await show(tester, library(), tvSurface);
      await key(tester, _ok);
      expect(askedFull, isTrue);
      expect(
          find.text('Para ver carpetas enteras, Rensi necesita leer tu Drive'),
          findsOneWidget);
      expect(find.textContaining('41235/drive'), findsOneWidget);

      server!.accept(await consent());
      await settle(tester);
      await settle(tester);
      expect(service.picksFiles, isFalse);
      expect(service.library.folders.map((f) => f.id), ['pelis']);
      expect({for (final v in service.library.videos) v.id}, {'a1', 'p1'});
      expect(service.library.byId('a1')!.subtitles.single.id, 'a1s');
      expect(find.text('Night Harbor (2019)'), findsWidgets);
      expect(find.text('Para ver carpetas enteras, Rensi necesita leer tu Drive'),
          findsNothing);

      // Ya se puede recorrer la carpeta con el mando.
      expect(find.byKey(const ValueKey('f:drive:explorar')), findsOneWidget);
      expect(find.byKey(const ValueKey('f:drive:todo')), findsNothing);
      await finish(tester);
    });

    testWidgets('TV · vídeos sueltos y una carpeta: se ven los vídeos y se '
        'ofrece ver la carpeta', (tester) async {
      await picked(['suelto', 'pelis']);
      expect(service.library.videos.single.id, 'suelto');
      await show(tester, library(), tvSurface);
      expect(find.byKey(const ValueKey('f:drive:todo')), findsOneWidget);
      expect(
          find.text('Para ver carpetas enteras, Rensi necesita leer tu Drive'),
          findsOneWidget);
      await finish(tester);
    });

    testWidgets('TV · solo vídeos sueltos: no se pide nada más',
        (tester) async {
      await picked(['suelto', 'a1']);
      await show(tester, library(), tvSurface);
      expect(find.byKey(const ValueKey('f:drive:todo')), findsNothing);
      expect(
          find.text('Para ver carpetas enteras, Rensi necesita leer tu Drive'),
          findsNothing);
      await finish(tester);
    });

    testWidgets('TV · sin red al leer: se dice y se puede reintentar',
        (tester) async {
      await consent();
      await service.refresh();
      await service.library.load();
      for (var i = 0; i < 8; i++) {
        drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      }
      // Los reintentos esperan al reloj de la prueba: avanza al pintar.
      final indexing =
          service.library.setFolders(const [DriveFolderRef('pelis', 'P')]);
      await show(tester, library(), tvSurface);
      await indexing;
      await settle(tester);
      expect(service.library.error?.error, DriveError.offline);
      expect(find.text('Reintentar'), findsOneWidget);
      drive.failures.clear();
      await key(tester, _ok);
      await settle(tester);
      expect(service.library.videos, hasLength(2));
      await finish(tester);
    });

    testWidgets('TV · de vídeos sueltos a carpetas: el contador coincide con '
        'lo marcado, los sueltos siguen y al reabrir se ve lo elegido',
        (tester) async {
      bool marked(String id) => tester
          .widget<RensiListRow>(find.byKey(ValueKey('f:drive-explorar:$id')))
          .selected;
      Future<void> tap(String k) async {
        await tester.tap(find.byKey(ValueKey(k)));
        await settle(tester);
        await settle(tester);
      }

      await picked(['suelto']);
      await consent();
      await service.refresh();
      expect(service.picksFiles, isFalse);
      await show(tester, library(), tvSurface);

      await tap('f:drive:carpetas');
      // Lo único elegido son los sueltos, y se ve: una fila marcada, cuenta 1.
      expect(find.text('Usar las elegidas (1)'), findsOneWidget);
      expect(find.text('Vídeos sueltos elegidos en Google (1)'), findsOneWidget);
      expect(marked('sueltos'), isTrue);
      expect(marked('root'), isFalse);

      // Se añade una carpeta: suma.
      await key(tester, _right); // entra en «Mi unidad»
      await tap('f:drive-explorar:pelis');
      expect(find.text('Usar las elegidas (2)'), findsOneWidget);
      await tap('f:drive-carpetas:guardar');
      expect({for (final v in service.library.videos) v.id},
          {'suelto', 'a1', 'p1'});

      // Al reabrir, lo mismo que se eligió.
      await tap('f:drive:carpetas');
      expect(find.text('Usar las elegidas (2)'), findsOneWidget);
      expect(marked('sueltos'), isTrue);
      expect(marked('root'), isFalse);
      // La carpeta elegida está dentro de «Mi unidad»: también se ve aquí.
      expect(marked('pelis'), isTrue);
      expect(
          tester.widgetList<RensiListRow>(find.byType(RensiListRow))
              .where((r) => r.selected),
          hasLength(2),
          reason: 'tantas filas marcadas como dice el contador');
      await key(tester, _right);
      await settle(tester);
      expect(marked('pelis'), isTrue);
      await back(tester);

      // «Mi unidad» entera: queda marcada ella, no sus subcarpetas una a una.
      await tap('f:drive-explorar:root');
      await tap('f:drive-carpetas:guardar');
      await tap('f:drive:carpetas');
      expect(marked('root'), isTrue);
      expect(service.library.folders.where((f) => !f.file).map((f) => f.id),
          ['pelis', 'root']);
      expect(service.library.pickedFolders, isEmpty);
      expect(service.library.videos, hasLength(3));
      // Los sueltos se siguen recordando: quitar «Mi unidad» no los borra.
      expect(marked('sueltos'), isTrue);
      expect(find.text('Usar las elegidas (3)'), findsOneWidget);
      await tap('f:drive-explorar:root');
      await tap('f:drive-carpetas:guardar');
      expect({for (final v in service.library.videos) v.id},
          {'suelto', 'a1', 'p1'});
      await finish(tester);
    });

    testWidgets('teléfono · un paso: solo se ofrece la lectura completa',
        (tester) async {
      await show(
        tester,
        DriveLibraryConnectScreen(
          service: service,
          fullOnly: true,
          openBrowser: (_) async => false,
        ),
        phoneSurface,
      );
      expect(find.text('Dar lectura de todo mi Drive'), findsOneWidget);
      expect(find.text('Elegir vídeos en Google'), findsNothing);
      await finish(tester);
    });
  });

  group('biblioteca con contenido', () {
    late List<String> played;

    setUp(() {
      played = [];
      drive
        ..addFolder('cine', 'Cine')
        ..addFolder('series', 'Series')
        ..addFolder('show', 'Puerto Gris', parent: 'series');
      void v(String id, String name, String parent) => drive.add(FakeFile(
          id: id, name: name, parents: [parent], bytes: List.filled(2000, 0)));
      for (var i = 0; i < 24; i++) {
        v('m$i', 'Título ${'$i'.padLeft(2, '0')} (2019).mkv', 'cine');
      }
      v('casa', 'Cumpleaños de Ana.mp4', 'cine');
      for (var s = 1; s <= 2; s++) {
        for (var e = 1; e <= 12; e++) {
          v('s${s}e$e',
              'Puerto Gris S0${s}E${'$e'.padLeft(2, '0')}.mkv', 'show');
        }
      }
    });

    Widget library() => DriveLibraryScreen(
          service: service,
          onPlay: (_, video) => played.add(video.id),
        );

    Future<void> indexed(WidgetTester tester) async {
      await grantLibrary();
      await service.library.load();
      await service.library.setFolders(const [
        DriveFolderRef('cine', 'Cine'),
        DriveFolderRef('series', 'Series'),
      ]);
    }

    Future<void> watched(String id, int minutes, {int day = 1}) =>
        WatchHistoryService().saveWatchHistory(WatchHistory(
          playlistId: DrivePlayback.playlistId,
          contentType: id.startsWith('s') ? ContentType.series : ContentType.vod,
          streamId: DrivePlayback.streamIdOf(id),
          seriesId: id.startsWith('s') ? 'drive:puerto gris' : null,
          watchDuration: Duration(minutes: minutes),
          totalDuration: const Duration(minutes: 100),
          lastWatched: DateTime(2026, 5, day),
          title: 'Visto $id',
        ));

    testWidgets('TV · elegir carpetas: OK marca, DERECHA entra, ATRÁS sube',
        (tester) async {
      await grantLibrary();
      await show(tester, library(), tvSurface);
      await key(tester, _ok); // «Elegir carpetas»
      expect(focused(), 'f:drive-explorar:root');
      expect(find.text('Usar las elegidas (0)'), findsOneWidget,
          reason: 'sin nada marcado, el contador está a cero');
      await key(tester, _right);
      expect(focused(), 'f:drive-explorar:cine');
      await key(tester, _ok);
      await key(tester, _down);
      expect(focused(), 'f:drive-explorar:series');
      await key(tester, _right);
      expect(focused(), 'f:drive-explorar:show');
      await back(tester);
      expect(focused(), 'f:drive-explorar:series',
          reason: 'al subir, el foco vuelve a la carpeta de la que se sale');
      await key(tester, _ok);
      expect(find.text('Usar las elegidas (2)'), findsOneWidget);
      await key(tester, _up);
      await key(tester, _up);
      expect(focused(), 'f:drive-carpetas:guardar');
      await key(tester, _ok);
      expect(service.library.folders.map((f) => f.id), ['cine', 'series']);
      expect(focused(), startsWith('f:drive'));
      expect(service.library.videos, hasLength(49));
      await finish(tester);
    });

    testWidgets('TV · una carpeta que ya no existe se dice y se puede quitar',
        (tester) async {
      await indexed(tester);
      drive.files.remove('series');
      await service.library.reindex();
      await show(tester, library(), tvSurface);
      expect(find.text('Carpetas no disponibles: Series'), findsOneWidget);
      expect(service.library.movies, hasLength(24));

      await tester.tap(find.byKey(const ValueKey('f:drive:carpetas')));
      for (var i = 0; i < 4 && focused() != 'f:drive-explorar:series'; i++) {
        await key(tester, _down);
      }
      expect(focused(), 'f:drive-explorar:series');
      expect(find.textContaining('No disponible'), findsWidgets);
      await key(tester, _right);
      expect(focused(), 'f:drive-explorar:series', reason: 'no se entra');
      await key(tester, _ok);
      expect(find.text('Usar las elegidas (1)'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('búsqueda y catálogo: Drive como una fuente más, y se abre',
        (tester) async {
      await indexed(tester);
      final all = await DriveCatalog.all(service: service);
      expect(all.map((m) => m.content.name),
          containsAll(['Título 00 (2019)', 'Puerto Gris']));
      expect(all, hasLength(25), reason: 'la serie cuenta una vez');
      Future<List<String>> find_(String q) async => [
            for (final m in await DriveCatalog.search(q, service: service))
              m.content.name,
          ];
      expect(await find_('gris puerto'), ['Puerto Gris']);
      expect(await find_('TITULO 03'), ['Título 03 (2019)']);
      expect(await find_('cumpleanos'), ['Cumpleaños de Ana']);
      expect(await find_('nada de esto'), isEmpty);
      expect(await find_('  '), isEmpty);

      late BuildContext context;
      await show(tester, Builder(builder: (c) {
        context = c;
        return const SizedBox();
      }), tvSurface);
      final serie =
          (await DriveCatalog.search('puerto', service: service)).single;
      unawaited(openDriveMatch(context, serie, service: service));
      await settle(tester);
      expect(find.byType(DriveTitleScreen), findsOneWidget);
      expect(focused(), 'f:drive-ficha:s1e1');
      final other = LocalContentMatch(
        playlist: Playlist(
            id: 'x',
            name: 'x',
            type: PlaylistType.m3u,
            createdAt: DateTime(2026)),
        content: serie.content,
      );
      if (!context.mounted) return;
      expect(await openDriveMatch(context, other, service: service), isFalse);
      await finish(tester);
    });

    testWidgets('TV · secciones, rejilla, ficha y reproducir', (tester) async {
      await indexed(tester);
      await watched('m3', 40);
      await show(tester, library(), tvSurface);
      expect(focused(), 'f:drive:resume');
      await key(tester, _down);
      expect(focused(), 'f:drive:movies');
      expect(find.text('Título 00 (2019)'), findsWidgets);
      await key(tester, _right);
      expect(focused(), startsWith('f:drive-titulo:m'));
      await key(tester, _down);
      await key(tester, _left);
      await key(tester, _left);
      await key(tester, _left);
      await key(tester, _left);
      await key(tester, _left);
      expect(focused(), 'f:drive:movies',
          reason: 'IZQUIERDA vuelve a la sección activa');
      await key(tester, _right);
      await key(tester, _ok);
      expect(focused(), 'f:drive-ficha:reproducir');
      await key(tester, _ok);
      expect(played, hasLength(1));
      await back(tester);
      expect(focused(), startsWith('f:drive-titulo:m'));
      await finish(tester);
    });

    testWidgets('TV · serie: el foco va al episodio que toca', (tester) async {
      await indexed(tester);
      await watched('s1e12', 98);
      await show(tester, library(), tvSurface);
      while (focused() != 'f:drive:series') {
        await key(tester, _down);
      }
      await key(tester, _right);
      await key(tester, _ok);
      // Terminó la T1: toca el primero de la T2.
      expect(focused(), 'f:drive-ficha:s2e1');
      await key(tester, _ok);
      expect(played, ['s2e1']);
      await key(tester, _up);
      expect(focused(), startsWith('f:drive-ficha:t'));
      await finish(tester);
    });

    testWidgets('TV · ficha de película a medias: reanudar o de cero',
        (tester) async {
      await indexed(tester);
      await watched('m0', 40);
      await show(tester, library(), tvSurface);
      await key(tester, _down);
      await key(tester, _right);
      await key(tester, _ok);
      expect(find.text('Reanudar · 40:00'), findsOneWidget);
      await key(tester, _right);
      expect(focused(), 'f:drive-ficha:cero');
      await finish(tester);
    });

    testWidgets('TV · explorar y reproducir un archivo suelto',
        (tester) async {
      await indexed(tester);
      await show(tester, library(), tvSurface);
      while (focused() != 'f:drive:explorar') {
        await key(tester, _down);
      }
      await key(tester, _ok);
      await key(tester, _ok); // Mi unidad
      await key(tester, _ok); // Cine
      expect(focused(), 'f:drive-explorar:casa');
      await key(tester, _ok);
      expect(played, ['casa']);
      await finish(tester);
    });

    testWidgets('teléfono · secciones, rejilla y explorador', (tester) async {
      await indexed(tester);
      await show(tester, library(), phoneSurface);
      expect(find.text('Título 00 (2019)'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('f:drive:series')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('f:drive-titulo:puerto gris')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('f:drive-ficha:s1e1')));
      expect(played, ['s1e1']);
      await back(tester);
      await tester.tap(find.byKey(const ValueKey('f:drive:carpetas')));
      await settle(tester);
      // Tocar la fila entra (no hay DERECHA) y la casilla marca.
      await tester.tap(find.text('Mi unidad'));
      await settle(tester);
      expect(find.text('Cine'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('f:drive-elegir:cine')));
      await settle(tester);
      expect(find.text('Usar las elegidas (1)'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('texto al 130 % en alemán, árabe y ruso: sin desbordes',
        (tester) async {
      await indexed(tester);
      await watched('m0', 40);
      for (final lang in ['de', 'ar', 'ru', 'hi']) {
        for (final (surface, screen) in [
          (tvSurface, library()),
          (phoneSurface, library()),
          (tvSurface, DriveBackupScreen(service: service)),
          (phoneSurface, DriveBackupScreen(service: service)),
        ]) {
          await pumpDesign(
            tester,
            MediaQuery.withClampedTextScaling(
                minScaleFactor: 1.3, maxScaleFactor: 1.3, child: screen),
            surface: surface,
            raw: true,
            locale: Locale(lang),
          );
          await settle(tester);
          expect(tester.takeException(), isNull, reason: '$lang $surface');
        }
      }
      await finish(tester);
    });
  });

  group('vincular con código y QR, sin pegar', () {
    final opened = <Uri>[];
    var pageUp = true;
    bool? result;

    setUp(() {
      opened.clear();
      pageUp = true;
      result = null;
      auth = fakeAuth(drive, config: pairConfig);
      service = newService();
      void v(String id, String name) => drive.add(FakeFile(
          id: id, name: name, parents: const ['root'], bytes: List.filled(9, 0)));
      v('v1', 'Night Harbor (2019).mkv');
      v('v2', 'Ocean Drive (2004).mkv');
      v('v3', 'Quiet River (2011).mp4');
    });

    Widget pair({VoidCallback? other}) => DrivePairScreen(
          service: service,
          pageResponds: (_) async => pageUp,
          openBrowser: (u) async {
            opened.add(u);
            return true;
          },
          onOtherWays: other,
          countEvery: const Duration(seconds: 2),
        );

    /// Abre la pantalla sobre otra y apunta con qué vuelve.
    Future<void> open(WidgetTester tester, Widget screen, Size surface,
        {Locale locale = const Locale('es'), double scale = 1}) async {
      await pumpDesign(
        tester,
        MediaQuery.withClampedTextScaling(
          minScaleFactor: scale,
          maxScaleFactor: scale,
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await Navigator.of(context)
                  .push<bool>(MaterialPageRoute(builder: (_) => screen)),
              child: const Text('abrir'),
            ),
          ),
        ),
        surface: surface,
        raw: true,
        locale: locale,
      );
      addTearDown(() => service.scheduler.stop());
      await tester.tap(find.text('abrir'));
      await settle(tester);
    }

    String qr(WidgetTester tester) =>
        tester.widget<DriveQr>(find.byType(DriveQr)).data;

    Future<void> accept(WidgetTester tester) async {
      drive.approveDevices();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    }

    String count(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('drive-vincular:cuenta')))
        .data!;

    testWidgets('TV: código y QR, se vincula sola y cuenta los vídeos elegidos',
        (tester) async {
      await open(tester, pair(), tvSurface);
      final code = drive.lastUserCode;
      expect(find.text(code), findsOneWidget);
      // El QR lleva a la página con el código puesto; nada más.
      expect(qr(tester), '$pairPage#c=$code&l=es');
      // Nada que escribir en la tele.
      expect(find.byType(EditableText), findsNothing);
      expect(find.textContaining('Conectar la tele'), findsOneWidget);
      expect(find.textContaining('Elegir mis vídeos'), findsOneWidget);
      expect(find.textContaining('misma wifi'), findsOneWidget);
      expect(find.textContaining('caduca en 29:'), findsOneWidget);
      expect(focused(), 'f:drive-vincular:cancelar');

      await accept(tester);
      expect(find.text('Tele vinculada'), findsOneWidget);
      expect(find.text('Cuenta: ${drive.account}'), findsOneWidget);
      expect(count(tester), 'Aún no has elegido ningún vídeo.');
      expect(focused(), 'f:drive-vincular:listo');
      // Ya vinculada el QR solo sirve para elegir: no lleva código.
      expect(qr(tester), '$pairPage#l=es');
      final t = (await auth.tokens(DriveGrant.library))!;
      expect(t.viaDevice, isTrue);
      expect(service.libraryConnected, isTrue);
      expect(service.picksFiles, isTrue);
      expect(service.backupConnected, isFalse);

      // La persona marca dos vídeos en la página; la tele lo ve sola.
      drive.webPick(['v1', 'v2']);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(count(tester), 'Vídeos encontrados: 2');
      drive.webPick(['v3']);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(count(tester), 'Vídeos encontrados: 3');

      await key(tester, _ok); // «Listo»
      expect(find.byType(DrivePairScreen), findsNothing);
      expect(result, isTrue);
      await finish(tester);
    });

    testWidgets('TV: el mando recorre los botones y OK pide otro código',
        (tester) async {
      var others = 0;
      await open(tester, pair(other: () => others++), tvSurface);
      final first = drive.lastUserCode;
      expect(focused(), 'f:drive-vincular:cancelar');
      await key(tester, _right);
      expect(focused(), 'f:drive-vincular:otro');
      await key(tester, _right);
      expect(focused(), 'f:drive-vincular:otras');
      await key(tester, _ok);
      expect(others, 1);
      await key(tester, _left);
      expect(focused(), 'f:drive-vincular:otro');
      await key(tester, _ok);
      expect(drive.lastUserCode, isNot(first));
      expect(find.text(drive.lastUserCode), findsOneWidget);
      expect(find.text(first), findsNothing);
      expect(qr(tester), contains('c=${drive.lastUserCode}'));
      await finish(tester);
    });

    testWidgets('ATRÁS cancela: deja de preguntar a Google y no vincula',
        (tester) async {
      await open(tester, pair(), tvSurface);
      await tester.pump(const Duration(seconds: 3));
      await back(tester);
      expect(find.byType(DrivePairScreen), findsNothing);
      expect(result, isNot(true));
      final polls = drive.devicePolls.length;
      expect(polls, greaterThan(0));
      drive.approveDevices();
      await tester.pump(const Duration(seconds: 30));
      expect(drive.devicePolls, hasLength(polls));
      expect(await auth.tokens(DriveGrant.library), isNull);
      await finish(tester);
    });

    testWidgets('ATRÁS ya vinculada cuenta como hecho y para de contar',
        (tester) async {
      await open(tester, pair(), tvSurface);
      await accept(tester);
      await back(tester);
      expect(find.byType(DrivePairScreen), findsNothing);
      expect(result, isTrue);
      final lists = drive.log.where((l) => l.endsWith('/files')).length;
      await tester.pump(const Duration(minutes: 2));
      expect(drive.log.where((l) => l.endsWith('/files')).length, lists);
      await finish(tester);
    });

    testWidgets('permiso denegado: lo explica y OK da otro código',
        (tester) async {
      await open(tester, pair(), tvSurface);
      drive.denyDevices();
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(find.text('No se dio permiso en Google.'), findsOneWidget);
      expect(find.byType(DriveQr), findsNothing);
      await key(tester, _ok);
      expect(find.text(drive.lastUserCode), findsOneWidget);
      expect(find.byType(DriveQr), findsOneWidget);
      await finish(tester);
    });

    testWidgets('código caducado: lo dice y OK da otro', (tester) async {
      await open(tester, pair(), tvSurface);
      final first = drive.lastUserCode;
      drive.expireDevices();
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(find.text('El código caducó. Pide otro.'), findsOneWidget);
      expect(find.text(first), findsNothing);
      await key(tester, _ok);
      expect(find.text(drive.lastUserCode), findsOneWidget);
      // Y el segundo sí vincula.
      await accept(tester);
      expect(find.text('Tele vinculada'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('aceptar sin la casilla de Drive: lo dice y no vincula',
        (tester) async {
      drive.deviceWithoutDrive = true;
      await open(tester, pair(), tvSurface);
      await accept(tester);
      expect(find.text('Tele vinculada'), findsNothing);
      expect(find.byType(DriveQr), findsNothing);
      expect(service.libraryConnected, isFalse);
      drive.deviceWithoutDrive = false;
      await key(tester, _ok); // «Generar otro código» tiene el foco
      expect(find.text(drive.lastUserCode), findsOneWidget);
      await finish(tester);
    });

    testWidgets('sin red al pedir el código: lo dice y reintenta',
        (tester) async {
      drive.failures.add(('/device/code', FakeResponse(0, const [])));
      await open(tester, pair(), tvSurface);
      expect(find.text('Sin conexión con Google. Revisa la red.'),
          findsOneWidget);
      await key(tester, _ok);
      expect(find.text(drive.lastUserCode), findsOneWidget);
      await finish(tester);
    });

    testWidgets('sin red mientras espera: avisa, sigue sola y se recupera',
        (tester) async {
      await open(tester, pair(), tvSurface);
      const note = ValueKey('drive-vincular:sin-red');
      expect(find.byKey(note), findsNothing);
      drive.failures.addAll([
        for (var i = 0; i < 3; i++) ('/token', FakeResponse(0, const [])),
      ]);
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(find.byKey(note), findsOneWidget);
      expect(find.text(drive.lastUserCode), findsOneWidget,
          reason: 'el código sigue valiendo');
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.byKey(note), findsNothing);
      await accept(tester);
      expect(find.text('Tele vinculada'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('sin red ya vinculada: avisa y conserva la última cuenta',
        (tester) async {
      await open(tester, pair(), tvSurface);
      await accept(tester);
      drive.webPick(['v1']);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(count(tester), 'Vídeos encontrados: 1');
      drive.failures.addAll([
        for (var i = 0; i < 40; i++) ('/drive/v3/files', FakeResponse(0, const [])),
      ]);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.byKey(const ValueKey('drive-vincular:sin-red')),
          findsOneWidget);
      expect(count(tester), 'Vídeos encontrados: 1');
      drive.failures.clear();
      drive.webPick(['v2']);
      await tester.pump(const Duration(seconds: 40));
      await settle(tester);
      expect(find.byKey(const ValueKey('drive-vincular:sin-red')),
          findsNothing);
      expect(count(tester), 'Vídeos encontrados: 2');
      await finish(tester);
    });

    testWidgets('sin cambios, cada vez se pregunta más despacio (tope 30 s)',
        (tester) async {
      await open(tester, pair(), tvSurface);
      await accept(tester);
      int lists() => drive.log.where((l) => l.endsWith('/files')).length;
      final start = lists();
      await tester.pump(const Duration(minutes: 5));
      final quiet = lists() - start;
      // A ritmo fijo de 2 s serían 150; con retroceso, una cada 30 s al final.
      expect(quiet, inInclusiveRange(9, 20));
      await finish(tester);
    });

    testWidgets('página no disponible: el QR va a Google con el código puesto',
        (tester) async {
      pageUp = false;
      await open(tester, pair(), tvSurface);
      const note = ValueKey('drive-vincular:sin-pagina');
      expect(find.byKey(note), findsOneWidget);
      expect(qr(tester),
          'https://www.google.com/device?user_code=${drive.lastUserCode}');
      expect(find.textContaining('Elegir mis vídeos'), findsNothing);
      await accept(tester);
      expect(find.text('Tele vinculada'), findsOneWidget);
      // Sin página no hay dónde elegir: se dice y se puede reintentar.
      expect(find.byType(DriveQr), findsNothing);
      expect(find.byKey(note), findsOneWidget);
      pageUp = true;
      await tester.tap(find.byKey(const ValueKey('f:drive-vincular:reintentar')));
      await settle(tester);
      expect(find.byKey(note), findsNothing);
      expect(qr(tester), '$pairPage#l=es');
      await finish(tester);
    });

    testWidgets('si no se sabe si la página responde, se confía en ella',
        (tester) async {
      await open(
        tester,
        DrivePairScreen(
          service: service,
          pageResponds: (_) async => throw const SocketException('x'),
        ),
        tvSurface,
      );
      expect(qr(tester), startsWith(pairPage));
      await finish(tester);
    });

    testWidgets('cuenta equivocada: se ve cuál es y se puede vincular otra',
        (tester) async {
      await open(tester, pair(), tvSurface);
      await accept(tester);
      expect(find.text('Cuenta: ${drive.account}'), findsOneWidget);
      expect(find.textContaining('misma cuenta de Google'), findsOneWidget);
      final first = (await auth.tokens(DriveGrant.library))!.refreshToken;
      drive.account = 'otra@example.org';
      await key(tester, _right);
      expect(focused(), 'f:drive-vincular:otra-cuenta');
      await key(tester, _ok);
      expect(find.text(drive.lastUserCode), findsOneWidget);
      expect(qr(tester), contains('c=${drive.lastUserCode}'));
      // Salir sin aceptar el código nuevo: la cuenta anterior sigue valiendo.
      await back(tester);
      expect(result, isTrue);
      expect((await auth.tokens(DriveGrant.library))!.refreshToken, first);
      await tester.tap(find.text('abrir'));
      await settle(tester);
      expect(find.text('Cuenta: persona@example.org'), findsOneWidget);
      await key(tester, _right);
      await key(tester, _ok);
      await accept(tester);
      expect(find.text('Cuenta: otra@example.org'), findsOneWidget);
      expect((await auth.tokens(DriveGrant.library))!.refreshToken,
          isNot(first));
      // Con vídeos ya no hace falta la pista.
      drive.webPick(['v1']);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(find.textContaining('misma cuenta de Google'), findsNothing);
      await finish(tester);
    });

    testWidgets('ya vinculada: se abre para elegir más, sin otro código',
        (tester) async {
      // Como quedó tras vincular con código otro día.
      final g = drive.grant();
      await auth.save(
        DriveGrant.library,
        DriveTokens(
          accessToken: g['access_token'] as String,
          refreshToken: g['refresh_token'] as String,
          expiresAt: drive.now().add(const Duration(hours: 1)),
          scopes: const {DriveScopes.file},
          account: drive.account,
          viaDevice: true,
        ),
      );
      await service.refresh();
      drive.webPick(['v1']);
      final asked = drive.log.where((l) => l.contains('device/code')).length;
      await open(tester, pair(), tvSurface);
      expect(find.text('Tele vinculada'), findsOneWidget);
      expect(count(tester), 'Vídeos encontrados: 1');
      expect(qr(tester), '$pairPage#l=es');
      expect(drive.log.where((l) => l.contains('device/code')).length, asked);
      expect(focused(), 'f:drive-vincular:listo');
      await finish(tester);
    });

    testWidgets('permiso retirado en Google mientras se elige: pide reconectar',
        (tester) async {
      await open(tester, pair(), tvSurface);
      await accept(tester);
      drive.revokeAll();
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(find.text('Tele vinculada'), findsNothing);
      expect(service.libraryConnected, isFalse);
      await key(tester, _ok); // otro código
      expect(find.text(drive.lastUserCode), findsOneWidget);
      // Sin permiso, salir ya no cuenta como vinculada.
      await back(tester);
      expect(result, isNot(true));
      await finish(tester);
    });

    testWidgets('teléfono: abre la página con el código; sin QR',
        (tester) async {
      await open(tester, pair(), phoneSurface);
      expect(find.byType(DriveQr), findsNothing);
      expect(find.text(drive.lastUserCode), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('f:drive-vincular:abrir')));
      await settle(tester);
      expect('${opened.single}', '$pairPage#c=${drive.lastUserCode}&l=es');
      await accept(tester);
      expect(find.text('Cuenta vinculada'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('f:drive-vincular:elegir')));
      expect('${opened.last}', '$pairPage#l=es');
      await finish(tester);
    });

    testWidgets('lector de pantalla: código letra a letra, QR y estado',
        (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, pair(), tvSurface);
      expect(
          find.bySemanticsLabel(drive.lastUserCode.split('').join(' ')),
          findsOneWidget);
      expect(find.bySemanticsLabel('Código QR para abrir en el teléfono'),
          findsOneWidget);
      await accept(tester);
      expect(
          find.bySemanticsLabel(
              'Código QR para elegir más vídeos en el teléfono'),
          findsOneWidget);
      final live = tester.getSemantics(
          find.byKey(const ValueKey('drive-vincular:cuenta')));
      expect(live.flagsCollection.isLiveRegion, isTrue);
      handle.dispose();
      await finish(tester);
    });

    testWidgets('a tres metros: código enorme y pasos en letra grande',
        (tester) async {
      await open(tester, pair(), tvSurface);
      final code = tester.widget<Text>(find.text(drive.lastUserCode));
      expect(code.style!.fontSize, greaterThanOrEqualTo(44));
      final step = tester.widget<Text>(
          find.textContaining('Escanea el código con la cámara'));
      final large = RensiType.of(tester.element(find.byType(DrivePairScreen)))
          .bodyLarge
          .fontSize!;
      expect(step.style!.fontSize, large);
      expect(tester.getSize(find.byType(DriveQr)).shortestSide,
          greaterThanOrEqualTo(240));
      await finish(tester);
    });

    testWidgets(
        'los diez idiomas, al 130 %, TV y teléfono, en cada estado: sin desbordes',
        (tester) async {
      for (final locale in AppLocalizations.supportedLocales) {
        for (final surface in [tvSurface, phoneSurface]) {
          for (final down in [false, true]) {
            pageUp = !down;
            final why = '${locale.languageCode} $surface página=$pageUp';
            resetDriveStorage();
            auth = fakeAuth(drive, config: pairConfig);
            service = newService();
            await open(tester, pair(other: () {}), surface,
                locale: locale, scale: 1.3);
            expect(tester.takeException(), isNull, reason: 'código · $why');
            expect(
                Directionality.of(tester.element(find.byType(DrivePairScreen))),
                locale.languageCode == 'ar'
                    ? TextDirection.rtl
                    : TextDirection.ltr);
            await accept(tester);
            expect(tester.takeException(), isNull, reason: 'vinculada · $why');
            drive.denyDevices();
            await tester.tap(
                find.byKey(const ValueKey('f:drive-vincular:otra-cuenta')));
            await settle(tester);
            drive.denyDevices();
            await tester.pump(const Duration(seconds: 2));
            await settle(tester);
            expect(tester.takeException(), isNull, reason: 'error · $why');
            service.scheduler.stop();
            service.sync.stop();
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 1));
          }
        }
      }
      await finish(tester);
    });

    testWidgets('derecha a izquierda: el QR pasa al otro lado', (tester) async {
      await open(tester, pair(), tvSurface);
      final ltr = tester.getCenter(find.byType(DriveQr)).dx;
      await tester.pumpWidget(const SizedBox());
      await open(tester, pair(), tvSurface, locale: const Locale('ar'));
      final rtl = tester.getCenter(find.byType(DriveQr)).dx;
      expect(ltr, greaterThan(tvSurface.width / 2));
      expect(rtl, lessThan(tvSurface.width / 2));
      await finish(tester);
    });

    group('por dónde se entra', () {
      _FakeConsentServer? server;
      Widget connect({bool fullOnly = false}) => DriveLibraryConnectScreen(
            service: service,
            fullOnly: fullOnly,
            createServer: (texts) =>
                server = _FakeConsentServer(auth: auth, texts: texts),
            openBrowser: (_) async => false,
          );
      setUp(() => server = null);

      testWidgets('TV con página: código y QR; el camino anterior, de reserva',
          (tester) async {
        await open(tester, connect(), tvSurface);
        expect(find.byType(DrivePairScreen), findsOneWidget);
        expect(server, isNull, reason: 'no se abre el servidor local');
        expect(find.text(drive.lastUserCode), findsOneWidget);
        await tester
            .tap(find.byKey(const ValueKey('f:drive-vincular:otras')));
        await settle(tester);
        expect(find.byType(DrivePairScreen), findsNothing);
        expect(server, isNotNull);
        expect(find.textContaining('http://192.168.1.20:41235/drive'),
            findsOneWidget);
        // Y el código que quedó atrás deja de sondearse.
        final polls = drive.devicePolls.length;
        await tester.pump(const Duration(seconds: 10));
        expect(drive.devicePolls, hasLength(polls));
        await finish(tester);
      });

      testWidgets('leer el Drive entero no cabe en el código: camino anterior',
          (tester) async {
        await open(tester, connect(fullOnly: true), tvSurface);
        expect(find.byType(DrivePairScreen), findsNothing);
        expect(server, isNotNull);
        await finish(tester);
      });

      testWidgets('teléfono: sigue con su navegador, que ya vuelve solo',
          (tester) async {
        await open(tester, connect(), phoneSurface);
        expect(find.byType(DrivePairScreen), findsNothing);
        expect(find.text('Elegir vídeos en Google'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('sin la dirección de la página la opción no aparece',
          (tester) async {
        auth = fakeAuth(drive);
        service = newService();
        await open(tester, connect(), tvSurface);
        expect(find.byType(DrivePairScreen), findsNothing);
        expect(server, isNotNull);
        await finish(tester);
      });

      testWidgets('sin cliente de escritorio: solo código, en TV y en teléfono',
          (tester) async {
        for (final surface in [tvSurface, phoneSurface]) {
          resetDriveStorage();
          auth = fakeAuth(drive,
              config: const DriveConfig(
                tvClient: DriveOAuthClient(id: 'tv', secret: 's'),
                apiBase: 'http://fake',
                oauthBase: 'http://fake',
                linkPage: pairPage,
              ));
          service = newService();
          await open(tester, connect(), surface);
          expect(find.byType(DrivePairScreen), findsOneWidget);
          expect(find.byKey(const ValueKey('f:drive-vincular:otras')),
              findsNothing);
          service.scheduler.stop();
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 1));
        }
        await finish(tester);
      });

      testWidgets('de punta a punta: vincular, elegir y ver la biblioteca',
          (tester) async {
        await show(
          tester,
          DriveLibraryScreen(
            service: service,
            onPlay: (_, __) {},
            connectScreen: (fullOnly) => connect(fullOnly: fullOnly),
          ),
          tvSurface,
        );
        await key(tester, _ok); // «Conectar» tiene el foco
        expect(find.byType(DrivePairScreen), findsOneWidget);
        await accept(tester);
        drive.webPick(['v1', 'v2']);
        await tester.pump(const Duration(seconds: 4));
        await settle(tester);
        expect(count(tester), 'Vídeos encontrados: 2');
        await key(tester, _ok);
        await settleReal(tester, () => !service.library.isIndexing);
        expect([for (final v in service.library.videos) v.id]..sort(),
            ['v1', 'v2']);
        expect(find.textContaining('Night Harbor'), findsWidgets);
        await finish(tester);
      });
    });

    group('quien ya tenía carpetas enteras (lectura de todo el Drive)', () {
      _FakeConsentServer? server;
      setUp(() async {
        server = null;
        drive.addFolder('pelis', 'Películas');
        await UserPreferences.setDriveAccountLabel(drive.account);
        await service.library.load();
        await service.library.setFolders(const [DriveFolderRef('pelis', 'Películas')]);
        await service.refresh();
        expect(service.libraryConnected, isFalse);
      });

      Widget connect() => DriveLibraryConnectScreen(
            service: service,
            createServer: (texts) =>
                server = _FakeConsentServer(auth: auth, texts: texts),
            openBrowser: (_) async => false,
          );

      testWidgets('reconectar va por el camino que lee el Drive entero',
          (tester) async {
        await open(tester, connect(), tvSurface);
        expect(find.byType(DrivePairScreen), findsNothing);
        expect(server, isNotNull);
        expect(drive.log.where((l) => l.contains('device/code')), isEmpty);
        expect([for (final f in service.library.folders) f.id], ['pelis']);
        await finish(tester);
      });

      testWidgets('desde la biblioteca: reconectar no cambia las carpetas',
          (tester) async {
        await show(
          tester,
          DriveLibraryScreen(
            service: service,
            onPlay: (_, __) {},
            connectScreen: (fullOnly) => connect(),
          ),
          tvSurface,
        );
        await key(tester, _ok);
        expect(find.byType(DrivePairScreen), findsNothing);
        expect(server, isNotNull);
        await back(tester);
        expect([for (final f in service.library.folders) f.id], ['pelis']);
        await finish(tester);
      });

      Future<void> pickOnlyBuild() async {
        auth = fakeAuth(drive,
            config: const DriveConfig(
              tvClient: DriveOAuthClient(id: 'tv', secret: 's'),
              apiBase: 'http://fake',
              oauthBase: 'http://fake',
              linkPage: pairPage,
            ));
        service = newService();
        await service.library.load();
      }

      Widget library() => DriveLibraryScreen(
            service: service,
            onPlay: (_, __) {},
            connectScreen: (fullOnly) => DriveLibraryConnectScreen(
              service: service,
              fullOnly: fullOnly,
              createServer: (texts) =>
                  server = _FakeConsentServer(auth: auth, texts: texts),
              openBrowser: (_) async => false,
            ),
          );

      List<String> folderIds() =>
          [for (final f in service.library.folders) f.id];
      List<String> videoIds() =>
          [for (final v in service.library.videos) v.id]..sort();

      testWidgets(
          'sin cliente de escritorio: lo marcado aparece, las carpetas se '
          'recuerdan y no se ofrece leer todo el Drive', (tester) async {
        await pickOnlyBuild();
        await show(tester, library(), tvSurface);
        await key(tester, _ok);
        expect(find.byType(DrivePairScreen), findsOneWidget);
        await accept(tester);
        await key(tester, _ok); // «Listo», sin haber marcado nada
        await settleReal(tester, () => !service.library.isIndexing);
        expect(service.picksFiles, isTrue);
        expect(folderIds(), ['__picked__', 'pelis']);
        expect(videoIds(), isEmpty);
        // Vacía: dice qué carpeta no abre, por qué, y la única salida que hay.
        expect(find.text('Rensi solo ve los vídeos que marcas en Google'),
            findsOneWidget);
        expect(
            find.textContaining(
                'Con el permiso actual no se pueden abrir: Películas'),
            findsOneWidget);
        expect(find.textContaining('no puede leer carpetas enteras'),
            findsOneWidget);
        expect(find.text('Dar lectura de todo mi Drive'), findsNothing);
        expect(find.text('Elegir más en Google'), findsOneWidget);

        // La salida: elegir en Google. Marca dos vídeos y aparecen.
        await key(tester, _ok);
        expect(find.byType(DrivePairScreen), findsOneWidget);
        expect(find.text('Tele vinculada'), findsOneWidget);
        drive.webPick(['v1', 'v2']);
        await tester.pump(const Duration(seconds: 4));
        await settle(tester);
        expect(count(tester), 'Vídeos encontrados: 2');
        await key(tester, _ok); // «Listo»
        await settleReal(tester, () => !service.library.isIndexing);
        expect(videoIds(), ['v1', 'v2']);
        expect(folderIds(), ['__picked__', 'pelis'],
            reason: 'la carpeta entera se recuerda');
        expect(find.textContaining('Night Harbor'), findsWidgets);
        // Con vídeos a la vista sigue diciendo qué no se abre, sin ofrecer lo
        // que esta compilación no puede pedir.
        expect(
            find.textContaining(
                'Con el permiso actual no se pueden abrir: Películas'),
            findsOneWidget);
        expect(find.text('Dar lectura de todo mi Drive'), findsNothing);
        expect(find.text('Elegir más en Google'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets(
          'compilación oficial: reconectar por el camino anterior eligiendo '
          'vídeos en Google también los enseña, y ofrece leer todo',
          (tester) async {
        drive.add(FakeFile(
            id: 'p1',
            name: 'Ocean Deep (2001).mkv',
            parents: const ['pelis'],
            bytes: List.filled(9, 0)));
        await show(tester, library(), tvSurface);
        await key(tester, _ok);
        expect(find.byType(DrivePairScreen), findsNothing);
        // En el teléfono pulsa «Elegir vídeos en Google» y marca dos.
        final r = auth.startConsent('http://127.0.0.1:8976/', pick: true);
        final t = await auth.finishConsent(
            r, r.readCode('${drive.consent(r.url, picks: ['v1', 'v2'])}'));
        server!.accept(t);
        await settleReal(tester,
            () => service.picksFiles && !service.library.isIndexing);
        expect(folderIds(), ['__picked__', 'pelis']);
        expect(videoIds(), ['v1', 'v2']);
        expect(
            find.textContaining(
                'Con el permiso actual no se pueden abrir: Películas'),
            findsOneWidget);
        expect(find.text('Dar lectura de todo mi Drive'), findsOneWidget);

        // La salida: dar lectura de todo. La carpeta vuelve sola, con lo suyo.
        final full = auth.startConsent('http://127.0.0.1:8976/');
        await auth.finishConsent(
            full, full.readCode('${drive.consent(full.url)}'));
        await service.onConnected(DriveGrant.library);
        expect(service.picksFiles, isFalse);
        expect(await service.library.adoptPickedFolders(), isTrue);
        await settleReal(tester, () => !service.library.isIndexing);
        expect(folderIds(), contains('pelis'));
        expect(folderIds(), isNot(contains('__picked__')));
        expect(videoIds(), containsAll(['p1', 'v1', 'v2']));
        await finish(tester);
      });
    });

    testWidgets(
        'permiso de «solo lo elegido» del camino anterior: elegir más, sin otro código',
        (tester) async {
      // Nació del cliente de escritorio, con el selector de Google.
      final g = drive.grant();
      await auth.save(
        DriveGrant.library,
        DriveTokens(
          accessToken: g['access_token'] as String,
          refreshToken: g['refresh_token'] as String,
          expiresAt: drive.now().add(const Duration(hours: 1)),
          scopes: const {DriveScopes.file},
          account: drive.account,
        ),
      );
      await service.refresh();
      drive.webPick(['v1']);
      await open(tester, pair(), tvSurface);
      expect(find.text('Tele vinculada'), findsOneWidget);
      expect(count(tester), 'Vídeos encontrados: 1');
      expect(qr(tester), '$pairPage#l=es');
      expect(drive.log.where((l) => l.contains('device/code')), isEmpty);
      expect((await auth.tokens(DriveGrant.library))!.viaDevice, isFalse,
          reason: 'se sigue renovando con su cliente');
      await back(tester);
      expect(result, isTrue);
      await finish(tester);
    });

    testWidgets('página publicada sin configurar: se trata como no disponible',
        (tester) async {
      fakePageConfig = fakePageEmpty;
      await open(tester, DrivePairScreen(service: service), tvSurface);
      expect(find.byKey(const ValueKey('drive-vincular:sin-pagina')),
          findsOneWidget);
      expect(qr(tester), startsWith('https://www.google.com/device?user_code='));
      await finish(tester);
    });

    testWidgets('un fallo ajeno a Google al guardar la cuenta no deja colgado',
        (tester) async {
      final broken = _BrokenService(auth: auth, library: service.library);
      await open(
          tester,
          DrivePairScreen(service: broken, pageResponds: (_) async => true),
          tvSurface);
      await accept(tester);
      expect(find.text('Tele vinculada'), findsOneWidget);
      expect((await auth.tokens(DriveGrant.library))!.viaDevice, isTrue);
      broken.scheduler.stop();
      await finish(tester);
    });

    test('copia y restauración: el permiso no viaja; la cuenta y lo elegido, sí',
        () {
      final secret = PrefsRegistry.findSecret('drive.tokens.library')!;
      expect(secret.scope.travels, isFalse);
      expect(PrefsRegistry.find('drive_folders')!.scope.travels, isTrue);
      expect(PrefsRegistry.find('drive_account_label')!.scope.travels, isTrue);
    });

    testWidgets('tras restaurar en otra tele: reconectar es otro código y QR',
        (tester) async {
      // Lo que trae la copia: la cuenta y «lo elegido en Google», sin permiso.
      await UserPreferences.setDriveAccountLabel(drive.account);
      drive.webPick(['v1']);
      await service.library.load();
      await service.library.setFolders(const [DriveFolderRef.picked]);
      await service.refresh();
      expect(service.lostAccount, drive.account);
      expect(service.libraryConnected, isFalse);

      await open(
          tester,
          DriveLibraryConnectScreen(
              service: service, openBrowser: (_) async => false),
          tvSurface);
      expect(find.byType(DrivePairScreen), findsOneWidget);
      await accept(tester);
      // Misma cuenta, mismo proyecto: lo elegido antes se ve sin volver a elegir.
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(count(tester), 'Vídeos encontrados: 1');
      expect(service.lostAccount, isEmpty);
      await finish(tester);
    });
  });
}
