import 'dart:async';
import 'dart:io' show Platform;

import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart' show liveShiftMinutes;
import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/api_response.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/standalone_consent_store.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/pip_service.dart';
import 'package:rensi_iptv/services/playlist_problem.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Cuánto trae una lista y hasta cuándo dura.
@immutable
class SourceSummary {
  const SourceSummary({
    required this.playlist,
    this.live = 0,
    this.movies = 0,
    this.series = 0,
    this.expires,
    this.updated,
  });

  final Playlist playlist;
  final int live, movies, series;
  final DateTime? expires, updated;
}

/// Lo que enseñan las filas de Ajustes: las preferencias, leídas al momento, y
/// unos pocos datos que hay que ir a buscar ([load]).
class SettingsStore extends ChangeNotifier {
  SharedPreferences? _prefs;
  bool _disposed = false;

  /// Se está viendo en una TV. Lo pone la pantalla al dibujarse.
  bool tv = false;

  String appVersion = '';

  /// La app de pruebas, que tiene su propio canal de actualizaciones.
  bool isQa = false;
  bool hasPin = false;

  /// Se está guardando un PIN: tarda, y mientras aún no hay ninguno puesto.
  bool savingPin = false;
  bool hasTmdbKey = false;
  bool pipSupported = false;
  bool tvHomeSupported = false;
  List<String> parentalScope = const [];
  List<SourceSummary> sources = const [];
  List<({String tvId, String providerId})> grants = const [];
  ApiResponse? account;

  /// Qué le pasa AHORA al panel de la lista activa. [account] sale de la base de
  /// datos: dice cuándo caduca la cuenta, no que haya conexión.
  PlaylistProblem? sourceProblem;
  bool sourceChecked = false;
  int _sourceTurn = 0;
  bool epgRefreshing = false;

  bool get ready => _prefs != null;

  Playlist? get activeSource => AppState.currentPlaylist;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _notify();
    // Dónde se guarda el retroceso AHORA (por si se enchufó o se sacó un USB
    // desde el arranque). Sin esperar: la primera vez mide el USB.
    if (!kIsWeb && Platform.isAndroid) {
      unawaited(_fact(() async => LiveShiftSession.refresh(
          minutes: await liveShiftMinutes())));
    }
    await Future.wait([
      _fact(() async {
        final info = await PackageInfo.fromPlatform();
        appVersion = info.version;
        isQa = info.packageName.endsWith('.qa');
      }),
      reloadSecurity(),
      _fact(CinemaDevice.load),
      _fact(() async =>
          hasTmdbKey = await TmdbCredentialsService.hasStoredCredential()),
      _fact(() async =>
          pipSupported = await PipService.instance.isAvailable()),
      _fact(() async =>
          tvHomeSupported = await TvHomeService.instance.isSupported()),
      _fact(() async => grants = await StandaloneConsentStore.listGranted()),
      _fact(() async => sources = await _loadSources()),
      _fact(() async =>
          account = await AppState.xtreamCodeRepository?.getPlayerInfo()),
    ]);
  }

  /// Pregunta al panel de la lista activa si contesta.
  Future<void> checkSource() async {
    final source = activeSource;
    if (source == null || source.type != PlaylistType.xtream) return;
    final turn = ++_sourceTurn;
    await _fact(() async {
      final problem = await findPlaylistProblem(source);
      if (turn != _sourceTurn) return;
      sourceProblem = problem;
      sourceChecked = true;
    });
  }

  Future<void> savePin(String pin) async {
    savingPin = true;
    _notify();
    try {
      await ParentalService.instance.setPin(pin);
    } finally {
      savingPin = false;
      await reloadSecurity();
    }
  }

  /// PIN y alcance del control parental.
  Future<void> reloadSecurity() => _fact(() async {
        hasPin = await ParentalService.instance.hasPin();
        parentalScope = await parentalScopePref.read();
        // Con la app entera tras el PIN no queda nada en el Inicio de la TV, y
        // vuelve al quitarlo: sin esperar a la siguiente publicación.
        final locked =
            hasPin && parentalScope.contains(ParentalScope.app.name);
        final before = _homeScreenLocked;
        _homeScreenLocked = locked;
        if (before != null && before != locked) {
          unawaited(TvHomeService.instance.privacyChanged());
        }
      });

  /// Lo último que se supo de [TvHomeService.homeScreenLocked]; null sin leer.
  bool? _homeScreenLocked;

  /// Un dato que falla no deja sin pintar a los demás.
  Future<void> _fact(Future<void> Function() read) async {
    try {
      await read();
    } catch (e) {
      debugPrint('ajustes: dato no disponible (${e.runtimeType})');
    }
    _notify();
  }

  /// El valor guardado en [name], o [fallback] si no hay ninguno que sirva.
  Object value(String name, Object fallback) {
    final raw = _prefs?.get(name);
    if (raw == null) return fallback;
    final ok = _normalized(name, raw);
    return switch (fallback) {
      bool() => ok is bool ? ok : fallback,
      int() => ok is int ? ok : fallback,
      double() => ok is num ? ok.toDouble() : fallback,
      String() => ok is String ? ok : fallback,
      List<String>() => ok is List<String> ? ok : fallback,
      _ => fallback,
    };
  }

  Object? _normalized(String name, Object raw) {
    final key = _keys[name] ??= PrefsRegistry.find(name);
    return key == null ? raw : PrefsRegistry.normalize(key, name, raw);
  }

  final Map<String, PrefKey<Object>?> _keys = {};

  T read<T extends Object>(PrefKey<T> key) => value(key.name, key.defaultValue) as T;

  /// Guarda [value]. Falso si la clave no lo admite: no se guarda nada.
  Future<bool> write(String name, Object value) async {
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    final ok = _normalized(name, value);
    if (ok == null) return false;
    await PrefKey.writeRaw(prefs, name, ok);
    _notify();
    return true;
  }

  /// Vuelve a pintar con lo que haya guardado ahora.
  void refresh() => _notify();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<List<SourceSummary>> _loadSources() async {
    final db = getIt<AppDatabase>();
    final out = <SourceSummary>[];
    for (final p in await db.getAllPlaylists()) {
      final count = await _counts(db, p);
      final expiry = p.type == PlaylistType.xtream
          ? int.tryParse(
              (await db.getUserInfoByPlaylistId(p.id))?.expDate ?? '')
          : null;
      out.add(SourceSummary(
        playlist: p,
        live: count.$1,
        movies: count.$2,
        series: count.$3,
        expires: expiry == null || expiry <= 0
            ? null
            : DateTime.fromMillisecondsSinceEpoch(expiry * 1000),
        updated: await UserPreferences.getLastSync(p.id),
      ));
    }
    return out;
  }

  static Future<(int, int, int)> _counts(AppDatabase db, Playlist p) async {
    if (p.type == PlaylistType.xtream) {
      final row = await db.customSelect(
        'SELECT '
        '(SELECT COUNT(*) FROM live_streams WHERE playlist_id = ?1) AS live, '
        '(SELECT COUNT(*) FROM vod_streams WHERE playlist_id = ?1) AS movies, '
        '(SELECT COUNT(*) FROM series_streams WHERE playlist_id = ?1) '
        'AS series',
        variables: [Variable.withString(p.id)],
      ).getSingle();
      return (
        row.read<int>('live'),
        row.read<int>('movies'),
        row.read<int>('series')
      );
    }
    final rows = await db.customSelect(
      'SELECT content_type AS kind, COUNT(*) AS n FROM m3u_items '
      'WHERE playlist_id = ?1 GROUP BY content_type',
      variables: [Variable.withString(p.id)],
    ).get();
    final byKind = {for (final r in rows) r.read<int>('kind'): r.read<int>('n')};
    final series = await db.customSelect(
      'SELECT COUNT(*) AS n FROM m3u_series WHERE playlist_id = ?1',
      variables: [Variable.withString(p.id)],
    ).getSingle();
    return (
      byKind[ContentType.liveStream.index] ?? 0,
      byKind[ContentType.vod.index] ?? 0,
      series.read<int>('n')
    );
  }
}
