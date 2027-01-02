import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/backup/backup_collector.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/services/backup/backup_restorer.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/services/backup/device_fit.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';
import 'package:rensi_iptv/services/backup/restore_hooks.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_env.dart';

/// Un valor admitido y distinto del de por defecto para cada clave. Se prueban
/// varios porque una clave puede llegar de otra rama con su propio validador, y
/// las del método antiguo ni siquiera dicen su tipo. Null si ninguno vale.
Object? _sample(PrefKey<Object> key) {
  final base = key.defaultValue;
  final typed = switch (base) {
    final bool v => [!v],
    // (5: para las listas cerradas de minutos que no admiten ni 1 ni 0.)
    final int v => [v + 1, v - 1, 1, 0, 5],
    final double v => [v + 1.5, v + 0.1, v - 0.1],
    List _ => [
        ['uno', 'dos'],
        ['app'],
      ],
    _ => const <Object>[],
  };
  final texts = [
    'valor-${key.name}',
    'fr',
    'light',
    'cover',
    'hw_direct',
    'usb',
    'weekly',
    'beta',
    'movies',
    'auto',
    'always',
    'vod',
    'openai',
    'https://example.org/guide.xml',
    '[{"id":7}]',
    '{"a":1}',
  ];
  for (final value in [...typed, if (base is String) ...texts, true, 1, 1.1]) {
    if (value != base &&
        equals(value)
            .matches(PrefsRegistry.normalize(key, key.name, value), {})) {
      return value;
    }
  }
  return null;
}

Playlist _playlist(String id, {PlaylistType type = PlaylistType.xtream}) =>
    Playlist(
      id: id,
      name: 'Lista $id',
      type: type,
      url: 'http://$id.example:8080',
      username: 'user-$id',
      password: 'pass-$id',
      createdAt: DateTime(2026, 1, 2, 3, 4, 5),
    );

void main() {
  final env = BackupEnv();
  setUp(env.setUp);
  tearDown(env.tearDown);

  Future<void> history(String playlist, String stream, int ms,
          {DateTime? at}) =>
      env.db.into(env.db.watchHistories).insertOnConflictUpdate(
            WatchHistoriesCompanion.insert(
              playlistId: playlist,
              contentType: ContentType.series,
              streamId: stream,
              seriesId: const Value('serie'),
              watchDuration: Value(ms),
              totalDuration: const Value(180000),
              lastWatched: at ?? DateTime(2026, 3, 4),
              title: 'Capítulo $stream',
              containerExtension: const Value('mkv'),
              providerId: const Value('prov'),
              watchedAt: Value(DateTime(2026, 2, 1)),
            ),
          );

  Future<void> favorite(String id, String stream, {int? order}) =>
      env.db.into(env.db.favorites).insert(FavoritesCompanion.insert(
            id: id,
            playlistId: 'a',
            contentType: ContentType.vod.index,
            streamId: stream,
            name: 'Título $stream',
            createdAt: Value(DateTime(2025, 5, 5)),
            updatedAt: Value(DateTime(2025, 6, 6)),
            sortOrder: Value(order),
          ));

  /// Estado completo: todas las claves, secretos y tablas que viajan.
  Future<void> fill() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in PrefsRegistry.keys) {
      if (!key.scope.travels) continue;
      final value = _sample(key);
      if (value == null) {
        // Solo un formato propio (un JSON con forma fija) puede no tener
        // muestra; los demás tipos siempre la tienen.
        expect(UserPreferences.importValidators, contains(key.name));
        continue;
      }
      await PrefKey.writeRaw(prefs, key.name, value);
    }
    await TmdbCredentialsService.saveCredential('tmdb-propia');
    await SecretPref.storage.write(
      key: 'parental.pin',
      value: '${base64Encode([1, 2, 3])}:${base64Encode(List.filled(32, 4))}',
    );
    await PlaylistService.savePlaylist(_playlist('a'));
    await PlaylistService.savePlaylist(
      _playlist('archivo', type: PlaylistType.m3u).copyWith(
        url: 'mi-lista.m3u',
        username: null,
        password: null,
      ),
    );
    await history('a', '10', 63000);
    await history('__cast__:movil', '11', 5000);
    await favorite('f1', '20', order: 2);
    await favorite('f2', '21', order: 1);
    await env.db.upsertReminder(RemindersCompanion.insert(
      id: 'a:canal:1',
      channelId: 'canal',
      playlistId: 'a',
      title: 'Programa',
      start: DateTime(2030),
      notificationId: 99,
    ));
    // El contenido de una lista cargada desde un archivo no se puede volver a
    // descargar.
    await env.db.into(env.db.m3uItems).insert(M3uItemsCompanion.insert(
          id: 'item-1',
          playlistId: 'archivo',
          url: 'http://cdn.example/1.ts',
          name: const Value('Canal uno'),
          contentType: ContentType.liveStream.index,
          createdAt: Value(DateTime(2025, 1, 1)),
          updatedAt: Value(DateTime(2025, 1, 1)),
        ));
  }

  Uint8List jsonBytes(Object value) =>
      Uint8List.fromList(utf8.encode(jsonEncode(value)));

  /// Un archivo v2 bien formado con [payload] a medida.
  Future<Uint8List> v2(
    Map<String, dynamic> payload, {
    String? model = 'Hisense 65',
  }) =>
      BackupCodec.encode(
        BackupHeader(
          formatVersion: 2,
          schemaVersion: 18,
          deviceModel: model,
          createdAt: DateTime(2026),
        ),
        payload,
      );

  Matcher failsWith(String code) => throwsA(
      isA<BackupFormatException>().having((e) => e.code, 'code', code));

  group('ida y vuelta', () {
    for (final (name, password) in [('en claro', null), ('cifrada', 'clave')]) {
      test('$name: exportar, borrar y restaurar deja el mismo estado',
          () async {
        await fill();
        final before = await env.dump();
        final hash = await PrefsRegistry.prefsHash();
        final bytes = await BackupService.exportBackupBytes(
            passphrase: password);

        await env.wipe();
        expect(await PrefsRegistry.prefsHash(), isNot(hash));
        final report = await BackupService.importBackupBytes(
          bytes,
          passphrase: password,
          strategy: BackupMergeStrategy.replace,
        );

        expect(await env.dump(), before);
        expect(await PrefsRegistry.prefsHash(), hash);
        expect(report.created, 2);
        expect(report.history, 2);
        expect(report.favorites, 2);
        expect(report.reminders, 1);
        expect(report.otherRows, 0);
        expect(report.accounts, 2);
        expect(report.invalidItems, 0);
        expect(report.ignoredKeys, isEmpty);
      });
    }

    test('las claves declaradas con el método antiguo también viajan',
        () async {
      await UserPreferences.setTvHomePublishMovies(false);
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      await BackupService.importBackupBytes(bytes);
      expect(await UserPreferences.getTvHomePublishMovies(), isFalse);
    });

    test('las claves y secretos de otro flujo viajan con solo declararlos',
        () async {
      const auto = PrefKey<bool>('x_auto', defaultValue: true);
      const agent = PrefKey<String>('x_agent_', defaultValue: '', family: true);
      const token = SecretPref('x.token', isAccount: true);
      const driveToken = SecretPref(
        'x.drive',
        isAccount: true,
        excludedFrom: {BackupDestination.drive},
      );
      PrefsRegistry.debugAdd(const PrefsFragment(
        'x',
        keys: [auto, agent],
        secrets: [token, driveToken],
      ));
      expect(await BackupService.hasAccounts(), isFalse);
      await auto.write(false);
      await agent.of('lista-1').write('VLC');
      await token.write('t');
      await driveToken.write('d');
      expect(await BackupService.hasAccounts(), isTrue);

      final file = await BackupService.exportBackupBytes();
      final drive = await BackupService.exportBackupBytes(
          destination: BackupDestination.drive);
      await env.wipe();
      await BackupService.importBackupBytes(file);
      expect(await auto.read(), isFalse);
      expect(await agent.of('lista-1').read(), 'VLC');
      expect(await token.read(), 't');
      expect(await driveToken.read(), 'd');

      // Restaurar desde Drive no cierra la sesión de Drive.
      await driveToken.write('nueva');
      await BackupService.importBackupBytes(
        drive,
        strategy: BackupMergeStrategy.replace,
      );
      expect(await driveToken.read(), 'nueva');
    });

    test('el PIN parental restaurado vuelve a pedirse', () async {
      await ParentalService.instance.setPin('1234');
      final bytes = await BackupService.exportBackupBytes();
      expect(utf8.decode(bytes), isNot(contains('1234"')));
      await env.wipe();
      await BackupService.importBackupBytes(bytes);
      expect(ParentalService.instance.isUnlocked, isFalse);
      expect(await ParentalService.instance.verifyPin('0000'), isFalse);
      expect(await ParentalService.instance.verifyPin('1234'), isTrue);
    });

    test('un recordatorio que el sistema no deja programar no se queda',
        () async {
      await fill();
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      BackupRestorer.debugScheduleReminder = (_) async => false;
      final report = await BackupService.importBackupBytes(bytes);
      expect(report.reminders, 0);
      expect(await env.db.getAllReminders(), isEmpty);
    });
  });

  group('ajustes que dependen del aparato', () {
    test('en el mismo modelo se aplican', () async {
      await UserPreferences.setVideoDecoder('hw_direct');
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      await BackupService.importBackupBytes(bytes);
      expect(await UserPreferences.getVideoDecoder(), 'hw_direct');
    });

    test('en otro modelo también se aplican: son ajustes de la aplicación; '
        'solo lo que es del aparato queda guardado y vuelve al suyo',
        () async {
      await UserPreferences.setVideoDecoder('hw_direct');
      await UserPreferences.setVolume(30);
      await recordingsLocation.write('/mnt/usb/grabaciones');
      final fromTv = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Pixel 9';
      final report = await BackupService.importBackupBytes(fromTv);
      expect(await UserPreferences.getVideoDecoder(), 'hw_direct');
      expect(await UserPreferences.getVolume(), 100,
          reason: 'el volumen es de cada aparato');
      expect(report.waitingForModels, ['Hisense 65']);
      expect(await recordingsLocation.read(), '');
      await UserPreferences.setVideoDecoder('software');
      final fromPhone = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Hisense 65';
      await BackupService.importBackupBytes(fromPhone);
      expect(await UserPreferences.getVideoDecoder(), 'software');
      expect(await UserPreferences.getVolume(), 30);
      expect(await recordingsLocation.read(), '/mnt/usb/grabaciones');
    });

    test('el hw_copy de un teléfono no se impone en una TV donde saldría '
        'corrupto, ni lo que aprendió', () async {
      final before = DeviceFit.facts;
      addTearDown(() => DeviceFit.facts = before);
      // Una TV de la que no se sabe el chip.
      DeviceFit.facts =
          () async => const DeviceVideoFacts(isTelevision: true);
      DeviceModel.override = 'Pixel 9';
      await UserPreferences.setVideoDecoder('hw_copy');
      await UserPreferences.setVideoDecoderMemory('pixel', {'hevc': 'hw_copy'});
      final fromPhone = await BackupService.exportBackupBytes();
      expect(utf8.decode(fromPhone), isNot(contains('auto_memory')));

      await env.wipe();
      DeviceModel.override = 'Hisense 65';
      await BackupService.importBackupBytes(fromPhone);
      expect(await UserPreferences.getVideoDecoder(), 'auto');
      expect(await UserPreferences.getVideoDecoderMemory('pixel'), isEmpty);

      // Con otro modo elegido aquí, lo que no vale deja «Automático» y avisa.
      await UserPreferences.setVideoDecoder('hw_direct');
      final report = await BackupService.importBackupBytes(fromPhone);
      expect(await UserPreferences.getVideoDecoder(), 'auto');
      expect(report.adjustedForDevice, ['video_decoder_mode']);
      // «Añadir solo lo que falta» no toca lo de aquí.
      await UserPreferences.setVideoDecoder('hw_direct');
      await BackupService.importBackupBytes(fromPhone,
          strategy: BackupMergeStrategy.keepLocal);
      expect(await UserPreferences.getVideoDecoder(), 'hw_direct');
    });

    test('formato antiguo, sin etiqueta: se da por elegido en este aparato',
        () async {
      Future<String> restore(Map<String, Object> settings) async {
        await env.wipe();
        await BackupService.importBackupBytes(utf8.encode(jsonEncode({
          'schemaVersion': 1,
          'settings': settings,
        })));
        return UserPreferences.getVideoDecoder();
      }

      expect(await restore({'video_decoder_mode': 'software'}), 'software');
      expect(await restore({'video_decoder_mode': 'hw_direct'}), 'hw_direct');
      // Lo que no pudo salir de una versión publicada no se adopta.
      expect(await restore({'video_decoder_mode': 'hw_copy'}), 'auto');
      expect(await restore({'video_decoder_mode': 3}), 'auto');
      expect(
          await restore({
            'video_decoder_mode': 'software',
            'video_decoder_mode_device': 'otro',
          }),
          'auto');
    });

    test('el modelo se compone sin repetir el fabricante', () {
      expect(DeviceModel.join('Hisense', '65A6H'), 'Hisense 65A6H');
      expect(DeviceModel.join('HISENSE', 'Hisense 65'), 'Hisense 65');
      expect(DeviceModel.join('', ''), 'Android');
    });
  });

  group('estrategias', () {
    setUp(() async {
      await PlaylistService.savePlaylist(_playlist('a'));
      await history('a', '1', 1000);
      await favorite('remoto', '20');
      await UserPreferences.setLocale('es');
      await TmdbCredentialsService.saveCredential('de-la-copia');
    });

    Future<Uint8List> thenLocal() async {
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      await PlaylistService.savePlaylist(
          _playlist('a').copyWith(name: 'Local', password: 'local'));
      await PlaylistService.savePlaylist(_playlist('solo-aqui'));
      await history('a', '1', 9000);
      await history('a', '2', 2000);
      await favorite('local', '20');
      await UserPreferences.setLocale('de');
      await UserPreferences.setAmoled(true);
      return bytes;
    }

    Future<int?> watched() async => (await (env.db.select(env.db.watchHistories)
              ..where((w) => w.streamId.equals('1')))
            .getSingle())
        .watchDuration;

    test('combinar: manda la copia y lo de aquí se queda', () async {
      final report = await BackupService.importBackupBytes(await thenLocal());
      expect((report.created, report.updated), (0, 1));
      expect((await PlaylistService.getPlaylistById('a'))!.password, 'pass-a');
      expect(await PlaylistService.getPlaylists(), hasLength(2));
      expect(await watched(), 1000);
      expect(await env.db.select(env.db.watchHistories).get(), hasLength(2));
      expect(await UserPreferences.getLocale(), 'es');
      expect(await UserPreferences.getAmoled(), isTrue);
      // El mismo título marcado en los dos aparatos no sale dos veces.
      expect(await env.db.getAllFavorites(), hasLength(1));
    });

    test('lo visto después de hacer la copia no retrocede, salvo al reemplazar',
        () async {
      final bytes = await BackupService.exportBackupBytes();
      await history('a', '1', 80 * 60000, at: DateTime(2026, 3, 5));
      final report = await BackupService.importBackupBytes(bytes);
      expect(await watched(), 80 * 60000);
      expect(report.history, 0);

      await history('a', '1', 5, at: DateTime(2026, 1, 1));
      await BackupService.importBackupBytes(bytes);
      expect(await watched(), 1000, reason: 'aquí se vio antes');

      await history('a', '1', 80 * 60000, at: DateTime(2026, 3, 5));
      await BackupService.importBackupBytes(bytes,
          strategy: BackupMergeStrategy.replace);
      expect(await watched(), 1000);
    });

    test('combinar nunca quita el «visto»: queda el más reciente', () async {
      Future<DateTime?> mark(String stream) async =>
          (await env.db.select(env.db.watchHistories).get())
              .singleWhere((r) => r.streamId == stream)
              .watchedAt;
      int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
      Future<void> restore(String stream, DateTime at, {DateTime? seen}) async =>
          BackupService.importBackupBytes(await v2({
            'tables': {
              'watch_histories': [
                {
                  'playlist_id': 'a',
                  'content_type': ContentType.series.index,
                  'stream_id': stream,
                  'watch_duration': 30000,
                  'total_duration': 180000,
                  'last_watched': secs(at),
                  'title': stream,
                  if (seen != null) 'watched_at': secs(seen),
                },
              ],
            },
          }));

      // `history` pone la marca el 1 de febrero.
      await history('a', 'visto', 1000);
      await restore('visto', DateTime(2026, 5));
      expect(await mark('visto'), DateTime(2026, 2, 1),
          reason: 'copia del esquema 19, más reciente y a medias');
      await restore('visto', DateTime(2026, 6), seen: DateTime(2026, 1));
      expect(await mark('visto'), DateTime(2026, 2, 1));
      await restore('visto', DateTime(2026, 1), seen: DateTime(2026, 4));
      expect(await mark('visto'), DateTime(2026, 4),
          reason: 'aunque la fila de aquí sea la que se queda');

      // Terminado antes de existir la marca: se deduce de la posición.
      await history('a', 'antiguo', 179000);
      await env.db.customStatement(
          "UPDATE watch_histories SET watched_at = NULL WHERE stream_id = 'antiguo'");
      await restore('antiguo', DateTime(2026, 5));
      expect(await mark('antiguo'), DateTime(2026, 3, 4));
    });

    test('añadir lo que falta: lo de aquí no cambia', () async {
      final report = await BackupService.importBackupBytes(
        await thenLocal(),
        strategy: BackupMergeStrategy.keepLocal,
      );
      expect(report.skipped, 1);
      expect((await PlaylistService.getPlaylistById('a'))!.password, 'local');
      expect(await watched(), 9000);
      expect(await UserPreferences.getLocale(), 'de');
      expect(await TmdbCredentialsService.getStoredCredential(),
          'de-la-copia');
    });

    test('reemplazar: queda como la copia, con las descargas de las listas '
        'quitadas borradas', () async {
      final bytes = await thenLocal();
      final video = File('${env.support.path}/pelicula.mp4')
        ..writeAsStringSync('x');
      await env.db.into(env.db.downloads).insert(DownloadsCompanion.insert(
            contentId: '1',
            contentType: 'vod',
            title: 'Película',
            filePath: Value(video.path),
            status: const Value('complete'),
            addedAt: 1,
            playlistId: 'solo-aqui',
          ));
      final report = await BackupService.importBackupBytes(
        bytes,
        strategy: BackupMergeStrategy.replace,
      );
      expect(report.removed, 1);
      expect((await PlaylistService.getPlaylists()).single.id, 'a');
      expect(await env.db.select(env.db.watchHistories).get(), hasLength(1));
      expect(await UserPreferences.getAmoled(), isFalse);
      expect(await SecretPref.storage.read(key: 'playlist.solo-aqui.password'),
          isNull);
      expect(video.existsSync(), isFalse);
    });

    test('una copia sin credenciales no borra las de aquí', () async {
      final bytes =
          await BackupService.exportBackupBytes(includeSecrets: false);
      final report = await BackupService.importBackupBytes(
        bytes,
        strategy: BackupMergeStrategy.replace,
      );
      expect(report.updated, 1);
      expect((await PlaylistService.getPlaylistById('a'))!.password, 'pass-a');
      expect(await env.db.select(env.db.watchHistories).get(), hasLength(1));
      expect(await TmdbCredentialsService.getStoredCredential(),
          'de-la-copia');
    });
  });

  group('solo ajustes', () {
    test('no lleva listas, cuentas ni historial, y restaurarla no los toca',
        () async {
      await PlaylistService.savePlaylist(_playlist('a'));
      await history('a', '1', 1000);
      await TmdbCredentialsService.saveCredential('secreta');
      await UserPreferences.setLocale('es');
      await UserPreferences.setVideoDecoder('hw_direct');
      final bytes = await BackupService.exportBackupBytes(settingsOnly: true);
      final preview = await BackupService.previewBackupBytes(bytes);
      expect(preview.header.settingsOnly, isTrue);
      expect(
          (preview.playlists.length, preview.history, preview.accounts),
          (0, 0, 0));

      await UserPreferences.setLocale('de');
      await UserPreferences.setAmoled(true);
      await UserPreferences.setVideoDecoder('software');
      for (final strategy in BackupMergeStrategy.values.reversed) {
        await BackupService.importBackupBytes(bytes, strategy: strategy);
        expect(await PlaylistService.getPlaylists(), hasLength(1));
        expect(await env.db.select(env.db.watchHistories).get(), hasLength(1));
        expect(await TmdbCredentialsService.getStoredCredential(), 'secreta');
        expect(await UserPreferences.getAmoled(), isTrue);
      }
      expect(await UserPreferences.getLocale(), 'es');
      expect(await UserPreferences.getVideoDecoder(), 'hw_direct');
    });
  });

  group('sin sitio para la instantánea', () {
    setUp(() => BackupService.debugNoSpace = true);
    tearDown(() => BackupService.debugNoSpace = false);

    test('no toca nada hasta que se acepta no poder deshacer', () async {
      await UserPreferences.setLocale('es');
      final bytes = await BackupService.exportBackupBytes();
      await UserPreferences.setLocale('de');
      await expectLater(BackupService.importBackupBytes(bytes),
          throwsA(isA<NoUndoException>()));
      expect(await UserPreferences.getLocale(), 'de');
      final report =
          await BackupService.importBackupBytes(bytes, withoutUndo: true);
      expect(report.canUndo, isFalse);
      expect(await UserPreferences.getLocale(), 'es');
    });

    test('reemplazar todo no se permite ni aceptándolo', () async {
      final bytes = await BackupService.exportBackupBytes();
      await PlaylistService.savePlaylist(_playlist('a'));
      await expectLater(
        BackupService.importBackupBytes(bytes,
            strategy: BackupMergeStrategy.replace, withoutUndo: true),
        throwsA(isA<NoUndoException>()),
      );
      expect(await PlaylistService.getPlaylists(), hasLength(1));
    });
  });

  group('avisar a quien compara aparatos', () {
    tearDown(RestoreHooks.debugReset);

    test('se le llama tras restaurar y tras deshacer, una vez cada una',
        () async {
      final calls = <DateTime>[];
      await RestoreHooks.register('x', (at) async => calls.add(at));
      expect(calls, isEmpty, reason: 'nunca se ha restaurado nada');
      final bytes = await BackupService.exportBackupBytes();
      await BackupService.importBackupBytes(bytes);
      expect(calls, [await RestoreHooks.epoch()]);
      await BackupService.undoLastRestore();
      expect(calls, hasLength(2));
      expect(calls[1].isAfter(calls[0]), isTrue);
      await RestoreHooks.register('x', (at) async => calls.add(at));
      expect(calls, hasLength(2));
    });

    test('si la app murió antes de atenderlo, o falló, se repite', () async {
      await BackupService.importBackupBytes(
          await BackupService.exportBackupBytes());
      var fail = true;
      final calls = <DateTime>[];
      Future<void> handler(DateTime at) async {
        calls.add(at);
        if (fail) throw StateError('sin red');
      }

      await RestoreHooks.register('x', handler);
      fail = false;
      await RestoreHooks.register('x', handler);
      await RestoreHooks.register('x', handler);
      expect(calls, hasLength(2));
    });
  });

  group('copias antiguas (formato 1)', () {
    test('se restauran listas, ajustes, historial, favoritos y clave de TMDb',
        () async {
      final bytes = jsonBytes({
        'schemaVersion': 1,
        'exportedAt': '2026-01-01T00:00:00.000Z',
        'includesSecrets': true,
        'playlists': [_playlist('a').toJson()],
        'settings': {'locale': 'pt', 'volume': 30, 'clave_retirada': 1},
        'credentials': {'tmdb': 'antigua'},
        'watchHistory': [
          {
            'playlist_id': 'a',
            'content_type': ContentType.vod.index,
            'stream_id': '5',
            'watch_duration': 1000,
            'total_duration': 9000,
            'last_watched': '2026-01-01T10:00:00.000Z',
            'title': 'Película',
          },
          {'roto': true},
        ],
        'favorites': [
          {
            'id': 'f',
            'playlist_id': 'a',
            'content_type': ContentType.vod.index,
            'stream_id': '5',
            'name': 'Película',
            'created_at': '2025-01-01T00:00:00.000Z',
            'updated_at': '2025-01-02T00:00:00.000Z',
          },
        ],
      });
      final preview = await BackupService.previewBackupBytes(bytes);
      expect(preview.header.formatVersion, 1);
      expect((preview.history, preview.favorites, preview.settings), (1, 1, 2));
      expect(preview.invalidItems, 1);
      expect(await PlaylistService.getPlaylists(), isEmpty,
          reason: 'mirar no escribe');

      final report = await BackupService.importBackupBytes(bytes);
      expect(report.ignoredKeys, ['clave_retirada']);
      expect(await UserPreferences.getLocale(), 'pt');
      expect(await UserPreferences.getVolume(), 30);
      expect(await TmdbCredentialsService.getStoredCredential(), 'antigua');
      final fav = (await env.db.getAllFavorites()).single;
      expect(fav.updatedAt.toUtc(), DateTime.utc(2025, 1, 2));
      expect((await env.db.select(env.db.watchHistories).getSingle()).title,
          'Película');
    });

    test('una copia hecha por 2.23.0 se restaura entera', () async {
      final file = File('test/fixtures/copia_2_23_0.json');
      final old = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final settings = old['settings'] as Map<String, dynamic>;
      expect(settings, hasLength(26),
          reason: 'todas las claves que exportaba 2.23.0');

      final report =
          await BackupService.importBackupBytes(await file.readAsBytes());
      expect(report.ignoredKeys, isEmpty);
      expect(report.invalidItems, 0);
      final prefs = await SharedPreferences.getInstance();
      expect({for (final k in settings.keys) k: prefs.get(k)}, settings);
      expect(await UserPreferences.getVolume(), 63);

      expect(await TmdbCredentialsService.getStoredCredential(),
          (old['credentials'] as Map)['tmdb']);
      expect(
        {
          for (final p in await PlaylistService.getPlaylists())
            p.id: (p.name, '${p.type}', p.url, p.username, p.password),
        },
        {
          for (final p in old['playlists'] as List)
            p['id']: (p['name'], p['type'], p['url'], p['username'], p['password']),
        },
      );
      expect(
        {
          for (final h in await env.db.select(env.db.watchHistories).get())
            '${h.playlistId}/${h.streamId}': (h.watchDuration, h.totalDuration),
        },
        {
          for (final h in old['watchHistory'] as List)
            '${h['playlist_id']}/${h['stream_id']}':
                (h['watch_duration'], h['total_duration']),
        },
      );
      expect((await env.db.getAllFavorites()).map((f) => f.id).toSet(),
          {for (final f in old['favorites'] as List) f['id']});
    });

    test('volumen y decodificador sin aparato: se dan por propios', () async {
      Future<BackupReport> restore(Map<String, Object> settings) =>
          BackupService.importBackupBytes(jsonBytes(
              {'schemaVersion': 1, 'playlists': [], 'settings': settings}));

      await restore({'volume': 250, 'video_decoder_mode': 'software'});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('video_decoder_mode'), 'software');

      final report =
          await restore({'volume': 40, 'video_decoder_mode': 'hw_copy'});
      expect(prefs.getDouble('volume'), 40);
      expect(prefs.getString('video_decoder_mode'), 'software');
      expect(report.ignoredKeys, ['video_decoder_mode']);

      expect((await restore({'volume': 'alto'})).invalidItems, 1);
      expect(prefs.getDouble('volume'), 40);
    });

    test('al reemplazar no borra ajustes que aquella versión no guardaba',
        () async {
      await UserPreferences.setAmoled(true);
      await history('a', '1', 1000);
      await BackupService.importBackupBytes(
        jsonBytes({'schemaVersion': 1, 'playlists': [], 'settings': {}}),
        strategy: BackupMergeStrategy.replace,
      );
      expect(await UserPreferences.getAmoled(), isTrue);
      expect(await env.db.select(env.db.watchHistories).get(), hasLength(1));
    });
  });

  group('archivos dañados', () {
    test('truncado en cualquier punto: se rechaza y no cambia nada', () async {
      await fill();
      final bytes = await BackupService.exportBackupBytes();
      final before = await env.dump();
      for (final part in [0, 1, 40, bytes.length ~/ 2, bytes.length - 1]) {
        await expectLater(
          BackupService.importBackupBytes(Uint8List.sublistView(bytes, 0, part)),
          throwsA(isA<BackupFormatException>()),
          reason: '$part bytes',
        );
      }
      expect(await env.dump(), before);
    });

    test('un byte cambiado en el contenido o en la cabecera', () async {
      final bytes = await BackupService.exportBackupBytes();
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final payload = json['payload'] as String;
      final other = payload[20] == 'A' ? 'B' : 'A';
      await expectLater(
        BackupService.importBackupBytes(jsonBytes(
            {...json, 'payload': payload.replaceRange(20, 21, other)})),
        failsWith('backup_corrupt'),
      );
      await expectLater(
        BackupService.importBackupBytes(
            jsonBytes({...json, 'deviceModel': 'Otro'})),
        failsWith('backup_corrupt'),
      );
    });

    test('formato más nuevo: pide actualizar', () async {
      final json = jsonDecode(
              utf8.decode(await BackupService.exportBackupBytes()))
          as Map<String, dynamic>;
      await expectLater(
        BackupService.importBackupBytes(
            jsonBytes({...json, 'formatVersion': 3})),
        failsWith('backup_schema_unsupported'),
      );
      // Lo que ve una app 2.23: un schemaVersion que no admite, no un archivo
      // a medio leer.
      expect(json['schemaVersion'], greaterThan(1));
    });

    test('archivo que no es una copia', () async {
      for (final bytes in [
        jsonBytes({'hola': 1}),
        jsonBytes([1, 2]),
        Uint8List.fromList([0xff, 0xfe, 0x00]),
      ]) {
        await expectLater(BackupService.importBackupBytes(bytes),
            failsWith('backup_invalid_format'));
      }
    });

    test('tipos erróneos y claves desconocidas se saltan; lo demás entra',
        () async {
      final bytes = await v2({
        'settings': {
          'amoled_enabled': 'sí',
          'locale': 'es',
          'clave_del_futuro': 5,
          'cast_device_id': 'suplantado',
        },
        'deviceSettings': ['no'],
        'credentials': {
          'parental.pin': 'sin-formato',
          'tmdb.credential': 3,
          'cast.tls.key': 'suplantada',
        },
        'playlists': [
          _playlist('a').toJson(),
          'basura',
          {'name': 'sin id'},
        ],
        'tables': {
          'tabla_del_futuro': [
            {'a': 1},
          ],
          'favorites': 'no es una lista',
          'watch_histories': [
            {
              'playlist_id': 'a',
              'content_type': 0,
              'stream_id': '1',
              'last_watched': 1700000000,
              'title': 'Buena',
              'columna_del_futuro': 'x',
            },
            {
              'playlist_id': 'a',
              'content_type': 99, // rompería cada lectura del historial
              'stream_id': '2',
              'last_watched': 1700000000,
              'title': 'Mala',
            },
            {
              'playlist_id': 'a',
              'content_type': 0,
              'stream_id': 3,
              'last_watched': 'ayer',
              'title': 'Mala',
            },
            {'title': 'Incompleta'},
          ],
        },
      });
      final report = await BackupService.importBackupBytes(bytes);
      expect(report.created, 1);
      expect(report.history, 1);
      expect(report.ignoredKeys, containsAll([
        'clave_del_futuro',
        'cast_device_id',
        'cast.tls.key',
        'tabla_del_futuro',
      ]));
      expect(report.invalidItems, 9);
      expect(await UserPreferences.getLocale(), 'es');
      expect(await UserPreferences.getAmoled(), isFalse);
      expect(await ParentalService.instance.hasPin(), isFalse);
      expect((await env.db.select(env.db.watchHistories).get()).single.title,
          'Buena');
    });
  });

  group('todo o nada', () {
    const steps = [
      'settings',
      'secrets',
      'playlists',
      'watch_histories',
      'favorites',
      'reminders',
      'done',
    ];
    for (final strategy in BackupMergeStrategy.values) {
      test('${strategy.name}: un fallo en cualquier paso lo deshace entero',
          () async {
        await fill();
        final bytes = await BackupService.exportBackupBytes();
        await env.wipe();
        await PlaylistService.savePlaylist(
            _playlist('a').copyWith(password: 'local'));
        await PlaylistService.savePlaylist(_playlist('solo-aqui'));
        await history('a', '10', 1);
        await favorite('mio', '77');
        await UserPreferences.setLocale('de');
        await UserPreferences.setHiddenCategories(['3']);
        await TmdbCredentialsService.saveCredential('local');
        final before = await env.dump();

        for (final step in steps) {
          var reached = false;
          BackupRestorer.debugStep = (s) {
            if (s != step) return;
            reached = true;
            throw const FileSystemException('sin espacio');
          };
          await expectLater(
            BackupService.importBackupBytes(bytes, strategy: strategy),
            throwsA(isA<FileSystemException>()),
          );
          expect(reached, isTrue, reason: step);
          expect(await env.dump(), before, reason: 'fallo en $step');
        }
        expect(await BackupService.recoverInterruptedRestore(), isFalse);
      });
    }

    test('si la app muere a mitad, al arrancar vuelve al estado anterior',
        () async {
      await PlaylistService.savePlaylist(_playlist('a'));
      await UserPreferences.setLocale('es');
      final point = await BackupService.exportBackupBytes();
      final before = await env.dump();

      // Lo que queda en disco de un proceso muerto: instantánea, marca y
      // ajustes a medio cambiar.
      final dir = Directory('${env.support.path}/restore-points')..createSync();
      File('${dir.path}/restore-1.json').writeAsBytesSync(point);
      File('${dir.path}/pending').writeAsStringSync('restore-1.json');
      await UserPreferences.setLocale('ru');
      await UserPreferences.setAmoled(true);
      await SecretPref.storage.write(key: 'playlist.a.password', value: 'otra');
      PlaylistService.invalidateCache();

      expect(await BackupService.recoverInterruptedRestore(), isTrue);
      expect(await env.dump(), before);
      expect(await BackupService.recoverInterruptedRestore(), isFalse);
    });

    test('una marca ilegible no abandona la recuperación', () async {
      await UserPreferences.setLocale('es');
      final point = await BackupService.exportBackupBytes();
      final dir = Directory('${env.support.path}/restore-points');
      for (final mark in [
        <int>[],
        [0xff, 0x00],
        utf8.encode('restore-99.json'),
        utf8.encode('../otro'),
      ]) {
        dir.createSync();
        File('${dir.path}/restore-1.json').writeAsBytesSync([1]);
        File('${dir.path}/restore-2.json').writeAsBytesSync(point);
        File('${dir.path}/pending').writeAsBytesSync(mark);
        await UserPreferences.setLocale('ru');
        expect(await BackupService.recoverInterruptedRestore(), isTrue);
        expect(await UserPreferences.getLocale(), 'es');
        expect(File('${dir.path}/pending').existsSync(), isFalse);
      }
    });

    test('las descargas se borran cuando ya no hay marcha atrás', () async {
      final bytes = await BackupService.exportBackupBytes();
      await PlaylistService.savePlaylist(_playlist('a'));
      final video = File('${env.support.path}/p.mp4')..writeAsStringSync('x');
      await env.db.into(env.db.downloads).insert(DownloadsCompanion.insert(
            contentId: '1',
            contentType: 'vod',
            title: 'Película',
            filePath: Value(video.path),
            status: const Value('complete'),
            addedAt: 1,
            playlistId: 'a',
          ));
      final marker = File('${env.support.path}/restore-points/pending');
      var checked = false;
      BackupRestorer.debugStep = (step) {
        if (step != 'done') return;
        checked = true;
        expect(marker.existsSync(), isTrue);
        expect(video.existsSync(), isTrue);
      };
      await BackupService.importBackupBytes(bytes,
          strategy: BackupMergeStrategy.replace);
      expect(checked, isTrue);
      expect(marker.existsSync(), isFalse);
      expect(video.existsSync(), isFalse);
    });

    test('un recordatorio que desaparece deja de sonar', () async {
      final cancelled = <int>[];
      BackupRestorer.debugCancelReminder = (id) async => cancelled.add(id);
      addTearDown(() => BackupRestorer.debugCancelReminder = null);
      final empty = await BackupService.exportBackupBytes();
      await fill();
      ParentalService.instance.allowRestore(); // hay PIN: se dio
      await BackupService.importBackupBytes(empty);
      expect(cancelled, isEmpty, reason: 'combinar no quita ninguno');
      ParentalService.instance.allowRestore(); // hay PIN: se dio
      await BackupService.importBackupBytes(empty,
          strategy: BackupMergeStrategy.replace);
      expect(cancelled, [99]);
    });

    test('deshacer la última restauración', () async {
      await fill();
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      await PlaylistService.savePlaylist(_playlist('mia'));
      await UserPreferences.setLocale('de');
      final before = await env.dump();
      expect(await BackupService.undoPoint(), isNull);

      final report = await BackupService.importBackupBytes(bytes);
      expect(report.canUndo, isTrue);
      expect(await BackupService.undoPoint(), isNotNull);
      expect(await PlaylistService.getPlaylists(), hasLength(3));

      ParentalService.instance.allowRestore(); // hay PIN: se dio
      await BackupService.undoLastRestore();
      expect(await env.dump(), before);
      expect(await BackupService.undoPoint(), isNull);
      expect(await BackupService.undoLastRestore(), isNull);
    });

    test('el historial restaurado se anuncia como ajeno; al deshacer, no',
        () async {
      await fill();
      final bytes = await BackupService.exportBackupBytes();
      final received = <HistoryReceived>[];
      final sub = EventBus()
          .on<HistoryReceived>(HistoryReceived.event)
          .listen(received.add);
      addTearDown(sub.cancel);
      ParentalService.instance.allowRestore();
      await BackupService.importBackupBytes(bytes);
      expect(received, isEmpty, reason: 'son las mismas filas de aquí');
      await env.wipe();
      ParentalService.instance.allowRestore();
      await BackupService.importBackupBytes(bytes);
      final rows = await env.db.select(env.db.watchHistories).get();
      expect(rows, isNotEmpty);
      expect({
        for (final r in received.single.rows)
          (r.playlistId, r.at.millisecondsSinceEpoch ~/ 1000),
      }, {
        for (final r in rows)
          (r.playlistId, r.lastWatched.millisecondsSinceEpoch ~/ 1000),
      });
      received.clear();
      ParentalService.instance.allowRestore();
      await BackupService.undoLastRestore();
      expect(received, isEmpty);
    });

    test('se conservan dos instantáneas', () async {
      final bytes = await BackupService.exportBackupBytes();
      for (var i = 0; i < 4; i++) {
        await BackupService.importBackupBytes(bytes);
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final files = Directory('${env.support.path}/restore-points').listSync();
      expect(files, hasLength(2));
    });
  });

  test('una copia del esquema 19, sin la marca de visto, entra entera',
      () async {
    final report = await BackupService.importBackupBytes(await v2({
      'tables': {
        'watch_histories': [
          for (final (id, ms) in [('acabada', 5900000), ('a medias', 600000)])
            {
              'playlist_id': 'a',
              'content_type': 1,
              'stream_id': id,
              'watch_duration': ms,
              'total_duration': 6000000,
              'last_watched': 1700000000,
              'title': id,
            },
        ],
      },
    }));
    expect((report.history, report.invalidItems), (2, 0));
    final seen = {
      for (final r in await env.db.select(env.db.watchHistories).get())
        r.streamId: WatchHistory.fromDrift(r),
    };
    expect(seen['acabada']!.watchedAt, isNull);
    expect(seen['acabada']!.isWatched, isTrue);
    expect(seen['a medias']!.isWatched, isFalse);
  });

  test('una columna obligatoria que la copia no conocía no tira sus filas',
      () async {
    Map<String, Object?> row(String stream, {bool title = true}) => {
          'playlist_id': 'a',
          'content_type': 0,
          'stream_id': stream,
          'last_watched': 1700000000,
          if (title) 'title': 'T$stream',
        };
    final old = await BackupService.importBackupBytes(await v2({
      'tables': {
        'watch_histories': [row('1', title: false), row('2', title: false)],
      },
    }));
    expect((old.history, old.invalidItems), (2, 0));
    // Si las demás filas sí la traen, la que falta está dañada.
    final broken = await BackupService.importBackupBytes(await v2({
      'tables': {
        'watch_histories': [row('3', title: false), row('4')],
      },
    }));
    expect((broken.history, broken.invalidItems), (1, 1));
  });

  test('el catálogo grande de una lista de archivo va y vuelve por trozos',
      () async {
    await PlaylistService.savePlaylist(
      _playlist('archivo', type: PlaylistType.m3u).copyWith(url: 'lista.m3u'),
    );
    const total = 1234;
    await env.db.batch((b) => b.insertAll(env.db.m3uItems, [
          for (var i = 0; i < total; i++)
            M3uItemsCompanion.insert(
              id: '$i',
              playlistId: 'archivo',
              url: 'http://cdn.example/$i.ts',
              name: Value('Línea\nNº $i — «ñ»'),
              contentType: ContentType.vod.index,
              createdAt: Value(DateTime(2025)),
              updatedAt: Value(DateTime(2025)),
            ),
        ]));
    final before = await env.dump();
    final pages = await BackupCollector.pages()
        .where((p) => p.table == 'm3u_items')
        .toList();
    expect([for (final p in pages) p.rows.length], [500, 500, 234]);
    final bytes = await BackupService.exportBackupBytes();
    await env.wipe();
    await BackupService.importBackupBytes(bytes);
    final after = await env.dump();
    expect(after['table m3u_items'], before['table m3u_items']);
  });

  test('una copia grande cabe y se lee entera', () async {
    await env.db.batch((b) => b.insertAll(env.db.watchHistories, [
          for (var i = 0; i < 5000; i++)
            WatchHistoriesCompanion.insert(
              playlistId: 'a',
              contentType: ContentType.vod,
              streamId: '$i',
              lastWatched: DateTime(2026),
              title: 'Título número $i',
            ),
        ]));
    final bytes = await BackupService.exportBackupBytes();
    expect(bytes.length, lessThan(200 * 1000), reason: 'va comprimida');
    await env.wipe();
    final report = await BackupService.importBackupBytes(bytes);
    expect(report.history, 5000);
  });

  test('nombre de archivo: aparato, fecha y tipo', () async {
    final at = DateTime(2026, 12, 31, 21, 4, 9);
    expect(await BackupService.suggestedFileName(now: at),
        'rensi-backup-hisense-65-20261231-210409.json');
    expect(
      await BackupService.suggestedFileName(
          now: at, automatic: true, encrypted: true),
      'rensi-backup-hisense-65-20261231-210409-auto.aipbak',
    );
  });
}
