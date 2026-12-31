// Controlador del móvil contra un receptor REAL por 127.0.0.1.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/phone_sender_service.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/hardware_volume_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/connectivity_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../tool/castqa/simulated_player.dart';
import '../helpers/test_database.dart';

class _Tv {
  _Tv({this.v2 = true, Set<String>? tokens})
      : player = SimulatedPlayer(autoRun: false),
        tokens = tokens ?? {} {
    server = CastReceiverServer(
      deviceName: 'Salón',
      pin: '123456',
      tvId: 'tv-1',
      knownTokens: this.tokens.toList(),
      onIssueToken: this.tokens.add,
      helloBuilder: v2
          ? () => CastHello(
              name: 'Salón',
              deviceId: 'tv-1',
              caps: player.caps,
              session: session.info)
          : null,
    );
    session = CastReceiverSession(
        server: server,
        port: player,
        askStillThere: () async => true,
        isIncognito: () => incognito,
        retryDelay: const Duration(milliseconds: 100),
        errorGrace: const Duration(seconds: 3),
        heartbeat: const Duration(milliseconds: 100),
        finishedGrace: const Duration(milliseconds: 200));
  }
  final bool v2;
  final Set<String> tokens;
  final SimulatedPlayer player;
  bool incognito = false;
  late final CastReceiverServer server;
  late final CastReceiverSession session;

  Future<void> close() async {
    await session.dispose();
    await server.stop();
    server.dispose();
    player.dispose();
  }
}

class _Sender extends PhoneSenderService {
  _Sender(this.port);
  final int Function() port;
  static int discoveries = 0;

  /// Dónde está la TV ahora mismo.
  static String host = '127.0.0.1';
  @override
  Future<List<CastDevice>> discover(
      {Duration timeout = const Duration(seconds: 4)}) async {
    discoveries++;
    return [
      CastDevice(
          name: 'Salón',
          host: host,
          port: port(),
          tvId: 'tv-1',
          secure: false)
    ];
  }
}

Future<void> _until(bool Function() ok, String why) async {
  final limit = DateTime.now().add(const Duration(seconds: 6));
  while (!ok()) {
    if (DateTime.now().isAfter(limit)) fail('a tiempo: $why');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

CastMedia _ep(int i) => CastMedia(
    channelId: 'e$i',
    contentType: 'series',
    title: 'Episodio $i',
    ext: 'mkv',
    playlistId: 'p',
    historyId: 'e$i',
    season: 1,
    episode: i);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late _Tv tv;
  late CastSenderController c;

  CastSenderController controller() =>
      CastSenderController(senderFactory: () => _Sender(() => tv.server.port));

  setUp(() async {
    HttpOverrides.global = null; // el binding de tests corta la red
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ConnectivityHelper.debugIsCellularOnly = () async => false;
    AppState.currentPlaylist = Playlist(
        id: 'p',
        name: 'P',
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
        url: 'http://h:80',
        username: 'u',
        password: 'p');
    await GetIt.instance.reset();
    db = createTestDatabase();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    _Sender.discoveries = 0;
    _Sender.host = '127.0.0.1';
    tv = _Tv();
    await tv.server.startServer();
    c = controller();
  });
  tearDown(() async {
    c.dispose();
    CastEvents.sessionActive = false;
    await tv.close();
    AppState.currentPlaylist = null;
    ConnectivityHelper.debugIsCellularOnly = null;
    await GetIt.instance.reset();
    await db.close();
  });

  Future<void> cast({int count = 3, int index = 0}) async {
    await c.beginCast(_ep(index + 1),
        queue: [for (var i = 1; i <= count; i++) _ep(i)], index: index);
    expect(c.phase, CastPhase.pairing);
    await c.submitPin('123456');
    await _until(() => tv.player.isOpen, 'la TV abre');
    await _until(() => !c.isBuffering, 'la TV confirma');
  }

  Future<WatchHistory?> row(String id) =>
      WatchHistoryService().getWatchHistory('p', id);

  test('envía la cola entera y sigue a la TV cuando avanza sola', () async {
    await cast();
    expect(c.isV2, isTrue);
    expect(tv.player.queue.map((q) => q.id), ['e1', 'e2', 'e3']);
    tv.player.advance(60000);
    await _until(() => c.media?.channelId == 'e2', 'el móvil pasa a e2');
    expect(c.queueIndex, 1);
    expect(tv.player.log.where((l) => l.startsWith('open')), hasLength(1),
        reason: 'el móvil no reenvía nada: avanza la TV');
  });

  test('un episodio suelto viaja con toda su serie, en orden', () async {
    for (final (s, e) in [(2, 1), (1, 2), (1, 1)]) {
      await db.into(db.episodes).insert(EpisodesCompanion.insert(
          seriesId: 'S',
          episodeId: 's${s}e$e',
          episodeNum: e,
          title: 'T$s E$e',
          season: s,
          containerExtension: const Value('mkv'),
          playlistId: 'p'));
    }
    await c.beginCast(const CastMedia(
        channelId: 's1e2',
        contentType: 'series',
        title: 'Dos',
        ext: 'mkv',
        playlistId: 'p',
        seriesId: 'S'));
    await c.submitPin('123456');
    await _until(() => tv.player.isOpen, 'la TV abre');
    expect(tv.player.queue.map((q) => q.id), ['s1e1', 's1e2', 's2e1']);
    expect(tv.player.current!.id, 's1e2');
  });

  test('cola larga: la TV recibe un tramo y el resto al acercarse', () async {
    await cast(count: 450, index: 197);
    expect(tv.player.queue.length, kCastMaxQueue);
    expect(tv.player.current!.id, 'e198');
    expect(c.queue.length, 450);
    expect(c.queueIndex, 197);
    c.playAt(355);
    await _until(() => tv.session.current?.id == 'e356', 'salta');
    await _until(() => tv.session.queue.length > kCastMaxQueue, 'añade');
    expect(tv.session.queue.last.id, 'e450');
    await _until(() => c.media?.channelId == 'e356', 'móvil en e356');
    expect(c.queueIndex, 355);
  });

  test('siguiente, anterior, quitar e insertar', () async {
    await cast();
    await c.castNextEpisode();
    await _until(() => c.media?.channelId == 'e2', 'siguiente');
    await c.castPrevious();
    await _until(() => c.media?.channelId == 'e1', 'anterior');
    c.removeFromQueue(1);
    await _until(() => tv.session.queue.length == 2, 'quita');
    expect(await c.addToQueue([_ep(9)], next: true), isTrue);
    await _until(() => tv.session.queue.length == 3, 'inserta');
    expect(tv.session.queue.map((q) => q.id), ['e1', 'e9', 'e3']);
    expect(c.queue.map((m) => m.channelId), ['e1', 'e9', 'e3']);
  });

  test('pausa explícita, pistas y velocidad', () async {
    await cast();
    await _until(() => c.isTvPlaying, 'reproduce');
    c.playPause();
    await _until(() => !tv.player.playing, 'pausa');
    c.requestTracks();
    await _until(() => c.audioTracks.length == 2, 'pistas');
    expect(c.audioTracks.last.channels, 6);
    c.selectAudio('2');
    await _until(() => c.audioTracks.last.selected, 'audio confirmado');
    c.setRate(1.5);
    await _until(() => c.rate == 1.5, 'velocidad');
  });

  test('historial: un título terminado se guarda UNA vez y se cuenta UNA vez',
      () async {
    final events = <CastPlaybackEvent>[];
    final sub = CastEvents.stream
        .where((e) => e.role == CastRole.phone)
        .listen(events.add);
    await cast();
    tv.player.advance(60000);
    await _until(() => c.media?.channelId == 'e2', 'avanza');
    await _until(
        () => events.any((e) => e.type == CastEventType.completed), 'cierre');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(
        events.where((e) =>
            e.type == CastEventType.completed && e.item.id == 'e1'),
        hasLength(1));
    expect((await row('e1'))!.watchDuration, const Duration(minutes: 1));
    expect(await WatchHistoryService().getContinueWatching('p'),
        hasLength(lessThanOrEqualTo(2)));
    await sub.cancel();
  });

  test('corte: la TV sigue, y al volver el móvil recupera elemento e historial',
      () async {
    await cast();
    await _until(() => c.castPositionMs >= 0, 'estado');
    unawaited(tv.server.activePeer!.socket.close());
    tv.player.advance(60000); // termina e1 sin nadie mirando
    await _until(() => tv.session.current?.id == 'e2', 'la TV avanza sola');
    await _until(() => c.media?.channelId == 'e2', 'el móvil se pone al día');
    await _until(() => !c.isReconnecting, 'reconectado');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect((await row('e1'))!.watchDuration, const Duration(minutes: 1));
    expect(tv.player.log.where((l) => l.startsWith('open')), hasLength(1),
        reason: 'reconectar no reinicia lo que suena');
  });

  test('app cerrada por el sistema: al abrir se engancha sin buscar ni código',
      () async {
    await cast();
    await _until(() => tv.tokens.isNotEmpty, 'token');
    await UserPreferences.setCastActiveSince(
        DateTime.now().millisecondsSinceEpoch);
    _Sender.discoveries = 0;
    final again = controller();
    await again.reattach();
    await _until(() => again.media?.title == 'Episodio 1', 'recupera título');
    expect(again.isCasting, isTrue);
    await _until(() => again.queue.length == 3, 'recupera cola');
    expect(_Sender.discoveries, 0);
    again.dispose();
  });

  test('segunda vez con la misma TV: directo, sin buscar ni código', () async {
    await cast();
    await _until(() => tv.tokens.isNotEmpty, 'token');
    await c.stopCasting();
    await _until(() => !tv.player.isOpen, 'para');
    _Sender.discoveries = 0;
    await c.beginCast(_ep(1));
    await _until(() => tv.player.isOpen, 'abre');
    expect(c.isCasting, isTrue);
    expect(_Sender.discoveries, 0);
  });

  test('«Seguir viendo aquí» para la TV y devuelve cola, elemento y segundo',
      () async {
    await cast();
    c.playAt(1);
    await _until(() => c.media?.channelId == 'e2', 'e2');
    tv.player.advance(30000);
    await _until(() => c.castPositionMs == 30000, 'posición');
    final back = await c.takeBack();
    expect(back!.index, 1);
    expect(back.positionMs, 30000);
    expect(back.queue, hasLength(3));
    await _until(() => !tv.player.isOpen, 'la TV para');
    expect(c.phase, CastPhase.idle);
  });

  test('error de la TV con código, y reintento', () async {
    await cast();
    tv.player.fail('HTTP error 403 Forbidden');
    await _until(() => c.tvError == CastErrorCode.forbidden, 'error');
    c.retryPlayback();
    await _until(() => c.tvError == null && tv.player.playing, 'reintento');
  });

  test('modo Mando: conecta sin reproducir nada y al salir no toca la TV',
      () async {
    await c.connectOnly();
    await c.submitPin('123456');
    expect(c.phase, CastPhase.connected);
    expect(tv.player.isOpen, isFalse);
    await c.disconnect();
    expect(c.phase, CastPhase.idle);
  });

  test('dirección escrita a mano', () {
    expect(c.connectToAddress('no vale/esto'), isFalse);
    expect(c.connectToAddress(''), isFalse);
    final typed = CastDevice(name: '10.0.0.5', host: '10.0.0.5', port: 1);
    expect(typed.named('Salón').name, 'Salón');
    expect(typed.named('').name, '10.0.0.5');
    expect(typed.named('Salón').named('Otra').name, 'Salón',
        reason: 'solo sustituye a la dirección');
  });

  test('TV v1: un título por LOAD, como siempre', () async {
    await tv.close();
    tv = _Tv(v2: false);
    await tv.server.startServer();
    await c.beginCast(_ep(1), queue: [_ep(1), _ep(2)]);
    await c.submitPin('123456');
    await _until(() => tv.player.isOpen, 'abre');
    expect(c.isV2, isFalse);
    expect(tv.player.queue.single.id, 'e1');
    await c.castNextEpisode();
    await _until(() => tv.player.current?.id == 'e2', 'reenvía');
  });

  test('M3U: cada elemento viaja con su URL', () async {
    AppState.currentPlaylist = Playlist(
        id: 'm',
        name: 'M',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026),
        url: 'http://lista');
    const url = 'http://h/uno.mp4';
    await c.beginCast(const CastMedia(
        channelId: url, contentType: 'vod', title: 'Uno', playlistId: 'm'));
    await c.submitPin('123456');
    await _until(() => tv.player.isOpen, 'abre');
    expect(tv.player.openedUrls.single, url);
  });

  for (final v2 in [true, false]) {
    test('Drive sin red local (TV v${v2 ? 2 : 1}): se avisa y no se envía nada',
        () async {
      await tv.close();
      tv = _Tv(v2: v2);
      await tv.server.startServer();
      final lanIp = DrivePlayback.lanIp;
      DrivePlayback.lanIp = () async => null;
      addTearDown(() => DrivePlayback.lanIp = lanIp);
      final said = <CastMessageKind>[];
      final sub = c.messages.listen((m) => said.add(m.kind));
      addTearDown(sub.cancel);
      const film = CastMedia(
          channelId: 'drive:f1',
          contentType: 'vod',
          title: 'Faro',
          url: 'gdrive://archivo/f1/Faro.mkv',
          playlistId: DriveLink.playlistId);

      AppState.currentPlaylist = DrivePlayback.playlist;
      await c.beginCast(film);
      await c.submitPin('123456');
      await _until(() => c.phase == CastPhase.error, 'lo dice');
      expect(c.error, 'no_wifi');
      expect(tv.player.isOpen, isFalse);

      // Con algo en marcha: la TV sigue con lo suyo.
      await c.disconnect();
      AppState.currentPlaylist = Playlist(
          id: 'm',
          name: 'M',
          type: PlaylistType.m3u,
          createdAt: DateTime(2026),
          url: 'http://lista');
      const url = 'http://h/uno.mp4';
      await c.beginCast(const CastMedia(
          channelId: url, contentType: 'vod', title: 'Uno', playlistId: 'm'));
      if (c.phase == CastPhase.pairing) await c.submitPin('123456');
      await _until(() => tv.player.isOpen, 'abre');
      AppState.currentPlaylist = DrivePlayback.playlist;
      expect(await c.castNext(film), isFalse);
      await _until(() => said.isNotEmpty, 'avisa');
      expect(said, [CastMessageKind.needsWifi]);
      expect(c.media!.title, 'Uno');
      expect(tv.player.openedUrls, [url]);
    });
  }

  Future<void> addMovie(String id, String name, {int? tmdb}) =>
      db.into(db.vodStreams).insert(VodStreamsCompanion.insert(
          streamId: id,
          name: name,
          streamIcon: '',
          categoryId: 'c',
          rating: '',
          rating5based: 0,
          containerExtension: 'mp4',
          playlistId: 'p',
          tmdbId: Value(tmdb)));

  test('la TV desaparece: el móvil lo suelta todo, puede seguir solo y al '
      'caducar conserva la marca para retomar', () async {
    c.dispose();
    final keys = _Keys();
    c = CastSenderController(
        senderFactory: () => _Sender(() => tv.server.port),
        hwVolume: keys,
        reconnectBase: const Duration(milliseconds: 5),
        lostExpiry: const Duration(milliseconds: 400));
    await cast();
    expect(keys.active, isTrue);
    await tv.server.stop();
    await _until(() => c.connectionLost, 'se da por perdida');
    expect(c.isCasting, isFalse,
        reason: 'el reproductor y el servicio miran esto');
    expect(c.hasSession, isTrue, reason: 'aún se ofrece reintentar');
    expect(keys.active, isFalse);
    await _until(() => c.phase == CastPhase.idle, 'caduca');
    expect(await UserPreferences.getCastActiveSince(), isNotNull);
  });

  /// La TV cambia de dirección sin dejar de reproducir.
  Future<void> moveTv(String ip) async {
    final phone = tv.server.activePeer!.socket;
    await tv.server.moveTo([InternetAddress(ip)]);
    _Sender.host = ip;
    unawaited(phone.close());
  }

  test('la TV cambia de dirección a mitad: el móvil la reencuentra solo',
      () async {
    c.dispose();
    c = CastSenderController(
        senderFactory: () => _Sender(() => tv.server.port),
        reconnectBase: const Duration(milliseconds: 20));
    await cast();
    _Sender.discoveries = 0;
    await moveTv('127.0.0.2');
    await _until(() => c.isReconnecting, 'corte');
    await _until(() => !c.isReconnecting && c.isCasting, 'la reencuentra');
    expect(_Sender.discoveries, greaterThan(0));
    expect(c.device!.host, '127.0.0.2');
    expect(tv.player.log.where((l) => l.startsWith('open')), hasLength(1));
    c.playPause();
    await _until(() => !tv.player.playing, 'y vuelve a mandar');
    // La próxima vez va directo a la dirección nueva.
    expect(await UserPreferences.getCastLastTv(), contains('127.0.0.2'));
  });

  test('cambió de dirección con la app cerrada: retoma sin elegir ni código',
      () async {
    await cast();
    await UserPreferences.setCastActiveSince(
        DateTime.now().millisecondsSinceEpoch);
    c.dispose();
    await moveTv('127.0.0.2');
    c = controller();
    await c.reattach();
    await _until(() => c.isCasting, 'retoma');
    expect(c.device!.host, '127.0.0.2');
  });

  test('otra TV heredó la dirección: no se le manda nada', () async {
    c.dispose();
    c = CastSenderController(
        senderFactory: () => _Sender(() => tv.server.port),
        reconnectBase: const Duration(milliseconds: 20));
    await cast();
    final port = tv.server.port;
    final phone = tv.server.activePeer!.socket;
    await tv.server.moveTo([InternetAddress('127.0.0.2')]);
    var paired = false;
    final other = CastReceiverServer(
        deviceName: 'Cocina',
        pin: '123456',
        tvId: 'tv-2',
        onIssueToken: (_) => paired = true);
    await other.startServer(preferredPort: port);
    _Sender.host = '127.0.0.2';
    unawaited(phone.close());
    await _until(() => c.device!.host == '127.0.0.2', 'encuentra la suya');
    expect(paired, isFalse);
    await other.stop();
    other.dispose();
  });

  test('perdida y recuperada: vuelve a mandar', () async {
    c.dispose();
    final keys = _Keys();
    c = CastSenderController(
        senderFactory: () => _Sender(() => tv.server.port),
        hwVolume: keys,
        reconnectBase: const Duration(milliseconds: 5));
    await cast();
    final port = tv.server.port;
    await tv.server.stop();
    await _until(() => c.connectionLost, 'se pierde');
    await tv.server.startServer(preferredPort: port);
    c.retryConnection();
    expect(c.isCasting, isFalse, reason: 'mientras no conteste, no manda');
    await _until(() => c.isCasting, 'vuelve');
    expect(keys.active, isTrue);
    expect(tv.player.log.where((l) => l.startsWith('open')), hasLength(1));
  });

  test('«Otra versión»: la ofrece solo si existe y la envía donde iba',
      () async {
    await addMovie('m1', 'Metrópolis (1927) 4K');
    await addMovie('m2', 'Metrópolis (1927) HD');
    await addMovie('m3', 'Metrópolis (2001) HD');
    await addMovie('m4', 'Metrópolis: el documental');
    await c.beginCast(const CastMedia(
        channelId: 'm1',
        contentType: 'vod',
        title: 'Metrópolis (1927) 4K',
        ext: 'mkv',
        playlistId: 'p'));
    await c.submitPin('123456');
    await _until(() => tv.player.isOpen && !c.isBuffering, 'abre');
    expect(c.otherVersion, isNull);
    tv.player.advance(20000);
    await _until(() => c.castPositionMs == 20000, 'posición');
    tv.player.broken.add('m1');
    tv.player.fail('unsupported codec');
    await _until(() => c.otherVersion != null, 'ofrece otra');
    expect(c.otherVersion!.channelId, 'm2');
    await c.tryOtherVersion();
    await _until(() => tv.player.current?.id == 'm2', 'abre la otra');
    expect(tv.player.log.last, 'open m2@20000');
    await _until(() => c.tvError == null && c.media?.channelId == 'm2', 'ya');
    tv.player.fail('unsupported codec');
    await _until(() => c.tvError != null, 'falla también');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(c.otherVersion, isNull, reason: 'no propone la que ya falló');
  });

  test('«¿Sigues ahí?» llega al móvil y su respuesta manda', () async {
    await cast(count: 5);
    for (var i = 1; i <= 3; i++) {
      tv.player.advance(60000);
      await _until(() => c.media?.channelId == 'e${i + 1}', 'e${i + 1}');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    }
    await _until(() => c.isAsking, 'pregunta');
    tv.player.advance(200);
    await _until(() => !c.isTvPlaying, 'en pausa');
    c.answerStillThere(true);
    await _until(() => tv.player.playing, 'sigue');
    await _until(() => !c.isAsking, 'retirada');
  });

  test('Trakt: el móvil registra lo que la TV no puede, con el mismo id',
      () async {
    final events = <CastPlaybackEvent>[];
    final sub = CastEvents.stream.listen(events.add);
    addTearDown(sub.cancel);
    await cast(count: 1);
    tv.player.advance(30000);
    tv.player.advance(30000);
    await _until(
        () => events.any((e) =>
            e.role == CastRole.phone && e.type == CastEventType.completed),
        'fin');
    final phone = events.where((e) => e.role == CastRole.phone).toList();
    final tvSide = events.where((e) => e.role == CastRole.tv).toList();
    expect(phone.every((e) => e.reportsToTrakt), isTrue);
    expect(tvSide.any((e) => e.reportsToTrakt), isFalse);
    expect({...phone.map((e) => e.playId), ...tvSide.map((e) => e.playId)},
        hasLength(1));
    expect(phone.where((e) => e.type == CastEventType.completed), hasLength(1));
  });

  test('la TV en incógnito: el móvil no registra ni guarda historial',
      () async {
    final events = <CastPlaybackEvent>[];
    final sub = CastEvents.stream.listen(events.add);
    addTearDown(sub.cancel);
    tv.incognito = true;
    await cast(count: 1);
    tv.player.advance(30000);
    tv.player.advance(30000);
    await _until(
        () => events.any((e) =>
            e.role == CastRole.phone && e.type == CastEventType.completed),
        'fin');
    await c.stopCasting();
    final phone = events.where((e) => e.role == CastRole.phone);
    expect(phone.every((e) => e.private && !e.reportsToTrakt), isTrue);
    expect(await WatchHistoryService().getAllWatchHistory(), isEmpty);
  });
}

class _Keys implements HardwareVolumeService {
  bool active = false;
  @override
  void Function(int delta)? onStep;
  @override
  Future<void> setCastingActive(bool value) async => active = value;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
