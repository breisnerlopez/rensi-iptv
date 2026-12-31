// Casting real (emisor y receptor por 127.0.0.1) contra la integración real de
// Trakt y su servidor simulado: cada visionado, una vez.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/playback_events.dart';
import 'package:rensi_iptv/services/trakt/trakt_cast_events.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../tool/castqa/simulated_player.dart';
import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

const _min = 60000;

void main() {
  late AppDatabase db;
  late TraktHarness h;
  late SimulatedPlayer player;
  late CastReceiverServer server;
  late CastReceiverSession session;
  late CastSenderChannel phone;
  late List<CastItemEnd> ends;
  late String playlistId;

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    TraktConfig.debugClientId = 'app';
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    await seedMovie(db, '1', 'The Matrix (1999)', tmdb: 603);
    h = TraktHarness(db: db);
    await h.connect();
    playlistId = 'p1';
    AppState.currentPlaylist = Playlist(
        id: 'p1', name: 'P', type: PlaylistType.xtream,
        createdAt: DateTime(2026), url: 'http://h', username: 'u',
        password: 'p');
    await h.service.start(
      events: LegacyPlaybackEvents(
          now: h.clock.call,
          elapsed: h.clock.elapsed,
          tick: const Duration(milliseconds: 100)),
      cast: CastEventsTraktSource(),
      delay: Duration.zero,
    );
    player = SimulatedPlayer(autoRun: false, durationMs: 100 * _min);
    server = CastReceiverServer(
        deviceName: 'TV',
        pin: '123456',
        helloBuilder: () =>
            CastHello(name: 'TV', caps: player.caps, session: session.info));
    session = CastReceiverSession(
      server: server,
      port: player,
      now: h.clock.call,
      playlistIdFor: (_) => playlistId,
      isIncognito: () => PlayerState.incognito.value,
      isPrivate: (load, item, playlist) => h.service.library.isPrivate(
        playlistId: playlist,
        streamId: item.historyKey,
        type: ContentType.vod,
        seriesId: load.seriesId,
        title: item.title,
      ),
      heartbeat: const Duration(milliseconds: 20),
      stallTimeout: const Duration(seconds: 30),
      retryDelay: const Duration(milliseconds: 50),
    );
    await server.startServer();
    phone = CastSenderChannel()
      ..localHello = const CastHello(name: 'A', deviceId: 'A');
    ends = [];
    phone.onItemEnd.listen(ends.add);
    await phone.connect('127.0.0.1', server.port);
    expect(await phone.pair('123456'), isTrue);
  });

  tearDown(() async {
    PlayerState.isPlayerActive = false;
    PlayerState.incognito.value = false;
    await phone.close();
    await session.dispose();
    await server.stop();
    server.dispose();
    player.dispose();
    CastTrakt.isConnected = null;
    AppState.currentPlaylist = null;
    TraktConfig.debugClientId = null;
    h.service.dispose();
    await getIt.reset();
    await db.close();
  });

  /// El reproductor de la TV avisa además por el camino genérico.
  void generic(int posMs) => EventBus().emit(
      'cast_player_position', {'pos': posMs, 'dur': 100 * _min});

  void openPlayer() {
    PlayerState.isPlayerActive = true;
    EventBus().emit('player_content_item',
        ContentItem('1', 'The Matrix (1999)', '', ContentType.vod));
  }

  /// Reproduce [minutes], con las dos vías contando.
  Future<void> watch(int minutes) async {
    for (var i = 0; i < minutes; i++) {
      h.clock.advance(const Duration(minutes: 1));
      player.advance(_min);
      generic(player.pos);
      await wait(22);
    }
  }

  Future<void> send() async {
    await phone.sendQueueLoad(const CastLoadSpec(
        contentType: 'vod', url: 'http://h', deviceId: 'A',
        queue: [CastQueueItem(id: '1', title: 'The Matrix (1999)')]));
    await wait(150);
    openPlayer();
    await wait(30);
  }

  Future<void> closePlayer() async {
    phone.sendCommand(CmdType.stop);
    await wait(100);
    PlayerState.isPlayerActive = false;
    await wait(300); // el «parado» genérico llega con la sesión ya cerrada
    await wait(50);
  }

  int seen() => h.server.plays.length;

  test('la TV tiene la lista: un visionado, con el aviso tardío del '
      'reproductor', () async {
    await send();
    await watch(100);
    await closePlayer();
    expect(ends.single.tvReports, isTrue);
    expect(seen(), 1);
  });

  test('corte al 92 % y reintento que acaba: un visionado', () async {
    await send();
    await watch(92);
    player.fail('Connection reset');
    await wait(200);
    expect(player.log.last, 'open 1@${92 * _min}');
    await watch(8);
    await closePlayer();
    expect(ends.where((e) => e.completed), hasLength(1));
    expect(ends.map((e) => e.playId).toSet(), hasLength(1));
    expect(seen(), 1);
  });

  test('salir mientras espera el reintento cierra el visionado', () async {
    await send();
    await watch(97);
    player.fail('Connection reset');
    await wait(20); // aún no ha reintentado
    await closePlayer();
    expect(ends.where((e) => e.completed), hasLength(1));
    expect(seen(), 1);
  });

  test('sin la lista, la TV no registra nada', () async {
    playlistId = '';
    await send();
    await watch(100);
    await closePlayer();
    expect(ends.single.tvReports, isFalse);
    expect(seen(), 0);
  });

  test('categoría bloqueada en la TV: ni ella ni el teléfono', () async {
    await UserPreferences.setLockedCategories(['1']);
    await send();
    await watch(100);
    await closePlayer();
    expect(ends.single.private, isTrue);
    expect(ends.single.tvReports, isTrue,
        reason: 'un teléfono anterior tampoco lo registra');
    expect(seen(), 0);
    expect(h.server.log.where((l) => l.contains('scrobble')), isEmpty);
  });

  test('adultos por el título, aunque la TV no tenga la lista', () async {
    playlistId = '';
    await phone.sendQueueLoad(const CastLoadSpec(
        contentType: 'vod', url: 'http://h', deviceId: 'A',
        queue: [CastQueueItem(id: '7', title: 'Algo XXX')]));
    await wait(150);
    await watch(100);
    await closePlayer();
    expect(ends.single.private, isTrue);
  });

  test('incógnito a mitad: ese título no cuenta aunque se quite', () async {
    await send();
    await watch(50);
    PlayerState.incognito.value = true;
    session.incognitoChanged();
    PlayerState.incognito.value = false;
    await watch(50);
    await closePlayer();
    expect(ends.single.private, isTrue);
    expect(seen(), 0);
  });

  test('lo que se ve después en este aparato sí cuenta', () async {
    await send();
    await watch(20);
    await closePlayer();
    await seedMovie(db, '2', 'Heat (1995)', tmdb: 949);
    final before = seen();
    PlayerState.isPlayerActive = true;
    EventBus().emit('player_content_item',
        ContentItem('2', 'Heat (1995)', '', ContentType.vod));
    for (var i = 1; i <= 100; i++) {
      h.clock.advance(const Duration(minutes: 1));
      generic(i * _min);
      await wait(2);
    }
    PlayerState.isPlayerActive = false;
    await wait(300);
    await wait(50);
    expect(seen(), before + 1);
  });
}
