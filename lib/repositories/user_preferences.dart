import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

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
  // Video decoder mode: 'auto' (default, GPU + auto-safe HW), 'hw_direct'
  // (zero-copy mediacodec_embed — smoother on weak TV boxes but can green/black
  // screen on some decoders), or 'software'.
  static const String _keyVideoDecoder = 'video_decoder_mode';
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

  /// Keys deliberately kept OUT of the backup because they describe THIS
  /// device/install, not the user's choices: restoring them on another device
  /// would be wrong or harmful. `test/repositories/backup_coverage_test.dart`
  /// fails if a key constant in this file is in neither this list nor
  /// [_backupKeys], so a new setting can't silently skip the backup.
  ///
  /// New keys are better declared in `lib/repositories/prefs/<flow>_prefs.dart`;
  /// both ways feed [PrefsRegistry], and its declaration wins when a key is in
  /// both (that is how [_keyVideoDecoder] travels, tagged with the device
  /// model, while staying out of [exportSettings]).
  static const List<String> deviceLocalKeys = [
    // Cast pairing identity of this device; cloning it would make two devices
    // impersonate each other on the LAN.
    _keyCastDeviceId,
    // Hardware-specific: the right decoder on a phone can green-screen a TV box.
    _keyVideoDecoder,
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
    // Dónde se quedó el foco en cada categoría: posición, no preferencia.
    _keyCatalogFocus,
  ];

  /// Every key declared here that a backup carries (read-only view).
  static List<String> get backupKeys => List.unmodifiable(_backupKeys);

  static const List<String> _backupKeys = [
    _keyLastPlaylist,
    _keyVolume,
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
    _keyTvHomeMovies,
    _keyTvHomeSeries,
    _keyTvHomeLive,
    _keyTvHomeWatchNext,
    _keyTvTextScale,
    _keyTvReduceMotion,
    _keyUpdateCheck,
    _keyUpdateChannel,
    _keyUpdateSkippedTag,
    _keyShowRemoteHints,
    _keyRemoteHintCounts,
    _keySetupCardDismissed,
    _keyTraktEnabled,
    _keyTraktSyncScrobble,
    _keyTraktSyncHistory,
    _keyTraktSyncProgress,
    _keyTraktSyncWatchlist,
    _keyTraktClientIdCustom,
    _keyTraktMatches,
    _keyCatalogMovies,
    _keyCatalogSeries,
    _keyTvTextScale,
    _keyTvReduceMotion,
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

  static Future<void> setAudioTrack(String language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAudioTrack, language);
  }

  static Future<String> getAudioTrack() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyAudioTrack) ?? 'auto';
  }

  static Future<void> setSubtitleTrack(String language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySubtitleTrack, language);
  }

  static Future<String> getSubtitleTrack() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keySubtitleTrack) ?? 'auto';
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

  /// 'auto' (default) | 'hw_direct' | 'software'.
  static Future<String> getVideoDecoder() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyVideoDecoder) ?? 'auto';
  }

  static Future<void> setVideoDecoder(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyVideoDecoder, value);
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
  // ── Trakt (ver lib/services/trakt/) ────────────────────────────────────────
  static const String _keyTraktEnabled = 'trakt_enabled';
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
}
