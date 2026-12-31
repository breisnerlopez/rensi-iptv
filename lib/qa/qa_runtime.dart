import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/controllers/iptv_controller.dart';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/m3u/m3u_data_loader_screen.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'qa_bridge.dart';
import 'qa_commands.dart';
import 'qa_input_probe.dart';
import 'qa_mode.dart';
import 'qa_player_probe.dart';
import 'qa_tree.dart';

class _QaError implements Exception {
  final String reason;
  const _QaError(this.reason);
}

/// Atiende las órdenes QA (siembra, reproducción directa…) y emite balizas.
/// Inerte salvo que se cumplan las dos condiciones: compilado con `RENSI_QA`
/// y ejecutándose en el paquete `.qa` (el puente nativo no existe en el otro).
class QaRuntime {
  QaRuntime._();
  static final QaRuntime instance = QaRuntime._();

  static const _keySeedDone = 'qa_seed_file_done';
  static const _tempPlaylistId = '__qa__';

  final QaBridge _bridge = QaBridge.instance;
  late final QaPlayerProbe _player = QaPlayerProbe(_bridge);
  late final QaInputProbe _input = QaInputProbe(_bridge);
  bool _started = false;

  /// Las órdenes se ejecutan de una en una y en orden de llegada.
  Future<void> _queue = Future.value();

  /// Lista del usuario mientras suena una URL suelta bajo la lista temporal.
  Playlist? _userPlaylist;
  bool _tempActive = false;

  Future<void> start({bool enabled = kRensiQa}) async {
    if (!enabled || _started) return;
    _started = true;
    final info = await _bridge.connect();
    if (info == null) return;
    QaBridge.channel.setMethodCallHandler((call) async {
      if (call.method == 'wake') _drain();
    });
    _player.start();
    _input.start();
    _bridge.beacon('READY', {
      'build': kRensiQaBuild,
      'pkg': info['pkg'],
      'abi': info['abi'],
      'sdk': info['sdk'],
      'model': info['model'],
      'tv': ResponsiveHelper.isTelevisionDevice,
      'ms': info['uptimeMs'],
    });
    await _readSeedFile(info['externalDir'] as String?);
    _drain();
    unawaited(_announceHome());
  }

  void _drain() {
    unawaited(() async {
      for (final intent in await _bridge.take()) {
        parseQaIntent(extras: intent.extras, uri: intent.uri).forEach(enqueue);
      }
    }());
  }

  @visibleForTesting
  Future<void> enqueue(QaCommand command) => _queue = _queue.then((_) async {
        final name = command.runtimeType.toString();
        try {
          await _run(command);
          _bridge.beacon('CMD', {'cmd': name, 'ok': true});
        } on _QaError catch (e) {
          _bridge.beacon('CMD', {'cmd': name, 'ok': false, 'error': e.reason});
        } catch (e) {
          // El texto pasa por el filtro de credenciales de la baliza.
          _bridge.beacon('CMD', {'cmd': name, 'ok': false, 'error': '$e'});
        }
      });

  Future<void> _run(QaCommand command) => switch (command) {
        QaInvalid(:final reason) => throw _QaError(reason),
        QaPref() => _setPref(command),
        QaSeed() => _seed(command),
        QaOpen() => _open(command),
        QaPlayUrl() => _playUrl(command),
        QaSeek(:final positionMs) =>
          _needPlayer().seek(Duration(milliseconds: positionMs)),
        QaControl(:final action) => switch (action) {
            QaAction.pause => _needPlayer().pause(),
            QaAction.resume => _needPlayer().play(),
            QaAction.stop => _backToHome(),
            QaAction.state => _state(),
          },
      };

  // ---------------------------------------------------------------- siembra

  /// `qa-seed.json` en la carpeta externa de la app. Se borra tras leerlo (lleva
  /// credenciales); si el sistema no deja, se recuerda para no repetirlo.
  Future<void> _readSeedFile(String? dir) async {
    if (dir == null) return;
    final file = File('$dir/qa-seed.json');
    try {
      if (!await file.exists()) return;
      final prefs = await SharedPreferences.getInstance();
      final stamp = '${(await file.lastModified()).millisecondsSinceEpoch}';
      if (prefs.getString(_keySeedDone) == stamp) return;
      final commands = parseQaSeedFile(await file.readAsString());
      await prefs.setString(_keySeedDone, stamp);
      try {
        await file.delete();
      } on FileSystemException {
        // Queda en disco; la marca de arriba evita repetir la siembra.
      }
      commands.forEach(enqueue);
    } on FileSystemException catch (e) {
      _bridge.beacon('SEED', {
        'state': 'error',
        'error': 'qa-seed.json ilegible (errno ${e.osError?.errorCode})',
      });
    }
  }

  Future<void> _seed(QaSeed seed) async {
    final clock = Stopwatch()..start();
    void report(String state, [Map<String, Object?> more = const {}]) =>
        _bridge.beacon('SEED', {
          'state': state,
          'type': seed.xtream ? 'xtream' : 'm3u',
          'ms': clock.elapsedMilliseconds,
          ...more,
        });
    report('start');
    try {
      await _waitSettled();
      await _backToHome();
      await UserPreferences.setTmdbOnboardingSeen(true);
      final playlist = await _findOrCreate(seed);
      final context = _context();
      if (!context.mounted) throw const _QaError('sin interfaz');
      await context.read<ActivePlaylistController>().selectPlaylist(playlist);
      report('saved', {'playlist': playlist.id});

      final empty = (await _counts(playlist)).values.every((n) => n == 0);
      final Widget target;
      if (!empty && !seed.refresh) {
        target = seed.xtream
            ? XtreamCodeHomeScreen(playlist: playlist)
            : M3UHomeScreen(playlist: playlist);
      } else if (seed.xtream) {
        target = XtreamCodeDataLoaderScreen(playlist: playlist, refreshAll: true);
      } else {
        final items = await compute(
          M3uParser.parseM3uUrl,
          <String, String>{'id': playlist.id, 'url': seed.url},
        ).timeout(const Duration(seconds: 60));
        if (items.isEmpty) throw const _QaError('la lista M3U está vacía');
        await getIt<AppDatabase>().deleteAllM3uItems(playlist.id);
        target = M3uDataLoaderScreen(playlist: playlist, m3uItems: items);
      }
      report('loading');
      unawaited(_navigator().pushAndRemoveUntil<void>(
        MaterialPageRoute(builder: (_) => target),
        (_) => false,
      ));
      await _waitHome(playlist);
      report('done', await _counts(playlist));
    } catch (e) {
      report('error', {'error': e is _QaError ? e.reason : '$e'});
      rethrow;
    }
  }

  /// Sembrar dos veces la misma cuenta reutiliza la lista (y su historial).
  Future<Playlist> _findOrCreate(QaSeed seed) async {
    final type = seed.xtream ? PlaylistType.xtream : PlaylistType.m3u;
    final all = await PlaylistService.getPlaylists();
    for (final p in all) {
      if (p.type == type &&
          p.url == seed.url &&
          p.username == seed.username &&
          p.password == seed.password) {
        return p;
      }
    }
    final names = {for (final p in all) p.name.toLowerCase()};
    var name = seed.name;
    for (var i = 2; names.contains(name.toLowerCase()); i++) {
      name = '${seed.name} $i';
    }
    final context = _context();
    if (!context.mounted) throw const _QaError('sin interfaz');
    final controller = context.read<PlaylistController>();
    await controller.loadPlaylists(context);
    final created = await controller.createPlaylist(
      name: name,
      type: type,
      url: seed.url,
      username: seed.username,
      password: seed.password,
    );
    return created ??
        (throw _QaError('no se pudo crear la lista: ${controller.errorKey}'));
  }

  Future<Map<String, int>> _counts(Playlist playlist) async {
    final db = getIt<AppDatabase>();
    Future<int> count(String table) async => (await db.customSelect(
          'SELECT COUNT(*) AS n FROM $table WHERE playlist_id = ?',
          variables: [Variable.withString(playlist.id)],
        ).getSingle())
            .read<int>('n');
    return playlist.type == PlaylistType.xtream
        ? {
            'movies': await count('vod_streams'),
            'series': await count('series_streams'),
            'live': await count('live_streams'),
          }
        : {'items': await count('m3u_items')};
  }

  // ----------------------------------------------------------- reproducción

  Future<void> _open(QaOpen c) async {
    await _backToHome();
    final playlist = await _waitHome();
    if (playlist.type != PlaylistType.xtream) {
      throw const _QaError('abrir por id solo funciona con una lista Xtream');
    }
    final db = getIt<AppDatabase>();
    Never missing() => throw _QaError('${c.type.name} ${c.id} no está en el catálogo');
    if (c.type == QaContent.episode) return _openEpisode(c, playlist);
    final ContentItem item;
    switch (c.type) {
      case QaContent.movie:
        final v = await db.findMovieById(c.id, playlist.id) ?? missing();
        item = ContentItem(v.streamId, v.name, v.streamIcon, ContentType.vod,
            containerExtension: v.containerExtension, vodStream: v);
      case QaContent.series || QaContent.episode:
        final s = await db.findSeriesById(c.id, playlist.id) ?? missing();
        item = ContentItem(s.seriesId, s.name, s.cover ?? '', ContentType.series,
            seriesStream: s);
      case QaContent.live:
        final l = await db.findLiveStreamById(c.id, playlist.id) ?? missing();
        item = ContentItem(
            l.streamId, l.name, l.streamIcon, ContentType.liveStream,
            liveStream: l);
    }
    final context = _context();
    if (!context.mounted) return;
    // No se espera: el futuro termina cuando se cierra la pantalla.
    unawaited(c.play
        ? playByContentType(context, item)
        : navigateByContentType(context, item));
  }

  Future<void> _openEpisode(QaOpen c, Playlist playlist) async {
    final repository = IptvRepository(
      ApiConfig(
        baseUrl: playlist.url!,
        username: playlist.username!,
        password: playlist.password!,
      ),
      playlist.id,
    );
    final info = await repository.getSeriesInfo(c.id);
    if (info == null) throw _QaError('la serie ${c.id} no responde');
    final episode = info.episodes
        .where((e) => e.season == c.season && e.episodeNum == c.episode)
        .firstOrNull;
    if (episode == null) {
      throw _QaError('la serie ${c.id} no tiene T${c.season}E${c.episode}');
    }
    unawaited(_navigator().push<void>(MaterialPageRoute(
      builder: (_) => EpisodeScreen(
        seriesInfo: info.seriesInfo,
        seasons: info.seasons,
        episodes: info.episodes,
        contentItem: ContentItem(
          episode.episodeId,
          episode.title,
          episode.movieImage ?? '',
          ContentType.series,
          containerExtension: episode.containerExtension,
          season: episode.season,
          seriesId: episode.seriesId,
        ),
      ),
    )));
  }

  /// Reproduce una URL cualquiera, haya o no lista. Va bajo una lista temporal
  /// (`__…`, como el casting) para no ensuciar el historial del usuario.
  Future<void> _playUrl(QaPlayUrl c) async {
    // El receptor (main_tv.dart) no tiene pantallas de inicio que esperar.
    await _waitSettled(const Duration(seconds: 8)).catchError((_) {});
    await _backToHome();
    _userPlaylist = AppState.currentPlaylist;
    _tempActive = true;
    AppState.currentPlaylist = Playlist(
      id: _tempPlaylistId,
      name: 'QA',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026),
    );
    final item = ContentItem(
      c.url,
      c.title,
      '',
      c.live ? ContentType.liveStream : ContentType.vod,
      overrideUrl: c.url,
    );
    unawaited(_navigator()
        .push<void>(MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            body: SizedBox.expand(
              child: PlayerWidget(
                contentItem: item,
                // Sin posición pedida, desde cero: una prueba debe ser repetible.
                startPositionMs: c.positionMs ?? 0,
              ),
            ),
          ),
        ))
        .whenComplete(_restorePlaylist));
  }

  void _restorePlaylist() {
    if (!_tempActive) return;
    _tempActive = false;
    // Si entretanto se activó otra lista, manda la nueva.
    if (AppState.currentPlaylist?.id == _tempPlaylistId) {
      AppState.currentPlaylist = _userPlaylist;
    }
    _userPlaylist = null;
  }

  // ------------------------------------------------------------------ otros

  Future<void> _setPref(QaPref c) async {
    final prefs = await SharedPreferences.getInstance();
    // Si la clave ya existe manda su tipo: escribir otro rompería su lectura.
    final value = switch ((prefs.get(c.key), c.value)) {
      (final String _, final v) => '$v',
      (final double _, final int v) => v.toDouble(),
      (_, final v) => v,
    };
    await switch (value) {
      final bool v => prefs.setBool(c.key, v),
      final int v => prefs.setInt(c.key, v),
      final double v => prefs.setDouble(c.key, v),
      _ => prefs.setString(c.key, '$value'),
    };
  }

  Future<void> _state() async {
    final playlist = AppState.currentPlaylist;
    _bridge.beacon('STATE', {
      'home': _homeOf(null) != null,
      'playlist': playlist?.id,
      'type': playlist?.type.name,
      if (playlist != null && playlist.id != _tempPlaylistId)
        ...await _counts(playlist),
      'focus': QaInputProbe.describe(FocusManager.instance.primaryFocus),
      if (_player.player != null) 'player': await _player.snapshot(),
    });
  }

  Player _needPlayer() =>
      _player.player ?? (throw const _QaError('no hay nada reproduciéndose'));

  // ------------------------------------------------------------- navegación

  BuildContext _context() =>
      appNavigatorKey.currentContext ?? (throw const _QaError('sin interfaz'));

  NavigatorState _navigator() =>
      appNavigatorKey.currentState ?? (throw const _QaError('sin interfaz'));

  Future<void> _backToHome() async {
    _navigator().popUntil((route) => route.isFirst);
    _restorePlaylist();
    // Deja que el reproductor saliente se desmonte y suelte el decodificador.
    for (var i = 0; i < 50 && _player.player != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  static bool _isHome(Widget w) => w is XtreamCodeHomeScreen || w is M3UHomeScreen;

  /// Pantalla de inicio montada, de [playlist] si se indica.
  Playlist? _homeOf(Playlist? playlist) {
    final widget = findInTree((w) => switch (w) {
          XtreamCodeHomeScreen(playlist: final p) ||
          M3UHomeScreen(playlist: final p) =>
            playlist == null || p.id == playlist.id,
          _ => false,
        })?.widget;
    return switch (widget) {
      XtreamCodeHomeScreen(playlist: final p) => p,
      M3UHomeScreen(playlist: final p) => p,
      _ => null,
    };
  }

  /// Pantallas en las que puede quedar el arranque.
  @visibleForTesting
  static bool isSettled(Widget w) =>
      _isHome(w) ||
      w is PlaylistScreen ||
      w is WelcomeScreen ||
      w is TmdbOnboardingScreen ||
      w is XtreamCodeDataLoaderScreen ||
      w is M3uDataLoaderScreen;

  /// La app ya decidió su primera pantalla. Navegar antes desmontaría el
  /// arranque a medias.
  Future<void> _waitSettled([Duration limit = const Duration(seconds: 30)]) =>
      _until(
        () => findInTree(isSettled) !=
            null,
        limit,
        'la app no terminó de arrancar',
      );

  Future<Playlist> _waitHome([Playlist? playlist]) async {
    await _until(
      () {
        final error = _homeOf(null) == null ? _loaderError() : null;
        if (error != null) throw _QaError('falló la carga del catálogo: $error');
        return _homeOf(playlist) != null;
      },
      // 40.000 películas en una TV lenta tardan minutos.
      const Duration(minutes: 8),
      'no se llegó a Inicio',
    );
    return _homeOf(playlist)!;
  }

  /// Error que muestra la pantalla de carga del catálogo, si la hay.
  String? _loaderError() {
    final loader = findInTree(
        (w) => w is Consumer<IptvController> || w is Consumer<M3uController>);
    return switch (loader?.widget) {
      Consumer<IptvController>() =>
        Provider.of<IptvController>(loader!, listen: false).errorMessage,
      Consumer<M3uController>() =>
        Provider.of<M3uController>(loader!, listen: false).errorMessage,
      _ => null,
    };
  }

  Future<void> _until(bool Function() test, Duration limit, String error) async {
    final clock = Stopwatch()..start();
    while (!test()) {
      if (clock.elapsed > limit) throw _QaError(error);
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  /// Baliza `HOME` la primera vez que se ve Inicio (arranque normal o siembra).
  Future<void> _announceHome() async {
    while (_homeOf(null) == null) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    final playlist = _homeOf(null)!;
    _bridge.beacon('HOME', {'playlist': playlist.id, ...await _counts(playlist)});
  }
}
