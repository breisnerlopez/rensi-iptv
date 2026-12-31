import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';

Playlist xtreamList([String id = 'p1', String name = 'Lista']) => Playlist(
      id: id,
      name: name,
      type: PlaylistType.xtream,
      url: 'http://$id.test',
      username: 'u',
      password: 'p',
      createdAt: DateTime(2026),
    );

Playlist m3uList([String id = 'm1', String name = 'M3U']) => Playlist(
    id: id, name: name, type: PlaylistType.m3u, createdAt: DateTime(2026));

Category liveCategory(String playlistId, String id, String name) => Category(
    categoryId: id,
    categoryName: name,
    parentId: 0,
    playlistId: playlistId,
    type: CategoryType.live);

LiveStream channel(String id, String name, String category,
        {String playlistId = 'p1',
        int? number,
        int archiveDays = 0,
        String epg = ''}) =>
    LiveStream(
        streamId: id,
        name: name,
        streamIcon: '',
        categoryId: category,
        epgChannelId: epg,
        playlistId: playlistId,
        number: number,
        tvArchive: archiveDays > 0 ? 1 : 0,
        tvArchiveDuration: archiveDays);

M3uItem m3uChannel(String id, String name,
        {String playlistId = 'm1',
        String category = 'c',
        String? url,
        String? tvgId,
        String? rec}) =>
    M3uItem(
        id: id,
        playlistId: playlistId,
        url: url ?? 'http://m.test/$name',
        contentType: ContentType.liveStream,
        name: name,
        tvgId: tvgId,
        tvgRec: rec,
        categoryId: category);

/// Dos categorías: «Noticias» (Zeta 1, Ábaco 2, mango 3) y «Deportes» (30).
Future<void> seedXtream(AppDatabase db, {String playlistId = 'p1'}) async {
  await db.insertCategories([
    liveCategory(playlistId, '${playlistId}n', 'Noticias'),
    liveCategory(playlistId, '${playlistId}d', 'Deportes'),
  ]);
  await db.insertLiveStreams([
    channel('n1', 'Zeta', '${playlistId}n',
        playlistId: playlistId, number: 30, archiveDays: 3),
    channel('n2', 'Ábaco', '${playlistId}n',
        playlistId: playlistId, number: 10),
    channel('n3', 'mango', '${playlistId}n',
        playlistId: playlistId, number: 20),
    for (var i = 0; i < 30; i++)
      channel('d$i', 'Deporte $i', '${playlistId}d',
          playlistId: playlistId, number: 100 + i),
  ]);
}

Future<LiveGroup> groupOf(LiveChannelSource source, String id) async =>
    (await source.groups()).firstWhere((g) => g.id == id);

Future<List<String>> names(LiveChannelSource source, String groupId) async {
  final g = await groupOf(source, groupId);
  return [for (final i in await source.page(g, 0)) i.name];
}
