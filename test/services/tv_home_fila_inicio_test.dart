// La fila única de Rensi en el Inicio de Google TV: en qué orden sale, qué
// canales de directo lleva (últimos vistos y favoritos) y qué no sale nunca
// (oculto, con candado, de adultos, visto en incógnito, con la app tras el PIN).
// Ver docs/FILA-INICIO-TV.md.
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

const _pl = 'pl-1';
const _googleTv = 'com.google.android.apps.tv.launcherx';

Playlist _playlist([PlaylistType type = PlaylistType.xtream]) => Playlist(
      id: _pl,
      name: 'Prueba',
      type: type,
      createdAt: DateTime.utc(2026),
    );

VodStream _vod(String id, {String cat = '1', int day = 1}) => VodStream(
      streamId: id,
      name: 'Peli $id',
      streamIcon: 'https://img.example/$id.jpg',
      categoryId: cat,
      rating: '7',
      rating5based: 3.5,
      containerExtension: 'mkv',
      playlistId: _pl,
      createdAt: DateTime.utc(2026, 1, day),
    );

SeriesStream _series(String id, {String cat = '1'}) => SeriesStream(
      playlistId: _pl,
      seriesId: id,
      name: 'Serie $id',
      cover: 'https://img.example/s$id.jpg',
      categoryId: cat,
    );

LiveStream _live(String id, {String cat = '1', String? name}) => LiveStream(
      streamId: id,
      name: name ?? 'Canal $id',
      streamIcon: 'https://img.example/c$id.png',
      categoryId: cat,
      epgChannelId: 'epg$id',
      playlistId: _pl,
    );

ContentItem _channel(String id) => ContentItem(
      id,
      'Canal $id',
      '',
      ContentType.liveStream,
      liveStream: _live(id),
    );

WatchHistory _wh(String stream, {int minute = 0}) => WatchHistory(
      playlistId: _pl,
      contentType: ContentType.vod,
      streamId: stream,
      watchDuration: const Duration(minutes: 10),
      totalDuration: const Duration(minutes: 100),
      lastWatched: DateTime.utc(2026, 3, 4, 5, minute),
      imagePath: 'https://img.example/$stream.jpg',
      title: 'Peli $stream',
    );

List<Map<String, Object?>> _cards(String type, int n) => [
      for (var i = 0; i < n; i++) {'id': '$type:$i'},
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('orden de la fila única (TvHomePayloads.combined)', () {
    List<Object?> mix({
      int resume = 0,
      int live = 0,
      int movies = 0,
      int series = 0,
    }) =>
        [
          for (final c in TvHomePayloads.combined(
            resume: [
              for (var i = 0; i < resume; i++)
                {'id': 'wn:$i', 'about': 'movie:$i'},
            ],
            live: _cards('live', live),
            movies: _cards('movie', movies),
            series: _cards('series', series),
          ))
            c['id'],
        ];

    test('seguir viendo, directo, películas y series, en ese orden', () {
      expect(mix(resume: 2, live: 2, movies: 3, series: 2), [
        'wn:0', 'wn:1', //
        'live:0', 'live:1',
        // Las dos primeras películas ya están arriba, a medias.
        'movie:2',
        'series:0', 'series:1',
      ]);
    });

    test('topes por tipo cuando todo sobra: 6 + 6 + 4 + 4 = 20', () {
      final full = mix(resume: 30, live: 30, movies: 30, series: 30);
      expect(full, hasLength(TvHomePayloads.maxCards));
      String kind(Object? id) => '$id'.split(':').first;
      expect([for (final id in full) kind(id)], [
        for (var i = 0; i < TvHomePayloads.maxResume; i++) 'wn',
        for (var i = 0; i < TvHomePayloads.maxLiveInMix; i++) 'live',
        for (var i = 0; i < 4; i++) 'movie',
        for (var i = 0; i < 4; i++) 'series',
      ]);
      expect(TvHomePayloads.maxResume, 6);
      expect(TvHomePayloads.maxLiveInMix, 6);
    });

    test('lo que un tipo no llena lo ocupan los demás, sin pasar de 20', () {
      // Sin películas ni series el directo llena la fila.
      expect(mix(live: 30), hasLength(TvHomePayloads.maxCards));
      // Pocas series: las películas se quedan con sus huecos.
      final fewSeries = mix(live: 30, movies: 30, series: 1);
      expect(fewSeries, hasLength(TvHomePayloads.maxCards));
      expect(fewSeries.where((id) => '$id'.startsWith('movie:')), hasLength(13));
      expect(fewSeries.last, 'series:0');
      // Pocas películas: lo mismo al revés.
      final fewMovies = mix(live: 30, movies: 1, series: 30);
      expect(fewMovies.where((id) => '$id'.startsWith('series:')), hasLength(13));
      expect(mix(resume: 30), hasLength(TvHomePayloads.maxResume));
    });

    test('cero directo y cero historial no dejan huecos ni fallan', () {
      expect(mix(movies: 2, series: 2),
          ['movie:0', 'movie:1', 'series:0', 'series:1']);
      expect(mix(live: 2), ['live:0', 'live:1']);
      expect(mix(resume: 1), ['wn:0']);
      expect(mix(), isEmpty);
    });

    test('nada sale dos veces', () {
      final row = TvHomePayloads.combined(
        resume: [
          {'id': 'wn:a', 'about': 'movie:a'},
          {'id': 'wn:a', 'about': 'movie:a'},
          {'id': 'wn:s', 'about': 'series:s'},
        ],
        live: [
          {'id': 'live:1'},
          {'id': 'live:1'},
          {'id': 'live:2'},
        ],
        movies: [
          {'id': 'movie:a'},
          {'id': 'movie:b'},
          {'id': 'movie:b'},
        ],
        series: [
          {'id': 'series:s'},
          {'id': 'series:t'},
        ],
      );
      expect([for (final c in row) c['id']],
          ['wn:a', 'wn:s', 'live:1', 'live:2', 'movie:b', 'series:t']);
    });
  });

  group('directo: últimos vistos y favoritos (TvHomePayloads.liveFirst)', () {
    List<Map<String, Object?>> ch(List<String> ids) => [
          for (final id in ids) {'id': 'live:$id'},
        ];
    List<Object?> order({
      List<String> recents = const [],
      List<String> favourites = const [],
      List<String> provider = const [],
      int limit = TvHomePayloads.maxCards,
    }) =>
        [
          for (final c in TvHomePayloads.liveFirst(
            recents: ch(recents),
            favourites: ch(favourites),
            provider: ch(provider),
            limit: limit,
          ))
            c['id'],
        ];

    test('los tres últimos, después los favoritos, después el resto', () {
      expect(
        order(
          recents: ['r1', 'r2', 'r3', 'r4', 'r5'],
          favourites: ['f1', 'f2'],
          provider: ['p1', 'p2'],
        ),
        ['live:r1', 'live:r2', 'live:r3', 'live:f1', 'live:f2', 'live:r4',
          'live:r5'],
      );
    });

    test('un favorito que además es reciente sale una sola vez', () {
      expect(
        order(
          recents: ['a', 'b', 'c', 'd'],
          // «b» ya está arriba; «d» es reciente pero no de los tres primeros.
          favourites: ['b', 'x', 'd'],
        ),
        ['live:a', 'live:b', 'live:c', 'live:x', 'live:d'],
      );
    });

    test('solo recientes, o solo favoritos', () {
      expect(order(recents: ['a', 'b']), ['live:a', 'live:b']);
      expect(order(favourites: ['x', 'y']), ['live:x', 'live:y']);
    });

    test('sin ninguno de los dos, los primeros de la lista; con alguno, no',
        () {
      expect(order(provider: ['p1', 'p2']), ['live:p1', 'live:p2']);
      expect(order(favourites: ['x'], provider: ['p1', 'p2']), ['live:x']);
      expect(order(), isEmpty);
    });

    test('tope', () {
      final many = [for (var i = 0; i < 40; i++) 'c$i'];
      expect(order(recents: many, favourites: many), hasLength(20));
      expect(order(favourites: many, limit: 6), hasLength(6));
      expect(order(provider: many, limit: 6), hasLength(6));
    });
  });

  group('lo que se publica (TvHomeService.sync)', () {
    late AppDatabase db;
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var launcher = _googleTv;
    var favouriteAge = 0;

    Future<Object?> answer(MethodCall call) async {
      calls.add(call);
      switch (call.method) {
        case 'syncChannel':
          return ((call.arguments as Map)['programs'] as List).length;
        case 'syncWatchNext':
          return ((call.arguments as Map)['items'] as List).length;
        case 'launcher':
          return launcher;
        case 'removeChannel' || 'clearChannel' || 'withdraw':
          return true;
      }
      return null;
    }

    Iterable<String> writes() => calls.map((c) => c.method).where(const {
          'syncChannel',
          'removeChannel',
          'clearChannel',
          'syncWatchNext',
        }.contains);

    /// Ids de la última fila enviada con esa clave.
    List<String> row([String key = 'rensi.home']) => [
          for (final p in (calls
                  .lastWhere((c) =>
                      c.method == 'syncChannel' &&
                      (c.arguments as Map)['key'] == key)
                  .arguments as Map)['programs'] as List)
            (p as Map)['id'] as String,
        ];

    Future<List<String>> published([String key = 'rensi.home']) async {
      calls.clear();
      await TvHomeService.instance.sync();
      return row(key);
    }

    /// Los más nuevos van antes, como en «Mi lista».
    Future<void> favourite(String id, {String? m3uItemId}) =>
        db.insertFavorite(Favorite(
          id: 'fav-$id',
          playlistId: _pl,
          contentType: ContentType.liveStream,
          streamId: m3uItemId == null ? id : 'https://tv.example/$id.ts',
          m3uItemId: m3uItemId,
          name: 'Canal $id',
          createdAt: DateTime.utc(2026, 1, 1, 0, 59 - favouriteAge),
          updatedAt: DateTime.utc(2026, 1, 1, 0, 59 - favouriteAge++),
        ));

    /// Visto de verdad: el último que se pasa queda el primero.
    Future<void> watched(List<String> ids) async {
      for (final id in ids.reversed) {
        await LiveRecents.add(_pl, _channel(id));
      }
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await getIt.reset();
      db = createTestDatabase();
      getIt.registerSingleton<AppDatabase>(db);
      calls.clear();
      launcher = _googleTv;
      favouriteAge = 0;
      PlayerState.incognito.value = false;
      messenger.setMockMethodCallHandler(TvHomeService.channel, answer);
      TvHomeService.instance.resetForTest();
      TvHomeService.instance.supportedForTest = true;
      TvHomeService.instance.homeOwnerForTest = Object();
      AppState.currentPlaylist = _playlist();
      // Ningún repositorio: si algo pidiera datos al proveedor, fallaría.
      AppState.xtreamCodeRepository = null;
      await db.insertVodStreams([_vod('m1', day: 2), _vod('m2', day: 1)]);
      await db.insertSeriesStreams([_series('s1')]);
      // En el orden del proveedor.
      await db.insertLiveStreams(
          [for (var i = 1; i <= 9; i++) _live('c$i')]);
    });

    tearDown(() async {
      TvHomeService.instance.resetForTest();
      messenger.setMockMethodCallHandler(TvHomeService.channel, null);
      AppState.currentPlaylist = null;
      PlayerState.incognito.value = false;
      PlayerState.isPlayerActive = false;
      PlayerState.currentContent = null;
      await db.close();
      await getIt.reset();
    });

    test('seguir viendo (lo último primero), directo, películas, series',
        () async {
      final history = WatchHistoryService();
      await history.saveWatchHistory(_wh('m2', minute: 1));
      await history.saveWatchHistory(_wh('m1', minute: 9));
      await watched(['c7', 'c3']);
      await favourite('c5');
      expect(await published(), [
        'wn:$_pl:m1',
        'wn:$_pl:m2',
        'live:c7',
        'live:c3',
        'live:c5',
        // Las dos películas ya están arriba.
        'series:s1',
      ]);
      // Watch Next del sistema: los mismos, en el mismo orden.
      final next = calls.singleWhere((c) => c.method == 'syncWatchNext');
      expect(
        [for (final i in (next.arguments as Map)['items'] as List) i['id']],
        ['wn:$_pl:m1', 'wn:$_pl:m2'],
      );
    });

    test('directo: favoritos y últimos con solapamiento, sin el orden del '
        'proveedor', () async {
      await watched(['c9', 'c8', 'c7', 'c6']);
      await favourite('c8'); // también reciente
      await favourite('c2');
      await favourite('c6'); // reciente, pero el cuarto
      expect(await published(), [
        'live:c9', 'live:c8', 'live:c7', // los tres últimos
        'live:c2', 'live:c6', // favoritos que faltaban, en su orden
        'movie:m1', 'movie:m2', 'series:s1',
      ]);
    });

    test('tope de directo en la fila única', () async {
      await db.insertVodStreams([for (var i = 0; i < 30; i++) _vod('x$i')]);
      await db.insertSeriesStreams(
          [for (var i = 0; i < 30; i++) _series('x$i')]);
      await db.insertLiveStreams([for (var i = 0; i < 30; i++) _live('n$i')]);
      await watched([for (var i = 0; i < 30; i++) 'n$i']);
      final ids = await published();
      expect(ids, hasLength(TvHomePayloads.maxCards));
      expect(ids.take(TvHomePayloads.maxLiveInMix),
          [for (var i = 0; i < 6; i++) 'live:n$i']);
      expect(ids.where((id) => id.startsWith('live:')),
          hasLength(TvHomePayloads.maxLiveInMix));
      expect(ids.toSet(), hasLength(ids.length), reason: 'sin duplicados');
    });

    test('cero directo visto ni favorito: los primeros de la lista', () async {
      expect((await published()).take(TvHomePayloads.maxLiveInMix),
          [for (var i = 1; i <= 6; i++) 'live:c$i']);
    });

    test('cero historial: la fila empieza por el directo', () async {
      await watched(['c4']);
      expect(await published(),
          ['live:c4', 'movie:m1', 'movie:m2', 'series:s1']);
    });

    test('con el interruptor de TV en vivo apagado no sale ningún canal',
        () async {
      await watched(['c4']);
      await favourite('c5');
      await UserPreferences.setTvHomePublishLive(false);
      expect(await published(), ['movie:m1', 'movie:m2', 'series:s1']);
    });

    test('un canal que ya no está en la lista se limpia solo', () async {
      await watched(['c4', 'ya-no-existe']);
      await favourite('tampoco');
      expect((await published()).where((id) => id.startsWith('live:')),
          ['live:c4']);
      // Y al quitarlo de recientes deja la fila en la siguiente publicación.
      await LiveRecents.remove(_pl, 'c4');
      await favourite('c5');
      expect((await published()).where((id) => id.startsWith('live:')),
          ['live:c5']);
    });

    group('privacidad', () {
      Future<Iterable<String>> liveShown() async =>
          (await published()).where((id) => id.startsWith('live:'));

      test('un canal oculto no sale, aunque sea reciente y favorito',
          () async {
        await watched(['c4', 'c3']);
        await favourite('c4');
        await LiveRules.setHidden(_pl, ['c4'], true);
        expect(await liveShown(), ['live:c3']);
      });

      test('un canal con candado no sale, con la sesión desbloqueada o no',
          () async {
        await watched(['c4', 'c3']);
        await favourite('c4');
        await LiveRules.setLocked(_pl, ['c4'], true);
        expect(await liveShown(), ['live:c3']);
        await ParentalService.instance.setPin('1234');
        expect(await ParentalService.instance.verifyPin('1234'), isTrue);
        expect(ParentalService.instance.isUnlocked, isTrue);
        expect(await liveShown(), ['live:c3']);
        ParentalService.instance.relock();
      });

      test('ni los de una categoría oculta o con PIN', () async {
        await db.insertLiveStreams([_live('h1', cat: 'H'), _live('k1', cat: 'K')]);
        await watched(['h1', 'k1', 'c3']);
        await favourite('h1');
        await favourite('k1');
        await UserPreferences.setHiddenCategories(['H']);
        await UserPreferences.setLockedCategories(['K']);
        expect(await liveShown(), ['live:c3']);
      });

      test('ni los de adultos, por su categoría o por su nombre', () async {
        await db.insertCategories([
          Category(
            categoryId: 'A',
            categoryName: 'Adultos',
            parentId: 0,
            playlistId: _pl,
            type: CategoryType.live,
          ),
        ]);
        await db.insertLiveStreams([
          _live('a1', cat: 'A'),
          _live('a2', name: 'Canal XXX'),
        ]);
        await watched(['a1', 'a2', 'c3']);
        await favourite('a1');
        await favourite('a2');
        expect(await liveShown(), ['live:c3']);
      });

      test('si lo único visto es privado, lo que sale en su lugar tampoco lo '
          'enseña', () async {
        await watched(['c4']);
        await LiveRules.setHidden(_pl, ['c4'], true);
        // Sin recientes ni favoritos publicables vuelve a valer la lista, que
        // tampoco enseña el oculto.
        final shown = await liveShown();
        expect(shown, isNot(contains('live:c4')));
        expect(shown.first, 'live:c1');
      });

      test('lo visto en incógnito no llega a la fila', () async {
        await watched(['c3']);
        PlayerState.incognito.value = true;
        await LiveRecents.add(_pl, _channel('c8'));
        PlayerState.incognito.value = false;
        expect(await LiveRecents.read(_pl), ['c3']);
        expect(await liveShown(), ['live:c3']);
      });

      group('con la app entera tras el PIN', () {
        setUp(() async {
          await WatchHistoryService().saveWatchHistory(_wh('m1'));
          await watched(['c4']);
          await favourite('c5');
        });

        test('no sale nada: ni fila ni Watch Next, y se olvida lo anterior',
            () async {
          await ParentalService.instance.setPin('1234');
          await parentalScopePref.write([ParentalScope.app.name]);
          expect(await TvHomeService.homeScreenLocked(), isTrue);
          calls.clear();
          final result = await TvHomeService.instance.sync();
          expect(writes(), ['syncWatchNext', 'clearChannel']);
          final next =
              calls.singleWhere((c) => c.method == 'syncWatchNext').arguments
                  as Map;
          expect(next['items'], isEmpty);
          expect(next['purge'], isTrue);
          expect(result['rensi.home'], isNull);
          // Ni un título ni una carátula en nada de lo enviado.
          expect('${[for (final c in calls) c.arguments]}',
              isNot(anyOf(contains('Peli'), contains('Canal'))));
          // Con la sesión desbloqueada sigue sin salir: el Inicio lo ve la casa.
          expect(await ParentalService.instance.verifyPin('1234'), isTrue);
          calls.clear();
          await TvHomeService.instance.sync();
          expect(writes(), ['syncWatchNext', 'clearChannel']);
          ParentalService.instance.relock();
        });

        test('con una fila por tipo se vacían, no se borran', () async {
          launcher = 'com.google.android.tvlauncher';
          await ParentalService.instance.setPin('1234');
          await parentalScopePref.write([ParentalScope.app.name]);
          calls.clear();
          await TvHomeService.instance.sync();
          expect(writes().toSet(), {'syncWatchNext', 'clearChannel'});
        });

        test('al quitar la protección vuelve, y sin PIN no protege', () async {
          await parentalScopePref.write([ParentalScope.app.name]);
          // Un alcance sin PIN (lo trajo una copia) no protege nada.
          expect(await TvHomeService.homeScreenLocked(), isFalse);
          await ParentalService.instance.setPin('1234');
          expect(await TvHomeService.homeScreenLocked(), isTrue);
          await parentalScopePref.write(const []);
          expect(await TvHomeService.homeScreenLocked(), isFalse);
          calls.clear();
          await TvHomeService.instance.privacyChanged();
          expect(row().take(3), ['wn:$_pl:m1', 'live:c4', 'live:c5']);
        });

        test('activarla retira lo publicado sin esperar', () async {
          await TvHomeService.instance.sync();
          expect(row(), isNotEmpty);
          await ParentalService.instance.setPin('1234');
          await parentalScopePref.write([ParentalScope.app.name]);
          calls.clear();
          await TvHomeService.instance.privacyChanged();
          expect(writes(), ['syncWatchNext', 'clearChannel']);
          // Antes, en el registro nativo: es lo que se repone sin Flutter.
          expect(calls.first.method, 'withdraw');
          expect(calls.first.arguments, {'everything': true});
        });

        test('sin Inicio en pantalla se retira igual, y el lado nativo lo sabe',
            () async {
          TvHomeService.instance.homeOwnerForTest = null;
          await ParentalService.instance.setPin('1234');
          await parentalScopePref.write([ParentalScope.app.name]);
          calls.clear();
          await TvHomeService.instance.privacyChanged();
          expect([for (final c in calls) c.method], ['withdraw']);
          expect(calls.single.arguments, {'everything': true});
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getBool('tv_home_app_locked'), isTrue);

          // Al quitarla, el registro se vuelve a abrir antes de publicar.
          await parentalScopePref.write(const []);
          TvHomeService.instance.homeOwnerForTest = Object();
          calls.clear();
          await TvHomeService.instance.privacyChanged();
          expect(prefs.getBool('tv_home_app_locked'), isFalse);
          final sent = [for (final c in calls) c.method];
          expect(sent.indexOf('playlistOpened'), greaterThanOrEqualTo(0));
          expect(sent.indexOf('playlistOpened'),
              lessThan(sent.indexOf('syncChannel')));
        });
      });

      group('incógnito encendido a mitad', () {
        Future<void> wait([int ms = 400]) =>
            Future<void>.delayed(Duration(milliseconds: ms));
        WatchHistory later(String id) => WatchHistory(
              playlistId: _pl,
              contentType: ContentType.vod,
              streamId: id,
              watchDuration: const Duration(minutes: 20),
              totalDuration: const Duration(minutes: 100),
              lastWatched: DateTime.now().add(const Duration(minutes: 1)),
              title: 'Peli $id',
            );
        List<Object?> watchNext() => [
              for (final i in (calls
                      .lastWhere((c) => c.method == 'syncWatchNext')
                      .arguments as Map)['items'] as List)
                (i as Map)['id'],
            ];

        /// El reproductor abierto con [item] y una publicación reciente: lo
        /// siguiente que se «vea» esperaría minutos.
        Future<void> playing(ContentItem item) async {
          await TvHomeService.instance.start();
          PlayerState.isPlayerActive = true;
          PlayerState.currentContent = item;
          EventBus().emit('history_changed', null);
          await wait(2500);
        }

        test('un canal que ya llevaba más de 10 s: sale del Inicio enseguida',
            () async {
          await watched(['c3']);
          await playing(_channel('c4'));
          await watched(['c4']); // vencieron los 10 s
          await TvHomeService.instance.sync();
          expect(row(), contains('live:c4'));

          calls.clear();
          PlayerState.incognito.value = true; // desde el menú del reproductor
          await wait();
          expect(await LiveRecents.read(_pl), ['c3']);
          expect(row(), contains('live:c3'));
          expect(row(), isNot(contains('live:c4')));
          // Y no vuelve, tampoco al salir del incógnito o del reproductor.
          PlayerState.incognito.value = false;
          PlayerState.isPlayerActive = false;
          expect(await published(), isNot(contains('live:c4')));
        });

        test('con todas las fuentes, el canal se quita de SU lista', () async {
          const other = 'pl-otra';
          final item = ContentItem('c4', 'Canal c4', '', ContentType.liveStream,
              liveStream: LiveStream(
                streamId: 'c4',
                name: 'Canal c4',
                streamIcon: '',
                categoryId: '1',
                epgChannelId: '',
                playlistId: other,
              ));
          await LiveRecents.add(other, item);
          await playing(item);
          PlayerState.incognito.value = true;
          await wait();
          expect(await LiveRecents.readAll(), isEmpty);
        });

        test('sin Inicio en pantalla el reflejo para el lado nativo se pone '
            'al día igual', () async {
          await ParentalService.instance.setPin('1234');
          await parentalScopePref.write([ParentalScope.app.name]);
          TvHomeService.instance.homeOwnerForTest = null;
          await TvHomeService.instance.sync();
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getBool('tv_home_app_locked'), isTrue);
        });

        test('un canal con menos de 10 s: no llega a apuntarse', () async {
          await watched(['c3']);
          await playing(_channel('c5'));
          PlayerState.incognito.value = true;
          await wait();
          // Vencen los 10 s con el incógnito puesto.
          await LiveRecents.add(_pl, _channel('c5'));
          expect(await LiveRecents.read(_pl), ['c3']);
          PlayerState.incognito.value = false;
          PlayerState.isPlayerActive = false;
          expect(await published(), isNot(contains('live:c5')));
        });

        test('una película con avance ya guardado: sale de la fila y de Watch '
            'Next, y el historial local se queda', () async {
          final history = WatchHistoryService();
          await history.saveWatchHistory(_wh('m1', minute: 1));
          await history.saveWatchHistory(_wh('m2', minute: 2));
          await playing(ContentItem('m1', 'Peli m1', '', ContentType.vod));
          await TvHomeService.instance.sync();
          expect(row(), contains('wn:$_pl:m1'));

          calls.clear();
          PlayerState.incognito.value = true;
          await wait();
          final withdrawn = calls.firstWhere((c) => c.method == 'withdraw');
          expect((withdrawn.arguments as Map)['resume'],
              contains('wn:$_pl:m1'));
          expect(row(), contains('wn:$_pl:m2'));
          expect(row(), isNot(contains('wn:$_pl:m1')));
          expect(watchNext(), ['wn:$_pl:m2']);
          expect(await history.getContinueWatching(_pl), hasLength(2));

          // Quitar el incógnito sin cerrar no la devuelve, aunque se guarde más.
          PlayerState.incognito.value = false;
          await history.saveWatchHistory(later('m1'));
          EventBus().emit('history_changed', null); // lo guarda el reproductor
          await wait();
          expect(await published(), isNot(contains('wn:$_pl:m1')));
          // Cerrado el reproductor, lo visto ya sin incógnito sí cuenta.
          PlayerState.isPlayerActive = false;
          expect(await published(), contains('wn:$_pl:m1'));
        });

        test('historial que llega de fuera (Trakt, una copia) no la devuelve',
            () async {
          final history = WatchHistoryService();
          await history.saveWatchHistory(_wh('m1', minute: 1));
          await playing(ContentItem('m1', 'Peli m1', '', ContentType.vod));
          PlayerState.incognito.value = true;
          await wait();
          PlayerState.incognito.value = false;
          PlayerState.isPlayerActive = false;
          // Una fila más nueva, y el aviso de que el historial cambió, sin
          // reproductor: o con otro título en el reproductor.
          await history.saveWatchHistory(later('m1'));
          EventBus().emit('history_changed', null);
          await wait();
          expect(await published(), isNot(contains('wn:$_pl:m1')));
          PlayerState.isPlayerActive = true;
          PlayerState.currentContent =
              ContentItem('m2', 'Peli m2', '', ContentType.vod);
          EventBus().emit('history_changed', null);
          await wait();
          PlayerState.isPlayerActive = false;
          expect(await published(), isNot(contains('wn:$_pl:m1')));
        });

        test('no caduca por desborde: 80 títulos después sigue privada',
            () async {
          await WatchHistoryService().saveWatchHistory(_wh('m1', minute: 1));
          await playing(ContentItem('m1', 'Peli m1', '', ContentType.vod));
          PlayerState.incognito.value = true;
          await wait();
          for (var i = 0; i < 80; i++) {
            PlayerState.currentContent =
                ContentItem('otra$i', 'Otra', '', ContentType.vod);
            await TvHomeService.instance.incognitoStarted();
          }
          PlayerState.incognito.value = false;
          PlayerState.isPlayerActive = false;
          expect(await published(), isNot(contains('wn:$_pl:m1')));
        });

        test('cerrada en incógnito, sigue sin publicarse al volver a abrir '
            'la app', () async {
          await WatchHistoryService().saveWatchHistory(_wh('m1', minute: 1));
          await playing(ContentItem('m1', 'Peli m1', '', ContentType.vod));
          PlayerState.incognito.value = true;
          await wait();
          // El reproductor se cierra y la app se reinicia.
          PlayerState.incognito.value = false;
          PlayerState.isPlayerActive = false;
          PlayerState.currentContent = null;
          TvHomeService.instance.resetForTest();
          TvHomeService.instance.supportedForTest = true;
          TvHomeService.instance.homeOwnerForTest = Object();
          expect(await published(), isNot(contains('wn:$_pl:m1')));
          expect(watchNext(), isEmpty);
        });

        test('una película sin nada guardado todavía: nada que publicar',
            () async {
          await playing(ContentItem('m1', 'Peli m1', '', ContentType.vod));
          PlayerState.incognito.value = true;
          await wait();
          expect(row().where((id) => id.startsWith('wn:')), isEmpty);
          expect(watchNext(), isEmpty);
        });

        test('un episodio: se retira la serie entera de «seguir viendo»',
            () async {
          await WatchHistoryService().saveWatchHistory(WatchHistory(
            playlistId: _pl,
            contentType: ContentType.series,
            streamId: 'e1',
            seriesId: 's1',
            watchDuration: const Duration(minutes: 10),
            totalDuration: const Duration(minutes: 40),
            lastWatched: DateTime.utc(2026, 3, 4),
            title: 'Episodio 1',
          ));
          await playing(ContentItem('e2', 'Episodio 2', '', ContentType.series,
              seriesId: 's1'));
          await TvHomeService.instance.sync();
          expect(row().first, 'wn:$_pl:e1');
          calls.clear();
          PlayerState.incognito.value = true;
          await wait();
          expect(row().where((id) => id.startsWith('wn:')), isEmpty);
          expect(watchNext(), isEmpty);
        });
      });

      test('poner candado u ocultar UN canal lo retira sin esperar al '
          'antirrebote', () async {
        await TvHomeService.instance.start();
        await watched(['c4', 'c3']);
        await TvHomeService.instance.sync();
        calls.clear();
        await LiveRules.setLocked(_pl, ['c4'], true);
        await LiveRules.setHidden(_pl, ['c3'], true);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final withdrawn = [
          for (final c in calls)
            if (c.method == 'withdraw') c.arguments as Map,
        ];
        expect(withdrawn.first, {'channelsOf': _pl, 'channels': ['c4']});
        expect(withdrawn.last['channels'], unorderedEquals(['c3', 'c4']));
        expect(writes(), isEmpty, reason: 'la fila se rehace después');
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(row(), isNot(anyOf(contains('live:c3'), contains('live:c4'))));
      });

      test('un cambio de reglas sin id de lista, o un candado a una categoría '
          'desde En vivo, también retira en el momento', () async {
        await TvHomeService.instance.start();
        await LiveRules.setLocked(_pl, ['c4'], true);
        await UserPreferences.setLockedCategories(['K']);
        await Future<void>.delayed(const Duration(seconds: 3));
        calls.clear();
        EventBus().emit(LiveRules.changedEvent, null);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect([
          for (final c in calls)
            if (c.method == 'withdraw') c.arguments,
        ], [
          {'channelsOf': _pl, 'channels': ['c4']},
          {'categories': ['K']},
        ]);
      });

      test('restaurar una copia sin Inicio en pantalla pone al día el reflejo '
          'del bloqueo', () async {
        await TvHomeService.instance.start();
        TvHomeService.instance.homeOwnerForTest = null;
        await ParentalService.instance.setPin('1234');
        await parentalScopePref.write([ParentalScope.app.name]);
        EventBus().emit('backup_restored', null);
        await Future<void>.delayed(const Duration(seconds: 3));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('tv_home_app_locked'), isTrue);
      });

      test('cada tarjeta de canal dice su clave, para el lado nativo',
          () async {
        await watched(['c4']);
        await TvHomeService.instance.sync();
        final programs = (calls
                .lastWhere((c) => c.method == 'syncChannel')
                .arguments as Map)['programs'] as List;
        expect(
          {
            for (final p in programs)
              (p as Map)['id']: p[TvHomePayloads.channelKey],
          },
          containsPair('live:c4', 'c4'),
        );
        expect(
            (programs.last as Map).containsKey(TvHomePayloads.channelKey),
            isFalse);
      });
    });

    group('cuándo se escribe', () {
      Future<void> wait(Duration d) => Future<void>.delayed(d);

      test('un favorito nuevo publica la fila una vez, pasado el retardo',
          () async {
        await TvHomeService.instance.start();
        calls.clear();
        EventBus().emit('favorites_changed', null);
        EventBus().emit('favorites_changed', null);
        EventBus().emit('favorites_changed', null);
        await wait(const Duration(milliseconds: 500));
        expect(writes(), isEmpty, reason: 'antirrebote');
        await wait(const Duration(seconds: 3));
        expect(writes().where((m) => m == 'syncChannel'), hasLength(1));
      });

      test('un canal visto publica la fila una vez', () async {
        await TvHomeService.instance.start();
        calls.clear();
        await watched(['c3', 'c4', 'c5']);
        await wait(const Duration(seconds: 3));
        expect(writes().where((m) => m == 'syncChannel'), hasLength(1));
        expect(row().first, 'live:c3');
      });

      test('zapeando con el reproductor abierto no se escribe en cada canal',
          () async {
        await TvHomeService.instance.start();
        PlayerState.isPlayerActive = true;
        addTearDown(() => PlayerState.isPlayerActive = false);
        await watched(['c1']);
        await wait(const Duration(seconds: 3));
        expect(writes().where((m) => m == 'syncChannel'), hasLength(1));
        calls.clear();
        // El primero ya se publicó: los siguientes esperan su turno.
        for (final id in ['c2', 'c3', 'c4', 'c5', 'c6']) {
          await watched([id]);
          await wait(const Duration(milliseconds: 300));
        }
        await wait(const Duration(seconds: 3));
        expect(writes(), isEmpty);
      });
    });

    test('con una fila por tipo, la de directo también lleva lo visto',
        () async {
      launcher = 'com.google.android.tvlauncher';
      await watched(['c7']);
      await favourite('c2');
      expect(await published('rensi.live'), ['live:c7', 'live:c2']);
    });

    test('el diagnóstico cuenta de dónde sale el directo, sin nombres',
        () async {
      await watched(['c7']);
      await favourite('c2');
      await TvHomeService.instance.sync();
      final report = await TvHomeService.instance.diagnostics();
      final rows = report['lastRowsSync']! as Map;
      expect(rows['live'], {'recents': 1, 'favourites': 1, 'fromProvider': 0});
      expect(rows['appLocked'], isFalse);
      expect('$report', isNot(contains('Canal')));
    });

    group('una lista M3U', () {
      M3uItem item(String id, {String? cat = 'g1', String? group}) => M3uItem(
            id: id,
            playlistId: _pl,
            url: 'https://tv.example/$id.ts',
            contentType: ContentType.liveStream,
            name: 'Canal $id',
            tvgId: 'tvg-$id',
            tvgLogo: 'https://img.example/$id.png',
            groupTitle: group ?? 'Grupo',
            categoryId: cat,
          );
      String key(String id) => EpgChannelRef.m3uKey('tvg-$id', 'Canal $id');
      Future<void> seen(String id) => LiveRecents.add(
            _pl,
            ContentItem(
              'https://tv.example/$id.ts',
              'Canal $id',
              '',
              ContentType.liveStream,
              m3uItem: item(id),
            ),
          );

      setUp(() async {
        AppState.currentPlaylist = _playlist(PlaylistType.m3u);
        await db.insertM3uItems([for (var i = 1; i <= 6; i++) item('k$i')]);
      });

      test('recientes por clave estable y favoritos por su id', () async {
        await seen('k5');
        await seen('k4'); // el último visto
        await favourite('k2', m3uItemId: 'k2');
        await favourite('k4', m3uItemId: 'k4'); // también reciente
        expect(await published(), ['live:k4', 'live:k5', 'live:k2']);
      });

      test('oculto, con candado, de categoría privada o de adultos: fuera',
          () async {
        await db.insertM3uItems([
          item('h1', cat: 'H'),
          // Sin categoría: solo su grupo dice que es de adultos.
          item('x1', cat: null, group: 'Adultos'),
        ]);
        for (final id in ['k1', 'k2', 'k3', 'h1', 'x1']) {
          await seen(id);
          await favourite(id, m3uItemId: id);
        }
        await LiveRules.setHidden(_pl, [key('k1')], true);
        await LiveRules.setLocked(_pl, [key('k2')], true);
        await UserPreferences.setHiddenCategories(['H']);
        expect(await published(), ['live:k3']);
      });

      test('sin recientes ni favoritos, los primeros del archivo', () async {
        expect(await published(), [for (var i = 1; i <= 6; i++) 'live:k$i']);
      });

      test('el mismo canal dos veces en la lista sale una sola vez', () async {
        // Otra fila con el mismo tvg-id y nombre que k4, y otro id.
        await db.insertM3uItems([
          M3uItem(
            id: 'k4-bis',
            playlistId: _pl,
            url: 'https://tv.example/k4-bis.ts',
            contentType: ContentType.liveStream,
            name: 'Canal k4',
            tvgId: 'tvg-k4',
            categoryId: 'g1',
          ),
        ]);
        await seen('k4'); // reciente, por clave: la primera fila
        await favourite('k4-bis', m3uItemId: 'k4-bis'); // favorito, la segunda
        await favourite('k2', m3uItemId: 'k2');
        expect(await published(), ['live:k4', 'live:k2']);
      });

      test('las tarjetas llevan la clave estable del canal', () async {
        await seen('k4');
        await TvHomeService.instance.sync();
        final programs = (calls
                .lastWhere((c) => c.method == 'syncChannel')
                .arguments as Map)['programs'] as List;
        expect((programs.single as Map)[TvHomePayloads.channelKey], key('k4'));
      });

      test('una lista de 50 000 canales no frena la publicación', () async {
        const total = 50000;
        for (var from = 0; from < total; from += 5000) {
          await db.insertM3uItems(
              [for (var i = from; i < from + 5000; i++) item('big$i')]);
        }
        for (var i = 0; i < 50; i++) {
          await seen('big${total - 1 - i * 7}');
        }
        for (var i = 0; i < 60; i++) {
          final id = 'big${i * 701}';
          await favourite(id, m3uItemId: id);
        }
        final clock = Stopwatch()..start();
        final ids = await published();
        clock.stop();
        // ignore: avoid_print
        print('fila con $total canales M3U: ${clock.elapsedMilliseconds} ms');
        expect(ids, hasLength(TvHomePayloads.maxCards));
        expect(ids.first, 'live:big${total - 1 - 49 * 7}');
        expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      });
    });
  });
}
