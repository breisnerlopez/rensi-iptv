import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:provider/provider.dart';
import 'package:rensi_iptv/diagnostics/drawing_surface.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:rensi_iptv/diagnostics/glyph_guard.dart';
import 'package:rensi_iptv/diagnostics/glyph_probe.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/controllers/iptv_controller.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/m3u/m3u_data_loader_screen.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/search/search_model.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'qa_bridge.dart';
import 'qa_catalogue.dart';
import 'qa_commands.dart';
import 'qa_frame_probe.dart';
import 'qa_glyph_stress.dart';
import 'qa_input_probe.dart';
import 'qa_mode.dart';
import 'qa_nav_probe.dart';
import 'qa_player_probe.dart';
import 'qa_screen_dump.dart';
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
  static const _keyKeep = 'qa_keep_playlist';
  static const _tempPlaylistId = '__qa__';

  final QaBridge _bridge = QaBridge.instance;
  late final QaPlayerProbe _player = QaPlayerProbe(_bridge);
  late final QaInputProbe _input = QaInputProbe(_bridge);
  late final QaFrameProbe _frames = QaFrameProbe(_bridge);
  String? _externalDir;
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
    await _quietByDefault();
    _player.start();
    _input.start();
    _frames.start();
    _bridge.beacon('READY', {
      'build': kRensiQaBuild,
      'pkg': info['pkg'],
      'abi': info['abi'],
      'sdk': info['sdk'],
      'model': info['model'],
      'tv': ResponsiveHelper.isTelevisionDevice,
      'ms': info['uptimeMs'],
    });
    _externalDir = info['externalDir'] as String?;
    _drain();
    unawaited(_announceHome());
  }

  void _drain() {
    unawaited(() async {
      await _readSeedFile();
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
            QaAction.reset => _reset(),
            QaAction.keep => _keepPlaylist(),
            QaAction.texts => _dump('TEXTS', QaScreenDump.texts()),
            QaAction.audio => _audioProbe(),
            QaAction.focusables => _dump('FOCUSABLES', QaScreenDump.focusables()),
          },
        QaHold(:final key, :final ms) => _hold(key, ms),
        QaFrame(:final number) => _showFrame(number),
        QaGlyphs() => _glyphs(command),
        QaGlyphsBreak() => _breakGlyphs(),
        QaGlyphsLose() => _loseGlyphs(command),
        QaGlyphStressRun(:final ms) => _glyphStress(ms),
        QaLocale(:final code) =>
          _context().read<LocaleProvider>().setLocale(Locale(code)),
        QaTvRows(:final on) => _tvRows(on),
        QaVoice(:final text) => _voice(text),
        QaSearchProbe(:final text) => _searchProbe(text),
        QaSeedDb() => _seedDb(command),
      };

  // ----------------------------------------------------------------- letras

  Future<void> _glyphStress(int ms) async {
    final stress =
        QaGlyphStress(scale: MediaQuery.devicePixelRatioOf(_context()));
    await stress.run(_navigator().overlay!, Duration(milliseconds: ms));
    _bridge.beacon('GLYPHS_STRESS', {
      'batches': stress.batches,
      'broken': stress.broken.length,
      'which': stress.broken.take(60).toList(),
      'checks': stress.checks,
      'surfaces': stress.surfaces,
    });
  }

  Future<Map<String, Object?>?> _lost() =>
      QaBridge.channel.invokeMapMethod<String, Object?>('lostGlyphs');

  Future<void> _loseGlyphs(QaGlyphsLose c) async {
    if (await QaBridge.channel.invokeMethod<bool>('loseGlyphs', c.ms) != true) {
      throw const _QaError('sin enganche: qa_letras_perder=0 y reabrir');
    }
    await RensiDisplay.instance.setTvTextScale(c.scale);
    await Future<void>.delayed(Duration(milliseconds: c.ms));
    _bridge.beacon('GLYPHS_LOST', {...?await _lost()});
  }

  Future<void> _breakGlyphs() async {
    if (!GlyphGuard.breakForQa()) {
      throw const _QaError('remedio apagado: qa_letras=true y reabrir');
    }
  }

  Future<void> _glyphs(QaGlyphs c) async {
    if (c.heal) await refreshDrawingSurface();
    final sheet = GlyphGuard.sheet();
    final seen = (await sheet.look())!;
    _bridge.beacon('GLYPHS', {
      'broken': seen.broken.length,
      'which': seen.broken.join(' '),
      'cost': seen.cost,
      'healed': c.heal,
      ...?await _lost(),
    });
    if (c.ms == 0) return;
    final entry = OverlayEntry(
        builder: (_) => Positioned.fill(
            child: CustomPaint(painter: GlyphSheetPainter(sheet))));
    _navigator().overlay!.insert(entry);
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    _bridge.beacon('GLYPHS_SHOWN', const {});
    await Future<void>.delayed(Duration(milliseconds: c.ms));
    entry.remove();
  }

  // ---------------------------------------------------------------- siembra

  bool _readingFile = false;

  /// `qa-seed.json` en la carpeta externa de la app. Se mira al arrancar y cada
  /// vez que la app vuelve al frente, y se borra SIEMPRE tras leerlo: lleva
  /// credenciales. Solo si el sistema no deja borrarlo se recuerda su huella,
  /// para no repetir la misma siembra en cada vuelta.
  Future<void> _readSeedFile() async {
    final dir = _externalDir;
    if (dir == null || _readingFile) return;
    _readingFile = true;
    try {
      final file = File('$dir/qa-seed.json');
      if (!await file.exists()) return;
      final text = await file.readAsString();
      final stamp = '${text.length}-${(await file.lastModified()).millisecondsSinceEpoch}';
      final prefs = await SharedPreferences.getInstance();
      final repeated = prefs.getString(_keySeedDone) == stamp;
      try {
        await file.delete();
        await prefs.remove(_keySeedDone);
      } on FileSystemException {
        await prefs.setString(_keySeedDone, stamp);
        _bridge.beacon('SEED', {
          'state': 'file_kept',
          'error': 'no se pudo borrar qa-seed.json: bórralo por adb',
        });
        if (repeated) return;
      }
      parseQaSeedFile(text).forEach(enqueue);
    } on FileSystemException catch (e) {
      _bridge.beacon('SEED', {
        'state': 'error',
        'error': 'qa-seed.json ilegible (errno ${e.osError?.errorCode})',
      });
    } finally {
      _readingFile = false;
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

  /// Catálogo sintético, sin red. Escribirlo de nuevo sustituye al anterior.
  Future<void> _seedDb(QaSeedDb c) async {
    final clock = Stopwatch()..start();
    _bridge.beacon('SEED', {'state': 'start', 'type': 'db', 'ms': 0});
    try {
      await _waitSettled();
      await _backToHome();
      await UserPreferences.setTmdbOnboardingSeen(true);
      final playlist = await _findOrCreate(QaSeed(
        xtream: true,
        url: c.url,
        username: 'qa-db',
        password: 'qa-db',
        name: 'Catálogo sintético',
      ));
      final db = getIt<AppDatabase>();
      await db.deleteVodStreamsByPlaylistId(playlist.id);
      await db.deleteSeriesStreamsByPlaylistId(playlist.id);
      await db.deleteLiveStreamsByPlaylistId(playlist.id);
      await db.deleteAllCategoriesByPlaylist(playlist.id);
      await db.deleteWatchHistoryByPlaylistId(playlist.id);
      await QaCatalogue.write(db, playlist, c);
      // Recién sincronizado: que no lo sustituya el refresco en segundo plano.
      await UserPreferences.setLastSync(playlist.id, DateTime.now());
      final context = _context();
      if (!context.mounted) throw const _QaError('sin interfaz');
      await context.read<ActivePlaylistController>().selectPlaylist(playlist);
      _bridge.beacon('SEED',
          {'state': 'loading', 'type': 'db', 'ms': clock.elapsedMilliseconds});
      // La lista ya podía estar en pantalla con el catálogo anterior: se espera
      // a la pantalla nueva, no a cualquiera de esa lista.
      final home = XtreamCodeHomeScreen(playlist: playlist);
      unawaited(_navigator().pushAndRemoveUntil<void>(
        MaterialPageRoute(builder: (_) => home),
        (_) => false,
      ));
      await _until(() => findInTree((w) => identical(w, home)) != null,
          const Duration(minutes: 2), 'no se llegó a Inicio');
      _bridge.beacon('SEED', {
        'state': 'done',
        'type': 'db',
        'ms': clock.elapsedMilliseconds,
        ...await _counts(playlist),
      });
    } catch (e) {
      _bridge.beacon('SEED', {
        'state': 'error',
        'type': 'db',
        'error': e is _QaError ? e.reason : '$e',
      });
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
        baseUrl: playlist.url ?? '',
        username: playlist.username ?? '',
        password: playlist.password ?? '',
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

  Future<void> _hold(String key, int ms) async {
    if (!await _bridge.hold(key, ms)) throw const _QaError('tecla desconocida');
  }

  Future<void> _showFrame(int n) async {
    _needPlayer();
    if (!await _player.showFrame(n)) throw const _QaError('no hay vídeo');
  }

  Future<void> _audioProbe() {
    _needPlayer();
    return _player.audio();
  }

  /// Baliza `SEARCH`: ms hasta los resultados propios de cada letra añadida.
  Future<void> _searchProbe(String text) async {
    final model = SearchModel();
    final clock = Stopwatch()..start();
    final ms = <int>[];
    try {
      unawaited(model.start());
      for (var n = 1; n <= text.length; n++) {
        final settled = Completer<void>();
        void check() {
          if (model.localSettled && !settled.isCompleted) settled.complete();
        }

        clock.reset();
        model
          ..addListener(check)
          ..setQuery(text.substring(0, n));
        await settled.future.timeout(const Duration(seconds: 30));
        model.removeListener(check);
        ms.add(clock.elapsedMilliseconds);
      }
      _bridge.beacon('SEARCH', {'ms': ms});
    } finally {
      model.dispose();
    }
  }

  Future<void> _dump(String event, List<Map<String, Object?>> items) async {
    // logcat corta las líneas a 4 KB.
    const perLine = 8;
    final parts = (items.length / perLine).ceil();
    for (var i = 0; i < parts; i++) {
      _bridge.beacon(event, {
        'part': '${i + 1}/$parts',
        'route': QaNavObserver.current,
        'items': items.skip(i * perLine).take(perLine).toList(),
      });
    }
    if (parts == 0) _bridge.beacon(event, {'part': '0/0'});
  }

  static const _rowKeys = [
    'tv_home_publish_movies',
    'tv_home_publish_series',
    'tv_home_publish_live',
    'tv_home_watch_next',
  ];

  /// La app QA no publica en el inicio de la TV del dueño salvo que se pida.
  Future<void> _quietByDefault() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in _rowKeys) {
      if (!prefs.containsKey(key)) await prefs.setBool(key, false);
    }
  }

  Future<void> _tvRows(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in _rowKeys) {
      await prefs.setBool(key, on);
    }
    await _waitHome();
    final published = await TvHomeService.instance.sync();
    _bridge.beacon('ROWS', {
      'on': on,
      'supported': await TvHomeService.instance.isSupported(),
      'published': published,
      'status': await TvHomeService.instance.status(),
    });
  }

  /// Como si se hubiera dictado: solo la pantalla Buscar a la vista lo recibe.
  Future<void> _voice(String text) async {
    if (!(voiceSearchService.searchOnTop?.call() ?? false)) {
      throw const _QaError('voice-result: Buscar no está a la vista');
    }
    voiceSearchService.inject(text);
  }

  /// Marca la lista activa para que `reset` no la borre.
  Future<void> _keepPlaylist() async {
    final id = AppState.currentPlaylist?.id;
    if (id == null) throw const _QaError('no hay lista activa');
    await (await SharedPreferences.getInstance()).setString(_keyKeep, id);
  }

  /// Deja la app como recién instalada, salvo la lista marcada con `keep`.
  Future<void> _reset() async {
    await _waitSettled();
    await _backToHome();
    // Directo al canal nativo: `sync` no hace nada sin una lista en pantalla.
    const tv = MethodChannel('info.breisner.rensi.iptv/tvhome');
    try {
      for (final row in TvHomeRow.values) {
        await tv.invokeMethod<Object?>('removeChannel', {'key': row.key});
      }
      await tv.invokeMethod<Object?>(
          'syncWatchNext', {'items': const <Object>[], 'purge': true});
    } on PlatformException {
      // Sin proveedor de TV no hay filas que retirar.
    }
    final prefs = await SharedPreferences.getInstance();
    final keep = prefs.getString(_keyKeep);
    for (final p in await PlaylistService.getPlaylists()) {
      if (p.id != keep) await PlaylistService.deletePlaylist(p.id);
    }
    if (keep == null) {
      final db = getIt<AppDatabase>();
      await db.transaction(() async {
        for (final table in db.allTables) {
          await db.delete(table).go();
        }
      });
    }
    await prefs.clear();
    if (keep != null) {
      await prefs.setString(_keyKeep, keep);
      await UserPreferences.setLastPlaylist(keep);
    }
    await UserPreferences.setTmdbOnboardingSeen(true);
    await _quietByDefault();
    PlaylistService.invalidateCache();
    AppState.currentPlaylist = null;
    unawaited(_navigator().pushAndRemoveUntil<void>(
      MaterialPageRoute(builder: (_) => const AppInitializerScreen()),
      (_) => false,
    ));
    await _waitSettled();
  }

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
    // El interruptor de «Grabar» se nota sin reiniciar.
    if (c.key == qaGrabar.name) {
      await RecordingGate.load();
      await DvrService.instance.applyKeepBack();
    }
  }

  Future<void> _state() async {
    final playlist = AppState.currentPlaylist;
    _bridge.beacon('STATE', {
      'home': _homeOf(null) != null,
      'playlist': playlist?.id,
      'type': playlist?.type.name,
      if (playlist != null && playlist.id != _tempPlaylistId)
        ...await _counts(playlist),
      'screen': QaNavObserver.current,
      'prefsHash': await _prefsHash(),
      // Lo que se reproduzca, ¿llegaría al historial de Trakt?
      'trakt': await UserPreferences.getTraktEnabled(),
      'focus': QaInputProbe.describe(FocusManager.instance.primaryFocus),
      if (_player.player != null) 'player': await _player.snapshot(),
    });
  }

  /// Huella de las preferencias, para comparar antes y después (copias, saltos
  /// de versión). FNV-1a: la de Dart cambia entre ejecuciones.
  Future<String> _prefsHash() async {
    final prefs = await SharedPreferences.getInstance();
    var hash = 0x811c9dc5;
    for (final key in prefs.getKeys().toList()..sort()) {
      for (final unit in '$key=${prefs.get(key)};'.codeUnits) {
        hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
      }
    }
    return hash.toRadixString(16).padLeft(8, '0');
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
    for (var i = 0; i < 50 && _player.busy; i++) {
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
