import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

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

  /// Keys deliberately kept OUT of the backup because they describe THIS
  /// device/install, not the user's choices: restoring them on another device
  /// would be wrong or harmful. `test/repositories/backup_coverage_test.dart`
  /// fails if a key constant in this file is in neither this list nor
  /// [_backupKeys], so a new setting can't silently skip the backup.
  @visibleForTesting
  static const List<String> deviceLocalKeys = [
    // Cast pairing identity of this device; cloning it would make two devices
    // impersonate each other on the LAN.
    _keyCastDeviceId,
    // Hardware-specific: the right decoder on a phone can green-screen a TV box.
    _keyVideoDecoder,
    // One-shot onboarding/hint counters: per-install UX state.
    _keyOkHintCount,
    _keyTmdbOnboardingSeen,
  ];

  /// Every key a backup carries (read-only view of the allowlist, for tests).
  @visibleForTesting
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
    _keyVideoSurface,
    _keyPlayerMenuDuration,
    _keyAutoplayNext,
    _keyNextEpisodeCard,
    _keyStillThere,
    _keyZapInvert,
    _keySkipIntroBySeries,
    _keyPlayerExitConfirm,
    _keyLongPress,
    _keySeekStep,
    _keySeekStepLong,
    _keyTvTextScale,
    _keyTvReduceMotion,
  ];

  static Future<Map<String, Object>> exportSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final values = <String, Object>{};
    for (final key in _backupKeys) {
      final value = prefs.get(key);
      if (value is Object) {
        values[key] = value;
      }
    }
    return values;
  }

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
    _keyNextEpisodeCard: (v) => v is num ? v.toInt().clamp(0, 120) : null,
    _keyLongPress: (v) => v is num ? v.toInt().clamp(300, 600) : null,
    _keySeekStep: (v) => v is num ? v.toInt().clamp(5, 60) : null,
    _keySeekStepLong: (v) => v is num ? v.toInt().clamp(5, 300) : null,
    _keySkipIntroBySeries: (v) {
      if (v is! String) return null;
      try {
        return jsonDecode(v) is Map ? v : null;
      } catch (_) {
        return null;
      }
    },
    _keyTmdbWishlist: (v) {
      if (v is! String) return null;
      try {
        return jsonDecode(v) is List ? v : null;
      } catch (_) {
        return null;
      }
    },
  };

  static Object? _stringListOrNull(Object? v) =>
      v is List && v.every((item) => item is String) ? v : null;

  static Future<void> importSettings(Map<String, dynamic> values) async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in _backupKeys) {
      if (!values.containsKey(key)) continue;
      var value = values[key];

      final validator = _importValidators[key];
      if (validator != null) {
        value = validator(value);
        if (value == null) continue;
      }

      if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is int) {
        await prefs.setInt(key, value);
      } else if (value is double) {
        await prefs.setDouble(key, value);
      } else if (value is num) {
        await prefs.setDouble(key, value.toDouble());
      } else if (value is String) {
        await prefs.setString(key, value);
      } else if (value is List) {
        await prefs.setStringList(key, value.map((item) => '$item').toList());
      }
    }
  }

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

  // Cómo llega el vídeo a la pantalla en TV: 'auto' | 'plano' | 'textura' (ver
  // VideoSurfaceMode). `VideoPlaneHost.activoPara` lee esta misma clave desde
  // Kotlin antes de que arranque Dart. Viaja en la copia: en un aparato que no
  // sea TV no tiene efecto.
  static Future<String> getVideoSurface() async =>
      (await SharedPreferences.getInstance()).getString(_keyVideoSurface) ??
      'auto';

  static Future<void> setVideoSurface(String value) async =>
      (await SharedPreferences.getInstance())
          .setString(_keyVideoSurface, value);
  // ── Controles del reproductor en TV (lib/widgets/player/controls) ──────────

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
}
