import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_title.dart';
import 'package:rensi_iptv/screens/detail/detail_watch_state.dart';
import 'package:rensi_iptv/screens/detail/movie_detail_model.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';

EpisodeView ep(int s, int n, {String? id}) {
  final i = id ?? 's${s}e$n';
  return EpisodeView(
    id: i,
    historyKey: i,
    season: s,
    number: n,
    content: ContentItem(i, 'x', '', ContentType.series),
  );
}

WatchState seen(double fraction, DateTime at, {int totalMin = 40}) {
  final total = Duration(minutes: totalMin);
  return WatchState.of(
    WatchHistory(
      playlistId: 'p',
      contentType: ContentType.series,
      streamId: 'x',
      title: 't',
      lastWatched: at,
      watchDuration: total * fraction,
      totalDuration: total,
    ),
  );
}

void main() {
  group('título de proveedor', () {
    test('separa año, calidad e idioma', () {
      final t = parseProviderTitle(
        'TOP 1 - La marea roja LATINO HDTS (2024).mp4',
      );
      expect(t.title, 'La marea roja');
      expect(t.year, 2024);
      expect(t.badges, containsAll(['LATINO', 'HDTS']));
    });
    test('grupos con varias etiquetas y 60 FPS', () {
      final t = parseProviderTitle('Costa Norte (DUAL) [4K HDR] (2026) 60 FPS');
      expect(t.title, 'Costa Norte');
      expect(t.badges, ['DUAL', '4K', 'HDR', '60 FPS']);
    });
    test('no destroza títulos legítimos', () {
      expect(
        parseProviderTitle('(500) días juntos').title,
        '(500) días juntos',
      );
      expect(parseProviderTitle('1917').title, '1917');
      expect(parseProviderTitle('Cam').title, 'Cam');
      expect(parseProviderTitle('La chica Cam').title, 'La chica Cam');
      expect(parseProviderTitle('Verano 1993').title, 'Verano 1993');
      expect(parseProviderTitle('Costa - 2024').year, 2024);
      expect(parseProviderTitle('HD').title, 'HD');
      expect(parseProviderTitle('ES| Costa').title, 'Costa');
      expect(parseProviderTitle('LAT - Costa').title, 'Costa');
      expect(parseProviderTitle('IT - Costa').title, 'IT - Costa');
    });
  });

  group('título de episodio', () {
    test('quita serie y código; un número suelto no es título', () {
      expect(
        cleanEpisodeTitle('Faro - S01E03 - La tormenta', seriesName: 'Faro'),
        'La tormenta',
      );
      expect(
        cleanEpisodeTitle('Faro - S01E03 - Episodio 3', seriesName: 'Faro'),
        isNull,
      );
      expect(
        cleanEpisodeTitle('Faro S01E03', seriesName: 'Faro (2024)'),
        isNull,
      );
      expect(cleanEpisodeTitle('Episode 12'), isNull);
      expect(cleanEpisodeTitle('El regreso'), 'El regreso');
      expect(
        cleanEpisodeTitle('Faros lejanos', seriesName: 'Faro'),
        'Faros lejanos',
      );
    });
  });

  group('datos del panel', () {
    final item = ContentItem(
      '1',
      'Costa Norte (2023) HD',
      '',
      ContentType.vod,
      containerExtension: 'mkv',
      vodStream: VodStream(
        streamId: '1',
        name: 'Costa Norte (2023) HD',
        streamIcon: 'http://img/p.jpg',
        categoryId: 'c',
        rating: '7.4',
        rating5based: 3.7,
        containerExtension: 'mkv',
        createdAt: null,
      ),
    );

    test('lee el contrato anidado bajo `info`', () {
      final m = MovieDetail.from(
        item,
        vodInfo: {
          'info': {
            'plot': 'Un faro.',
            'duration_secs': '7503',
            'director': 'A. Ruiz',
            'genre': 'Drama',
            'mpaa_rating': '16',
            'backdrop_path': ['http://img/b.jpg'],
            'youtube_trailer': 'https://youtu.be/abcdefghijk',
            'tmdb_id': '55',
            'video': {'width': 1920, 'height': 800, 'codec_name': 'hevc'},
            'audio': {
              'codec_name': 'ac3',
              'channels': 6,
              'tags': {'language': 'spa'},
            },
          },
        },
      );
      expect(m.title, 'Costa Norte');
      expect(m.plot, 'Un faro.');
      expect(m.duration, const Duration(seconds: 7503));
      expect(m.ageRating, '16+');
      expect(m.backdrop, 'http://img/b.jpg');
      expect(m.trailerKey, 'abcdefghijk');
      expect(m.tmdbId, 55);
      expect(m.badges.first, 'FHD', reason: 'lo medido manda sobre el nombre');
      expect(m.badges, isNot(contains('HD')));
      expect(m.tech.videoCodecLabel, 'HEVC');
      expect(m.tech.channelsLabel, '5.1');
      expect(m.rating, 7.4);
    });

    test('formato plano, `info` como lista y sin datos', () {
      expect(MovieDetail.from(item, vodInfo: {'plot': 'Plano'}).plot, 'Plano');
      final empty = MovieDetail.from(item, vodInfo: {'info': []});
      expect(empty.plot, isNull);
      expect(empty.year, 2023);
      expect(empty.poster, 'http://img/p.jpg');
      expect(MovieDetail.from(item).title, 'Costa Norte');
    });

    test('TMDb solo rellena huecos', () {
      const tmdb = TmdbDetailResult(
        id: 9,
        mediaType: TmdbMediaType.movie,
        title: 'x',
        overview: 'De TMDb',
        backdropPath: '/b.jpg',
        voteAverage: 5,
        runtimeMinutes: 100,
        genres: ['Drama', 'Misterio'],
      );
      final m = MovieDetail.from(
        item,
        vodInfo: {
          'info': {'plot': 'Del panel'},
        },
        tmdb: tmdb,
      );
      expect(m.plot, 'Del panel');
      expect(m.genre, 'Drama, Misterio');
      expect(m.duration, const Duration(minutes: 100));
      expect(m.backdrop, contains('/b.jpg'));
      expect(m.rating, 7.4);
    });

    test('duraciones', () {
      expect(
        parseDuration(clock: '02:05:03'),
        const Duration(hours: 2, minutes: 5, seconds: 3),
      );
      expect(parseDuration(clock: '45 min'), const Duration(minutes: 45));
      expect(parseDuration(secs: 0, clock: '00:00:00'), isNull);
    });
  });

  group('estado de visionado', () {
    final now = DateTime(2026);
    test('umbrales', () {
      expect(seen(0.0, now).status, WatchStatus.none);
      expect(seen(0.5, now).canResume, isTrue);
      expect(seen(0.96, now).isWatched, isTrue);
      WatchState at(int position, int total) => WatchState.of(
        WatchHistory(
          playlistId: 'l',
          contentType: ContentType.series,
          streamId: 'x',
          title: 'x',
          watchDuration: Duration(seconds: position),
          totalDuration: Duration(seconds: total),
          lastWatched: now,
        ),
      );
      // 10 min con 50 s por ver: visto, aunque no llegue al 95 %.
      expect(at(550, 600).isWatched, isTrue);
      expect(at(550, 600).startOverride, Duration.zero);
      expect(at(530, 600).canResume, isTrue);
      // Un clip corto no nace visto.
      expect(at(35, 90).canResume, isTrue);
      expect(seen(0.5, now).startOverride, isNull);
    });
  });

  group('episodio que toca', () {
    final all = [
      for (final s in buildSeasons([
        ep(0, 1),
        ep(2, 1),
        ep(1, 2),
        ep(1, 1),
        ep(1, 1),
      ]))
        ...s.episodes,
    ];
    final t0 = DateTime(2026, 1, 1);

    test('orden: temporadas, especiales al final, sin repetidos', () {
      expect(all.map((e) => e.id), ['s1e1', 's1e2', 's2e1', 's0e1']);
    });
    test('sin historial empieza por T1 E1', () {
      final u = resolveUpNext(all, {})!;
      expect((u.kind, u.episode.id), (UpNextKind.start, 's1e1'));
    });
    test('a medias continúa', () {
      final u = resolveUpNext(all, {
        's1e1': seen(1, t0),
        's1e2': seen(.4, t0.add(const Duration(days: 1))),
      })!;
      expect((u.kind, u.episode.id), (UpNextKind.resume, 's1e2'));
    });
    test('terminado pasa al siguiente, también de temporada', () {
      final u = resolveUpNext(all, {'s1e2': seen(1, t0)})!;
      expect((u.kind, u.episode.id), (UpNextKind.next, 's2e1'));
    });
    test('visto el último: primer hueco; todo visto: volver a ver', () {
      final gap = resolveUpNext(all, {'s2e1': seen(1, t0)})!;
      expect((gap.kind, gap.episode.id), (UpNextKind.pending, 's1e1'));
      final u = resolveUpNext(all, {for (final e in all) e.id: seen(1, t0)})!;
      expect((u.kind, u.episode.id), (UpNextKind.rewatch, 's1e1'));
    });
    test('marcado en bloque con la misma fecha: gana el más avanzado', () {
      final u = resolveUpNext(all, {'s1e1': seen(1, t0), 's1e2': seen(1, t0)})!;
      expect(u.episode.id, 's2e1');
    });
    test('solo especiales y serie vacía', () {
      expect(resolveUpNext([ep(0, 1)], {})!.episode.id, 's0e1');
      expect(resolveUpNext([], {}), isNull);
    });
  });

  test('cola: especiales aparte y ventana en series enormes', () {
    final small = [ep(1, 1), ep(1, 2), ep(0, 1)];
    expect(playbackQueue(small, small[0]).length, 2);
    expect(playbackQueue(small, small[2]).single.id, 's0e1');
    final big = [for (var i = 1; i <= 900; i++) ep(1, i)];
    for (final i in [0, 450, 899]) {
      final q = playbackQueue(big, big[i]);
      expect(q.length, kMaxQueue);
      expect(q, contains(big[i]));
    }
    expect(playbackQueue(big, big[450])[kQueueBefore], big[450]);
  });

  test('similares: por género, sin el propio ni duplicados de calidad', () {
    ContentItem m(String id, String name, String genre, String rating) =>
        ContentItem(
          id,
          name,
          '',
          ContentType.vod,
          vodStream: VodStream(
            streamId: id,
            name: name,
            streamIcon: '',
            categoryId: 'c',
            rating: rating,
            rating5based: 0,
            containerExtension: 'mp4',
            createdAt: null,
            genre: genre,
          ),
        );
    final r = rankSimilar(m('1', 'Faro', 'Drama, Misterio', '5'), [
      m('1', 'Faro', 'Drama', '5'),
      m('2', 'Faro HD', 'Drama', '9'),
      m('3', 'Risas', 'Comedia', '9'),
      m('4', 'Niebla', 'Drama, Misterio', '6'),
      m('5', 'Puerto', 'Drama', '8'),
      m('6', 'Puerto 4K', 'Drama', '8'),
    ]);
    expect(r.map((e) => e.id), ['4', '5', '3']);
  });

  test('temporada de TMDb y fechas de proveedor', () {
    final l = parseTmdbSeason([
      {
        'episode_number': 1,
        'name': 'Episodio 1',
        'overview': 'Uno',
        'runtime': 50,
      },
      {'episode_number': 2, 'name': 'La niebla', 'still_path': '/s.jpg'},
      'basura',
    ]);
    expect(l.length, 2);
    expect(l[0].name, isNull);
    expect(l[1].still, endsWith('/s.jpg'));
    expect(parseProviderDate('1700000000')!.year, 2023);
    expect(parseProviderDate('0000-00-00'), isNull);
  });
}
