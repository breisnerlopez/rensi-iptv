import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/guide_bridge.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_ingest.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg_service.dart';
import 'package:rensi_iptv/widgets/live/live_guide.dart';

import '../services/epg/epg_test_support.dart';
import 'nav_harness.dart' show fakePlaylist;

/// TV en vivo lee la programación del `epg.db` DE VERDAD: un XMLTV importado
/// por el mismo camino que en la app y leído por su isolate.
void main() {
  setUpAll(loadTestSqlite);

  /// Una guía recién importada, con carpeta y base propias de cada test. Los
  /// `addTearDown` corren al revés: se cierra la base y después se borra.
  Future<EpgRepository> importedGuide() async {
    AppState.currentPlaylist = fakePlaylist;
    addTearDown(() => AppState.currentPlaylist = null);
    final dir = Directory.systemTemp.createTempSync('nav_epg');
    addTearDown(() => dir.delete(recursive: true));
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final from = now - now % 3600;
    final xml = File('${dir.path}/guia.xml');
    writeXmltv(xml, channels: 2, from: from - 3600, hours: 12);
    final db = '${dir.path}/epg.db';
    await EpgIngestJob.start(ingestRequest(
            db, xml.uri.toString(), [channel(1), channel(2)],
            now: now))
        .result;
    final repo = EpgRepository(path: db, setup: loadTestSqlite);
    addTearDown(repo.dispose);
    return repo;
  }

  ContentItem item(String id) => ContentItem(
      id, 'Canal $id', '', ContentType.liveStream,
      liveStream: LiveStream(
          streamId: id,
          name: 'Canal $id',
          streamIcon: '',
          categoryId: 'a',
          epgChannelId: 'canal$id.es',
          playlistId: 'p1'));

  test('ahora, después y sinopsis salen de epg.db, sin preguntar al panel',
      () async {
    final repo = await importedGuide();
    var asked = 0;
    final guide = LiveGuide(
      playlistId: 'pl',
      store: EpgGuideStore('pl', store: repo),
      service: EpgService((id) async {
        asked++;
        return const <EpgEntry>[];
      }),
    );
    final list = await guide.upcoming(item('2'));
    expect(list.length, greaterThan(6));
    // El que empezó hace una hora ya terminó: el primero es el segundo.
    expect(list.first.title, 'Programa 1 & más');
    expect(list.first.isLiveAt(DateTime.now()), isTrue);
    expect(list.first.description, startsWith('Sinopsis 2-1:'));
    expect(list[1].title, 'Programa 2 & más');
    expect(list[1].start, list.first.end);
    expect(asked, 0);

    expect(await guide.upcoming(item('99')), isEmpty);
    expect(asked, 1, reason: 'sin guía guardada se pregunta al panel');
  });
}
