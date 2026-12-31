// Actualizar una TV desde 2.23.0: lo enviado desde el móvil tiene que seguir a
// la vista y al alcance del mando. La base es la de esa versión (esquema 18).
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/tv_standalone_creds_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/cast/cast_history_replay.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../navigation/nav_harness.dart';

/// Lo que guarda una TV con 2.23.0 que solo recibe: con aparato y cuenta, un
/// episodio, y la partición plana de los móviles más antiguos.
const _tvRows = '''
DELETE FROM watch_histories;
INSERT INTO watch_histories VALUES
 ('__cast__:movil-1',1,'1005',NULL,1980000,5400000,1798000300,'','Enviada con cuenta','mkv','lista-xtream'),
 ('__cast__:movil-1',2,'5003102','5003',720000,2700000,1798000200,'','Episodio enviado','mp4','lista-xtream'),
 ('__cast__:movil-1',2,'5003101','5003',2700000,2700000,1798000150,'','Episodio anterior','mp4','lista-xtream'),
 ('__cast__',1,'1009',NULL,3000000,6000000,1798000100,'','Enviada antigua',NULL,NULL),
 ('__cast__',1,'1010',NULL,3000000,6000000,1798000050,'','',NULL,NULL);
''';

void main() {
  late Directory dir;
  setUpAll(loadFonts);

  /// Base de 2.23.0 en disco, abierta (y migrada) por la app de ahora.
  Future<void> upgrade(WidgetTester t, {bool lists = false}) async {
    await setUpHarness();
    await t.runAsync(() async {
      dir = Directory.systemTemp.createTempSync('tv223');
      final path = p.join(dir.path, 'rensi-iptv.sqlite');
      final raw = sql.sqlite3.open(path)
        ..execute(File('test/fixtures/schema_v18.sql').readAsStringSync())
        ..execute(_tvRows);
      if (!lists) raw.execute('DELETE FROM playlists;');
      expect(raw.userVersion, 18);
      raw.dispose();
      final old = GetIt.instance<AppDatabase>();
      await GetIt.instance.unregister<AppDatabase>();
      await old.close();
      final db = AppDatabase(NativeDatabase(File(path)));
      GetIt.instance.registerSingleton<AppDatabase>(db);
      await db.customSelect('SELECT 1').get();
      await TvStandaloneCredsService.save('lista-xtream',
          url: 'http://h.example', user: 'u', pass: 'c');
    });
    addTearDown(() async {
      final db = GetIt.instance<AppDatabase>();
      await tearDownHarness();
      await db.close();
      dir.deleteSync(recursive: true);
    });
  }

  Future<void> real(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('sin listas: la portada enseña lo enviado y deja añadir una',
      (t) async {
    await upgrade(t);
    await pumpAt(t, const AppInitializerScreen(), tv960);
    await real(t);
    expect(t.takeException(), isNull);
    expect(find.text('Enviado desde el teléfono'), findsOneWidget);
    for (final title in [
      'Enviada con cuenta',
      'Episodio enviado',
      'Enviada antigua',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Episodio anterior'), findsNothing);

    // Con el mando: un título, el siguiente, y arriba «Añadir una lista».
    expect(focusedKey(), 'f:continue_all:1005');
    await key(t, kRight);
    expect(focusedKey(), 'f:continue_all:5003');
    await key(t, kRight);
    await key(t, kOk); // sin cuenta guardada no se puede repetir: lo dice
    await real(t);
    expect(find.textContaining('Vuelve a enviarlo'), findsOneWidget);
    await key(t, kUp);
    expect(focusedKey(), 'f:enviado:ajustes');
    await key(t, kLeft);
    expect(focusedKey(), 'f:enviado:restaurar');
    await key(t, kLeft);
    expect(focusedKey(), 'f:enviado:lista');
    await key(t, kOk);
    await real(t);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await androidBack(t);
    await real(t);
    expect(find.byType(WelcomeScreen), findsNothing);
    expect(find.text('Enviada con cuenta'), findsOneWidget);
  });

  testWidgets('las que llevan cuenta se pueden volver a ver sin el móvil',
      (t) async {
    await upgrade(t);
    await t.runAsync(() async {
      final rows = await WatchHistoryService().getCastHistoryAll();
      expect(rows, hasLength(5), reason: 'ninguna fila se pierde');
      final first = rows.first;
      expect((first.title, first.watchDuration),
          ('Enviada con cuenta', const Duration(minutes: 33)));
      expect(await standaloneUrlForHistory(first),
          'http://h.example/movie/u/c/1005.mkv');
    });
  });

  testWidgets('sin nada enviado sigue saliendo la bienvenida', (t) async {
    await upgrade(t);
    await t.runAsync(() => WatchHistoryService().clearAllHistory());
    await pumpAt(t, const AppInitializerScreen(), tv960);
    await real(t);
    expect(find.byType(WelcomeScreen), findsOneWidget);
  });

  testWidgets('con listas: fila en el Inicio, al alcance del mando',
      (t) async {
    await upgrade(t, lists: true);
    AppState.currentPlaylist = fakePlaylist;
    resetNavigation();
    WatchHistory? removed;
    await pumpAt(
        t,
        HomeShell(
          playlist: fakePlaylist,
          sections: AppSection.values,
          onSearch: () {},
          onDownloads: () {},
          pageBuilder: (_, s) => s != AppSection.home
              ? const SizedBox()
              : RedesignHome(
                  movieCategories: const [],
                  seriesCategories: const [],
                  continueWatching: const [],
                  onOpen: (_) {},
                  onPlay: (_) {},
                  onResume: (_) {},
                  onRemove: (h) => removed = h,
                ),
        ),
        tv960);
    await real(t);
    expect(find.text('Enviado desde el teléfono'), findsOneWidget);
    expect(find.text('Enviada con cuenta'), findsWidgets);
    for (var i = 0;
        i < 4 && focusedKey()?.startsWith('f:home:continue:') != true;
        i++) {
      await key(t, i == 0 ? kUp : kDown);
    }
    expect(focusedKey(), 'f:home:continue:1005');
    await key(t, kRight);
    expect(focusedKey(), 'f:home:continue:5003');
    expect(removed, isNull);

    // Un envío nuevo aparece sin salir del Inicio.
    await t.runAsync(() => WatchHistoryService().saveWatchHistory(WatchHistory(
        playlistId: '__cast__:movil-1',
        contentType: ContentType.vod,
        streamId: '77',
        lastWatched: DateTime(2030),
        title: 'Recién enviada')));
    EventBus().emit('tv_history_changed', null);
    await real(t);
    expect(find.text('Recién enviada'), findsWidgets);
  });
}
