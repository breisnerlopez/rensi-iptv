import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/input/key_bindings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'prefs/drive_prefs.dart';
import 'prefs/ajustes_prefs.dart';
import 'prefs/prefs_registry.dart';

class UserPreferences {
  static const String _keyLastPlaylist = 'last_playlist';
  static const String _keyVolume = 'volume';
  static const String _keyAudioTrack = 'audio_track';
  static const String _keySubtitleTrack = 'subtitle_track';
  static const String _keyVideoQuality = 'video_quality';
  static const String _keyBackgroundPlay = 'background_play';
  static const String _keySubtitleFontSize = 'subtitle_font_size';
  static const String _keySubtitleHeight = 'subtitle_height';
  static const String _keySubtitleLetterSpacing = 'subtitle_letter_spacing';
  static const String _keySubtitleWordSpacing = 'subtitle_word_spacing';
  static const String _keySubtitleTextColor = 'subtitle_text_color';
  static const String _keySubtitleBackgroundColor = 'subtitle_background_color';
  static const String _keySubtitleFontWeight = 'subtitle_font_weight';
  static const String _keySubtitleTextAlign = 'subtitle_text_align';
  static const String _keySubtitlePadding = 'subtitle_padding';
  static const String _keyLocale = 'locale';
  static const String _hiddenCategoriesKey = 'hidden_categories';
  static const String _keyThemeMode = 'theme_mode';
  static const String _keyBrightnessGesture = 'brightness_gesture';
  static const String _keyVolumeGesture = 'volume_gesture';
  static const String _keySeekGesture = 'seek_gesture';
  static const String _keyOkHintCount = 'ok_hint_shown_count';
  // Video decoder mode: 'auto' (default), 'hw_direct', 'hw_copy' or 'software'.
  // What each one means and how 'auto' decides: video_decoder_policy.dart.
  static const String _keyVideoDecoder = 'video_decoder_mode';
  // What 'auto' learnt on this device: the mode that worked for a codec when
  // the resolved one gave no picture.
  static const String _keyVideoDecoderMemory = 'video_decoder_auto_memory';
  static const String _keySoftwareDecoderOk = 'video_decoder_software_ok';
  static const String _keyDecoderRestarts = 'video_decoder_auto_restarts';
  static const String _keyVideoSurface = 'video_surface';
  static const String _keySpeedUpOnLongPress = 'speed_up_on_long_press';
  static const String _keySeekOnDoubleTap = 'seek_on_double_tap';
  static const String _keyAutoPipOnHome = 'auto_pip_on_home';
  static const String _keyTvStandaloneAllowed = 'tv_standalone_allowed';
  static const String _keyDvrExperimental = 'dvr_experimental_enabled';
  static const String _keyPauseCastOnCall = 'pause_cast_on_call';
  // Google TV home-screen publishing: which of Rensi's own rows the launcher
  // shows (see TvHomeService) and whether "continue watching" feeds Google's
  // "Seguir viendo" (Watch Next) row.
  static const String _keyTvHomeMovies = 'tv_home_publish_movies';
  static const String _keyTvHomeSeries = 'tv_home_publish_series';
  static const String _keyTvHomeLive = 'tv_home_publish_live';
  static const String _keyTvHomeWatchNext = 'tv_home_watch_next';
  // Owned by other services but backed up through this allowlist so ONE place
  // decides what a backup carries. Literal values must match those services.
  static const String _keyRecentSearches = 'recent.searches';
  static const String _keyTmdbWishlist = 'tmdb.wishlist';
  // Remapeo del mando (lib/input): solo las diferencias con la fábrica. La tabla
  // de teclas detectadas describe este aparato y no viaja.
  static const String _keyRemoteBindings = 'remote_bindings_v1';
  static const String _keyRemoteKeysSeen = 'remote_keys_seen_v1';

  /// Coincidencias de TMDb corregidas a mano: `{"lista|movie|id": idTmdb}`;
  /// 0 = «ninguna es correcta».
  static const String _keyTmdbMatches = 'tmdb.matches';

  /// Keys deliberately kept OUT of the backup because they describe THIS
  /// device/install, not the user's choices: restoring them on another device
  /// would be wrong or harmful. `test/repositories/backup_coverage_test.dart`
  /// fails if a key constant in this file is in neither this list nor
  /// [_backupKeys], so a new setting can't silently skip the backup.
  ///
  /// New keys are better declared in `lib/repositories/prefs/<flow>_prefs.dart`;
  /// both ways feed [PrefsRegistry], and its declaration wins when a key is in
  /// both (that is how [_keyCastTvName] travels, tagged with the device
  /// model, while staying out of [exportSettings]).
  static const List<String> deviceLocalKeys = [
    // Cast pairing identity of this device; cloning it would make two devices
    // impersonate each other on the LAN.
    _keyCastDeviceId,
    // Learnt from this device's own decoder failures: never travels.
    _keyVideoDecoderMemory,
    // Confirmed by eye on this screen.
    _keySoftwareDecoderOk,
    // When the app restarted itself over a stuck decoder: history of this device.
    _keyDecoderRestarts,
    // One-shot onboarding/hint counters: per-install UX state.
    _keyOkHintCount,
    _keyTmdbOnboardingSeen,
    // Actualizador y ayuda: qué pasó en ESTE aparato (última comprobación,
    // última versión vista, bienvenida hecha, último cierre avisado).
    _keyUpdateLastCheck,
    _keyUpdateSeenVersion,
    _keyUpdateRetryAfter,
    _keyUpdateFound,
    _keyUpdatePendingInstall,
    _keyFirstSyncPending,
    _keyWelcomeDone,
    _keyCrashNoticeSeen,
    // Casting: el nombre de ESTA TV, la última TV usada desde este móvil y la
    // sesión que retomar. Clonarlos confundiría a los dos aparatos.
    _keyCastTvName,
    _keyCastLastTv,
    _keyCastActive,
    // Which buttons THIS remote sends on THIS TV ("Probar mando").
    _keyRemoteKeysSeen,
    // Dónde se quedó el foco en cada categoría: posición, no preferencia.
    _keyCatalogFocus,
    // Dónde estaba la app al morir el proceso: posición, no preferencia.
    _keyLastSection,
    _keyFocusMemory,
  ];

  /// Every key declared here that a backup carries (read-only view).
  static List<String> get backupKeys => List.unmodifiable(_backupKeys);

  static const List<String> _backupKeys = [
    _keyLastPlaylist,
    // De cada aparato (el registro manda: `backupPerModel`).
    _keyVolume,
    // La preferencia viaja; el aparato que la recibe la valida (DeviceFit).
    _keyVideoDecoder,
    _keyAudioTrack,
    _keySubtitleTrack,
    _keyVideoQuality,
    _keyBackgroundPlay,
    _keySubtitleFontSize,
    _keySubtitleHeight,
    _keySubtitleLetterSpacing,
    _keySubtitleWordSpacing,
    _keySubtitleTextColor,
    _keySubtitleBackgroundColor,
    _keySubtitleFontWeight,
    _keySubtitleTextAlign,
    _keySubtitlePadding,
    _keyLocale,
    _hiddenCategoriesKey,
    _keyThemeMode,
    _keyBrightnessGesture,
    _keyVolumeGesture,
    _keySeekGesture,
    _keySpeedUpOnLongPress,
    _keySeekOnDoubleTap,
    _keyAutoPipOnHome,
    _keyTvStandaloneAllowed,
    _keyPauseCastOnCall,
    _keyPlaybackSpeed,
    _keyDvrExperimental,
    _keyVideoFit,
    _keyXmltvUrl,
    _keyAmoled,
    _keyAccentId,
    _lockedCategoriesKey,
    _keyRecentSearches,
    _keyTmdbWishlist,
    _keyTmdbMatches,
    _keyTvHomeMovies,
    _keyTvHomeSeries,
    _keyTvHomeLive,
    _keyTvHomeWatchNext,
    _keyCastVolumeKeys,
    _keyCastAutoNext,
    _keyRemoteBindings,
    _keyCatalogMovies,
    _keyCatalogSeries,
    _keyTvTextScale,
    _keyTvReduceMotion,
    _keyHomeRows,
    _keySourceOrder,
    _keyUpdateCheck,
    _keyUpdateChannel,
    _keyUpdateSkippedTag,
    _keyShowRemoteHints,
    _keyRemoteHintCounts,
    _keySetupCardDismissed,
    _keyTraktEnabled,
    _keyTraktSend,
    _keyTraktSyncScrobble,
    _keyTraktSyncHistory,
    _keyTraktSyncProgress,
    _keyTraktSyncWatchlist,
    _keyTraktClientIdCustom,
    _keyTraktMatches,
    _keyEpgSources,
    _keyEpgOverrides,
    _keyEpgRetentionDays,
    _keyEpgFutureDays,
    _keyEpgAutoRefreshHours,
    _keyEpgPhoneList,
    _keyEpgPreview,
    _keyEpgMobileData,
  ];

  /// Every setting that travels to any device, from this file and from the
  /// registry fragments.
  static Future<Map<String, Object>> exportSettings() async =>
      PrefsRegistry.exportValues(await SharedPreferences.getInstance());

  /// Per-key validators applied before persisting an imported value. A
  /// validator may coerce the value to a safe one, or return null to skip
  /// the key entirely. Only keys with sane bounds are listed; keys without
  /// a validator are imported as-is (typed).
  static final Map<String, Object? Function(Object?)> _importValidators = {
    _keyVolume: (v) {
      if (v is num) return v.toDouble().clamp(0.0, 100.0);
      return null;
    },
    _keySubtitleFontSize: (v) {
      if (v is num) return v.toDouble().clamp(8.0, 96.0);
      return null;
    },
    _keySubtitleHeight: (v) {
      if (v is num) return v.toDouble().clamp(0.8, 3.0);
      return null;
    },
    _keySubtitleLetterSpacing: (v) {
      if (v is num) return v.toDouble().clamp(-2.0, 8.0);
      return null;
    },
    _keySubtitleWordSpacing: (v) {
      if (v is num) return v.toDouble().clamp(-2.0, 16.0);
      return null;
    },
    _keySubtitlePadding: (v) {
      if (v is num) return v.toDouble().clamp(0.0, 96.0);
      return null;
    },
    _keySubtitleFontWeight: (v) {
      if (v is num) {
        final i = v.toInt();
        if (i < 0 || i >= FontWeight.values.length) return null;
        return i;
      }
      return null;
    },
    _keySubtitleTextAlign: (v) {
      if (v is num) {
        final i = v.toInt();
        if (i < 0 || i >= TextAlign.values.length) return null;
        return i;
      }
      return null;
    },
    _keyThemeMode: (v) {
      if (v is String && (v == 'system' || v == 'light' || v == 'dark')) {
        return v;
      }
      return null;
    },
    _keyPlaybackSpeed: (v) {
      if (v is num) return v.toDouble().clamp(0.25, 4.0);
      return null;
    },
    _keyVideoFit: (v) {
      if (v is String && (v == 'contain' || v == 'cover' || v == 'fill')) {
        return v;
      }
      return null;
    },
    _keyTvTextScale: (v) {
      if (v is num) return v.toDouble().clamp(1.0, 1.3);
      return null;
    },
    _keyTvReduceMotion: (v) => v is bool ? v : null,
    _keyUpdateCheck: (v) =>
        v == 'daily' || v == 'weekly' || v == 'never' ? v : null,
    _keyUpdateChannel: (v) =>
        v == 'stable' || v == 'beta' || v == 'beta-qa' ? v : null,
    _keyUpdateSkippedTag: (v) => v is String && v.length <= 40 ? v : null,
    _keyShowRemoteHints: (v) => v is bool ? v : null,
    _keyRemoteHintCounts: _hintCountsOrNull,
    _keySetupCardDismissed: (v) => v is bool ? v : null,
    _keyHomeRows: _stringListOrNull,
    _keySourceOrder: _stringListOrNull,
    // Mismo criterio que `xmltv_url`: de una copia, solo direcciones http(s).
    _keyEpgSources: (v) => _jsonOrNull<List>(v) == null
        ? null
        : jsonEncode([
            for (final s in jsonDecode(v as String) as List)
              if (s is Map &&
                  (s['url'] == null ||
                      '${s['url']}'.isEmpty ||
                      const {'http', 'https'}
                          .contains(Uri.tryParse('${s['url']}')?.scheme)))
                s,
          ]),
    _keyEpgOverrides: (v) => _jsonOrNull<Map>(v),
    _keyEpgRetentionDays: (v) => v is num ? v.toInt().clamp(1, 14) : null,
    _keyEpgFutureDays: (v) => v is num ? v.toInt().clamp(1, 14) : null,
    _keyEpgAutoRefreshHours: (v) => v is num ? v.toInt().clamp(0, 168) : null,
    _keyEpgPhoneList: (v) => v is bool ? v : null,
    _keyEpgPreview: (v) => v is bool ? v : null,
    _keyEpgMobileData: (v) => v is bool ? v : null,
    // A backup is user-supplied JSON: only accept an http(s) EPG source.
    _keyXmltvUrl: (v) {
      if (v is! String) return null;
      final s = v.trim();
      if (s.isEmpty) return s;
      final uri = Uri.tryParse(s);
      if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
        return null;
      }
      return s;
    },
    // Read back with getStringList/getString, which throw on a value of
    // another type: a hand-edited or damaged backup must not leave the PIN
    // lock, the search screen or "Mi lista" crashing on every open.
    _hiddenCategoriesKey: _stringListOrNull,
    _lockedCategoriesKey: _stringListOrNull,
    _keyRecentSearches: _stringListOrNull,
    _keyRemoteBindings: (v) => KeyBindings.isValid(v) ? v : null,
    _keyTmdbMatches: (v) => v is String && _decodeMatches(v) != null ? v : null,
    _keyCatalogMovies: (v) => v is String ? v : null,
    _keyCatalogSeries: (v) => v is String ? v : null,
    _keyTmdbWishlist: (v) {
      if (v is! String) return null;
      try {
        return jsonDecode(v) is List ? v : null;
      } catch (_) {
        return null;
      }
    },
  };

  /// Read by [PrefsRegistry]; a key declared there may add its own check.
  static Map<String, Object? Function(Object?)> get importValidators =>
      _importValidators;
  static Object? _jsonOrNull<T>(Object? v) {
    if (v is! String) return null;
    try {
      return jsonDecode(v) is T ? v : null;
    } catch (_) {
      return null;
    }
  }

  static Object? _stringListOrNull(Object? v) =>
      v is List && v.every((item) => item is String) ? v : null;

  /// Stores the settings in [values]; unknown keys and values of the wrong
  /// type are skipped. Restoring a whole backup goes through `BackupService`.
  static Future<void> importSettings(Map<String, dynamic> values) async =>
      PrefsRegistry.importValues(
          await SharedPreferences.getInstance(), values);

  static Future<void> setLastPlaylist(String playlistId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLastPlaylist, playlistId);
  }

  static Future<String?> getLastPlaylist() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyLastPlaylist);
  }

  static Future<void> removeLastPlaylist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyLastPlaylist);
  }

  /// When the given playlist's catalogue was last fully fetched. Drives the
  /// after-N-hours background refresh. Per playlist so switching accounts is
  /// tracked independently. Stamped only on a *fully successful* refresh.
  static Future<void> setLastSync(String playlistId, DateTime when) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('lastSync_$playlistId', when.millisecondsSinceEpoch);
  }

  static Future<DateTime?> getLastSync(String playlistId) async {
    final prefs = await SharedPreferences.getInstance();
    final ms = prefs.getInt('lastSync_$playlistId');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<void> setVolume(double volume) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyVolume, volume);
  }

  static Future<double> getVolume() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_keyVolume) ?? 100;
  }

  /// Migra el «null» que guardaban versiones anteriores (ver
  /// `trackPreference`): se borra y vale el valor por defecto.
  static Future<String> _trackPreference(
      SharedPreferences prefs, String key) async {
    final value = prefs.getString(key);
    if (value != 'null') return value ?? 'auto';
    await prefs.remove(key);
    return 'auto';
  }

  static Future<void> setAudioTrack(String language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAudioTrack, language);
  }

  static Future<String> getAudioTrack() async {
    final prefs = await SharedPreferences.getInstance();
    return _trackPreference(prefs, _keyAudioTrack);
  }

  static Future<void> setSubtitleTrack(String language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySubtitleTrack, language);
  }

  static Future<String> getSubtitleTrack() async {
    final prefs = await SharedPreferences.getInstance();
    return _trackPreference(prefs, _keySubtitleTrack);
  }

  static Future<void> setVideoTrack(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyVideoQuality, id);
  }

  static const String _keyPlaybackSpeed = 'playback_speed';

  static Future<void> setPlaybackSpeed(double rate) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyPlaybackSpeed, rate);
  }

  static Future<double> getPlaybackSpeed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_keyPlaybackSpeed) ?? 1.0;
  }

  static Future<String> getVideoTrack() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyVideoQuality) ?? 'auto';
  }

  static Future<void> setBackgroundPlay(bool backgroundPlay) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyBackgroundPlay, backgroundPlay);
  }

  static Future<bool> getBackgroundPlay() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyBackgroundPlay) ?? true;
  }

  static Future<void> setAutoPipOnHome(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAutoPipOnHome, enabled);
  }

  static Future<bool> getAutoPipOnHome() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyAutoPipOnHome) ?? true;
  }

  /// Experimental DVR: record-while-watching a live channel via libmpv's
  /// `stream-record`. OFF by default — the feature is behind this flag because
  /// its stability depends on the provider stream and the pinned libmpv build.
  static Future<void> setDvrExperimental(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyDvrExperimental, enabled);
  }

  static Future<bool> getDvrExperimental() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyDvrExperimental) ?? false;
  }

  static Future<double> getSubtitleFontSize() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_keySubtitleFontSize) ?? 32.0;
  }

  static Future<void> setSubtitleFontSize(double fontSize) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keySubtitleFontSize, fontSize);
  }

  static Future<double> getSubtitleHeight() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_keySubtitleHeight) ?? 1.4;
  }

  static Future<void> setSubtitleHeight(double height) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keySubtitleHeight, height);
  }

  static Future<double> getSubtitleLetterSpacing() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_keySubtitleLetterSpacing) ?? 0.0;
  }

  static Future<void> setSubtitleLetterSpacing(double letterSpacing) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keySubtitleLetterSpacing, letterSpacing);
  }

  static Future<double> getSubtitleWordSpacing() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_keySubtitleWordSpacing) ?? 0.0;
  }

  static Future<void> setSubtitleWordSpacing(double wordSpacing) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keySubtitleWordSpacing, wordSpacing);
  }

  static Future<Color> getSubtitleTextColor() async {
    final prefs = await SharedPreferences.getInstance();
    final colorValue = prefs.getInt(_keySubtitleTextColor) ?? 0xffffffff;
    return Color(colorValue);
  }

  static Future<void> setSubtitleTextColor(Color textColor) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keySubtitleTextColor, textColor.value);
  }

  static Future<Color> getSubtitleBackgroundColor() async {
    final prefs = await SharedPreferences.getInstance();
    final colorValue = prefs.getInt(_keySubtitleBackgroundColor) ?? 0xaa000000;
    return Color(colorValue);
  }

  static Future<void> setSubtitleBackgroundColor(Color backgroundColor) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keySubtitleBackgroundColor, backgroundColor.value);
  }

  static Future<FontWeight> getSubtitleFontWeight() async {
    final prefs = await SharedPreferences.getInstance();
    final weightIndex =
        prefs.getInt(_keySubtitleFontWeight) ?? FontWeight.normal.index;
    return FontWeight.values[weightIndex];
  }

  static Future<void> setSubtitleFontWeight(FontWeight fontWeight) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keySubtitleFontWeight, fontWeight.index);
  }

  static Future<TextAlign> getSubtitleTextAlign() async {
    final prefs = await SharedPreferences.getInstance();
    final alignIndex =
        prefs.getInt(_keySubtitleTextAlign) ?? TextAlign.center.index;
    return TextAlign.values[alignIndex];
  }

  static Future<void> setSubtitleTextAlign(TextAlign textAlign) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keySubtitleTextAlign, textAlign.index);
  }

  static Future<double> getSubtitlePadding() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_keySubtitlePadding) ?? 24.0;
  }

  static Future<void> setSubtitlePadding(double padding) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keySubtitlePadding, padding);
  }

  static Future<String?> getLocale() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyLocale);
  }

  static Future<void> setLocale(String locale) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLocale, locale);
  }

  static Future<void> removeLocale() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyLocale);
  }

  static Future<void> setHiddenCategories(List<String> categoryIds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_hiddenCategoriesKey, categoryIds);
  }

  static Future<bool> getHiddenCategory(String categoryId) async {
    final hidden = await getHiddenCategories();
    return hidden.contains(categoryId);
  }

  static Future<List<String>> getHiddenCategories() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_hiddenCategoriesKey) ?? [];
  }

  // Parental-locked categories: content in them asks for the parental PIN when
  // opened/played (gated at the navigate/play choke point and at category-open).
  // NOT hidden from view — it still appears in rails/search, but won't open
  // without the PIN until the session is unlocked. Separate from
  // hidden_categories (a plain hide toggle).
  static const String _lockedCategoriesKey = 'locked_categories';

  static Future<List<String>> getLockedCategories() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_lockedCategoriesKey) ?? [];
  }

  static Future<void> setLockedCategories(List<String> categoryIds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_lockedCategoriesKey, categoryIds);
  }

  static Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyThemeMode, mode.toString().split('.').last);
  }

  static Future<ThemeMode> getThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    // Cinematic redesign ships dark-first; a fresh install with no saved
    // preference lands on the dark theme.
    final mode = prefs.getString(_keyThemeMode) ?? 'dark';
    switch (mode) {
      case 'light':
        return ThemeMode.light;
      case 'system':
        return ThemeMode.system;
      default:
        return ThemeMode.dark;
    }
  }

  // Player gesture settings
  static Future<bool> getBrightnessGesture() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyBrightnessGesture) ?? true;
  }

  static Future<void> setBrightnessGesture(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyBrightnessGesture, value);
  }

  static Future<bool> getVolumeGesture() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyVolumeGesture) ?? true;
  }

  static Future<void> setVolumeGesture(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyVolumeGesture, value);
  }

  static Future<bool> getSeekGesture() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keySeekGesture) ?? true;
  }

  static Future<void> setSeekGesture(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keySeekGesture, value);
  }

  // Optional external XMLTV guide URL (full EPG source). Empty → use the panel's
  // per-channel short EPG only.
  static const String _keyXmltvUrl = 'xmltv_url';

  static Future<String> getXmltvUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyXmltvUrl) ?? '';
  }

  static Future<void> setXmltvUrl(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyXmltvUrl, value.trim());
  }

  // AMOLED (pure-black) variant of the dark theme.
  static const String _keyAmoled = 'amoled_enabled';

  static Future<bool> getAmoled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyAmoled) ?? false;
  }

  static Future<void> setAmoled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAmoled, value);
  }

  // Video screen-fit: 'contain' (default) | 'cover' | 'fill'.
  static const String _keyVideoFit = 'video_fit';

  static Future<String> getVideoFit() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyVideoFit) ?? 'contain';
  }

  static Future<void> setVideoFit(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyVideoFit, value);
  }

  // F4 — id del preset de acento elegido (por id estable, no índice). Vacío →
  // el ThemeProvider cae al default (terracota).
  static const String _keyAccentId = 'accent_id';

  static Future<String> getAccentId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyAccentId) ?? '';
  }

  static Future<void> setAccentId(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAccentId, id);
  }

  // How many times the "hold OK for options" TV hint has been shown, so it
  // stops nagging once the user has learned the gesture.
  static Future<int> getOkHintShownCount() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyOkHintCount) ?? 0;
  }

  static Future<void> setOkHintShownCount(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyOkHintCount, value);
  }

  static Future<bool> getSpeedUpOnLongPress() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keySpeedUpOnLongPress) ?? true;
  }

  static Future<void> setSpeedUpOnLongPress(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keySpeedUpOnLongPress, value);
  }

  static Future<bool> getSeekOnDoubleTap() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keySeekOnDoubleTap) ?? true;
  }

  static Future<void> setSeekOnDoubleTap(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keySeekOnDoubleTap, value);
  }

  // Si el usuario habilitó la reproducción standalone en la TV (sin depender
  // del móvil como emisor). Default false: opt-in explícito.
  static Future<bool> getTvStandaloneAllowed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyTvStandaloneAllowed) ?? false;
  }

  static Future<void> setTvStandaloneAllowed(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyTvStandaloneAllowed, value);
  }

  /// Si, mientras se castea, una llamada entrante debe pausar la reproducción en
  /// la TV (y reanudarla al colgar). Default true: comportamiento esperado, pero
  /// desactivable. Solo aplica en el móvil con permiso READ_PHONE_STATE.
  static Future<bool> getPauseCastOnCall() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyPauseCastOnCall) ?? true;
  }

  static Future<void> setPauseCastOnCall(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyPauseCastOnCall, value);
  }

  // Whether the one-time TMDb-key onboarding nudge has been shown (so it appears
  // at most once, when the user first has a playlist but no personal key).
  static const String _keyTmdbOnboardingSeen = 'tmdb_onboarding_seen';

  static Future<bool> getTmdbOnboardingSeen() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyTmdbOnboardingSeen) ?? false;
  }

  static Future<void> setTmdbOnboardingSeen(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyTmdbOnboardingSeen, value);
  }

  static Map<String, int>? _decodeMatches(String raw) {
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      return {
        for (final e in json.entries)
          if (e.value is int) '${e.key}': e.value as int,
      };
    } catch (_) {
      return null;
    }
  }

  static Future<int?> getTmdbMatch(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeMatches(prefs.getString(_keyTmdbMatches) ?? '')?[key];
  }

  /// [tmdbId] null = volver a la coincidencia automática.
  static Future<void> setTmdbMatch(String key, int? tmdbId) async {
    final prefs = await SharedPreferences.getInstance();
    final all = _decodeMatches(prefs.getString(_keyTmdbMatches) ?? '') ?? {};
    tmdbId == null ? all.remove(key) : all[key] = tmdbId;
    await prefs.setString(_keyTmdbMatches, jsonEncode(all));
  }

  static const String _keyCastDeviceId = 'cast_device_id';

  /// Feature H (fase 5) — id ESTABLE de este dispositivo (móvil), generado una
  /// sola vez y persistido. Particiona el historial de casting por-dispositivo
  /// en la TV (`__cast__:<deviceId>`) para que la TV sincronice el progreso de un
  /// título SOLO al móvil que lo casteó (varios móviles de una familia comparten
  /// una TV sin cruzar sus "continuar viendo"). NO es un control de seguridad: el
  /// emparejamiento/confianza ya decide QUIÉN puede conectar; esto es solo una
  /// clave de PARTICIÓN del historial (por eso vale SharedPreferences, no secure
  /// storage). Se viaja en el LOAD.
  static Future<String> getCastDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_keyCastDeviceId);
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await prefs.setString(_keyCastDeviceId, id);
    }
    return id;
  }

  // ── Google TV home screen (see TvHomeService) ──────────────────────────────
  // All default ON: on a TV the rows are the point of the feature, and the user
  // turns off what they don't want in Settings → Pantalla de inicio de Google TV.

  static Future<bool> getTvHomePublishMovies() async =>
      (await SharedPreferences.getInstance()).getBool(_keyTvHomeMovies) ?? true;

  static Future<void> setTvHomePublishMovies(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyTvHomeMovies, value);

  static Future<bool> getTvHomePublishSeries() async =>
      (await SharedPreferences.getInstance()).getBool(_keyTvHomeSeries) ?? true;

  static Future<void> setTvHomePublishSeries(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyTvHomeSeries, value);

  static Future<bool> getTvHomePublishLive() async =>
      (await SharedPreferences.getInstance()).getBool(_keyTvHomeLive) ?? true;

  static Future<void> setTvHomePublishLive(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyTvHomeLive, value);

  static Future<bool> getTvHomeWatchNext() async =>
      (await SharedPreferences.getInstance()).getBool(_keyTvHomeWatchNext) ??
      true;

  static Future<void> setTvHomeWatchNext(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyTvHomeWatchNext, value);

  // ── Casting por LAN v2 ─────────────────────────────────────────────────────

  static const String _keyCastTvName = 'cast_tv_name';
  static const String _keyCastLastTv = 'cast_last_tv';
  static const String _keyCastActive = 'cast_active_session';
  static const String _keyCastVolumeKeys = 'cast_volume_keys';
  static const String _keyCastAutoNext = 'cast_auto_next';

  /// Nombre con el que esta TV se anuncia ('' = el del modelo).
  static Future<String> getCastTvName() async =>
      (await SharedPreferences.getInstance()).getString(_keyCastTvName) ?? '';

  static Future<void> setCastTvName(String value) async =>
      (await SharedPreferences.getInstance()).setString(_keyCastTvName, value);

  /// Última TV a la que envió este móvil (JSON), para conectar sin buscar.
  static Future<String?> getCastLastTv() async =>
      (await SharedPreferences.getInstance()).getString(_keyCastLastTv);

  static Future<void> setCastLastTv(String? json) =>
      _setOrRemove(_keyCastLastTv, json);

  /// Marca (hora en ms) de una sesión sin cerrar, para retomarla si el sistema
  /// mató la app mientras la TV reproducía.
  static Future<int?> getCastActiveSince() async =>
      (await SharedPreferences.getInstance()).getInt(_keyCastActive);

  static Future<void> setCastActiveSince(int? ms) async {
    final prefs = await SharedPreferences.getInstance();
    if (ms == null) {
      await prefs.remove(_keyCastActive);
    } else {
      await prefs.setInt(_keyCastActive, ms);
    }
  }

  /// Las teclas de volumen del teléfono mueven el de la TV mientras se envía.
  static Future<bool> getCastVolumeKeys() async =>
      (await SharedPreferences.getInstance()).getBool(_keyCastVolumeKeys) ??
      true;

  static Future<void> setCastVolumeKeys(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyCastVolumeKeys, value);

  /// Este aparato acepta envíos desde los teléfonos emparejados.
  static Future<bool> getCastReceive() async =>
      (await SharedPreferences.getInstance()).getBool('cast_receive') ?? true;

  static Future<void> setCastReceive(bool value) async =>
      (await SharedPreferences.getInstance()).setBool('cast_receive', value);

  /// La TV encadena sola el siguiente episodio de la cola.
  static Future<bool> getCastAutoNext() async =>
      (await SharedPreferences.getInstance()).getBool(_keyCastAutoNext) ?? true;

  static Future<void> setCastAutoNext(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyCastAutoNext, value);

  static Future<void> _setOrRemove(String key, String? value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }
  // ── Controles del reproductor en TV (lib/widgets/player/controls) ──────────
  // Copia y validación: prefs/controles_prefs.dart.

  static const String _keyPlayerMenuDuration = 'player_menu_duration';
  static const String _keyAutoplayNext = 'autoplay_next';
  static const String _keyNextEpisodeCard = 'next_episode_card_s';
  static const String _keyStillThere = 'still_there_enabled';
  static const String _keyZapInvert = 'zap_invert';
  static const String _keySkipIntroBySeries = 'skip_intro_by_series';

  /// `short` / `normal` / `long` / `never`.
  static Future<String> getPlayerMenuDuration() async =>
      (await SharedPreferences.getInstance())
          .getString(_keyPlayerMenuDuration) ??
      'normal';

  static Future<void> setPlayerMenuDuration(String value) async =>
      (await SharedPreferences.getInstance())
          .setString(_keyPlayerMenuDuration, value);

  static Future<bool> getAutoplayNext() async =>
      (await SharedPreferences.getInstance()).getBool(_keyAutoplayNext) ?? true;

  static Future<void> setAutoplayNext(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyAutoplayNext, value);

  /// Segundos antes del final en que se ofrece el siguiente episodio; 0 = nunca.
  static Future<int> getNextEpisodeCardSeconds() async =>
      (await SharedPreferences.getInstance()).getInt(_keyNextEpisodeCard) ?? 30;

  static Future<void> setNextEpisodeCardSeconds(int value) async =>
      (await SharedPreferences.getInstance())
          .setInt(_keyNextEpisodeCard, value);

  static Future<bool> getStillThereEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_keyStillThere) ?? true;

  static Future<void> setStillThereEnabled(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyStillThere, value);

  static Future<bool> getZapInvert() async =>
      (await SharedPreferences.getInstance()).getBool(_keyZapInvert) ?? false;

  static Future<void> setZapInvert(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyZapInvert, value);

  /// Segundos de intro que se saltan, por id de serie.
  static Future<Map<String, int>> getSkipIntroBySeries() async {
    final raw = (await SharedPreferences.getInstance())
        .getString(_keySkipIntroBySeries);
    if (raw == null) return {};
    try {
      return {
        for (final e in (jsonDecode(raw) as Map).entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> setSkipIntroBySeries(Map<String, int> value) async =>
      (await SharedPreferences.getInstance())
          .setString(_keySkipIntroBySeries, jsonEncode(value));

  static const String _keyPlayerExitConfirm = 'player_exit_confirm';
  static const String _keyLongPress = 'long_press_ms';
  static const String _keySeekStep = 'seek_step_s';
  static const String _keySeekStepLong = 'seek_step_long_s';

  /// Pedir dos veces ATRÁS para salir del vídeo en TV.
  static Future<bool> getPlayerExitConfirm() async =>
      (await SharedPreferences.getInstance()).getBool(_keyPlayerExitConfirm) ??
      false;

  static Future<void> setPlayerExitConfirm(bool value) async =>
      (await SharedPreferences.getInstance())
          .setBool(_keyPlayerExitConfirm, value);

  /// Umbral de pulsación larga del mando: 300, 450 o 600 ms.
  static Future<int> getLongPressMs() async =>
      ((await SharedPreferences.getInstance()).getInt(_keyLongPress) ?? 450)
          .clamp(300, 600);

  static Future<void> setLongPressMs(int value) async =>
      (await SharedPreferences.getInstance()).setInt(_keyLongPress, value);

  /// Segundos que salta una pulsación de IZQUIERDA/DERECHA en el vídeo.
  static Future<int> getSeekStepSeconds() async =>
      ((await SharedPreferences.getInstance()).getInt(_keySeekStep) ?? 10)
          .clamp(5, 60);

  static Future<void> setSeekStepSeconds(int value) async =>
      (await SharedPreferences.getInstance()).setInt(_keySeekStep, value);

  /// Segundos que saltan las teclas de avance y retroceso rápido.
  static Future<int> getSeekStepLongSeconds() async =>
      ((await SharedPreferences.getInstance()).getInt(_keySeekStepLong) ?? 30)
          .clamp(5, 300);

  static Future<void> setSeekStepLongSeconds(int value) async =>
      (await SharedPreferences.getInstance()).setInt(_keySeekStepLong, value);

  /// 'auto' (default) | 'hw_direct' | 'hw_copy' | 'software'.
  static Future<String> getVideoDecoder() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyVideoDecoder) ?? 'auto';
  }

  static Future<void> setVideoDecoder(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyVideoDecoder, value);
    // Touching the setting forgets what 'auto' had learnt, so picking it again
    // is a way back to the device default.
    await prefs.remove(_keyVideoDecoderMemory);
  }

  /// Someone saw the software decoder working on this TV (see SoftwareTrial).
  static Future<bool> getSoftwareDecoderOk() async =>
      (await SharedPreferences.getInstance()).getBool(_keySoftwareDecoderOk) ??
      false;

  static Future<void> setSoftwareDecoderOk(bool value) async =>
      (await SharedPreferences.getInstance())
          .setBool(_keySoftwareDecoderOk, value);

  /// What 'auto' learnt (see DecoderMemory) on the device identified by
  /// [device]. Empty when it was learnt elsewhere or is unreadable.
  static Future<Map<String, String>> getVideoDecoderMemory(
      String device) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final data = jsonDecode(prefs.getString(_keyVideoDecoderMemory) ?? '{}');
      if (data is! Map || data['device'] != device) return {};
      return Map<String, String>.from(data['codecs'] as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> setVideoDecoderMemory(
      String device, Map<String, String> codecs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyVideoDecoderMemory,
        jsonEncode({'device': device, 'codecs': codecs}));
  }

  /// True if the app may restart itself over a stuck decoder, and counts it. At
  /// most twice every ten minutes, so it can never end up in a restart loop.
  static Future<bool> claimDecoderRestart({DateTime? now}) async {
    const window = Duration(minutes: 10);
    final at = now ?? DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final recent = [
      for (final s in prefs.getStringList(_keyDecoderRestarts) ?? <String>[])
        if (DateTime.fromMillisecondsSinceEpoch(int.tryParse(s) ?? 0)
                .difference(at)
                .abs() <
            window)
          s,
    ];
    if (recent.length >= 2) return false;
    return prefs.setStringList(
        _keyDecoderRestarts, [...recent, '${at.millisecondsSinceEpoch}']);
  }

  // ── Remote control mapping (see lib/input) ─────────────────────────────────

  static Future<String?> getRemoteBindings() async =>
      _stringPref(_keyRemoteBindings);

  static Future<void> setRemoteBindings(String value) async =>
      (await SharedPreferences.getInstance())
          .setString(_keyRemoteBindings, value);

  static Future<String?> getRemoteKeysSeen() async =>
      _stringPref(_keyRemoteKeysSeen);

  static Future<void> setRemoteKeysSeen(String value) async =>
      (await SharedPreferences.getInstance())
          .setString(_keyRemoteKeysSeen, value);

  static Future<String?> _stringPref(String key) async {
    final value = (await SharedPreferences.getInstance()).get(key);
    return value is String ? value : null;
  }

  // ── Google Drive (lib/services/drive) ─────────────────────────────────────

  /// Ajustes que la sincronización por Drive lleva de un aparato a otro: una
  /// lista cerrada con los de la persona (idiomas, apariencia, cómo quiere que
  /// se comporte al ver). Lo físicamente del aparato ([driveDeviceBoundKeys])
  /// no cruza nunca; el resto (aspecto de subtítulos, sonido, inicio…) espera
  /// a que el dueño decida el alcance. Añadir una clave exige pasar
  /// `test/services/sync/synced_settings_test.dart`.
  // Sin la dirección de la guía: suele llevar el usuario y la clave.
  static const List<String> driveSyncedKeys = [
    _keyLocale,
    _keyAudioTrack,
    _keySubtitleTrack,
    _keyThemeMode,
    _keyAmoled,
    _keyAccentId,
    'subtitle_track_second',
    'subtitle_forced',
    'autoplay_next',
    'next_episode_card_s',
    'still_there_enabled',
    'player_exit_confirm',
    'player_menu_duration',
    'seek_step_s',
    'seek_step_long_s',
    'cast_auto_next',
  ];

  /// Lo físicamente de ESTE aparato: su pantalla, su decodificador, su equipo
  /// de sonido, su almacenamiento, su mando y su identidad en la red. Nunca
  /// se sincroniza, lleve la marca que lleve en la copia.
  static const List<String> driveDeviceBoundKeys = [
    'video_decoder_mode',
    'video_surface',
    'afr_mode',
    'afr_scope',
    'audio_passthrough',
    'audio_delay_ms.',
    'tv_overscan',
    'tv_text_scale',
    'tv_reduce_motion',
    'interlaced_copy',
    'live_shift_level',
    'live_buffer_seconds',
    'rec_location',
    'dl_location',
    'cast_receive',
    'cast_tv_name',
    'launch_on_boot',
    'volume',
    'video_fit',
    'long_press_ms',
    'remote_bindings_v1',
  ];

  // Declaradas en `prefs/drive_prefs.dart`; aquí, los nombres de siempre.
  static Future<bool> getDriveSyncEnabled() => driveSyncEnabled.read();
  static Future<void> setDriveSyncEnabled(bool v) => driveSyncEnabled.write(v);
  static Future<bool> getDriveBackupAuto() => driveBackupAuto.read();
  static Future<void> setDriveBackupAuto(bool v) => driveBackupAuto.write(v);
  static Future<String> getDriveAccountLabel() => driveAccountLabel.read();
  static Future<void> setDriveAccountLabel(String v) =>
      driveAccountLabel.write(v);
  static Future<String> getDriveFolders() => driveFolders.read();
  static Future<void> setDriveFolders(String v) => driveFolders.write(v);
  static Future<String> getDriveBackupState() => driveBackupState.read();
  static Future<void> setDriveBackupState(String v) =>
      driveBackupState.write(v);
  // ── Presentación en TV (ver RensiDisplay, lib/design/rensi_display.dart) ───

  static const String _keyTvTextScale = 'tv_text_scale';
  static const String _keyTvReduceMotion = 'tv_reduce_motion';

  /// Tamaño del texto en TV: 1,0 / 1,15 / 1,3. Null si nunca se eligió.
  static Future<double?> getTvTextScale() async =>
      (await SharedPreferences.getInstance()).getDouble(_keyTvTextScale);

  static Future<void> setTvTextScale(double value) async =>
      (await SharedPreferences.getInstance()).setDouble(_keyTvTextScale, value);

  static Future<bool> getTvReduceMotion() async =>
      (await SharedPreferences.getInstance()).getBool(_keyTvReduceMotion) ??
      false;

  static Future<void> setTvReduceMotion(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyTvReduceMotion, value);

  // ── Actualizador, diagnóstico y ayuda (lib/update, lib/diagnostics,
  //    lib/screens/onboarding, lib/screens/help) ─────────────────────────────

  static const String _keyUpdateCheck = 'update_check';
  static const String _keyUpdateChannel = 'update_channel';
  static const String _keyUpdateSkippedTag = 'update_skipped_tag';
  static const String _keyUpdateLastCheck = 'update_last_check';
  static const String _keyUpdateSeenVersion = 'update_seen_version';
  static const String _keyUpdateRetryAfter = 'update_retry_after';
  static const String _keyUpdateFound = 'update_found';
  static const String _keyUpdatePendingInstall = 'update_pending_install';
  static const String _keyFirstSyncPending = 'first_sync_pending';
  static const String _keyShowRemoteHints = 'show_remote_hints';
  static const String _keyRemoteHintCounts = 'remote_hint_counts';
  static const String _keySetupCardDismissed = 'setup_card_dismissed';
  static const String _keyWelcomeDone = 'welcome_done';
  static const String _keyCrashNoticeSeen = 'crash_notice_seen';

  static Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  /// Cada cuánto se busca una versión nueva: 'daily', 'weekly' o 'never'.
  static Future<String> getUpdateCheck() async =>
      (await _prefs).getString(_keyUpdateCheck) ?? 'daily';

  static Future<void> setUpdateCheck(String value) async =>
      (await _prefs).setString(_keyUpdateCheck, value);

  /// 'stable' o 'beta'. La app QA guarda su beta como 'beta-qa': restaurar su
  /// copia en la app real no la mete en el canal beta.
  static Future<String> getUpdateChannel({required bool isQa}) async {
    final v = (await _prefs).getString(_keyUpdateChannel);
    if (isQa) return v == 'stable' ? 'stable' : 'beta';
    return v == 'beta' ? 'beta' : 'stable';
  }

  static Future<void> setUpdateChannel(String value,
          {required bool isQa}) async =>
      (await _prefs).setString(
          _keyUpdateChannel, value == 'beta' && isQa ? 'beta-qa' : value);

  /// Etiqueta que se eligió no instalar («omitir esta versión»), o vacío.
  static Future<String> getUpdateSkippedTag() async =>
      (await _prefs).getString(_keyUpdateSkippedTag) ?? '';

  static Future<void> setUpdateSkippedTag(String value) async =>
      (await _prefs).setString(_keyUpdateSkippedTag, value);

  static Future<DateTime?> getUpdateLastCheck() async {
    final ms = (await _prefs).getInt(_keyUpdateLastCheck);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<void> setUpdateLastCheck(DateTime value) async =>
      (await _prefs).setInt(_keyUpdateLastCheck, value.millisecondsSinceEpoch);

  /// No volver a buscar antes de este momento (fallo o versión sin compilar).
  static Future<DateTime?> getUpdateRetryAfter() async {
    final ms = (await _prefs).getInt(_keyUpdateRetryAfter);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<void> setUpdateRetryAfter(DateTime value) async =>
      (await _prefs).setInt(_keyUpdateRetryAfter, value.millisecondsSinceEpoch);

  /// Versión encontrada y aún sin instalar, en JSON, o vacío.
  static Future<String> getUpdateFound() async =>
      (await _prefs).getString(_keyUpdateFound) ?? '';

  static Future<void> setUpdateFound(String value) async =>
      (await _prefs).setString(_keyUpdateFound, value);

  /// 'etiqueta|ms' mientras se espera el permiso de instalar, o vacío.
  static Future<String> getUpdatePendingInstall() async =>
      (await _prefs).getString(_keyUpdatePendingInstall) ?? '';

  static Future<void> setUpdatePendingInstall(String value) async =>
      (await _prefs).setString(_keyUpdatePendingInstall, value);

  /// Lista cuyo catálogo aún no ha llegado entero (ver CatalogSync), o vacío.
  static Future<String> getFirstSyncPending() async =>
      (await _prefs).getString(_keyFirstSyncPending) ?? '';

  static Future<void> setFirstSyncPending(String playlistId) async =>
      (await _prefs).setString(_keyFirstSyncPending, playlistId);

  /// Versión instalada la última vez que se abrió la app (para «Novedades»).
  static Future<String?> getUpdateSeenVersion() async =>
      (await _prefs).getString(_keyUpdateSeenVersion);

  static Future<void> setUpdateSeenVersion(String value) async =>
      (await _prefs).setString(_keyUpdateSeenVersion, value);

  static Future<bool> getShowRemoteHints() async =>
      (await _prefs).getBool(_keyShowRemoteHints) ?? true;

  static Future<void> setShowRemoteHints(bool value) async =>
      (await _prefs).setBool(_keyShowRemoteHints, value);

  /// Veces que se ha mostrado cada ayuda breve, como 'id=n'.
  static Future<Map<String, int>> getRemoteHintCounts() async => {
        for (final e in (await _prefs).getStringList(_keyRemoteHintCounts) ??
            const <String>[])
          if (e.contains('='))
            e.substring(0, e.lastIndexOf('=')):
                int.tryParse(e.substring(e.lastIndexOf('=') + 1)) ?? 0,
      };

  static Future<void> setRemoteHintCounts(Map<String, int> value) async =>
      (await _prefs).setStringList(_keyRemoteHintCounts,
          [for (final e in value.entries) '${e.key}=${e.value}']);

  static Object? _hintCountsOrNull(Object? v) =>
      v is List && v.length <= 100 && v.every((e) => e is String)
          ? List<String>.from(v)
          : null;

  static Future<bool> getSetupCardDismissed() async =>
      (await _prefs).getBool(_keySetupCardDismissed) ?? false;

  static Future<void> setSetupCardDismissed(bool value) async =>
      (await _prefs).setBool(_keySetupCardDismissed, value);

  static Future<bool> getWelcomeDone() async =>
      (await _prefs).getBool(_keyWelcomeDone) ?? false;

  static Future<void> setWelcomeDone(bool value) async =>
      (await _prefs).setBool(_keyWelcomeDone, value);

  /// Momento (ms) del último cierre inesperado que ya se avisó.
  static Future<int> getCrashNoticeSeen() async =>
      (await _prefs).getInt(_keyCrashNoticeSeen) ?? 0;

  static Future<void> setCrashNoticeSeen(int value) async =>
      (await _prefs).setInt(_keyCrashNoticeSeen, value);
  // ── Catálogo (Películas / Series) ──────────────────────────────────────────
  // JSON con orden, filtros y última categoría de cada sección. Quien lo lee
  // tolera cualquier cosa (CatalogSettings.decode): una copia vieja no rompe.
  static const String _keyCatalogMovies = 'catalog_view_movies';
  static const String _keyCatalogSeries = 'catalog_view_series';
  static const String _keyCatalogFocus = 'catalog_focus_memory';

  static Future<String?> getCatalogView({required bool series}) async =>
      (await SharedPreferences.getInstance())
          .getString(series ? _keyCatalogSeries : _keyCatalogMovies);

  static Future<void> setCatalogView(String json,
          {required bool series}) async =>
      (await SharedPreferences.getInstance())
          .setString(series ? _keyCatalogSeries : _keyCatalogMovies, json);

  static Future<String?> getCatalogFocus() async =>
      (await SharedPreferences.getInstance()).getString(_keyCatalogFocus);

  static Future<void> setCatalogFocus(String json) async =>
      (await SharedPreferences.getInstance())
          .setString(_keyCatalogFocus, json);

  // ── Navegación (ver lib/navigation/) ───────────────────────────────────────

  // `start_section`, `home_context_strip` y `sources_refresh_h` se declaran UNA
  // vez, con su fila de Ajustes, en `prefs/ajustes_prefs.dart`.
  static const List<String> startSections = startSectionValues;
  static Future<String> getStartSection() => startSection.read();
  static Future<void> setStartSection(String value) => startSection.write(value);
  static Future<bool> getHomeContextStrip() => homeContextStrip.read();
  static Future<void> setHomeContextStrip(bool value) =>
      homeContextStrip.write(value);
  static Future<int> getSourcesRefreshHours() => sourcesRefreshHours.read();

  /// Filas del Inicio en su orden; las escondidas llevan «-» delante.
  static const String _keyHomeRows = 'home_rows';

  /// Identificadores de las listas, en el orden elegido.
  static const String _keySourceOrder = 'source_order';
  static const String _keyLastSection = 'last_section';
  static const String _keyFocusMemory = 'focus_memory';

  static Future<List<String>> getHomeRows() async =>
      (await SharedPreferences.getInstance()).getStringList(_keyHomeRows) ??
      const [];

  static Future<void> setHomeRows(List<String> value) async =>
      (await SharedPreferences.getInstance())
          .setStringList(_keyHomeRows, value);

  static Future<List<String>> getSourceOrder() async =>
      (await SharedPreferences.getInstance()).getStringList(_keySourceOrder) ??
      const [];

  static Future<void> setSourceOrder(List<String> value) async =>
      (await SharedPreferences.getInstance())
          .setStringList(_keySourceOrder, value);

  /// JSON de `ResumePoint`; null = la última vez se salió a propósito.
  static Future<String?> getLastSection() async =>
      (await SharedPreferences.getInstance()).getString(_keyLastSection);

  static Future<void> setLastSection(String? value) async {
    final prefs = await SharedPreferences.getInstance();
    value == null
        ? await prefs.remove(_keyLastSection)
        : await prefs.setString(_keyLastSection, value);
  }

  static Future<String?> getFocusMemory() async =>
      (await SharedPreferences.getInstance()).getString(_keyFocusMemory);

  static Future<void> setFocusMemory(String value) async =>
      (await SharedPreferences.getInstance()).setString(_keyFocusMemory, value);

  // ── Trakt (ver lib/services/trakt/) ────────────────────────────────────────
  static const String _keyTraktEnabled = 'trakt_enabled';
  static const String _keyTraktSend = 'trakt_send';
  static const String _keyTraktSyncScrobble = 'trakt_sync_scrobble';
  static const String _keyTraktSyncHistory = 'trakt_sync_history';
  static const String _keyTraktSyncProgress = 'trakt_sync_progress';
  static const String _keyTraktSyncWatchlist = 'trakt_sync_watchlist';
  static const String _keyTraktClientIdCustom = 'trakt_client_id_custom';
  static const String _keyTraktMatches = 'trakt_matches';

  // Lectura tolerante: una copia editada a mano puede traer otro tipo.
  static Future<bool> _traktFlag(String key) async =>
      (await SharedPreferences.getInstance()).get(key) != false;

  static Future<void> _setTraktFlag(String key, bool value) async =>
      (await SharedPreferences.getInstance()).setBool(key, value);

  static Future<bool> getTraktEnabled() => _traktFlag(_keyTraktEnabled);
  static Future<void> setTraktEnabled(bool v) =>
      _setTraktFlag(_keyTraktEnabled, v);

  /// ¿Se envía a Trakt lo que se ve? Apagado, Rensi solo recibe.
  static Future<bool> getTraktSend() => _traktFlag(_keyTraktSend);
  static Future<void> setTraktSend(bool v) => _setTraktFlag(_keyTraktSend, v);

  /// ¿Está decidido? Sin decidir puede ser de una versión que no lo tenía.
  static Future<bool> hasTraktSend() async =>
      (await SharedPreferences.getInstance()).containsKey(_keyTraktSend);

  static Future<bool> getTraktSyncScrobble() =>
      _traktFlag(_keyTraktSyncScrobble);
  static Future<void> setTraktSyncScrobble(bool v) =>
      _setTraktFlag(_keyTraktSyncScrobble, v);

  static Future<bool> getTraktSyncHistory() => _traktFlag(_keyTraktSyncHistory);
  static Future<void> setTraktSyncHistory(bool v) =>
      _setTraktFlag(_keyTraktSyncHistory, v);

  static Future<bool> getTraktSyncProgress() =>
      _traktFlag(_keyTraktSyncProgress);
  static Future<void> setTraktSyncProgress(bool v) =>
      _setTraktFlag(_keyTraktSyncProgress, v);

  static Future<bool> getTraktSyncWatchlist() =>
      _traktFlag(_keyTraktSyncWatchlist);
  static Future<void> setTraktSyncWatchlist(bool v) =>
      _setTraktFlag(_keyTraktSyncWatchlist, v);

  static Future<String> getTraktClientIdCustom() async {
    final v =
        (await SharedPreferences.getInstance()).get(_keyTraktClientIdCustom);
    return v is String ? v.trim() : '';
  }

  static Future<void> setTraktClientIdCustom(String v) async =>
      (await SharedPreferences.getInstance())
          .setString(_keyTraktClientIdCustom, v.trim());

  /// Títulos emparejados a mano, en JSON.
  static Future<String> getTraktMatches() async {
    final v = (await SharedPreferences.getInstance()).get(_keyTraktMatches);
    return v is String ? v : '';
  }

  static Future<void> setTraktMatches(String json) async =>
      (await SharedPreferences.getInstance()).setString(_keyTraktMatches, json);
  // ── Guía EPG (ver lib/services/epg/epg_settings.dart) ──────────────────────

  /// Fuentes de guía (JSON: lista de `EpgSourceConfig`).
  static const String _keyEpgSources = 'epg_sources';

  /// Asignaciones a mano (JSON: lista → clave de canal → id de la guía).
  static const String _keyEpgOverrides = 'epg_overrides';
  static const String _keyEpgRetentionDays = 'epg_retention_days';
  static const String _keyEpgFutureDays = 'epg_future_days';
  static const String _keyEpgAutoRefreshHours = 'epg_auto_refresh_h';

  /// En el teléfono, la guía como lista «ahora y después» y no como rejilla.
  static const String _keyEpgPhoneList = 'epg_phone_list';

  /// Vídeo del canal enfocado en la cabecera de la guía (TV). Nace APAGADO: abre
  /// otro descodificador y falta validarlo en la TV real.
  static const String _keyEpgPreview = 'epg_preview';

  /// Actualizar la guía sola también con datos móviles.
  static const String _keyEpgMobileData = 'epg_mobile_data';

  static Future<String> getEpgSourcesJson() async =>
      (await SharedPreferences.getInstance()).getString(_keyEpgSources) ?? '';

  static Future<void> setEpgSourcesJson(String value) async =>
      (await SharedPreferences.getInstance()).setString(_keyEpgSources, value);

  static Future<String> getEpgOverridesJson() async =>
      (await SharedPreferences.getInstance()).getString(_keyEpgOverrides) ?? '';

  static Future<void> setEpgOverridesJson(String value) async =>
      (await SharedPreferences.getInstance())
          .setString(_keyEpgOverrides, value);

  /// Días que se conserva lo ya emitido (los canales con archivo, más).
  static Future<int> getEpgRetentionDays() async =>
      (await SharedPreferences.getInstance()).getInt(_keyEpgRetentionDays) ?? 1;

  static Future<void> setEpgRetentionDays(int value) async =>
      (await SharedPreferences.getInstance())
          .setInt(_keyEpgRetentionDays, value.clamp(1, 14));

  static Future<int> getEpgFutureDays() async =>
      (await SharedPreferences.getInstance()).getInt(_keyEpgFutureDays) ?? 7;

  static Future<void> setEpgFutureDays(int value) async =>
      (await SharedPreferences.getInstance())
          .setInt(_keyEpgFutureDays, value.clamp(1, 14));

  /// Horas entre actualizaciones automáticas; 0 = solo a mano.
  static Future<int> getEpgAutoRefreshHours() async =>
      (await SharedPreferences.getInstance()).getInt(_keyEpgAutoRefreshHours) ??
      12;

  static Future<void> setEpgAutoRefreshHours(int value) async =>
      (await SharedPreferences.getInstance())
          .setInt(_keyEpgAutoRefreshHours, value.clamp(0, 168));

  static Future<bool> getEpgPhoneList() async =>
      (await SharedPreferences.getInstance()).getBool(_keyEpgPhoneList) ??
      false;

  static Future<void> setEpgPhoneList(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyEpgPhoneList, value);

  static Future<bool> getEpgMobileData() async =>
      (await SharedPreferences.getInstance()).getBool(_keyEpgMobileData) ??
      false;

  static Future<void> setEpgMobileData(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyEpgMobileData, value);

  static Future<bool> getEpgPreview() async =>
      (await SharedPreferences.getInstance()).getBool(_keyEpgPreview) ?? false;

  // Cómo llega el vídeo a la pantalla en TV: 'auto' | 'plano' | 'textura' (ver
  // VideoSurfaceMode). `VideoPlaneHost.activoPara` lee esta misma clave desde
  // Kotlin antes de que arranque Dart. La copia la guarda por modelo: en otro
  // aparato queda inactiva.
  static Future<String> getVideoSurface() async =>
      (await SharedPreferences.getInstance()).getString(_keyVideoSurface) ??
      'auto';

  static Future<void> setVideoSurface(String value) async =>
      (await SharedPreferences.getInstance())
          .setString(_keyVideoSurface, value);
  static Future<void> setEpgPreview(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyEpgPreview, value);
}
