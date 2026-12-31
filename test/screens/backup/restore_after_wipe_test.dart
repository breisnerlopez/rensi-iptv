import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/screens/backup/backup_screen.dart';
import 'package:rensi_iptv/screens/backup/restore_screen.dart';
import 'package:rensi_iptv/screens/file_browser_screen.dart';
import 'package:rensi_iptv/services/backup/auto_backup.dart';
import 'package:rensi_iptv/services/backup/backup_defaults.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/picker_helper.dart';

import '../../helpers/fake_android_files.dart';
import '../../integration/harness.dart';

/// Una copia guardada en Descargas tiene que poder recuperarse con el mando
/// después de borrar los datos o reinstalar, y elegir un archivo no puede
/// acabar en una pantalla sin salida. Android 12 es el de la TV; en el 16 el
/// permiso es otro. Ninguna de las dos trae selector de documentos.
void main() {
  late Directory root, downloads;
  late AppLocalizations es;
  const ok = LogicalKeyboardKey.select;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    es = await AppLocalizations.delegate.load(const Locale('es'));
  });

  Future<void> start({bool tv = true}) async {
    await setUpHarness(tv: tv);
    DeviceModel.override = 'Hisense 65';
    root = Directory.systemTemp.createTempSync('rensi_wipe');
    downloads = Directory('${root.path}/Download')..createSync();
    LocalBackupStore.instance = LocalBackupStore(
      appDirectories: () async =>
          [Directory('${root.path}/app')..createSync()],
      downloadRoots: [downloads.path],
      freeSpace: (_) async => 5 * 1000 * 1000 * 1000,
    );
  }

  tearDown(() async {
    LocalBackupStore.instance = LocalBackupStore();
    DeviceModel.override = null;
    root.deleteSync(recursive: true);
    await tearDownHarness();
  });

  Future<void> io(WidgetTester tester, [int rounds = 80]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(tester.takeException(), isNull);
  }

  /// Espera a que se cumpla [ready]: leer el disco y la base tarda lo que tarde
  /// la máquina, y en CI es mucho más que aquí.
  Future<void> until(WidgetTester tester, bool Function() ready) async {
    final limit = DateTime.now().add(const Duration(seconds: 40));
    while (!ready() && DateTime.now().isBefore(limit)) {
      await io(tester, 5);
    }
  }

  Future<void> seen(WidgetTester tester, Finder finder) async {
    await until(tester, () => finder.evaluate().length == 1);
    expect(finder, findsOneWidget);
  }

  Future<void> focused(WidgetTester tester, Object label,
      {String? reason}) async {
    final matcher = wrapMatcher(label);
    await until(tester, () => matcher.matches(focusedLabel(), {}));
    expect(focusedLabel(), matcher, reason: reason);
  }

  Future<void> show(WidgetTester tester, Widget screen, {bool tv = true}) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize =
        (tv ? const Size(960, 540) : const Size(390, 844)) * 2;
    addTearDown(tester.view.reset);
    await pumpScreen(tester, screen, size: null);
    await io(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await io(tester);
  }

  Future<void> goBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await io(tester);
  }

  Future<File> saveInDownloads() async {
    await PlaylistService.savePlaylist(Playlist(
      id: 'a',
      name: 'Lista a',
      type: PlaylistType.m3u,
      url: 'a.m3u',
      createdAt: DateTime(2026),
    ));
    final store = LocalBackupStore.instance;
    final file = await store.save(
      await BackupService.exportOutside(),
      (await store.locationFor('downloads'))!,
    );
    await PlaylistService.deletePlaylist('a');
    return file;
  }

  for (final sdk in [31, 36]) {
    group('Android API $sdk', () {
      testWidgets('tras borrar los datos: pide permiso, la lista y la restaura',
          (tester) async {
        await start();
        final android = FakeAndroidFiles(sdk);
        await tester.runAsync(saveInDownloads);
        android.hide(downloads);
        await show(tester, const RestoreScreen());

        await seen(tester, find.text(es.bak_found_none));
        expect(find.text(es.bak_from_file), findsNothing,
            reason: 'aquí no hay selector que funcione');
        await focused(tester, contains(es.bak_find_old));
        expect(android.asked, 0, reason: 'no se pide sin que lo elija');

        // Antes de que pregunte Android, Rensi dice para qué es.
        await press(tester, ok);
        await seen(tester, find.text(es.bak_access_why));
        expect(android.asked, 0);
        await focused(tester, es.bak_continue);
        await shot(tester, 'permiso_explicado_$sdk.png');
        await goBack(tester);
        expect(android.asked, 0, reason: 'ATRÁS no lo pide');
        await focused(tester, contains(es.bak_find_old));
        await press(tester, ok);
        await press(tester, ok);
        await until(tester, () => android.asked == 1);
        expect(android.asked, 1);
        await focused(tester, contains('Hisense 65'),
            reason: 'el foco pasa a la copia encontrada');
        await seen(tester, find.textContaining(es.bak_place_downloads));
        expect(find.text(es.bak_find_old), findsNothing);
        await press(tester, ok);
        await io(tester);
        await seen(tester, find.text('Lista a'));
        await focused(tester, es.bak_restore_now);
      });

      testWidgets('sin permiso: explica qué hacer y nada queda bloqueado',
          (tester) async {
        await start();
        final android =
            FakeAndroidFiles(sdk, answer: FakeAndroidFiles.blocked);
        await tester.runAsync(saveInDownloads);
        android.hide(downloads);
        await show(tester, const RestoreScreen());
        await press(tester, ok);
        await press(tester, ok);
        await seen(tester, find.text(es.bak_access_denied));
        await focused(tester, contains(es.bak_find_old));

        // La segunda vez, a los ajustes de Android; al volver, aparece.
        await press(tester, ok);
        expect((android.asked, android.settingsOpened), (1, 1));
        android.set(FakeAndroidFiles.granted);
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await io(tester);
        await seen(tester, find.textContaining('Hisense 65'));
        expect(focusedLabel(), isNotNull);
        await tester.pump(const Duration(seconds: 7));
      });

      testWidgets('elegir un archivo de subtítulos sin permiso no atrapa',
          (tester) async {
        await start();
        final android =
            FakeAndroidFiles(sdk, answer: FakeAndroidFiles.blocked);
        PickedFileBytes? picked;
        var closed = 0;
        await show(
          tester,
          Builder(
            builder: (context) => Center(
              child: TextButton(
                autofocus: true,
                onPressed: () async {
                  picked = await Navigator.of(context).push<PickedFileBytes>(
                    MaterialPageRoute(
                      builder: (_) => FileBrowserScreen(
                        title: 'Subtítulos',
                        extensions: const ['srt', 'ass'],
                        places: () async => [downloads],
                      ),
                    ),
                  );
                  closed++;
                },
                child: const Text('abrir'),
              ),
            ),
          ),
        );
        await press(tester, ok);
        await until(tester, () => android.asked == 1);
        expect(android.asked, 1);
        await seen(tester, find.text(es.bak_files_no_access));
        await focused(tester, es.bak_files_grant);
        await shot(tester, 'selector_sin_permiso_$sdk.png');
        await press(tester, ok);
        await until(tester, () => android.settingsOpened == 1);
        expect(android.settingsOpened, 1);
        await press(tester, LogicalKeyboardKey.arrowRight);
        await focused(tester, es.bak_close);
        await press(tester, ok);
        await until(tester, () => closed == 1);
        expect((closed, picked), (1, null));

        await press(tester, ok);
        await goBack(tester);
        await until(tester, () => closed == 2);
        expect((closed, picked), (2, null), reason: 'ATRÁS también cierra');
      });
    });
  }

  testWidgets('selector con permiso: carpetas, ATRÁS sube y OK elige',
      (tester) async {
    await start();
    FakeAndroidFiles(31);
    Directory('${downloads.path}/pelis').createSync();
    File('${downloads.path}/pelis/a.srt').writeAsStringSync('hola');
    File('${downloads.path}/pelis/a.mkv').writeAsStringSync('');
    File('${downloads.path}/pelis/copia.json.srt').writeAsStringSync('{}');
    PickedFileBytes? picked;
    final other = Directory('${root.path}/otro')..createSync();
    await show(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            autofocus: true,
            onPressed: () async =>
                picked = await Navigator.of(context).push<PickedFileBytes>(
              MaterialPageRoute(
                builder: (_) => FileBrowserScreen(
                  title: 'Subtítulos',
                  extensions: const ['srt'],
                  places: () async => [downloads, other],
                ),
              ),
            ),
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await press(tester, ok);
    await focused(tester, 'pelis');
    await press(tester, ok);
    await focused(tester, contains('a.srt'));
    expect(find.text('a.mkv'), findsNothing);
    expect(find.text('copia.json.srt'), findsNothing,
        reason: 'es una copia, no unos subtítulos');
    await shot(tester, 'selector_carpeta.png');
    await goBack(tester);
    await focused(tester, 'pelis');

    // Una carpeta vacía: también con salida.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await focused(tester, es.file_browser_root_picker);
    await press(tester, ok);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, ok);
    await seen(tester, find.text(es.bak_files_none('.srt')));
    await focused(tester, es.file_browser_root_picker);
    await press(tester, ok);
    await press(tester, ok);
    await press(tester, ok);
    await press(tester, ok);
    await until(tester, () => picked != null);
    expect(picked?.name, 'a.srt');
    expect(picked!.bytes, 'hola'.codeUnits);
  });

  testWidgets('con selector de Android se elige el archivo, sin permisos',
      (tester) async {
    await start(tv: false);
    final android = FakeAndroidFiles(36, picker: true);
    await show(tester, const RestoreScreen(), tv: false);
    await seen(tester, find.text(es.bak_from_file));
    await seen(tester, find.text(es.bak_from_file_sub));
    expect(find.text(es.bak_find_old), findsNothing);
    expect(android.asked, 0);
    await shot(tester, 'restaurar_telefono.png');
  });

  testWidgets('abrir una copia con contraseña lo dice mientras tarda',
      (tester) async {
    await start();
    FakeAndroidFiles(31);
    await tester.runAsync(() async {
      final store = LocalBackupStore.instance;
      await store.save(await BackupService.exportOutside(passphrase: 'clave'),
          (await store.locationFor('app'))!);
    });
    await show(tester, const RestoreScreen());
    await press(tester, ok);
    await press(tester, ok);
    await tester.enterText(find.byType(TextField), 'clave');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // Sin dejar pasar tiempo real: el otro isolate aún no ha contestado.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await seen(tester, find.text(es.bak_opening));
    await shot(tester, 'abriendo_cifrada.png');
    for (var i = 0; i < 20 && find.text(es.bak_opening).evaluate().isNotEmpty; i++) {
      await io(tester);
    }
    expect(find.text(es.bak_opening), findsNothing);
    await focused(tester, es.bak_restore_now);
  });

  testWidgets('en la TV, crear una copia propone Descargas', (tester) async {
    await start();
    FakeAndroidFiles(31);
    await show(tester, const BackupScreen());
    await press(tester, ok);
    await focused(tester, contains(es.bak_place_downloads));
  });

  testWidgets('la automática va a Descargas en la TV y en el teléfono',
      (tester) async {
    await start();
    expect(await AutoBackup.target(), BackupPlace.downloads);
    await backupAutoTarget.write('app');
    expect(await AutoBackup.target(), BackupPlace.app,
        reason: 'lo elegido manda');
    await backupAutoTarget.remove();
    await tearDownHarness();
    await setUpHarness(tv: false);
    expect(await AutoBackup.target(), BackupPlace.downloads);
  });

  // Pendiente de decisión: `BackupDefaults.tvPlainInApp`, hoy apagado.
  for (final inApp in [false, true]) {
    testWidgets('sin contraseña, la carpeta de la app de entrada: $inApp',
        (tester) async {
      BackupDefaults.debugTvPlainInApp = inApp;
      addTearDown(() => BackupDefaults.debugTvPlainInApp = null);
      await start();
      FakeAndroidFiles(31);
      expect(await AutoBackup.target(),
          inApp ? BackupPlace.app : BackupPlace.downloads);
      await backupAutoTarget.write('downloads');
      expect(await AutoBackup.target(), BackupPlace.downloads,
          reason: 'lo elegido manda');

      await show(tester, const BackupScreen());
      await press(tester, ok);
      if (!inApp) {
        await focused(tester, contains(es.bak_place_downloads));
        return;
      }
      // El sitio depende de la contraseña: se pregunta antes.
      await seen(tester, find.text(es.bak_protect_title));
      await tester.tap(find.text(es.bak_protect_no));
      await io(tester);
      await focused(tester, contains(es.bak_place_app));
      expect(find.textContaining(es.bak_place_downloads), findsWidgets,
          reason: 'se puede elegir');
      await press(tester, ok);
      await until(
          tester,
          () => Directory('${root.path}/app/backups').existsSync() &&
              Directory('${root.path}/app/backups').listSync().isNotEmpty);
      expect(find.text(es.bak_protect_title), findsNothing,
          reason: 'la contraseña no se pregunta dos veces');
      expect(Directory('${root.path}/app/backups').listSync(), hasLength(1));
      final rensi = Directory('${downloads.path}/Rensi');
      expect(rensi.existsSync() ? rensi.listSync() : const [], isEmpty);
      RensiToast.hide();
    });
  }

  test('encendido: con contraseña o en el teléfono sigue siendo Descargas',
      () async {
    BackupDefaults.debugTvPlainInApp = true;
    addTearDown(() => BackupDefaults.debugTvPlainInApp = null);
    await start();
    expect(BackupDefaults.place(plain: false), BackupPlace.downloads);
    await tearDownHarness();
    await setUpHarness(tv: false);
    expect(BackupDefaults.place(plain: true), BackupPlace.downloads);
    expect(BackupDefaults.tvPlainInApp, isFalse);
  });

  testWidgets('teléfono: propone Descargas y dice qué sitio sobrevive',
      (tester) async {
    await start(tv: false);
    FakeAndroidFiles(36, picker: true);
    await show(tester, const BackupScreen(), tv: false);
    final row = find.text('${es.bak_place_downloads} · ${es.bak_place_kept}');
    await tester.scrollUntilVisible(row, 200,
        scrollable: find.byType(Scrollable).first);
    expect(row, findsOneWidget);
    await tester.scrollUntilVisible(find.text(es.bak_create), -200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text(es.bak_create));
    await io(tester);
    expect(focusedLabel(), contains(es.bak_place_downloads));
    expect(find.textContaining(es.bak_place_lost), findsWidgets);
    await shot(tester, 'copia_sitios_telefono.png');
  });

  testWidgets('teléfono sin permiso para Descargas (Android 10): va a la app, '
      'y la pantalla lo dice', (tester) async {
    await start(tv: false);
    FakeAndroidFiles(29, picker: true);
    // Crear la carpeta falla, como sin permiso.
    File('${downloads.path}/Rensi').writeAsStringSync('');
    await tester.runAsync(() async {
      await PlaylistService.savePlaylist(Playlist(
        id: 'a',
        name: 'Lista a',
        type: PlaylistType.m3u,
        url: 'a.m3u',
        createdAt: DateTime(2026),
      ));
      expect(await AutoBackup.runIfDue(), isTrue);
      expect((await LocalBackupStore.instance.list()).single.place,
          BackupPlace.app);
    });
    await show(tester, const BackupScreen(), tv: false);
    final row = find.text('${es.bak_place_app} · ${es.bak_place_lost}');
    await tester.scrollUntilVisible(row, 200,
        scrollable: find.byType(Scrollable).first);
    expect(row, findsOneWidget);
  });

  testWidgets('lo que ya había en Descargas no se renombra: puede llevar claves',
      (tester) async {
    await start();
    await tester.runAsync(() async {
      await PlaylistService.savePlaylist(Playlist(
        id: 'x',
        name: 'Con clave',
        type: PlaylistType.xtream,
        url: 'http://tv.example',
        username: 'ana',
        password: 'secreta',
        createdAt: DateTime(2026),
      ));
      final open = await BackupService.exportBackupBytes();
      final folder = Directory('${downloads.path}/Rensi')..createSync();
      final before = {
        'antigua.json': open,
        // Decían no llevar secretos, pero sí la dirección de la guía.
        'ajustes.json': await BackupService.exportBackupBytes(settingsOnly: true),
        'cifrada.aipbak': await BackupService.exportBackupBytes(passphrase: 'x'),
        'ajena.json': 'de otra app'.codeUnits,
      };
      before.forEach((name, bytes) =>
          File('${folder.path}/$name').writeAsBytesSync(bytes));

      final found = await LocalBackupStore.instance.list();
      expect(found, hasLength(3), reason: 'se siguen pudiendo restaurar');
      expect(await AutoBackup.runIfDue(), isTrue);
      final names = [
        for (final f in folder.listSync()) f.path.split('/').last,
      ];
      expect(names, containsAll(before.keys));
      expect([
        for (final f in folder.listSync(recursive: true))
          if (f.path.endsWith('.srt') && !f.path.contains('-auto.')) f.path,
      ], isEmpty);
    });
  });

  group('nombre en Descargas', () {
    List<String> files() => [
          for (final f in Directory('${downloads.path}/Rensi')
              .listSync(recursive: true)
              .whereType<File>())
            f.path.substring(downloads.path.length + 7),
        ]..sort();
    const twins = LocalBackupStore.twinFolder;

    Future<File> save(Uint8List bytes, int day) async {
      final store = LocalBackupStore.instance;
      return store.save(bytes, (await store.locationFor('downloads'))!,
          now: DateTime(2026, 1, day));
    }

    testWidgets('.json o .aipbak, y cada una con su gemela',
        (tester) async {
      await start();
      FakeAndroidFiles(31);
      await tester.runAsync(() async {
        await save(await BackupService.exportBackupBytes(), 1);
        await save(await BackupService.exportBackupBytes(passphrase: 'x'), 2);
        await save(await BackupService.exportOutside(), 3);
        final all = files();
        final main = [for (final f in all) if (!f.startsWith(twins)) f];
        expect(main, hasLength(3));
        expect(main.where((f) => RegExp(r'\d\.json$').hasMatch(f)),
            hasLength(2));
        expect(main.where((f) => RegExp(r'\d\.aipbak$').hasMatch(f)),
            hasLength(1));
        expect(all.where((f) => f.startsWith(twins)), [
          for (final f in main) '$twins/$f.srt',
        ]);

        final store = LocalBackupStore.instance;
        final found = await store.list();
        expect(found, hasLength(3), reason: 'copia y gemela son una');
        expect(found.every((b) => !b.file.path.endsWith('.srt')), isTrue);
        for (final b in found) {
          await store.delete(b);
        }
        expect(files(), isEmpty, reason: 'la gemela se va con ella');
      });
    });

    testWidgets('sin gemela donde Android tiene selector', (tester) async {
      await start(tv: false);
      FakeAndroidFiles(36, picker: true);
      await tester.runAsync(() async {
        await save(await BackupService.exportOutside(), 1);
        expect(files().single, matches(r'^[^/]+\d\.json$'));
      });
    });

    testWidgets('las antiguas .json.srt y .aipbak.srt se listan y restauran',
        (tester) async {
      await start();
      FakeAndroidFiles(31);
      await tester.runAsync(() async {
        final folder = Directory('${downloads.path}/Rensi')..createSync();
        File('${folder.path}/rensi-a-20260101-000000.json.srt')
            .writeAsBytesSync(await BackupService.exportOutside());
        File('${folder.path}/rensi-a-20260102-000000.aipbak.srt')
            .writeAsBytesSync(
                await BackupService.exportOutside(passphrase: 'x'));
        final found = await LocalBackupStore.instance.list();
        expect(found, hasLength(2));
        for (final b in found) {
          await BackupService.importBackupBytes(b.file.readAsBytesSync(),
              passphrase: b.encrypted ? 'x' : null);
        }
        await LocalBackupStore.instance.delete(found.first);
        expect(files(), hasLength(1));
      });
    });

    testWidgets('la automática conserva cinco, y cinco gemelas',
        (tester) async {
      await start();
      FakeAndroidFiles(31);
      await tester.runAsync(() async {
        await PlaylistService.savePlaylist(Playlist(
          id: 'a',
          name: 'Lista a',
          type: PlaylistType.m3u,
          url: 'a.m3u',
          createdAt: DateTime(2026),
        ));
        for (var i = 0; i < 7; i++) {
          expect(
              await AutoBackup.runIfDue(now: DateTime(2026, 1 + i, 1)), isTrue);
        }
        final all = files();
        expect(all.where((f) => f.startsWith(twins)), hasLength(5));
        expect(all, hasLength(10));
        expect(await LocalBackupStore.instance.list(), hasLength(5));
      });
    });
  });
}
