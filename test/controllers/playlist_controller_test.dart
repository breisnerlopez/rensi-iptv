import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_database.dart';

void main() {
  group('PlaylistController error keys', () {
    test('validatePlaylistData reports playlist_name_min_2 for empty name',
        () {
      final controller = PlaylistController();
      final ok = controller.validatePlaylistData(
        name: 'x',
        type: PlaylistType.m3u,
      );
      expect(ok, isFalse);
      expect(controller.errorKey, 'playlist_name_min_2');
    });

    test('validatePlaylistData reports api_url_required for missing xtream url',
        () {
      final controller = PlaylistController();
      final ok = controller.validatePlaylistData(
        name: 'name',
        type: PlaylistType.xtream,
        url: '',
        username: 'u',
        password: 'p',
      );
      expect(ok, isFalse);
      expect(controller.errorKey, 'api_url_required');
    });

    test('validatePlaylistData reports username_required when blank', () {
      final controller = PlaylistController();
      final ok = controller.validatePlaylistData(
        name: 'name',
        type: PlaylistType.xtream,
        url: 'https://x.com',
        username: '',
        password: 'p',
      );
      expect(ok, isFalse);
      expect(controller.errorKey, 'username_required');
    });

    test('validatePlaylistData reports password_required when blank', () {
      final controller = PlaylistController();
      final ok = controller.validatePlaylistData(
        name: 'name',
        type: PlaylistType.xtream,
        url: 'https://x.com',
        username: 'u',
        password: '',
      );
      expect(ok, isFalse);
      expect(controller.errorKey, 'password_required');
    });

    test('validatePlaylistData reports url_format_validate_error for bad URI',
        () {
      final controller = PlaylistController();
      final ok = controller.validatePlaylistData(
        name: 'name',
        type: PlaylistType.xtream,
        url: 'not-a-url',
        username: 'u',
        password: 'p',
      );
      expect(ok, isFalse);
      expect(controller.errorKey, 'url_format_validate_error');
    });

    test('clearError resets the error pair', () {
      final controller = PlaylistController();
      controller.setError('playlist_load_failed', 'boom');
      expect(controller.errorKey, isNotNull);
      controller.clearError();
      expect(controller.errorKey, isNull);
      expect(controller.errorDetail, isNull);
      expect(controller.error, isNull);
    });

    test('error getter falls back to English text for unknown keys', () {
      final controller = PlaylistController();
      controller.setError('totally_unknown', 'detail');
      expect(controller.error, 'totally_unknown: detail');
    });

    test('error getter renders a known key in English', () {
      final controller = PlaylistController();
      controller.setError('playlist_name_already_exists');
      expect(controller.error, 'A playlist with this name already exists');
    });
  });

  // The playlists screen has a controller of its own, next to the app's.
  group('the name of a playlist another controller', () {
    late AppDatabase database;

    setUp(() async {
      await getIt.reset();
      PlaylistService.invalidateCache();
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      database = createTestDatabase();
      getIt.registerSingleton<AppDatabase>(database);
    });

    tearDown(() async {
      await getIt.reset();
      PlaylistService.invalidateCache();
      await database.close();
    });

    Future<Playlist?> create(PlaylistController c, String name) => c
        .createPlaylist(name: name, type: PlaylistType.m3u, url: 'http://h/l');

    test('deleted can be used again without restarting', () async {
      final app = PlaylistController();
      final first = await create(app, 'Casa');
      expect(first, isNotNull);
      expect(await PlaylistController().deletePlaylist(first!.id), isTrue);
      expect(await create(app, 'casa'), isNotNull, reason: app.error);
    });

    test('created is taken', () async {
      final app = PlaylistController();
      expect(await create(app, 'Casa'), isNotNull);
      final screen = PlaylistController();
      expect(await create(screen, 'CASA'), isNull);
      expect(screen.errorKey, 'playlist_name_already_exists');
    });
  });
}
