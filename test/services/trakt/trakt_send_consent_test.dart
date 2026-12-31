import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../backup/backup_env.dart';

/// Quien apagó «Registrar lo que veo» en la 2.24.0, que no tenía «Enviar a Trakt
/// lo que veo», no envía nada: tampoco si llega aquí por una copia o vincula
/// Trakt después.
void main() {
  final env = BackupEnv();
  late TraktHarness h;

  setUp(() async {
    await env.setUp();
    TraktConfig.debugClientId = 'app';
    h = TraktHarness(db: env.db);
  });
  tearDown(() async {
    h.service.dispose();
    TraktConfig.debugClientId = null;
    await env.tearDown();
  });

  List<String> writes() => [
        for (final l in h.server.log)
          if (!l.startsWith('GET ') && !l.contains(' /oauth/')) l,
      ];
  Future<void> reopen() async {
    h.service.dispose();
    h.service = h.create();
    await h.service.load();
  }

  /// Ver, dejar a medias y guardar un favorito.
  Future<void> use() async {
    for (final (id, f) in [('1', 1.0), ('2', .4)]) {
      h.clock.advance(const Duration(minutes: 10));
      await seedMovie(env.db, id, 'Peli $id', tmdb: 600 + int.parse(id));
      await WatchHistoryService()
          .saveWatchHistory(historyRow(id, f, h.clock.value));
    }
    await seedMovie(env.db, '3', 'Peli 3', tmdb: 603);
    await env.db.insertFavorite(Favorite(
      id: 'f',
      playlistId: 'p1',
      contentType: ContentType.vod,
      streamId: '3',
      name: 'Peli 3',
      createdAt: h.clock.value,
      updatedAt: h.clock.value,
    ));
    await h.service.syncNow();
  }

  Future<void> expectReceiveOnly() async {
    expect(h.service.isConnected, isTrue);
    expect(h.service.settings.send, isFalse);
    expect(await UserPreferences.getTraktSend(), isFalse);
    await use();
    await reopen();
    await h.service.syncNow();
    expect(h.service.settings.send, isFalse);
    expect(writes(), isEmpty);
  }

  /// Hecha con la 2.24.0 de verdad, con una cuenta inventada.
  Uint8List copy2240() =>
      File('test/fixtures/copia_2_24_0_registro_apagado.json')
          .readAsBytesSync();

  /// Una copia con estos ajustes, hecha en otro aparato.
  Future<Uint8List> copyWith(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    final bytes = await BackupService.exportLocal();
    SharedPreferences.setMockInitialValues({});
    return bytes;
  }

  group('restaurar una copia de la 2.24.0 con el registro apagado', () {
    test('no trae el ajuste nuevo', () {
      final raw = jsonDecode(utf8.decode(copy2240())) as Map<String, dynamic>;
      final text = utf8
          .decode(gzip.decode(base64Decode(raw['payload'] as String)));
      // La primera línea son los ajustes; las demás, tablas.
      final payload = jsonDecode(const LineSplitter().convert(text).first)
          as Map<String, dynamic>;
      final settings = payload['settings'] as Map<String, dynamic>;
      expect(settings['trakt_sync_scrobble'], isFalse);
      expect(settings, isNot(contains('trakt_send')));
    });

    for (final strategy in BackupMergeStrategy.values) {
      test('instalación nueva ($strategy): solo recibe', () async {
        await h.service.load();
        await BackupService.importBackupBytes(copy2240(), strategy: strategy);
        expect(await UserPreferences.getTraktSend(), isFalse);
        await h.service.reloadAfterRestore();
        await h.connect(); // la sesión de la copia no vale en el simulado
        await expectReceiveOnly();
      });
    }

    test('la app muere antes de atenderla: al abrir, igual', () async {
      await BackupService.importBackupBytes(copy2240());
      await reopen();
      expect(h.service.settings.send, isFalse);
      await h.connect();
      await expectReceiveOnly();
    });

    test('sobre un aparato que envía: la copia manda', () async {
      await h.connect();
      expect(await UserPreferences.hasTraktSend(), isTrue);
      await BackupService.importBackupBytes(copy2240());
      await h.service.reloadAfterRestore();
      await expectReceiveOnly();
    });

    test('conservando lo de aquí, manda lo de aquí', () async {
      await h.connect();
      await BackupService.importBackupBytes(copy2240(),
          strategy: BackupMergeStrategy.keepLocal);
      await h.service.reloadAfterRestore();
      expect(h.service.settings.send, isTrue);
    });
  });

  group('conservar lo de aquí, con una copia que trae el envío encendido', () {
    Future<void> restore(Map<String, Object> here) async {
      final bytes =
          await copyWith({'trakt_send': true, 'trakt_sync_scrobble': true});
      SharedPreferences.setMockInitialValues(here);
      await h.service.load();
      await BackupService.importBackupBytes(bytes,
          strategy: BackupMergeStrategy.keepLocal);
      await h.service.reloadAfterRestore();
      await h.connect();
    }

    test('registro apagado aquí y envío sin decidir: solo recibe', () async {
      await restore({'trakt_sync_scrobble': false});
      await expectReceiveOnly();
    });

    test('envío encendido aquí: sigue encendido', () async {
      await restore({'trakt_sync_scrobble': false, 'trakt_send': true});
      expect(h.service.settings.send, isTrue);
    });

    test('sin nada decidido aquí: vale lo de la copia', () async {
      await restore({});
      expect(h.service.settings.send, isTrue);
    });
  });

  group('restaurar una copia que ya trae el ajuste', () {
    for (final send in [true, false]) {
      for (final scrobble in [true, false]) {
        test('envío $send, registro $scrobble: se respeta', () async {
          final bytes = await copyWith(
              {'trakt_send': send, 'trakt_sync_scrobble': scrobble});
          await h.service.load();
          await BackupService.importBackupBytes(bytes);
          await h.service.reloadAfterRestore();
          await h.connect();
          expect(h.service.settings.send, send);
          expect(h.service.settings.scrobble, scrobble);
          await reopen();
          expect(h.service.settings.send, send);
          expect(h.service.asksSendOff, isFalse);
        });
      }
    }

    test('con la cuenta vinculada, la copia siempre lo lleva', () async {
      await h.connect();
      await h.service
          .updateSettings(() => UserPreferences.setTraktSyncScrobble(false));
      final prefs = await SharedPreferences.getInstance();
      final bytes = await copyWith({
        for (final k in prefs.getKeys())
          if (prefs.get(k) case final Object v) k: v,
      });
      await BackupService.importBackupBytes(bytes);
      expect(await UserPreferences.hasTraktSend(), isTrue);
      expect(await UserPreferences.getTraktSend(), isTrue,
          reason: 'apagó solo los avisos');
    });
  });

  group('vincular por primera vez', () {
    test('con el registro apagado desde la 2.24.0: solo recibe', () async {
      SharedPreferences.setMockInitialValues({'trakt_sync_scrobble': false});
      await h.connect();
      await expectReceiveOnly();
      expect(h.service.asksSendOff, isFalse);
      // Encenderlo a mano se respeta, también al volver a vincular.
      await h.service.updateSettings(() => UserPreferences.setTraktSend(true));
      await h.service.disconnect();
      h.clock.advance(const Duration(minutes: 1));
      await h.connect();
      expect(h.service.settings.send, isTrue);
    });

    test('habiendo abierto antes la 2.24.1 sin vincular, igual', () async {
      SharedPreferences.setMockInitialValues({'trakt_sync_scrobble': false});
      await h.service.load(); // deja anotado que se puede enviar
      expect(h.service.store.sending, isTrue);
      await reopen();
      await h.connect();
      await expectReceiveOnly();
    });

    test('instalación nueva: envía de fábrica', () async {
      await h.connect();
      expect(h.service.settings.send, isTrue);
      await use();
      expect(writes(), isNotEmpty);
    });
  });

  test('la 2.24.1 ya enviaba con el registro apagado y sin decidirlo: para y '
      'pregunta', () async {
    await h.connect();
    SharedPreferences.setMockInitialValues({'trakt_sync_scrobble': false});
    await h.service.store.save();
    await h.disk
        .write('state', (await h.disk.read('state'))!..remove('askSendOff'));
    await reopen();
    expect(h.service.asksSendOff, isTrue);
    h.server.log.clear();
    await expectReceiveOnly();
    expect(h.service.asksSendOff, isTrue);
  });

  for (final all in [true, false]) {
    test('en la 2.24.1 eligió «${all ? 'Enviar todo' : 'Solo lo nuevo'}» y apagó '
        'solo los avisos: sigue enviando, sin pregunta', () async {
      await h.connect();
      await h.service.decideUpload(send: all);
      SharedPreferences.setMockInitialValues({'trakt_sync_scrobble': false});
      await h.disk
          .write('state', (await h.disk.read('state'))!..remove('askSendOff'));
      await reopen();
      expect(h.service.settings.send, isTrue);
      expect(h.service.settings.scrobble, isFalse);
      expect(await UserPreferences.hasTraktSend(), isTrue);
      expect(h.service.asksSendOff, isFalse);
      h.server.log.clear();
      await use();
      expect(writes(), isNotEmpty);
    });

    test('todo encendido y el envío guardado (decisión: $all): ni se apaga ni '
        'pregunta', () async {
      await h.connect();
      await h.service.decideUpload(send: all);
      SharedPreferences.setMockInitialValues(
          {'trakt_send': true, 'trakt_sync_scrobble': true});
      await h.disk
          .write('state', (await h.disk.read('state'))!..remove('askSendOff'));
      for (var i = 0; i < 2; i++) {
        await reopen();
        expect(h.service.settings.send, isTrue);
        expect(h.service.asksSendOff, isFalse);
      }
      h.server.log.clear();
      await use();
      expect(writes(), isNotEmpty);
    });
  }
}
