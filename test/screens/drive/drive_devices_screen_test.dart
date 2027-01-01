import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/drive/drive_backup_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_devices_screen.dart';
import 'package:rensi_iptv/screens/settings/drive_settings_card.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';

import '../../design/design_harness.dart';
import '../../helpers/test_database.dart';
import '../../services/drive/drive_test_support.dart';
import 'memory_stores.dart';

const _down = LogicalKeyboardKey.arrowDown;
const _up = LogicalKeyboardKey.arrowUp;
const _right = LogicalKeyboardKey.arrowRight;
const _left = LogicalKeyboardKey.arrowLeft;
const _ok = LogicalKeyboardKey.select;

void main() {
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late DriveService service;
  late AppDatabase db;

  setUpAll(loadDesignFonts);

  setUp(() async {
    DeviceModel.override = 'Hisense 65';
    addTearDown(() => DeviceModel.override = null);
    resetDriveStorage();
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
    db = createTestDatabase();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    drive = FakeGoogleDrive()..accessLifetime = const Duration(days: 365);
    auth = fakeAuth(drive);
    Future<DriveDevice> device() async =>
        DriveDevice(id: 'tv-1', name: (await DriveDevice.current()).name);
    service = DriveService(
      auth: auth,
      backup:
          DriveBackup(auth: auth, device: device, retryDelay: Duration.zero),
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
        device: device,
        // Sin rondas ni reintentos a su aire: el test decide cuándo.
        timing: const DriveSyncTiming(
          start: Duration(days: 1),
          interval: Duration(days: 1),
          retry: Duration(days: 1),
          retryMax: Duration(days: 1),
        ),
      ),
    );
  });

  tearDown(() async {
    service.scheduler.stop();
    service.sync.stop();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// La sincronización lee la base de datos: hace falta tiempo de verdad.
  Future<void> settleReal(WidgetTester tester, bool Function() until) async {
    for (var i = 0; i < 500 && !until(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(until(), isTrue);
    await settle(tester);
  }

  Future<void> idle(WidgetTester tester) =>
      settleReal(tester, () => !service.sync.isRunning);

  Future<void> show(WidgetTester tester, Widget screen, Size surface) async {
    await pumpDesign(tester, screen, surface: surface, raw: true);
    await settle(tester);
  }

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

  Future<void> grant({bool passphrase = true}) async {
    await connect(drive, auth, DriveGrant.backup);
    await UserPreferences.setDriveAccountLabel(drive.account);
    if (passphrase) await auth.store.writePassphrase('abcd');
    await service.refresh();
  }

  /// El archivo de otra tele, con dos títulos a medias.
  void otherTv({
    String id = 'tv-2',
    String name = 'Tele del cuarto',
    Map<String, String> marks = const {},
    Object? content,
  }) =>
      drive.add(FakeFile(
        id: 'archivo-$id',
        name: 'rensi-sync-$id.json',
        bytes: utf8.encode(jsonEncode(content ??
            {
              'v': 4,
              'records': {
                'history': {
                  'fuente|1': {
                    'a': 1000,
                    'd': {'t': 1, 'n': 'Uno', 'p': 60000, 'd': 6000000},
                  },
                  'fuente|2': {
                    'a': 2000,
                    'd': {'t': 1, 'n': 'Dos', 'p': 90000, 'd': 6000000},
                  },
                },
              },
            })),
        properties: {
          'rensi_kind': 'sync',
          'rensi_device': id,
          'rensi_device_name': name,
          'rensi_synced':
              '${DateTime.now().subtract(const Duration(days: 3)).millisecondsSinceEpoch}',
          ...marks,
        },
        appCreated: true,
      ));

  Future<void> finish(WidgetTester tester) async {
    await idle(tester);
    service.scheduler.stop();
    service.sync.stop();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  }

  const toggle = 'f:drive-aparatos:sincronizar';
  const now = 'f:drive-aparatos:ahora';
  const mine = 'f:drive-aparatos:este';
  const other = 'f:drive-aparatos:otro:tv-2';
  Finder row(String k) => find.byKey(ValueKey(k));

  group('TV con mando', () {
    testWidgets('apagada de fábrica: se enciende con OK, sincroniza y enseña '
        'la otra tele', (tester) async {
      otherTv();
      await grant();
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
      expect(focused(), toggle);
      expect(find.textContaining('Empieza una película en una tele'),
          findsOneWidget);
      expect(row(now), findsNothing);
      expect(row(other), findsNothing);
      expect(drive.log.where((l) => l.contains('/drive/v3/files')), isEmpty,
          reason: 'apagada no pregunta nada a Drive');

      await key(tester, _ok);
      await idle(tester);
      expect(await UserPreferences.getDriveSyncEnabled(), isTrue);
      expect(find.textContaining('Última sincronización: hoy'), findsOneWidget);
      expect(find.text('Tele del cuarto'), findsOneWidget);
      expect(find.textContaining('Títulos: 2'), findsOneWidget);
      expect(find.text('Hisense 65'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Recorrido con el mando: de arriba abajo y vuelta, sin saltarse nada.
      expect(focused(), toggle);
      await key(tester, _down);
      expect(focused(), now);
      await key(tester, _down);
      expect(focused(), mine);
      await key(tester, _down);
      expect(focused(), other);
      await key(tester, _down);
      expect(focused(), other, reason: 'es la última');
      await key(tester, _up);
      await key(tester, _up);
      await key(tester, _up);
      expect(focused(), toggle);
      await finish(tester);
    });

    testWidgets('quitar un aparato: pregunta con el foco en Cancelar, y solo '
        'al confirmar lo borra', (tester) async {
      otherTv();
      await grant();
      await service.setSyncEnabled(true);
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await idle(tester);
      await key(tester, _down);
      await key(tester, _down);
      await key(tester, _down);
      expect(focused(), other);

      await key(tester, _ok);
      expect(find.text('¿Quitar «Tele del cuarto»?'), findsOneWidget);
      expect(find.textContaining('Si vuelve a sincronizar, reaparecerá'),
          findsOneWidget);
      expect(focused(), 'f:dialogo:0');
      await key(tester, _ok);
      expect(find.text('¿Quitar «Tele del cuarto»?'), findsNothing);
      expect(drive.files.containsKey('archivo-tv-2'), isTrue,
          reason: 'cancelar no borra');
      expect(focused(), other, reason: 'el foco vuelve a la fila');

      await key(tester, _ok);
      await key(tester, _right);
      if (focused() != 'f:dialogo:1') await key(tester, _down);
      expect(focused(), 'f:dialogo:1');
      await key(tester, _ok);
      await settleReal(
          tester, () => !drive.files.containsKey('archivo-tv-2'));
      expect(row(other), findsNothing);
      expect(find.text('Aparato quitado'), findsOneWidget);
      expect(find.textContaining('Todavía no hay otros aparatos'),
          findsOneWidget);
      expect(focused(), isNotNull, reason: 'el mando no se queda sin foco');
      await finish(tester);
    });

    testWidgets('poner nombre a este aparato y volver al de fábrica',
        (tester) async {
      await grant();
      await service.setSyncEnabled(true);
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await idle(tester);
      await key(tester, _down);
      await key(tester, _down);
      expect(focused(), mine);
      await key(tester, _ok);
      expect(find.text('Nombre de este aparato'), findsWidgets);
      final field = row('f:drive-aparatos-nombre:campo');
      expect(tester.widget<TextField>(field).controller!.text, 'Hisense 65');
      await tester.tap(field);
      await tester.pump();
      await tester.pump();
      await tester.enterText(field, '  Tele   del salón ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      await idle(tester);
      expect(find.text('Tele del salón'), findsOneWidget);
      expect((await DriveDevice.current()).name, 'Tele del salón');
      final file = drive.files.values
          .firstWhere((f) => f.properties['rensi_device'] == 'tv-1');
      expect(file.properties['rensi_device_name'], 'Tele del salón');

      // Con el mando: OK en la fila, bajar hasta «Usar «Hisense 65»».
      await tester.tap(row(mine));
      await settle(tester);
      await tester.tap(row('f:drive-aparatos-nombre:modelo'));
      await settle(tester);
      await idle(tester);
      expect((await DriveDevice.current()).name, 'Hisense 65');
      expect(find.text('Hisense 65'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('en la pantalla del nombre el mando llega a los tres botones '
        'y ATRÁS cancela', (tester) async {
      await grant();
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await key(tester, _down);
      expect(focused(), mine);
      await key(tester, _ok);
      expect(focused(), 'f:drive-aparatos-nombre:campo');
      await key(tester, _down);
      final seen = <String?>{focused()};
      for (var i = 0; i < 3; i++) {
        await key(tester, _right);
        seen.add(focused());
      }
      for (var i = 0; i < 3; i++) {
        await key(tester, _left);
        seen.add(focused());
      }
      expect(
        seen,
        containsAll([
          'f:drive-aparatos-nombre:aceptar',
          'f:drive-aparatos-nombre:modelo',
          'f:drive-aparatos-nombre:cancelar',
        ]),
      );
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(DriveDevicesScreen), findsOneWidget);
      expect(focused(), mine);
      expect((await DriveDevice.current()).name, 'Hisense 65');
      await finish(tester);
    });

    testWidgets('sin red: dice qué pasa con palabras, y conserva la última '
        'vez y los aparatos', (tester) async {
      otherTv();
      await grant();
      await service.setSyncEnabled(true);
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await idle(tester);
      expect(find.byKey(const ValueKey('drive-aparatos:error')), findsNothing);
      for (var i = 0; i < 4; i++) {
        drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      }
      await key(tester, _down);
      expect(focused(), now);
      await key(tester, _ok);
      await idle(tester);
      final error = tester.widget<Text>(
          find.byKey(const ValueKey('drive-aparatos:error')));
      expect(error.data,
          'No se pudo sincronizar. Sin conexión con Google. Revisa la red.');
      expect(find.textContaining('Última sincronización: hoy'), findsOneWidget);
      expect(find.text('Tele del cuarto'), findsOneWidget);
      // Al volver la red, el aviso se va.
      await key(tester, _ok);
      await idle(tester);
      expect(find.byKey(const ValueKey('drive-aparatos:error')), findsNothing);
      await finish(tester);
    });

    testWidgets('otra tele con una versión más nueva, y otra con el archivo '
        'dañado: se dice en su fila', (tester) async {
      otherTv(marks: {'rensi_sync_v': '7'});
      otherTv(id: 'tv-3', name: 'Teléfono', content: 'roto');
      await grant();
      await service.setSyncEnabled(true);
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await idle(tester);
      expect(find.text('Usa una versión más nueva de Rensi'), findsOneWidget);
      expect(find.textContaining('Actualiza este para sincronizar'),
          findsOneWidget);
      expect(find.textContaining('Su archivo no se puede leer'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('sin cuenta de Drive ofrece conectarla', (tester) async {
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      expect(find.text('Mis aparatos'), findsWidgets);
      expect(row(toggle), findsNothing);
      expect(find.textContaining('Empieza una película'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });
  });

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    group(name, () {
      testWidgets('sin contraseña de copia, encenderla la pide ahí mismo',
          (tester) async {
        await grant(passphrase: false);
        await show(tester, DriveDevicesScreen(service: service), surface);
        expect(find.textContaining('protege antes las copias'), findsOneWidget);
        await tester.tap(row(toggle));
        await settle(tester);
        expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
        final first = row('f:drive-clave:campo');
        expect(first, findsOneWidget, reason: 'pide la contraseña');
        for (final f in ['f:drive-clave:campo', 'f:drive-clave:repetir']) {
          await tester.ensureVisible(row(f));
          await tester.tap(row(f));
          await tester.pump();
          await tester.pump();
          await tester.enterText(row(f), 'abcd');
        }
        await tester.ensureVisible(row('f:drive-clave:aceptar'));
        await tester.tap(row('f:drive-clave:aceptar'));
        await settle(tester);
        await idle(tester);
        expect(await UserPreferences.getDriveSyncEnabled(), isTrue);
        expect(await auth.store.readPassphrase(), 'abcd');
        expect(find.textContaining('Última sincronización: hoy'),
            findsOneWidget);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets('cancelar la contraseña la deja apagada', (tester) async {
        await grant(passphrase: false);
        await show(tester, DriveDevicesScreen(service: service), surface);
        await tester.tap(row(toggle));
        await settle(tester);
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
        await finish(tester);
      });

      testWidgets('apagarla deja de sincronizar y lo dice', (tester) async {
        otherTv();
        await grant();
        await service.setSyncEnabled(true);
        await show(tester, DriveDevicesScreen(service: service), surface);
        await idle(tester);
        expect(find.text('Tele del cuarto'), findsOneWidget);
        await tester.tap(row(toggle));
        await settle(tester);
        expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
        expect(row(now), findsNothing);
        expect(row(other), findsNothing);
        drive.log.clear();
        expect(await tester.runAsync(() => service.sync.run(force: true)),
            isFalse);
        expect(drive.log, isEmpty);
        await finish(tester);
      });

      testWidgets('Ajustes: la fila dice apagada, la última vez o el fallo',
          (tester) async {
        await grant();
        await show(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: DriveSettingsCard(service: service),
            ),
          ),
          surface,
        );
        final entry = row('f:ajustes:drive-aparatos');
        expect(entry, findsOneWidget);
        expect(find.text('Sincronización apagada'), findsOneWidget);

        await tester.runAsync(() => service.setSyncEnabled(true));
        await idle(tester);
        expect(find.textContaining('Última sincronización: hoy'),
            findsOneWidget);

        for (var i = 0; i < 4; i++) {
          drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
        }
        await tester.runAsync(() => service.sync.run(force: true));
        await idle(tester);
        expect(
            find.textContaining('No se pudo sincronizar. Sin conexión con Google'),
            findsOneWidget);

        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await settle(tester);
        await idle(tester);
        expect(find.byType(DriveDevicesScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets('la pantalla de copias ya no lleva «vista previa» ni la '
          'sincronización', (tester) async {
        await grant();
        await show(tester, DriveBackupScreen(service: service), surface);
        expect(find.text('Vista previa'), findsNothing);
        expect(find.text('Sincronizar entre aparatos'), findsNothing);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });
    });
  }
}
