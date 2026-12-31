import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/security/public_media.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

import 'trap.dart';

void main() {
  tearDown(() => AppState.currentPlaylist = null);

  const titles = [
    'Basic Instinct', 'Basic Instinct 2: Adicción', 'Basic Training',
    'Basic Education 1080p', 'Basic: Black/White', 'Bearer of the Curse',
    'The Bearer 2024', 'Token', 'Token = Love', 'Token: 2', 'Auth 101',
    'Authorization: Denied', 'The Key', 'Key: Password', 'Password: Love',
    'Password = 1234', 'Clave = Muerte', 'User', 'User: Unknown',
    'Username: Bob', '{pin: x}', 'The Pin: Origins', 'Secret = Garden',
    'AC/DC', 'Movie/Series/Live', '24/7', '20:30 Real Madrid/Barça',
    'Canal 5.1:24/7', 'S.W.A.T/911', 'Dr.Who/Torchwood', 'TV: Uno@Dos',
    'El País 10:30@Sur', '100%', 'Fútbol @ La Liga', 'E = mc²', //
  ];

  test('un título no se toca, diga lo que diga', () {
    for (final title in titles) {
      expect(scrubTitle(title), title);
      expect(publicMediaItem(MediaItem(id: '1', title: title), 0).title, title);
      expect(
        M3uParser.parseM3u('l', '#EXTM3U\n#EXTINF:-1,$title\nhttp://h/1.ts')
            .single
            .name,
        title,
      );
    }
  });

  test('en un registro, «Basic Instinct» tampoco es una cabecera', () {
    for (final text in ['Basic Instinct', 'falló Basic Training: no abre']) {
      expect(scrubCredentials(text), text);
    }
    expect(scrubCredentials('Basic dXNlcjpwYXNz1'), 'Basic ***');
    expect(scrubCredentials('Authorization: Basic dXNlcjpw'),
        isNot(contains('dXNl')));
  });

  test('una dirección en el título sí se tacha, tenga la forma que tenga', () {
    final bare = trapBareUrl.replaceFirst('http://', '');
    for (final title in [
      trapUrl, trapBareUrl, trapM3u, bare, //
      '//$bare',
      bare.replaceFirst(':8080', ''),
      '/live/$trapUser/$trapPass/1.ts',
      '$trapUser:$trapPass@$trapHost',
      'x ${Uri.encodeComponent(trapUrl)}',
      'player_api.php?username=$trapUser&password=$trapPass',
      'Canal 1 $trapUrl HD',
    ]) {
      expectNoLeak(scrubTitle(title), 'título');
    }
    expect(scrubTitle('Canal 1 $trapUrl HD'), startsWith('Canal 1 http://'));
  });

  group('una lista M3U que trae la dirección como nombre', () {
    final playlist = Playlist(
      id: 'l',
      name: 'M3U',
      type: PlaylistType.m3u,
      url: trapM3u,
      createdAt: DateTime(2026),
    );

    test('al leerla y al volver de la base', () {
      final item = M3uParser.parseM3u(
        'l',
        '#EXTM3U\n#EXTINF:-1 tvg-name="$trapUrl" group-title="$trapM3u",'
            '$trapUrl\n$trapUrl',
      ).single;
      expectNoLeak(
        '${item.name} ${item.tvgName} ${item.groupTitle}',
        'elemento',
      );
      expect(item.url, trapUrl, reason: 'lo que se reproduce no se toca');
    });

    test('en las tarjetas de Inicio', () {
      for (final type in [ContentType.liveStream, ContentType.vod]) {
        expectNoLeak(
          TvHomePayloads.withArt([
            TvHomePayloads.m3u(
              M3uItem(
                id: 'i',
                playlistId: 'l',
                url: trapUrl,
                name: trapUrl,
                contentType: type,
              ),
              playlist,
            ),
          ], const {}),
          'tarjeta',
        );
      }
    });
  });

  test('una carátula con la cuenta de cualquier lista no sale', () async {
    final art = Uri.parse('$trapServer/images/$trapUser/$trapPass/a.png');
    AppState.currentPlaylist = Playlist(
      id: 'otra',
      name: 'Otra',
      type: PlaylistType.xtream,
      username: 'alguien',
      password: 'distinto',
      createdAt: DateTime(2026),
    );
    expect(publicArtUri(art, playlists: [trapPlaylist]), isNull);
    expect(
      publicArtUri(
        Uri.parse('$trapServer/proxy?url=${Uri.encodeComponent(trapUrl)}'),
      ),
      isNull,
      reason: 'dentro de otra dirección, sin conocer la cuenta',
    );
    expect(
      publicArtUri(
        Uri.parse('$trapServer/i.php?q=dXN1YXJpb1RyYW1wYTc3OkNsNHZlKFRyYW1wYSk5OQ=='),
        playlists: [trapPlaylist],
      ),
      isNull,
      reason: 'en base64',
    );
    expect(
      publicArtUri(Uri.parse('$trapServer/images/a.png'),
          playlists: [trapPlaylist]),
      isNotNull,
    );
  });

  test('el resto de la ficha de la sesión tampoco la enseña', () {
    final item = publicMediaItem(
      const MediaItem(
        id: '/live/$trapUser/$trapPass/1.ts',
        title: 'Canal',
        artist: trapUrl,
        genre: trapBareUrl,
        album: trapUrl,
      ),
      0,
    );
    expectNoLeak(
      '${item.id} ${item.artist} ${item.genre} ${item.album}',
      'sesión',
    );
  });
}
