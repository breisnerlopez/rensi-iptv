import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Guards the rule "every setting travels in the backup".
///
/// Reads the preference key constants straight from the source of
/// `user_preferences.dart` and fails when one of them is neither in the backup
/// allowlist nor in the explicit device-local list. Adding a setting and
/// forgetting the backup therefore breaks this test instead of silently
/// dropping the user's choice on restore.
void main() {
  final source =
      File('lib/repositories/user_preferences.dart').readAsStringSync();
  final declared = RegExp(
    r"static const String (_key\w+|_\w+Key) =\s*'([^']+)'",
  ).allMatches(source).map((m) => m.group(2)!).toSet();

  test('finds the key constants (the regex still matches the file)', () {
    expect(declared.length, greaterThan(40));
    expect(declared, contains('volume'));
    expect(declared, contains('tv_home_publish_movies'));
  });

  test('every preference key is backed up or explicitly device-local', () {
    final backup = UserPreferences.backupKeys.toSet();
    final local = UserPreferences.deviceLocalKeys.toSet();
    final orphan = declared.difference(backup).difference(local);
    expect(
      orphan,
      isEmpty,
      reason: 'Add these keys to _backupKeys (or to deviceLocalKeys with a '
          'reason): $orphan',
    );
  });

  test('no key is both backed up and device-local', () {
    expect(
      UserPreferences.backupKeys
          .toSet()
          .intersection(UserPreferences.deviceLocalKeys.toSet()),
      isEmpty,
    );
  });

  group('round trip of the settings that used to be left out', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('export → wipe → import restores them', () async {
      await UserPreferences.setPlaybackSpeed(1.5);
      await UserPreferences.setDvrExperimental(true);
      await UserPreferences.setVideoFit('cover');
      await UserPreferences.setXmltvUrl('https://example.org/guide.xml');
      await UserPreferences.setAmoled(true);
      await UserPreferences.setAccentId('ocean');
      await UserPreferences.setLockedCategories(['12', '34']);
      await RecentSearchesService.record('dune');
      await UserPreferences.setTvHomePublishMovies(false);
      await UserPreferences.setTvHomePublishSeries(true);
      await UserPreferences.setTvHomePublishLive(false);
      await UserPreferences.setTvHomeWatchNext(false);

      final exported = await UserPreferences.exportSettings();

      SharedPreferences.setMockInitialValues({});
      expect(await UserPreferences.getPlaybackSpeed(), 1.0);
      expect(await UserPreferences.getTvHomePublishMovies(), isTrue);

      await UserPreferences.importSettings(
        Map<String, dynamic>.from(exported),
      );

      expect(await UserPreferences.getPlaybackSpeed(), 1.5);
      expect(await UserPreferences.getDvrExperimental(), isTrue);
      expect(await UserPreferences.getVideoFit(), 'cover');
      expect(
        await UserPreferences.getXmltvUrl(),
        'https://example.org/guide.xml',
      );
      expect(await UserPreferences.getAmoled(), isTrue);
      expect(await UserPreferences.getAccentId(), 'ocean');
      expect(await UserPreferences.getLockedCategories(), ['12', '34']);
      expect(await RecentSearchesService.getAll(), ['dune']);
      expect(await UserPreferences.getTvHomePublishMovies(), isFalse);
      expect(await UserPreferences.getTvHomePublishSeries(), isTrue);
      expect(await UserPreferences.getTvHomePublishLive(), isFalse);
      expect(await UserPreferences.getTvHomeWatchNext(), isFalse);
    });

    test('device-local keys never leave the device', () async {
      await UserPreferences.getCastDeviceId(); // generates and stores one
      await UserPreferences.setVideoDecoder('hw_direct');
      final exported = await UserPreferences.exportSettings();
      for (final key in UserPreferences.deviceLocalKeys) {
        expect(exported.containsKey(key), isFalse, reason: key);
      }
    });

    test('import rejects unsafe or out-of-range values', () async {
      await UserPreferences.importSettings({
        'playback_speed': 99,
        'video_fit': 'stretch-everything',
        'xmltv_url': 'file:///data/data/secret',
      });
      expect(await UserPreferences.getPlaybackSpeed(), 4.0);
      expect(await UserPreferences.getVideoFit(), 'contain');
      expect(await UserPreferences.getXmltvUrl(), '');
    });

    test('import skips values of the wrong type instead of storing them',
        () async {
      await UserPreferences.setLockedCategories(['12']);
      await UserPreferences.setHiddenCategories(['7']);
      await RecentSearchesService.record('dune');
      // A hand-edited backup: lists where a string belongs and the reverse.
      // Stored as they come, each of these getters would throw from then on.
      await UserPreferences.importSettings({
        'locked_categories': '12,34',
        'hidden_categories': {'7': true},
        'recent.searches': 'dune',
        'tmdb.wishlist': [
          {'id': 1},
        ],
      });
      expect(await UserPreferences.getLockedCategories(), ['12']);
      expect(await UserPreferences.getHiddenCategories(), ['7']);
      expect(await RecentSearchesService.getAll(), ['dune']);
      expect(await TmdbWishlistService.getItems(), isEmpty);

      await UserPreferences.importSettings({
        'locked_categories': ['12', 34],
        'recent.searches': [null],
        'tmdb.wishlist': 'not json',
      });
      expect(await UserPreferences.getLockedCategories(), ['12']);
      expect(await RecentSearchesService.getAll(), ['dune']);
      expect(await TmdbWishlistService.getItems(), isEmpty);

      // Well-typed values still go through.
      await UserPreferences.importSettings({
        'locked_categories': ['56'],
        'recent.searches': ['alien'],
        'tmdb.wishlist': '[]',
      });
      expect(await UserPreferences.getLockedCategories(), ['56']);
      expect(await RecentSearchesService.getAll(), ['alien']);
      expect(await TmdbWishlistService.getItems(), isEmpty);
    });
  });
}
