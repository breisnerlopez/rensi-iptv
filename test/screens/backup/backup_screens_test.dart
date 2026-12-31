import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/backup/backup_screen.dart';
import 'package:rensi_iptv/screens/backup/lan_link_dialog.dart';
import 'package:rensi_iptv/screens/backup/restore_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/services/backup/backup_lan_link.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/backup_import_flow.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../integration/harness.dart';

void main() {
  late Directory root;
  late AppLocalizations es;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    es = await AppLocalizations.delegate.load(const Locale('es'));
  });

  Future<void> start({required bool tv, List<String> extra = const []}) async {
    await setUpHarness(tv: tv);
    DeviceModel.override = 'Hisense 65';
    root = Directory.systemTemp.createTempSync('rensi_ui');
    LocalBackupStore.instance = LocalBackupStore(
      appDirectories: () async => [
        for (final n in ['app', ...extra])
          Directory('${root.path}/$n')..createSync(),
      ],
      downloadRoots: const [],
      freeSpace: (_) async => 5 * 1000 * 1000 * 1000,
    );
  }

  tearDown(() async {
    LocalBackupStore.instance = LocalBackupStore();
    DeviceModel.override = null;
    root.deleteSync(recursive: true);
    await tearDownHarness();
  });

  /// Deja avanzar la entrada y salida real (archivos, base de datos).
  Future<void> io(WidgetTester tester, [int rounds = 40]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  /// Espera a [finder]: descifrar tarda lo que tarde la máquina.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    final limit = DateTime.now().add(const Duration(seconds: 40));
    while (finder.evaluate().isEmpty && DateTime.now().isBefore(limit)) {
      await io(tester, 5);
    }
    expect(finder, findsOneWidget);
  }

  Future<void> show(WidgetTester tester, Widget screen,
      {required bool tv}) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = (tv ? const Size(960, 540) : const Size(390, 844)) * 2;
    addTearDown(tester.view.reset);
    await pumpScreen(tester, screen, size: null);
    await io(tester);
    expect(tester.takeException(), isNull);
  }

  /// ATRÁS del mando: en Android llega como petición de cerrar la ruta.
  Future<void> goBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await io(tester, 15);
    expect(tester.takeException(), isNull);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key,
      [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 250));
    }
    await io(tester, 15);
    expect(tester.takeException(), isNull);
  }

  /// Baja hasta la fila [label]; falla si la cruceta no llega.
  Future<void> downTo(WidgetTester tester, String label) async {
    for (var i = 0; i < 15 && focusedLabel() != label; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusedLabel(), label);
  }

  Future<void> addPlaylist([String id = 'a']) =>
      PlaylistService.savePlaylist(Playlist(
        id: id,
        name: 'Lista $id',
        type: PlaylistType.m3u,
        url: '$id.m3u',
        createdAt: DateTime(2026),
      ));

  const ok = LogicalKeyboardKey.select;

  for (final tv in [true, false]) {
    final where = tv ? 'TV' : 'teléfono';

    testWidgets('$where: crear una copia con las teclas del mando',
        (tester) async {
      await start(tv: tv, extra: ['usb']);
      await tester.runAsync(addPlaylist);
      await show(tester, const BackupScreen(), tv: tv);

      expect(focusedLabel(), es.bak_create);
      expect(find.textContaining(es.bak_status_none), findsOneWidget);
      expect(find.text(es.bak_share), tv ? findsNothing : findsOneWidget);
      expect(find.text(es.bak_save_as), tv ? findsNothing : findsOneWidget);
      await shot(tester, 'backup_$where.png');

      await press(tester, ok);
      expect(focusedLabel(), es.bak_place_app);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(), es.bak_place_usb);
      await press(tester, ok);
      expect(focusedLabel(), es.bak_protect_no);
      await press(tester, ok);
      await io(tester, 60);

      final saved = Directory('${root.path}/usb/backups').listSync();
      expect(saved.single.path, endsWith('.json'));
      expect(find.text(es.bak_saved(es.bak_place_usb)), findsOneWidget);
      expect(find.textContaining(es.bak_status_none), findsNothing);
    });

    testWidgets('$where: se llega a todas las filas y ATRÁS sale',
        (tester) async {
      await start(tv: tv);
      await show(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              autofocus: true,
              onPressed: () => openBackupScreen(context),
              child: const Text('abrir'),
            ),
          ),
        ),
        tv: tv,
      );
      await press(tester, ok);
      await io(tester);
      await downTo(tester, es.bak_restore);
      await downTo(tester, es.bak_auto_title);
      await downTo(tester, es.bak_auto_target);
      await shot(tester, 'backup_foco_$where.png');

      await press(tester, ok); // dónde guardar la automática
      expect(find.text(es.bak_where), findsOneWidget);
      await goBack(tester);
      expect(find.text(es.bak_where), findsNothing);

      for (var i = 0; i < 6 && focusedLabel() != es.bak_auto_title; i++) {
        await press(tester, LogicalKeyboardKey.arrowUp);
      }
      await press(tester, ok);
      expect(await tester.runAsync(backupAuto.read), isFalse);
      expect(find.text(es.bak_auto_target), findsNothing);

      await goBack(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BackupScreen), findsNothing);
    });

    testWidgets('$where: restaurar una copia y reabrir la app con sus datos',
        (tester) async {
      await start(tv: tv);
      await tester.runAsync(() async {
        await addPlaylist();
        await UserPreferences.setAccentId('ocean');
        await LocalBackupStore.instance.save(
          await BackupService.exportBackupBytes(),
          (await LocalBackupStore.instance.locations()).first,
        );
        await PlaylistService.deletePlaylist('a');
        SharedPreferences.setMockInitialValues({});
        await addPlaylist('local');
      });
      await show(tester, const RestoreScreen(), tv: tv);

      // La copia más reciente recibe el foco.
      expect(focusedLabel(), contains('Hisense 65'));
      await shot(tester, 'backup_lista_$where.png');
      await press(tester, ok);
      await io(tester);
      expect(find.text(es.bak_preview_title), findsOneWidget);
      expect(find.text('Lista a'), findsOneWidget);
      expect(find.text(es.bak_other_model_note), findsNothing);
      expect(focusedLabel(), es.bak_restore_now);
      await shot(tester, 'backup_vista_previa_$where.png');

      await downTo(tester, es.bak_mode_merge);
      await downTo(tester, es.bak_mode_keep);
      await downTo(tester, es.bak_mode_replace);
      await press(tester, ok);
      for (var i = 0; i < 8 && focusedLabel() != es.bak_restore_now; i++) {
        await press(tester, LogicalKeyboardKey.arrowUp);
      }
      await press(tester, ok);
      await io(tester, 120);
      expect(find.text(es.bak_done_title), findsOneWidget);
      expect(focusedLabel(), es.bak_open);
      await shot(tester, 'backup_hecha_$where.png');
      await press(tester, ok);
      await io(tester, 60);

      // Sin «última lista» en la copia, se abre en la elección de lista.
      expect(find.byType(PlaylistScreen), findsOneWidget);
      expect(find.byType(RestoreScreen), findsNothing);
      expect(find.text('Lista a'), findsOneWidget);
      expect(find.text('Lista local'), findsNothing);
      expect(await tester.runAsync(UserPreferences.getAccentId), 'ocean');
    });
  }

  testWidgets('sin copias: lo dice y ofrece las otras formas', (tester) async {
    await start(tv: true);
    await show(tester, const RestoreScreen(), tv: true);
    expect(find.text(es.bak_found_none), findsOneWidget);
    expect(focusedLabel(), es.bak_from_phone);
    await downTo(tester, es.bak_from_file);
    await downTo(tester, es.bak_from_url);
    await press(tester, ok);
    expect(find.text(es.bak_url_label), findsWidgets);
  });

  testWidgets('copia con contraseña: la pide y avisa si no es', (tester) async {
    await start(tv: true);
    late Uint8List bytes;
    await tester.runAsync(() async {
      await addPlaylist();
      bytes = await BackupService.exportBackupBytes(passphrase: 'buena');
      await LocalBackupStore.instance.save(
          bytes, (await LocalBackupStore.instance.locations()).first);
    });
    await show(tester, const RestoreScreen(), tv: true);
    await press(tester, ok);
    expect(find.text(es.bak_password_needed), findsOneWidget);
    await press(tester, ok); // en TV el campo se edita al pulsar OK
    await tester.enterText(find.byType(TextField), 'mala');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await waitFor(tester, find.text(es.bak_err_password));
    expect(find.text(es.bak_password_needed), findsOneWidget,
        reason: 'deja volver a intentarlo');
    await press(tester, ok); // en TV el campo se edita al pulsar OK
    await tester.enterText(find.byType(TextField), 'buena');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await waitFor(tester, find.text(es.bak_preview_title));
  });

  testWidgets('copia dañada: lo dice y no cambia nada', (tester) async {
    await start(tv: true);
    await tester.runAsync(() async {
      final bytes = await BackupService.exportBackupBytes();
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      Directory('${root.path}/app/backups').createSync(recursive: true);
      File('${root.path}/app/backups/x.json').writeAsStringSync(
          jsonEncode({...json, 'sha256': 'no'}));
    });
    await show(tester, const RestoreScreen(), tv: true);
    await press(tester, ok);
    await io(tester);
    expect(find.text(es.bak_err_corrupt), findsOneWidget);
    expect(find.byType(RestoreScreen), findsOneWidget);
  });

  testWidgets('borrar una copia pide confirmación y la quita de la lista',
      (tester) async {
    await start(tv: true);
    await tester.runAsync(() async => LocalBackupStore.instance.save(
          await BackupService.exportBackupBytes(),
          (await LocalBackupStore.instance.locations()).first,
        ));
    await show(tester, const RestoreScreen(), tv: true);
    await press(tester, ok);
    await io(tester);
    await downTo(tester, es.bak_delete);
    await press(tester, ok);
    expect(focusedLabel(), es.cancel, reason: 'el foco no cae en borrar');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(), es.bak_delete_action);
    await press(tester, ok);
    await io(tester);
    expect(find.text(es.bak_found_none), findsOneWidget);
    expect(Directory('${root.path}/app/backups').listSync(), isEmpty);
  });

  testWidgets('deshacer la última restauración', (tester) async {
    await start(tv: true);
    var restarted = 0;
    await tester.runAsync(() async {
      final bytes = await BackupService.exportBackupBytes();
      await addPlaylist();
      await BackupService.importBackupBytes(bytes,
          strategy: BackupMergeStrategy.replace);
      expect(await PlaylistService.getPlaylists(), isEmpty);
    });
    await show(tester, BackupScreen(restart: (_) async => restarted++),
        tv: true);
    await downTo(tester, es.bak_undo);
    await press(tester, ok);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, ok);
    await io(tester, 60);
    expect(restarted, 1);
    expect(await tester.runAsync(PlaylistService.getPlaylists), hasLength(1));
  });

  for (final tv in [true, false]) {
    testWidgets('código QR en ${tv ? 'TV' : 'teléfono'}', (tester) async {
      await start(tv: tv);
      late BackupLanLink link;
      const texts = LanPageTexts(
          title: '', body: '', choose: '', sent: '', failed: '');
      await tester.runAsync(() async => link = await BackupLanLink.receive(
          texts,
          address: InternetAddress.loopbackIPv4));
      await show(
        tester,
        Scaffold(
          body: LanLinkDialog(
            receive: true,
            open: (_) async => link,
          ),
        ),
        tv: tv,
      );
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('${link.uri}'), findsOneWidget);
      expect(focusedLabel(), es.cancel);
      await shot(tester, 'backup_qr_${tv ? 'TV' : 'tel'}.png');
      await tester.runAsync(link.close);
    });
  }

  testWidgets('sin red: lo dice', (tester) async {
    await start(tv: true);
    await show(
      tester,
      Scaffold(
        body: LanLinkDialog(
          receive: false,
          open: (_) async => throw const SocketException('sin red'),
        ),
      ),
      tv: true,
    );
    expect(find.text(es.bak_no_network), findsOneWidget);
    expect(focusedLabel(), es.bak_close);
  });

  testWidgets('las entradas de siempre abren la pantalla nueva',
      (tester) async {
    await start(tv: true);
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: () => runBackupImportFlow(context),
          child: const Text('importar'),
        ),
      ),
      tv: true,
    );
    await press(tester, ok);
    await io(tester);
    expect(find.byType(RestoreScreen), findsOneWidget);
  });

  // Los diez idiomas en el ancho más estrecho: ninguno desborda.
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('${locale.languageCode}: sin desbordes en teléfono',
        (tester) async {
      await start(tv: false);
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(780, 1688);
      addTearDown(tester.view.reset);
      await pumpScreen(tester, const BackupScreen(),
          size: null, locale: locale);
      await io(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(ListTile), findsWidgets);
    });
  }
}
