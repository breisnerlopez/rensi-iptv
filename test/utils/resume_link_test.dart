import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/utils/resume_link.dart';

import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = createTestDatabase());
  tearDown(() async {
    AppState.currentPlaylist = null;
    await db.close();
  });

  Playlist list(PlaylistType type, [String id = 'l1']) =>
      AppState.currentPlaylist = Playlist(
          id: id, name: 'L', type: type, createdAt: DateTime(2026),
          url: 'http://x', username: 'u', password: 'p');

  Future<TvHomeLink?> link(ContentItem item) async =>
      TvHomeLink.tryParse(await resumeLink(item, AppState.currentPlaylist, db));

  test('Xtream: película, canal y episodio, listos para reproducir', () async {
    list(PlaylistType.xtream);
    for (final (type, seriesId, expected) in [
      (ContentType.vod, null, 'movie'),
      (ContentType.liveStream, null, 'live'),
      (ContentType.series, '7', 'episode'),
    ]) {
      final l = (await link(ContentItem('42', 'T', '', type, seriesId: seriesId)))!;
      expect((l.playlistId, l.type, l.id, l.seriesId, l.play),
          ('l1', expected, '42', seriesId, true));
    }
  });

  test('M3U: el episodio va por su número, nunca por su dirección', () async {
    list(PlaylistType.m3u);
    const url = 'http://x/u/p/9.mkv';
    await db.into(db.m3uEpisodes).insert(M3uEpisodesCompanion.insert(
        playlistId: 'l1',
        seriesId: 's',
        seasonNumber: 2,
        episodeNumber: 5,
        name: 'E',
        url: url,
        cover: const Value(null)));
    final raw = await resumeLink(
        ContentItem(url, 'E', '', ContentType.series, seriesId: 's'),
        AppState.currentPlaylist,
        db);
    expect(raw, isNot(contains('mkv')));
    expect(TvHomeLink.tryParse(raw)!.id, '2.5');
  });

  test('Drive: vuelve por su lista, sin la dirección local', () async {
    AppState.currentPlaylist = Playlist(
        id: DriveLink.playlistId,
        name: 'Google Drive',
        type: PlaylistType.m3u,
        url: DriveLink.playlistUrl,
        createdAt: DateTime(2026));
    await db.into(db.m3uEpisodes).insert(M3uEpisodesCompanion.insert(
        playlistId: DriveLink.playlistId,
        seriesId: 'drive:serie:faro',
        seasonNumber: 1,
        episodeNumber: 2,
        name: 'E',
        url: '${const DriveLink('e2', 'Faro S01E02.mkv')}'));
    const local = 'http://127.0.0.1:5/clave/e2/Faro.mkv';
    final raw = await resumeLink(
        ContentItem('drive:e2', 'E', '', ContentType.series,
            seriesId: 'drive:serie:faro',
            overrideUrl: local,
            m3uItem: M3uItem(
                id: 'drive:e2',
                playlistId: DriveLink.playlistId,
                url: local,
                contentType: ContentType.series)),
        AppState.currentPlaylist,
        db);
    expect(raw, isNot(contains('clave')));
    expect(TvHomeLink.tryParse(raw)!.id, '1.2');
  });

  test('sin título que buscar en su lista no hay enlace', () async {
    list(PlaylistType.xtream, '__cast__');
    expect(await link(ContentItem('1', 'T', '', ContentType.vod)), isNull);
    list(PlaylistType.xtream);
    expect(await link(ContentItem('1', 'T', '', ContentType.series)), isNull);
    list(PlaylistType.m3u);
    expect(await link(ContentItem('http://x/a.mp4', 'T', '', ContentType.vod)),
        isNull);
    AppState.currentPlaylist = null;
  });
}
