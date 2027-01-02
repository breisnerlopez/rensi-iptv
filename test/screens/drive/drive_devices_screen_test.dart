import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:clock/clock.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/theme_provider.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/screens/drive/received_settings.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/screens/drive/drive_backup_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_connect_screen.dart';
import 'package:rensi_iptv/services/sync/history_origin.dart';
import 'package:rensi_iptv/services/sync/sync_journal.dart';
import 'package:rensi_iptv/screens/drive/drive_devices_screen.dart';
import 'package:rensi_iptv/screens/settings/drive_settings_card.dart';
import 'package:rensi_iptv/services/app_lock.dart';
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
const _ok = LogicalKeyboardKey.select;

void main() {
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late DriveService service;
  late AppDatabase db;
  late String model;

  setUpAll(loadDesignFonts);

  setUp(() async {
    DeviceModel.override = 'Hisense 65';
    addTearDown(() => DeviceModel.override = null);
    resetDriveStorage();
    // Su comprobación en curso es un futuro de toda la app: uno que quedara a
    // medias en otra prueba no terminaría nunca en esta.
    await AppLock.check();
    SyncJournal.debugReset();
    HistoryOrigin.debugReset();
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
    db = createTestDatabase();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    model = await DriveDevice.model();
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

  Future<void> grant() async {
    await connect(drive, auth, DriveGrant.backup);
    await UserPreferences.setDriveAccountLabel(drive.account);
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

  /// Como si ya estuviera encendida de antes, con su primera pasada hecha.
  Future<void> enable(WidgetTester tester) => tester.runAsync(() async {
        await service.setSyncEnabled(true);
        for (var i = 0; i < 2000 && service.sync.isRunning; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(service.sync.isRunning, isFalse);
      });

  const toggle = 'f:drive-aparatos:sincronizar';
  const now = 'f:drive-aparatos:ahora';
  const mine = 'f:drive-aparatos:este';
  const other = 'f:drive-aparatos:otro:tv-2';
  Finder row(String k) => find.byKey(ValueKey(k));

  group('TV con mando', () {
    testWidgets('apagado de fábrica: se enciende con OK, pregunta dónde está '
        'la tele sin teclado y enseña la otra', (tester) async {
      otherTv();
      await grant();
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
      expect(focused(), toggle);
      expect(find.text('Apagado'), findsOneWidget);
      expect(find.textContaining('aparece en Seguir viendo de tus otros'),
          findsOneWidget);
      expect(row(now), findsNothing);
      expect(row(other), findsNothing);
      expect(drive.log.where((l) => l.contains('/drive/v3/files')), isEmpty,
          reason: 'apagado no pregunta nada a Drive');

      await key(tester, _ok);
      await idle(tester);
      expect(await UserPreferences.getDriveSyncEnabled(), isTrue);
      // Primera vez: «¿Dónde está esta tele?», de una lista.
      expect(find.text('¿Dónde está esta tele?'), findsOneWidget);
      expect(find.byType(TextField), findsNothing,
          reason: 'en la tele no se abre el teclado');
      expect(find.text('Otro nombre…'), findsNothing);
      expect(focused(), startsWith('f:drive-aparatos-nombre:'),
          reason: 'el foco está en la lista');
      await tester.tap(find.text('Dormitorio'));
      await settle(tester);
      await idle(tester);
      expect((await DriveDevice.current()).name, 'Dormitorio');

      expect(find.textContaining('Al día · '), findsOneWidget);
      expect(find.text('Dormitorio'), findsOneWidget);
      expect(find.text('Tele del cuarto'), findsOneWidget);
      expect(find.textContaining('Última vez: hace 3 d'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Recorrido con el mando: de arriba abajo y vuelta, sin saltarse nada.
      await tester.tap(row(toggle), warnIfMissed: false);
      await settle(tester);
      await idle(tester);
      await tester.tap(row(toggle), warnIfMissed: false);
      await settle(tester);
      await idle(tester);
      expect(await UserPreferences.getDriveSyncEnabled(), isTrue);
      expect(find.text('¿Dónde está esta tele?'), findsNothing,
          reason: 'ya tiene nombre: no se vuelve a preguntar');
      await key(tester, _up);
      await key(tester, _up);
      await key(tester, _up);
      await key(tester, _up);
      expect(focused(), toggle);
      await key(tester, _down);
      expect(focused(), 'f:drive-aparatos:ajustes');
      await key(tester, _down);
      expect(focused(), now);
      await key(tester, _down);
      expect(focused(), mine);
      await key(tester, _down);
      expect(focused(), other);
      await key(tester, _down);
      expect(focused(), other, reason: 'es la última');
      await finish(tester);
    });

    testWidgets('sin Drive conectado, encender lleva al código QR; al '
        'aprobarlo en el teléfono queda encendido', (tester) async {
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      expect(find.textContaining('Primero conecta tu Google Drive'),
          findsOneWidget);
      expect(focused(), toggle);
      await key(tester, _ok);
      expect(find.byType(DriveConnectScreen), findsOneWidget);
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
      drive.approveDevices();
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      await idle(tester);
      expect(service.backupConnected, isTrue);
      expect(await UserPreferences.getDriveSyncEnabled(), isTrue);
      await finish(tester);
    });

    testWidgets('ATRÁS en el código QR no enciende nada', (tester) async {
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await key(tester, _ok);
      expect(find.byType(DriveConnectScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
      expect(find.byType(DriveDevicesScreen), findsOneWidget);
      expect(focused(), toggle);
      await finish(tester);
    });

    testWidgets('otro aparato: OK abre su ficha con el foco en «Volver»; '
        'olvidar pide confirmación con el foco en Cancelar y solo entonces '
        'borra', (tester) async {
      otherTv();
      await grant();
      await enable(tester);
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await idle(tester);
      await key(tester, _down);
      await key(tester, _down);
      await key(tester, _down);
      await key(tester, _down);
      expect(focused(), other);

      // La ficha: nada destructivo bajo el primer OK.
      await key(tester, _ok);
      expect(focused(), 'f:drive-aparato:volver');
      expect(find.text('Tele del cuarto'), findsWidgets);
      expect(find.textContaining('Última vez: hace 3 d'), findsOneWidget);
      expect(find.textContaining('aparecerá de nuevo'), findsOneWidget);
      await key(tester, _ok);
      expect(focused(), other, reason: '«Volver» devuelve el foco a su fila');
      expect(drive.files.containsKey('archivo-tv-2'), isTrue);

      await key(tester, _ok);
      await key(tester, _down);
      expect(focused(), 'f:drive-aparato:olvidar');
      await key(tester, _ok);
      expect(find.text('¿Olvidar Tele del cuarto?'), findsOneWidget);
      expect(focused(), 'f:dialogo:0');
      await key(tester, _ok);
      expect(find.text('¿Olvidar Tele del cuarto?'), findsNothing);
      expect(drive.files.containsKey('archivo-tv-2'), isTrue,
          reason: 'cancelar no borra');
      expect(focused(), 'f:drive-aparato:olvidar');

      // ATRÁS en el diálogo también cierra sin borrar.
      await key(tester, _ok);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(drive.files.containsKey('archivo-tv-2'), isTrue);

      final told = <String>[];
      DriveSync.onForget.add((id) async => told.add(id));
      addTearDown(DriveSync.onForget.clear);
      await key(tester, _ok);
      await key(tester, _right);
      if (focused() != 'f:dialogo:1') await key(tester, _down);
      expect(focused(), 'f:dialogo:1');
      await tester.sendKeyEvent(_ok);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Mientras se borra lo dice.
      if (drive.files.containsKey('archivo-tv-2')) {
        expect(find.text('Quitando el aparato de tu Drive…'), findsOneWidget);
      }
      await settleReal(
          tester, () => !drive.files.containsKey('archivo-tv-2'));
      expect(row(other), findsNothing);
      expect(told, ['tv-2']);
      expect(find.text('Tele del cuarto ya no está en tus aparatos.'),
          findsOneWidget);
      expect(find.textContaining('Aún no hay más aparatos'), findsOneWidget);
      expect(find.byType(DriveDevicesScreen), findsOneWidget);
      expect(focused(), isNotNull, reason: 'el mando no se queda sin foco');
      await finish(tester);
    });

    testWidgets('cambiar de habitación con el mando; ATRÁS no cambia nada',
        (tester) async {
      await grant();
      await enable(tester);
      await service.renameDevice('Salón');
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await idle(tester);
      await key(tester, _down);
      await key(tester, _down);
      await key(tester, _down);
      expect(focused(), mine);
      await key(tester, _ok);
      expect(find.text('¿Dónde está esta tele?'), findsOneWidget);
      expect(focused(), 'f:drive-aparatos-nombre:0',
          reason: 'el foco nace en el nombre actual');
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect((await DriveDevice.current()).name, 'Salón');
      expect(focused(), mine);

      await key(tester, _ok);
      await key(tester, _down);
      expect(focused(), 'f:drive-aparatos-nombre:1');
      await key(tester, _ok);
      await idle(tester);
      expect((await DriveDevice.current()).name, 'Dormitorio');
      expect(find.text('Dormitorio'), findsOneWidget);
      final file = drive.files.values
          .firstWhere((f) => f.properties['rensi_device'] == 'tv-1');
      expect(file.properties['rensi_device_name'], 'Dormitorio');
      await finish(tester);
    });

    testWidgets('sin red: lo dice con palabras y conserva los aparatos',
        (tester) async {
      otherTv();
      await grant();
      await enable(tester);
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await idle(tester);
      Text status() => tester
          .widget<Text>(find.byKey(const ValueKey('drive-aparatos:estado')));
      expect(status().data, startsWith('Al día · '));
      for (var i = 0; i < 4; i++) {
        drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      }
      await key(tester, _down);
      await key(tester, _down);
      expect(focused(), now);
      await key(tester, _ok);
      await idle(tester);
      expect(status().data, 'Sin conexión con Drive. Se reintentará sola.');
      expect(find.text('Tele del cuarto'), findsOneWidget);
      // El lector de pantalla lo anuncia sin mover el foco.
      expect(
        tester.getSemantics(find.byKey(const ValueKey('drive-aparatos:estado'))),
        matchesSemantics(
            label: 'Sin conexión con Drive. Se reintentará sola.',
            isLiveRegion: true),
      );
      expect(focused(), now);
      // Al volver la red, el aviso se va.
      await key(tester, _ok);
      await idle(tester);
      expect(status().data, startsWith('Al día · '));
      await finish(tester);
    });

    testWidgets('otra tele con una versión más nueva, y otra con lo guardado '
        'ilegible: se dice en su fila', (tester) async {
      otherTv(marks: {'rensi_sync_v': '7'});
      otherTv(id: 'tv-3', name: 'Teléfono', content: 'roto');
      await grant();
      await enable(tester);
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await idle(tester);
      expect(find.textContaining('Usa una versión más nueva de Rensi'),
          findsOneWidget);
      expect(find.textContaining('Actualiza este para seguir al día'),
          findsOneWidget);
      expect(find.textContaining('No se puede leer lo que guardó'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('otras funciones pueden añadir su fila bajo «Mis aparatos»',
        (tester) async {
      DriveDevicesScreen.extraRows.add((context) => RensiListRow(
            key: const ValueKey('f:drive-aparatos:conectar-movil'),
            title: 'Conectar el móvil',
            onPressed: () {},
          ));
      addTearDown(DriveDevicesScreen.extraRows.clear);
      await grant();
      await show(tester, DriveDevicesScreen(service: service), tvSurface);
      await key(tester, _down);
      await key(tester, _down);
      expect(focused(), 'f:drive-aparatos:conectar-movil');
      await finish(tester);
    });
  });

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    group(name, () {
      testWidgets('se enciende sin contraseña de copia y sin teclear nada',
          (tester) async {
        await grant();
        await service.renameDevice('Salón');
        expect(await auth.store.readPassphrase(), isNull);
        await show(tester, DriveDevicesScreen(service: service), surface);
        await tester.tap(row(toggle));
        await settle(tester);
        await idle(tester);
        expect(await UserPreferences.getDriveSyncEnabled(), isTrue);
        expect(find.textContaining('Al día · '), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets('apagarlo deja de preguntar a Drive y lo dice',
          (tester) async {
        otherTv();
        await grant();
        await enable(tester);
        await show(tester, DriveDevicesScreen(service: service), surface);
        await idle(tester);
        expect(find.text('Tele del cuarto'), findsOneWidget);
        await tester.tap(row(toggle));
        await settle(tester);
        expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
        expect(find.text('Apagado'), findsOneWidget);
        expect(row(now), findsNothing);
        expect(row(other), findsNothing);
        drive.log.clear();
        expect(await tester.runAsync(() => service.sync.run(force: true)),
            isFalse);
        expect(drive.log, isEmpty);
        await finish(tester);
      });

      testWidgets('Ajustes: la fila dice apagado, al día o el fallo',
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
        expect(find.text('Continuar en otro aparato'), findsOneWidget);
        expect(find.text('Apagado'), findsOneWidget);

        await enable(tester);
        await idle(tester);
        expect(find.textContaining('Al día · '), findsOneWidget);

        for (var i = 0; i < 4; i++) {
          drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
        }
        await tester.runAsync(() => service.sync.run(force: true));
        await idle(tester);
        expect(find.text('Sin conexión con Drive. Se reintentará sola.'),
            findsOneWidget);

        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await settle(tester);
        await idle(tester);
        expect(find.byType(DriveDevicesScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets('la pantalla de copias ya no lleva «vista previa» ni esta '
          'función', (tester) async {
        await grant();
        await show(tester, DriveBackupScreen(service: service), surface);
        expect(find.text('Vista previa'), findsNothing);
        expect(find.text('Continuar en otro aparato'), findsNothing);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets('textos largos (ruso, letra al 130 %) y árabe en espejo: '
          'sin desbordes', (tester) async {
        otherTv(name: 'Очень длинное название');
        await grant();
        await enable(tester);
        for (final locale in const [Locale('ru'), Locale('de'), Locale('ar')]) {
          await pumpDesign(
            tester,
            MediaQuery(
              data: MediaQueryData(
                size: surface,
                textScaler: const TextScaler.linear(1.3),
              ),
              child: DriveDevicesScreen(service: service),
            ),
            surface: surface,
            raw: true,
            locale: locale,
          );
          await settle(tester);
          await idle(tester);
          expect(tester.takeException(), isNull, reason: '$locale');
        }
        await finish(tester);
      });
    });
  }

  testWidgets('teléfono: además de la lista, se puede escribir otro nombre',
      (tester) async {
    await grant();
    await show(tester, DriveDevicesScreen(service: service), phoneSurface);
    await tester.tap(row(mine));
    await settle(tester);
    expect(find.text('¿Cómo se llama este aparato?'), findsOneWidget);
    expect(find.text('Mi teléfono'), findsOneWidget);
    expect(find.text('Salón'), findsNothing);
    await tester.tap(find.text('Otro nombre…'));
    await settle(tester);
    final field = row('f:drive-aparatos-nombre:campo');
    await tester.enterText(field, '  Móvil   de Ana ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect((await DriveDevice.current()).name, 'Móvil de Ana');
    expect(find.text('Móvil de Ana'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('quien viene de la 2.24.1 ve UNA vez la pregunta; «Ahora no» '
      'deja solo los seis ajustes de antes y el interruptor lo dice',
      (tester) async {
    await grant();
    await enable(tester);
    await driveSyncSettingsBasic.write(true);
    await driveSyncSettingsAsk.write(true);
    await show(tester, DriveDevicesScreen(service: service), tvSurface);
    await idle(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await idle(tester);
    await settle(tester);
    expect(find.text('Tus ajustes también pueden viajar'), findsOneWidget);
    expect(focused(), 'f:dialogo:0', reason: 'el foco nace en «Ahora no»');
    await key(tester, _ok);
    await idle(tester);
    expect(find.text('Tus ajustes también pueden viajar'), findsNothing);
    expect(await driveSyncSettingsBasic.read(), isTrue);
    expect(await driveSyncSettingsAsk.read(), isFalse);
    expect(find.textContaining('Tus ajustes personales'), findsNothing);
    // No se vuelve a preguntar.
    await tester.runAsync(() => ReceivedSettings.askScope(
        tester.element(find.byType(DriveDevicesScreen))));
    await settle(tester);
    expect(find.text('Tus ajustes también pueden viajar'), findsNothing);
    // Y se puede cambiar de idea en el interruptor.
    await tester.tap(row('f:drive-aparatos:ajustes'));
    await settle(tester);
    await idle(tester);
    expect(await driveSyncSettingsBasic.read(), isFalse);
    expect(find.textContaining('Tus ajustes personales'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('«Aceptar» en la pregunta hace viajar los demás ajustes; ATRÁS '
      'no contesta por él', (tester) async {
    await grant();
    await enable(tester);
    await driveSyncSettingsBasic.write(true);
    await driveSyncSettingsAsk.write(true);
    await show(tester, DriveDevicesScreen(service: service), tvSurface);
    await idle(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await idle(tester);
    await settle(tester);
    expect(find.text('Tus ajustes también pueden viajar'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(await driveSyncSettingsAsk.read(), isTrue,
        reason: 'cerrar no es contestar');
    expect(await driveSyncSettingsBasic.read(), isTrue);
    final asking = ReceivedSettings.askScope(
        tester.element(find.byType(DriveDevicesScreen)));
    await settle(tester);
    await tester.tap(find.text('Aceptar'));
    await settle(tester);
    await tester.runAsync(() => asking);
    expect(await driveSyncSettingsBasic.read(), isFalse);
    expect(await driveSyncSettingsAsk.read(), isFalse);
    await finish(tester);
  });

  testWidgets('la pregunta no sale encima del arranque ni de un vídeo: '
      'arranque directo al reproductor, nada; al volver a Inicio, una vez',
      (tester) async {
    await driveSyncSettingsBasic.write(true);
    await driveSyncSettingsAsk.write(true);
    var home = false, playing = true;
    final oldHome = ReceivedSettings.homeReady;
    final oldPlaying = ReceivedSettings.playing;
    final oldEvery = ReceivedSettings.every;
    ReceivedSettings.homeReady = () => home;
    ReceivedSettings.playing = () => playing;
    ReceivedSettings.every = const Duration(milliseconds: 100);
    addTearDown(() {
      ReceivedSettings.homeReady = oldHome;
      ReceivedSettings.playing = oldPlaying;
      ReceivedSettings.every = oldEvery;
    });
    late BuildContext inside;
    await pumpDesign(
      tester,
      Builder(builder: (context) {
        inside = context;
        return const SizedBox();
      }),
      surface: tvSurface,
      raw: true,
    );
    Future<void> wait() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await idle(tester);
      }
    }

    final title = find.text('Tus ajustes también pueden viajar');
    unawaited(ReceivedSettings.askScopeWhenReady(() => inside));
    // Arrancó directa a un vídeo: ni Inicio ni reproductor cerrado.
    await wait();
    expect(title, findsNothing);
    // Inicio se pinta por detrás, pero el vídeo sigue.
    home = true;
    await wait();
    expect(title, findsNothing, reason: 'salió encima del reproductor');
    // Con la app cerrada con PIN tampoco.
    playing = false;
    AppLock.set(true);
    await wait();
    expect(title, findsNothing, reason: 'salió encima del PIN');
    AppLock.set(false);
    // De vuelta en Inicio: ahora sí, una vez.
    await wait();
    await settle(tester);
    expect(title, findsOneWidget);
    expect(focused(), 'f:dialogo:0');
    await key(tester, _ok);
    await idle(tester);
    expect(await driveSyncSettingsAsk.read(), isFalse);
    expect(await driveSyncSettingsBasic.read(), isTrue);
    await wait();
    expect(title, findsNothing);
    // Y en el siguiente arranque no vuelve.
    unawaited(ReceivedSettings.askScopeWhenReady(() => inside));
    await wait();
    expect(title, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('tema, color e idioma recibidos de otro aparato se ven sin '
      'reabrir la app',
      (tester) async {
    final theme = ThemeProvider();
    final locale = LocaleProvider();
    late BuildContext inside;
    await pumpDesign(
      tester,
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider.value(value: locale),
        ],
        child: Builder(builder: (context) {
          inside = context;
          return const SizedBox();
        }),
      ),
      raw: true,
    );
    await idle(tester);
    expect(theme.amoled, isFalse);
    // Lo que deja escrito la sincronización al recibir.
    await tester.runAsync(() => UserPreferences.importSettings({
          'amoled_enabled': true,
          'locale': 'fr',
          'accent_id': AppThemes.accents.last.id,
        }));
    await tester.runAsync(() => ReceivedSettings.refresh(inside));
    expect(theme.amoled, isTrue);
    expect(theme.accent.id, AppThemes.accents.last.id);
    expect(locale.locale, const Locale('fr'));

    await finish(tester);
  });

  group('«Seguir viendo»', () {
    WatchHistory entry(DateTime at) => WatchHistory(
          playlistId: 'p',
          contentType: ContentType.vod,
          streamId: '7',
          watchDuration: const Duration(minutes: 40),
          totalDuration: const Duration(minutes: 100),
          lastWatched: at,
          title: 'Siete',
        );

    testWidgets('lo que llegó de otra tele dice de cuál y cuándo; lo propio, '
        'cuánto queda', (tester) async {
      final seen = DateTime(2026, 5, 1, 12);
      HistoryOrigin.debugReset();
      await HistoryOrigin.record([
        (playlistId: 'p', streamId: '7', device: 'Salón', at: seen),
      ]);
      addTearDown(HistoryOrigin.debugReset);
      late String received, own;
      await withClock(Clock.fixed(seen.add(const Duration(minutes: 5))),
          () async {
        await pumpDesign(
          tester,
          Builder(builder: (context) {
            received = watchCaption(context, entry(seen), null);
            own = watchCaption(
                context, entry(seen.add(const Duration(minutes: 3))), null);
            return const SizedBox();
          }),
          raw: true,
        );
      });
      expect(received, 'Desde Salón · hace 5 min');
      expect(own, 'Quedan 1 h 0 min');
    });
  });

  test('en español no se cuelan las palabras vetadas por el equipo', () async {
    final loc = await AppLocalizations.delegate.load(const Locale('es'));
    final texts = [
      loc.drv_sync,
      loc.drv_sync_help,
      loc.drv_sync_now,
      loc.drv_devices_title,
      loc.drv_dev_off_short,
      loc.drv_dev_never,
      loc.drv_dev_ok('x'),
      loc.drv_dev_offline,
      loc.drv_dev_failed('x'),
      loc.drv_dev_newer,
      loc.drv_dev_this,
      loc.drv_dev_none,
      loc.drv_dev_seen('x'),
      loc.drv_dev_state_newer,
      loc.drv_dev_state_damaged,
      loc.drv_dev_where_tv,
      loc.drv_dev_where_phone,
      loc.drv_dev_rename_help,
      loc.drv_dev_forget,
      loc.drv_dev_forget_title('x'),
      loc.drv_dev_forget_body,
      loc.drv_dev_forgotten('x'),
      loc.drv_dev_forgetting,
      loc.drv_set_toggle,
      loc.drv_set_ask_title,
      loc.drv_set_ask_body,
      loc.drv_set_not_now,
      loc.drv_dev_privacy,
      loc.drv_dev_settings_note,
      loc.drv_dev_connect_first,
      loc.drv_from_device('x', 'y'),
    ];
    for (final text in texts) {
      expect(
        RegExp('sincron|emparej|relevo|dispositivo|instantáne',
                caseSensitive: false)
            .hasMatch(text),
        isFalse,
        reason: text,
      );
    }
  });
}
