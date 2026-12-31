import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/parental_categories.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

ContentItem _channel(String category) => ContentItem(
      'c-$category',
      category,
      '',
      ContentType.liveStream,
      m3uItem: M3uItem(
        id: 'c-$category',
        playlistId: 'p',
        url: 'https://example.org/$category',
        contentType: ContentType.liveStream,
        categoryId: category,
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = ParentalService.instance;
  final queue = [
    for (final c in ['libre', 'oculta', 'candado', 'otra']) _channel(c),
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await UserPreferences.setHiddenCategories(['oculta']);
    await UserPreferences.setLockedCategories(['candado']);
  });
  tearDown(service.relock);

  test('lo oculto no sale; lo bloqueado sale y pide el PIN', () async {
    await service.setPin('1234');
    service.relock();
    final access = await ParentalCategories.load();
    expect(access.shownItems(queue).map((i) => i.name),
        ['libre', 'candado', 'otra']);
    expect(
        access.shownCategories([
          for (final i in queue)
            Category(
                categoryId: i.name,
                categoryName: i.name,
                parentId: 0,
                playlistId: 'p',
                type: CategoryType.live),
        ]).map((c) => c.categoryId),
        ['libre', 'candado', 'otra']);
    expect(access.asks('candado'), isTrue);
    expect(access.asks('libre'), isFalse);
    expect(access.asks(null), isFalse);
  });

  test('el zapping salta lo oculto y lo bloqueado, en los dos sentidos',
      () async {
    await service.setPin('1234');
    service.relock();
    final access = await ParentalCategories.load();
    expect(access.nextPlayable(queue, 0, 1), 3);
    expect(access.nextPlayable(queue, 3, -1), 0);
    expect(access.nextPlayable(queue, 3, 1), 0);
    expect(access.nextPlayable([queue[0], queue[2]], 0, 1), isNull);

    // Dado el PIN, lo bloqueado entra; lo oculto sigue fuera.
    expect(await service.verifyPin('1234'), isTrue);
    expect(access.nextPlayable(queue, 0, 1), 2);
  });

  test('sin PIN el candado no cierra nada', () async {
    final access = await ParentalCategories.load();
    expect(access.asks('candado'), isFalse);
    expect(access.nextPlayable(queue, 0, 1), 2);
  });
}
