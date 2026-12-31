import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/backup/backup_screen.dart';
import 'package:rensi_iptv/screens/backup/backup_widgets.dart';
import 'package:rensi_iptv/screens/backup/lan_link_dialog.dart';
import 'package:rensi_iptv/screens/backup/restore_screen.dart';
import 'package:rensi_iptv/screens/backup/upgrade_notice.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart' show BackupCodec;
import 'package:rensi_iptv/services/backup/backup_lan_link.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup/upgrade_guard.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/backup_import_flow.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../integration/harness.dart';

class _Picker extends FilePicker {
  Uint8List? saved;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    saved = bytes;
    return '/elegida/$fileName';
  }
}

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

  /// Espera a que se cumpla [ready]: leer, escribir o descifrar tarda lo que
  /// tarde la máquina.
  Future<void> until(WidgetTester tester, bool Function() ready) async {
    final limit = DateTime.now().add(const Duration(seconds: 40));
    while (!ready() && DateTime.now().isBefore(limit)) {
      await io(tester, 5);
    }
  }

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    await until(tester, () => finder.evaluate().isNotEmpty);
    expect(finder, findsOneWidget);
  }

  Future<void> waitFocus(WidgetTester tester, String label,
      {String? reason}) async {
    await until(tester, () => focusedLabel() == label);
    expect(focusedLabel(), label, reason: reason);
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

  /// Restaurar, con la copia encontrada ya enfocada: antes de leer la lista, OK
  /// caería en otra fila.
  Future<void> showFound(WidgetTester tester, {bool tv = true}) async {
    await show(tester, const RestoreScreen(), tv: tv);
    // Una cifrada no dice de qué aparato es; el tamaño sale siempre.
    final size = RegExp(r' · [\d.,]+ [kKM]?B');
    await until(tester, () => focusedLabel()?.contains(size) ?? false);
    expect(focusedLabel(), contains(size));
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

  /// Los avisos se quitan solos a los pocos segundos.
  Future<void> toastGone(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 7));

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

      await waitFocus(tester, es.bak_create);
      await waitFor(tester, find.textContaining(es.bak_status_none));
      expect(find.text(es.bak_share), tv ? findsNothing : findsOneWidget);
      expect(find.text(es.bak_save_as), tv ? findsNothing : findsOneWidget);
      await shot(tester, 'backup_$where.png');

      await press(tester, ok);
      await waitFocus(tester, es.bak_place_app);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await waitFocus(tester, es.bak_place_usb);
      await press(tester, ok);
      // Sin contraseña va todo sin cifrar: se avisa y se propone ponerla.
      await waitFocus(tester, es.bak_protect_yes);
      expect(find.text(es.bak_protect_body_local), findsOneWidget);
      expect(es.bak_protect_body_local, contains('SIN CIFRAR'));
      await shot(tester, 'backup_aviso_$where.png');
      for (final k in [
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
      ]) {
        if (focusedLabel() == es.bak_protect_yes) await press(tester, k);
      }
      expect(focusedLabel(), es.bak_protect_no);
      await press(tester, ok);
      await waitFor(tester, find.text(es.bak_saved(es.bak_place_usb)));
      final saved = Directory('${root.path}/usb/backups').listSync();
      expect(saved.single.path, endsWith('.json'));
      expect(
          BackupCodec.peekHeader((saved.single as File).readAsBytesSync())!
              .includesSecrets,
          isTrue);
      expect(find.textContaining(es.bak_status_none), findsNothing);
      await toastGone(tester);
    });

    if (!tv) {
      testWidgets('guardar en otra carpeta: avisa, confirma y lo lleva todo',
          (tester) async {
        await start(tv: false);
        final picker = _Picker();
        FilePicker.platform = picker;
        await tester.runAsync(addPlaylist);
        await show(tester, const BackupScreen(), tv: false);

        Future<void> toConfirm() async {
          await tester.ensureVisible(find.text(es.bak_save_as));
          await tester.tap(find.text(es.bak_save_as));
          await waitFor(tester, find.text(es.bak_protect_body_local));
          await tester.tap(find.text(es.bak_protect_no));
          await waitFor(tester, find.text(es.bak_plain_confirm));
          expect(focusedLabel(), es.cancel);
        }

        await toConfirm();
        await tester.tap(find.text(es.cancel));
        await io(tester);
        expect(picker.saved, isNull, reason: 'cancelar no guarda nada');

        await toConfirm();
        await shot(tester, 'backup_confirmar_sin_cifrar.png');
        await tester.tap(find.text(es.bak_plain_action));
        await until(tester, () => picker.saved != null);
        final header = BackupCodec.peekHeader(picker.saved!)!;
        expect((header.includesSecrets, header.settingsOnly), (true, false));
        await io(tester);
      });
    }

    testWidgets('$where: dice qué copias sobreviven a desinstalar',
        (tester) async {
      await start(tv: tv);
      await show(tester, const BackupScreen(), tv: tv);
      expect(find.textContaining(es.bak_local_warning), findsOneWidget);
      // Aquí no hay Descargas: la automática acaba en la carpeta de la app.
      final row = find.textContaining(es.bak_place_lost);
      await tester.scrollUntilVisible(row, 200,
          scrollable: find.byType(Scrollable).first);
      expect(row, findsOneWidget);
    });

    testWidgets('$where: las copias con claves de este aparato no se avisan',
        (tester) async {
      await start(tv: tv);
      await tester.runAsync(() async {
        await addPlaylist();
        Directory('${root.path}/app/backups').createSync(recursive: true);
        File('${root.path}/app/backups/vieja.json')
            .writeAsBytesSync(await BackupService.exportBackupBytes());
      });
      await show(tester, const BackupScreen(), tv: tv);
      await waitFocus(tester, es.bak_create);
      expect(find.byType(ExposedBackupsNotice), findsNothing);
      // La automática dice que va sin cifrar.
      expect(es.bak_auto_subtitle, contains('sin cifrar'));
      await tester.scrollUntilVisible(find.text(es.bak_auto_subtitle), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text(es.bak_auto_subtitle), findsOneWidget);
      await shot(tester, 'backup_aviso_auto_$where.png');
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
      await waitFor(tester, find.text(es.bak_where));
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
      await showFound(tester, tv: tv);

      // La copia más reciente recibe el foco.
      expect(focusedLabel(), contains('Hisense 65'));
      await shot(tester, 'backup_lista_$where.png');
      await press(tester, ok);
      await io(tester);
      await waitFor(tester, find.text(es.bak_preview_title));
      await waitFor(tester, find.text('Lista a'));
      expect(find.text(es.bak_other_model_note), findsNothing);
      await waitFocus(tester, es.bak_restore_now);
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
      await waitFor(tester, find.text(es.bak_done_title));
      await waitFocus(tester, es.bak_open);
      await shot(tester, 'backup_hecha_$where.png');
      await press(tester, ok);
      await io(tester, 60);

      // Sin «última lista» en la copia, se abre en la elección de lista.
      await waitFor(tester, find.byType(PlaylistScreen));
      expect(find.byType(RestoreScreen), findsNothing);
      await waitFor(tester, find.text('Lista a'));
      expect(find.text('Lista local'), findsNothing);
      expect(await tester.runAsync(UserPreferences.getAccentId), 'ocean');
    });
  }

  testWidgets('sin copias: lo dice y ofrece las otras formas', (tester) async {
    await start(tv: true);
    await show(tester, const RestoreScreen(), tv: true);
    await waitFor(tester, find.text(es.bak_found_none));
    await waitFocus(tester, es.bak_from_phone);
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
    await showFound(tester);
    await press(tester, ok);
    await waitFor(tester, find.text(es.bak_password_needed));
    // El teclado solo se abre con OK, y ATRÁS lo cierra sin perder el diálogo.
    expect(tester.testTextInput.isVisible, isFalse);
    await press(tester, ok);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await waitFor(tester, find.text(es.bak_password_needed));
    await press(tester, ok);
    await tester.enterText(find.byType(TextField), 'mala');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await waitFor(tester, find.text(es.bak_err_password));
    expect(find.text(es.bak_password_needed), findsOneWidget,
        reason: 'deja volver a intentarlo');
    await press(tester, ok);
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
    await showFound(tester);
    await press(tester, ok);
    await io(tester);
    await waitFor(tester, find.text(es.bak_err_corrupt));
    await waitFor(tester, find.byType(RestoreScreen));
    await toastGone(tester);
  });

  testWidgets('borrar una copia pide confirmación y la quita de la lista',
      (tester) async {
    await start(tv: true);
    await tester.runAsync(() async => LocalBackupStore.instance.save(
          await BackupService.exportBackupBytes(),
          (await LocalBackupStore.instance.locations()).first,
        ));
    await showFound(tester);
    await press(tester, ok);
    await waitFor(tester, find.text(es.bak_delete));
    await downTo(tester, es.bak_delete);
    await press(tester, ok);
    await waitFocus(tester, es.cancel, reason: 'el foco no cae en borrar');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await waitFocus(tester, es.bak_delete_action);
    await press(tester, ok);
    await io(tester);
    await waitFor(tester, find.text(es.bak_found_none));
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
    await until(tester, () => restarted > 0);
    expect(restarted, 1);
    expect(await tester.runAsync(PlaylistService.getPlaylists), hasLength(1));
  });

  testWidgets('exportar solo los ajustes no pide contraseña', (tester) async {
    await start(tv: true);
    await tester.runAsync(addPlaylist);
    await show(tester, const BackupScreen(), tv: true);
    await downTo(tester, es.bak_settings_only);
    await press(tester, ok);
    await waitFor(tester, find.text(es.bak_saved(es.bak_place_app)));
    final saved = Directory('${root.path}/app/backups').listSync().single;
    final preview = await tester.runAsync(() async =>
        BackupService.previewBackupBytes(
            await File(saved.path).readAsBytes()));
    expect(preview!.header.settingsOnly, isTrue);
    expect(preview.playlists, isEmpty);
    await toastGone(tester);

    await showFound(tester);
    await press(tester, ok);
    await io(tester);
    await waitFor(tester, find.text(es.bak_settings_only_note));
    expect(find.text(es.bak_mode_replace), findsNothing);
    expect(find.text(es.bak_history), findsNothing);
  });

  testWidgets('sin espacio: avisa de que no se podrá deshacer', (tester) async {
    await start(tv: true);
    BackupService.debugNoSpace = true;
    addTearDown(() => BackupService.debugNoSpace = false);
    await tester.runAsync(() async {
      await addPlaylist();
      await LocalBackupStore.instance.save(
        await BackupService.exportBackupBytes(),
        (await LocalBackupStore.instance.locations()).first,
      );
      await PlaylistService.deletePlaylist('a');
    });
    await showFound(tester);
    await press(tester, ok);
    await io(tester);

    // Reemplazar todo: no se ofrece seguir.
    await downTo(tester, es.bak_mode_replace);
    await press(tester, ok);
    for (var i = 0; i < 8 && focusedLabel() != es.bak_restore_now; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    await press(tester, ok);
    await io(tester);
    await waitFor(tester, find.text(es.bak_no_undo_replace));
    expect(find.text(es.bak_no_undo_action), findsNothing);
    await press(tester, ok);

    // Combinar: el foco no empieza en seguir.
    await downTo(tester, es.bak_mode_merge);
    await press(tester, ok);
    for (var i = 0; i < 8 && focusedLabel() != es.bak_restore_now; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    await press(tester, ok);
    await io(tester);
    await waitFor(tester, find.text(es.bak_no_undo_body));
    await waitFocus(tester, es.cancel);
    expect(await tester.runAsync(PlaylistService.getPlaylists), isEmpty);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await waitFocus(tester, es.bak_no_undo_action);
    await press(tester, ok);
    await io(tester, 80);
    await waitFor(tester, find.text(es.bak_done_title));
    expect(find.textContaining(es.bak_done_undo), findsNothing);
    expect(await tester.runAsync(PlaylistService.getPlaylists), hasLength(1));
  });

  testWidgets('volver al estado anterior a la actualización', (tester) async {
    await start(tv: true);
    var closed = 0;
    late Directory support;
    await tester.runAsync(() async {
      support = await getApplicationSupportDirectory();
      final schema = getIt<AppDatabase>().schemaVersion - 1;
      File('${support.path}/pre-upgrade/$schema/rensi-iptv.sqlite')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
    });
    addTearDown(() {
      for (final n in ['pre-upgrade', 'upgrade']) {
        final dir = Directory('${support.path}/$n');
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      }
    });
    await show(tester, BackupScreen(closeApp: () => closed++), tv: true);
    await downTo(tester, es.bak_rollback);
    await shot(tester, 'backup_retroceso.png');
    await press(tester, ok);
    await waitFor(tester, find.text(es.bak_rollback_confirm));
    await waitFocus(tester, es.cancel);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, ok);
    await until(tester, () => closed > 0);
    expect(closed, 1);
    expect(File('${support.path}/upgrade/request').existsSync(), isTrue);
  });

  testWidgets('actualización fallida: lo dice y enseña el informe',
      (tester) async {
    await start(tv: true);
    UpgradeGuard.failure.value =
        const UpgradeFailure(from: 18, to: 19, error: 'no such column: x');
    addTearDown(() => UpgradeGuard.failure.value = null);
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: () => UpgradeNotice.show(context),
          child: const Text('abrir'),
        ),
      ),
      tv: true,
    );
    await press(tester, ok);
    await waitFor(tester, find.text(es.bak_upgrade_failed_title));
    await waitFocus(tester, es.bak_continue);
    await shot(tester, 'backup_actualizacion_fallida.png');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await waitFocus(tester, es.bak_upgrade_report);
    await press(tester, ok);
    await io(tester);
    await waitFor(tester, find.textContaining('DB 18 → 19'));
    await waitFocus(tester, es.bak_close);
  });

  testWidgets('avisos de la actualización: cada uno dice la verdad',
      (tester) async {
    await start(tv: true);
    addTearDown(() {
      UpgradeGuard.failure.value = null;
      UpgradeGuard.notKept.value = const {};
      UpgradeGuard.rollbackFailed = false;
    });
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: () => UpgradeNotice.show(context),
          child: const Text('abrir'),
        ),
      ),
      tv: true,
    );

    UpgradeGuard.rollbackFailed = true;
    UpgradeGuard.notKept.value = const {'downloads', 'm3u_items', 'm3u_series'};
    await press(tester, ok);
    await waitFor(tester, find.text(es.bak_rollback_failed));
    await press(tester, ok);
    expect(
        find.text(es.bak_lost_body(
            '${es.bak_place_downloads}, ${es.bak_lost_file_lists}')),
        findsOneWidget);
    await shot(tester, 'backup_no_conservado.png');
    await press(tester, ok);
    expect(UpgradeNotice.needed, isFalse);

    for (final (mode, body) in [
      (UpgradeMode.readOnly, es.bak_upgrade_readonly),
      (UpgradeMode.unavailable, es.bak_upgrade_unavailable),
    ]) {
      UpgradeGuard.failure.value =
          UpgradeFailure(from: 18, to: 19, error: 'x', mode: mode);
      await press(tester, ok);
      await waitFor(tester, find.text(body));
      expect(find.text(es.bak_upgrade_failed_body), findsNothing);
      await shot(tester, 'backup_actualizacion_${mode.name}.png');
      await press(tester, ok);
    }
  });

  testWidgets('el código QR caducado lo dice', (tester) async {
    await start(tv: true);
    late BackupLanLink link;
    await tester.runAsync(() async => link = await BackupLanLink.send(
          Uint8List(1),
          'x.json',
          address: InternetAddress.loopbackIPv4,
          lifetime: const Duration(milliseconds: 100),
        ));
    await show(
      tester,
      Scaffold(body: LanLinkDialog(receive: false, open: (_) async => link)),
      tv: true,
    );
    await io(tester);
    await waitFor(tester, find.text(es.bak_qr_expired));
    expect(find.byType(QrImageView), findsNothing);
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
      await waitFor(tester, find.byType(QrImageView));
      await waitFor(tester, find.text('${link.uri}'));
      await waitFocus(tester, es.cancel);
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
    await waitFor(tester, find.text(es.bak_no_network));
    await waitFocus(tester, es.bak_close);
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
    await waitFor(tester, find.byType(RestoreScreen));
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
      await until(tester, () => find.byType(BackupRow).evaluate().isNotEmpty);
      // Lo que cambie al acabar de cargar tampoco puede desbordar.
      await io(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(BackupRow), findsWidgets);
    });
  }
}
