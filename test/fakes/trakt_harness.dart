import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/trakt/trakt_auth.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';

import '../../scripts/fake_panel/trakt_server.dart';

export '../../scripts/fake_panel/trakt_server.dart';

/// Reloj de prueba que solo avanza cuando se le pide.
class FakeClock {
  DateTime value = DateTime(2026, 6, 15, 20);
  DateTime call() => value;
  Duration _elapsed = Duration.zero;

  /// Como el reloj monótono del aparato: no retrocede con la hora.
  Duration elapsed() => _elapsed;

  /// Negativo: alguien corrige la hora hacia atrás.
  void advance(Duration d) {
    value = value.add(d);
    if (!d.isNegative) _elapsed += d;
  }
}

/// Cliente HTTP conectado al Trakt simulado, sin sockets. Con [offline] a true
/// toda petición falla como si no hubiera red.
class FakeTraktHttp {
  FakeTraktHttp(this.server);
  final FakeTrakt server;
  bool offline = false;

  /// Lo que contesta Trakt al renovar la sesión, si no es lo normal.
  (int, String)? refreshAnswer;

  /// La respuesta tarda, pero el servidor ya ha procesado la petición.
  Duration latency = Duration.zero;

  late final http.Client client = MockClient((req) async {
    if (offline) throw http.ClientException('sin red', req.url);
    if (refreshAnswer case (final status, final body)?
        when req.body.contains('refresh_token')) {
      return http.Response(body, status);
    }
    final r = server.handle(req.method, req.url, req.headers, req.body);
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    return http.Response.bytes(
      utf8.encode(r.text),
      r.status,
      headers: r.headers,
    );
  });
}

/// Servicio completo contra el simulado, con almacenes en memoria.
class TraktHarness {
  TraktHarness({AppDatabase? db, int tokenTtl = 604800, this.storage})
      : database = db {
    server = FakeTrakt(now: clock.call, tokenTtl: tokenTtl);
    http = FakeTraktHttp(server);
    service = create();
  }

  final AppDatabase? database;
  final MemoryTraktStorage? storage;
  final clock = FakeClock();
  late final FakeTrakt server;
  late final FakeTraktHttp http;
  final tokens = MemoryTraktTokenStore();
  late final MemoryTraktStorage disk = storage ?? MemoryTraktStorage();
  late TraktService service;

  /// Otro servicio sobre los mismos datos: equivale a cerrar y abrir la app.
  TraktService create() => TraktService(
        httpClient: http.client,
        tokens: tokens,
        storage: disk,
        database: database,
        posterOf: (_) async => null,
        delay: (d) async => clock.advance(d),
        now: clock.call,
        elapsed: clock.elapsed,
      );

  Future<void> connect() async {
    await service.load();
    final code = await service.auth.requestDeviceCode();
    server.deviceState = 'approved';
    await service.auth.pollDevice(code);
    await service.onConnected();
  }
}

Future<void> seedMovie(
  AppDatabase db,
  String id,
  String name, {
  int? tmdb,
  String playlist = 'p1',
}) =>
    db.customStatement(
      'INSERT INTO vod_streams (stream_id, name, stream_icon, category_id, '
      'rating, rating5based, container_extension, playlist_id, tmdb_id) '
      "VALUES (?, ?, 'http://img/$id', '1', '0', 0, 'mp4', ?, ?)",
      [id, name, playlist, tmdb],
    );

Future<void> seedSeries(
  AppDatabase db,
  String id,
  String name, {
  int? tmdb,
  String playlist = 'p1',
  int episodes = 0,
}) async {
  await db.customStatement(
    'INSERT INTO series_streams (series_id, name, playlist_id, tmdb_id, '
    'release_date) VALUES (?, ?, ?, ?, ?)',
    [id, name, playlist, tmdb, null],
  );
  await seedEpisodes(db, id, episodes, playlist: playlist);
}

/// Episodios 1..[count] de la temporada 1, de 50 minutos.
Future<void> seedEpisodes(
  AppDatabase db,
  String series,
  int count, {
  String playlist = 'p1',
}) async {
  for (var n = 1; n <= count; n++) {
    await db.insertEpisode(EpisodesCompanion.insert(
      seriesId: series,
      episodeId: '$series-e$n',
      episodeNum: n,
      title: 'Episodio $n',
      season: 1,
      playlistId: playlist,
    ));
    await db.customStatement(
      'UPDATE episodes SET duration_secs = 3000 WHERE episode_id = ?',
      ['$series-e$n'],
    );
  }
}

WatchHistory historyRow(
  String streamId,
  double fraction,
  DateTime at, {
  bool episode = false,
  String playlist = 'p1',
  Duration total = const Duration(minutes: 100),
  String title = 'Título',
}) =>
    WatchHistory(
      playlistId: playlist,
      contentType: episode ? ContentType.series : ContentType.vod,
      streamId: streamId,
      watchDuration: total * fraction,
      totalDuration: total,
      lastWatched: at,
      title: title,
    );
