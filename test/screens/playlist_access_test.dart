import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/backup/restore_flow.dart';
import 'package:rensi_iptv/screens/backup/restore_preview_screen.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/onboarding/first_sync_view.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/services/xtream_sign_in_check.dart';
import 'package:rensi_iptv/widgets/playlist_card.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

import '../integration/harness.dart';

/// Listas restauradas de una copia sin contraseña: se piden sus datos y todo lo
/// suyo sigue enlazado.
void main() {
  setUpAll(loadFonts);
  tearDown(() async {
    XtreamSignInCheck.debugGet = null;
    DeviceModel.override = null;
    await tearDownHarness();
  });

  Finder field(String label) => find.byWidgetPredicate((w) =>
      w is EditableText && w.focusNode.debugLabel == label);
  Finder form(PlaylistType type) => find.byType(type == PlaylistType.xtream
      ? NewXtreamCodePlaylistScreen
      : NewM3uPlaylistScreen);

  /// Deja pasar tiempo de verdad: base de datos, red local e isolates.
  Future<void> io(WidgetTester tester, [int n = 40]) async {
    for (var i = 0; i < n; i++) {
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> until(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 40 && f.evaluate().isEmpty; i++) {
      await io(tester, 5);
    }
    expect(f, findsWidgets);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await io(tester, 10);
  }

  void surface(WidgetTester tester, bool tv) {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize =
        (tv ? const Size(960, 540) : const Size(390, 844)) * 2;
    addTearDown(tester.view.reset);
  }

  const old = 'http://viejo.example/v/usuario/clave/1.mp4';

  Playlist list(PlaylistType type, {String id = 'zz', String? url}) => Playlist(
        id: id,
        name: 'Mi lista',
        type: type,
        url: url ?? 'http://viejo.example',
        username: type == PlaylistType.xtream ? 'usuario' : null,
        password: type == PlaylistType.xtream ? 'clave1' : null,
        createdAt: DateTime(2026),
      );

  /// Copia sin contraseña hecha en un aparato, tal como queda en otro limpio.
  Future<Uint8List> restoredElsewhere(PlaylistType type,
      {bool import = true}) async {
    final db = harnessDb, at = DateTime(2026);
    final m3u = type == PlaylistType.m3u;
    await PlaylistService.savePlaylist(list(type));
    if (m3u) {
      await db.insertM3uItems([
        M3uItem(
            id: 'i1',
            playlistId: 'zz',
            url: old,
            contentType: ContentType.vod,
            name: 'Una peli'),
      ]);
    }
    await db.insertFavorite(Favorite(
      id: 'f',
      playlistId: 'zz',
      contentType: ContentType.vod,
      streamId: m3u ? old : '77',
      m3uItemId: m3u ? 'i1' : null,
      name: 'Una peli',
      createdAt: at,
      updatedAt: at,
    ));
    await WatchHistoryService().saveWatchHistory(WatchHistory(
      playlistId: 'zz',
      contentType: ContentType.vod,
      streamId: m3u ? 'i1' : '77',
      lastWatched: at,
      title: 'Una peli',
    ));
    final copy = await BackupService.exportOutside();
    await PlaylistService.deletePlaylist('zz');
    if (import) {
      await BackupService.importBackupBytes(copy);
      await UserPreferences.setLastPlaylist('zz');
    }
    return copy;
  }

  void acceptAccount() => XtreamSignInCheck.debugGet = (_) async =>
      http.Response(
          jsonEncode({
            'user_info': {'auth': 1, 'status': 'Active'},
            'server_info': <String, dynamic>{},
          }),
          200);

  /// Lista M3U servida en local; el isolate que la lee no pasa por el corte de
  /// red de las pruebas.
  Future<String> serveM3u(WidgetTester tester, String film) async =>
      (await tester.runAsync(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((r) {
          r.response
            ..write('#EXTM3U\n#EXTINF:-1 group-title="Cine",Una peli\n$film\n'
                '#EXTINF:-1 group-title="Cine",Otra\n${film}2\n')
            ..close();
        });
        return 'http://127.0.0.1:${server.port}/lista.m3u';
      }))!;

  Future<void> submit(WidgetTester tester) async {
    final save = find.text('Guardar').last;
    await tester.ensureVisible(save);
    await tester.pump();
    await tester.tap(save);
  }

  for (final (where, tv) in [('TV', true), ('teléfono', false)]) {
    for (final type in PlaylistType.values) {
      for (final cold in [true, false]) {
        testWidgets(
            '$where, ${type.name}, ${cold ? 'arranque en frío' : 'tras restaurar'}: '
            'pide los datos y conserva lo guardado', (tester) async {
          await setUpHarness(tv: tv);
          DeviceModel.override = 'Hisense 65';
          await tester.runAsync(() => restoredElsewhere(type));
          final film = 'http://nuevo.example/v/otro/clave2/1.mp4';
          final url = type == PlaylistType.m3u
              ? await serveM3u(tester, film)
              : 'http://nuevo.example';
          acceptAccount();
          surface(tester, tv);
          late BuildContext context;
          await pumpScreen(
              tester,
              cold
                  ? const AppInitializerScreen()
                  : Builder(builder: (c) {
                      context = c;
                      return const SizedBox();
                    }),
              size: null);
          if (!cold) restartAfterRestore(context);
          await until(tester, form(type));
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.textContaining('se restauró sin sus datos'), findsOneWidget);
          expect(find.text('Mi lista'), findsWidgets);
          final m3u = type == PlaylistType.m3u;
          expect(FocusManager.instance.primaryFocus?.debugLabel,
              m3u ? 'm3u-url' : 'xc-url');

          TextEditingController text(String label) =>
              tester.widget<EditableText>(field(label)).controller;
          text(m3u ? 'm3u-url' : 'xc-url').text = url;
          if (!m3u) {
            text('xc-username').text = 'otro';
            text('xc-password').text = 'clave2';
          }
          await tester.pump();
          await submit(tester);
          await until(tester, find.byType(FirstSyncView));
          await io(tester, 30);

          final p = (await tester.runAsync(PlaylistService.getPlaylists))!.single;
          expect((p.id, p.name, p.url), ('zz', 'Mi lista', url));
          expect(p.password, m3u ? null : 'clave2');
          expect(AppState.currentPlaylist?.lacksAccess, isFalse);
          final f = (await tester.runAsync(harnessDb.getAllFavorites))!.single;
          expect((f.id, f.playlistId), ('f', 'zz'));
          if (m3u) {
            // La clave es otra: se reconoce por el título.
            expect(f.streamId, film);
            expect(f.m3uItemId, isNotEmpty);
          } else {
            expect(f.streamId, '77');
          }
          final h = await tester.runAsync(() => WatchHistoryService()
              .getWatchHistory('zz', m3u ? 'i1' : '77'));
          expect(h?.title, 'Una peli');
          await close(tester);
        });
      }

      testWidgets('$where, ${type.name}: con las listas protegidas, el arranque '
          'pide el PIN antes del formulario', (tester) async {
        await setUpHarness(tv: tv);
        final pin = ParentalService.instance;
        addTearDown(pin.relock);
        await tester.runAsync(() async {
          await restoredElsewhere(type);
          await pin.setPin('1234');
          pin.relock();
          await parentalScopePref.write(['sources']);
          // El caso más estricto: se pide cada vez.
          await parentalGraceMinutes.write(0);
        });
        surface(tester, tv);
        await pumpScreen(tester, const AppInitializerScreen(), size: null);
        final enter = find.text('Poner el PIN');
        await until(tester, enter);
        expect(form(type), findsNothing);
        expect(find.byType(ErrorWidget), findsNothing);

        Future<void> type4(String digits) async {
          if (tv) {
            for (final d in digits.split('')) {
              await dpad(tester, LogicalKeyboardKey(0x30 + int.parse(d)));
            }
            await tester.tap(find.descendant(
                of: find.byType(TvPinPad),
                matching: find.bySemanticsLabel('Confirmar')));
          } else {
            await tester.enterText(find.byType(TextField), digits);
            await tester.testTextInput.receiveAction(TextInputAction.done);
          }
        }

        // Cancelar, o un PIN malo, no lo abre.
        await tester.tap(enter);
        await io(tester, 10);
        await tester.binding.handlePopRoute();
        await io(tester, 10);
        expect(enter, findsOneWidget);
        expect(form(type), findsNothing);
        await tester.tap(enter);
        await io(tester, 10);
        await type4('9999');
        // La comprobación corre en otro isolate y tarda.
        await until(tester, find.text('PIN incorrecto'));
        expect(form(type), findsNothing);
        await type4('1234');
        await until(tester, form(type));
        await io(tester, 15);
        expect(FocusManager.instance.primaryFocus?.debugLabel,
            type == PlaylistType.m3u ? 'm3u-url' : 'xc-url');
        await close(tester);
      });

      testWidgets('$where, ${type.name}: ATRÁS lleva a las listas, y ahí se avisa',
          (tester) async {
        await setUpHarness(tv: tv);
        await tester.runAsync(() => restoredElsewhere(type));
        surface(tester, tv);
        await pumpScreen(tester, const AppInitializerScreen(), size: null);
        await until(tester, form(type));
        // Con el teclado cerrado: en el teléfono el campo lo abre al llegar.
        FocusManager.instance.primaryFocus?.unfocus();
        await io(tester, 12);
        await tester.binding.handlePopRoute();
        await until(tester, find.byType(PlaylistScreen));
        await until(tester, find.textContaining('Faltan los datos de acceso'));
        await io(tester, 15);
        expect(form(type), findsNothing);
        await tester.tap(find.byType(PlaylistCard));
        await until(tester, form(type));
        await close(tester);
      });
    }

    testWidgets('$where: «Editar lista» cambia el nombre sin pedir nada más',
        (tester) async {
      await setUpHarness(tv: tv);
      await tester
          .runAsync(() => PlaylistService.savePlaylist(list(PlaylistType.xtream)));
      XtreamSignInCheck.debugGet = (_) => fail('no hay nada que comprobar');
      surface(tester, tv);
      await pumpScreen(tester, const PlaylistScreen(), size: null);
      await until(tester, find.text('Mi lista'));
      await tester.longPress(find.text('Mi lista'));
      await io(tester, 10);
      await tester.tap(find.text('Editar lista'));
      await until(tester, form(PlaylistType.xtream));
      expect(find.textContaining('se restauró sin sus datos'), findsNothing);
      tester.widget<EditableText>(field('xc-name')).controller.text = 'De casa';
      await tester.pump();
      await submit(tester);
      await until(tester, find.text('De casa'));
      final p = (await tester.runAsync(PlaylistService.getPlaylists))!.single;
      expect((p.id, p.name, p.password), ('zz', 'De casa', 'clave1'));
      await close(tester);
    });

    testWidgets('$where: cambiar la clave de una lista M3U no pierde favoritos',
        (tester) async {
      await setUpHarness(tv: tv);
      const film = 'http://viejo.example/v/usuario/claveNueva/1.mp4';
      final url = await serveM3u(tester, film);
      await tester.runAsync(() async {
        await PlaylistService.savePlaylist(
            list(PlaylistType.m3u, url: 'http://viejo.example/l.m3u'));
        await harnessDb.insertM3uItems([
          M3uItem(
              id: 'i1',
              playlistId: 'zz',
              url: old,
              contentType: ContentType.vod,
              name: 'Una peli'),
        ]);
        await harnessDb.insertFavorite(Favorite(
            id: 'f',
            playlistId: 'zz',
            contentType: ContentType.vod,
            streamId: old,
            m3uItemId: 'i1',
            name: 'Una peli',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026)));
      });
      surface(tester, tv);
      await pumpScreen(
          tester,
          NewM3uPlaylistScreen(
              editing: list(PlaylistType.m3u, url: 'http://viejo.example/l.m3u')),
          size: null);
      final address = tester.widget<EditableText>(field('m3u-url')).controller;

      // Una dirección que falla no toca nada.
      address.text = 'http://127.0.0.1:9/nada.m3u';
      await tester.pump();
      await submit(tester);
      await io(tester, 40);
      expect(form(PlaylistType.m3u), findsOneWidget);
      expect((await tester.runAsync(PlaylistService.getPlaylists))!.single.url,
          'http://viejo.example/l.m3u');
      expect(
          await tester.runAsync(() => harnessDb.getM3uItemsByPlaylist('zz')),
          hasLength(1));

      address.text = url;
      await tester.pump();
      await submit(tester);
      await until(tester, find.byType(FirstSyncView));
      await io(tester, 30);
      final f = (await tester.runAsync(harnessDb.getAllFavorites))!.single;
      expect((f.streamId, f.m3uItemId), (film, 'i1'));
      await close(tester);
    });

    testWidgets('$where: al restaurar avisa solo si faltarán claves',
        (tester) async {
      await setUpHarness(tv: tv);
      final copy = (await tester.runAsync(
          () => restoredElsewhere(PlaylistType.xtream, import: false)))!;
      final preview =
          (await tester.runAsync(() => BackupService.previewBackupBytes(copy)))!;
      surface(tester, tv);
      final note = find.textContaining('no incluye las claves de tus listas');
      await pumpScreen(
          tester, RestorePreviewScreen(bytes: copy, preview: preview),
          size: null);
      await until(tester, note);
      expect(find.textContaining('tus otras listas se conservan'),
          findsOneWidget);
      await close(tester);
      // Aquí las claves ya están: restaurar no las quita.
      await tester
          .runAsync(() => PlaylistService.savePlaylist(list(PlaylistType.xtream)));
      await pumpScreen(
          tester, RestorePreviewScreen(bytes: copy, preview: preview),
          size: null);
      await io(tester);
      expect(note, findsNothing);
      await close(tester);
    });
  }

  test('nadie da por hecho que una lista tiene sus datos', () {
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      expect(
          f.readAsStringSync(),
          isNot(matches(RegExp(
              r'[pP]laylist!?\.(url|username|password)!(?!\.isNotEmpty)'))),
          reason: f.path);
    }
  });
}
