// «El origen solo suelta cuando el destino YA reproduce», con libmpv de
// verdad en el destino: mientras su reproductor abre (o se queda atascado sin
// recibir un solo byte) dice «abriendo» y el origen no suelta; cuando el vídeo
// avanza dice «reproduciendo» y entonces sí.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/controllers/handoff_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/cast/handoff_host.dart';

import '../controllers/handoff_pair.dart';
import 'harness.dart';

/// El destino: abre con un reproductor real y cuenta lo que ve con el
/// anfitrión de la app (el que decide «abriendo» o «reproduciendo»).
class _RealHost extends PairHost {
  _RealHost(super.name, super.provider, this.media);

  /// Qué abre el reproductor cuando le envían algo.
  final String media;
  final app = AppHandoffHost();
  Player? player;

  @override
  Future<String> open(HandoffRef r,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = ''}) async {
    final code = await super.open(r, posMs: posMs, urlKey: urlKey, from: from);
    if (code != HandoffCode.opened) return code;
    final p = player = Player();
    PlayerState.currentContent =
        ContentItem(r.id, r.title, '', ContentType.vod);
    PlayerState.activePlayer = p;
    PlayerState.isPlayerActive = true;
    // Sin tarjeta de sonido ni pantalla: las salidas nulas de mpv, que
    // respetan el reloj.
    final native = p.platform! as NativePlayer;
    await native.setProperty('ao', 'null');
    await native.setProperty('vo', 'null');
    unawaited(p.open(Media(media), play: true));
    return code;
  }

  @override
  Future<HandoffReply?> nowPlaying(String Function(String) urlKey) =>
      app.nowPlaying(urlKey);

  @override
  Future<void> release({String to = ''}) async {
    await super.release(to: to);
    await close();
  }

  Future<void> close() async {
    PlayerState.isPlayerActive = false;
    PlayerState.activePlayer = null;
    final p = player;
    player = null;
    await p?.dispose();
  }
}

void main() {
  late FakeProvider provider;
  late PairDevice salon;
  late PairDevice dormitorio;
  late _RealHost there;
  ServerSocket? stalled;

  setUpAll(MediaKit.ensureInitialized);

  Future<void> start(String media) async {
    await setUpHarness();
    AppState.currentPlaylist = Playlist(
      id: 'x',
      name: 'Casa',
      type: PlaylistType.xtream,
      url: pairUrl,
      username: pairUser,
      password: 'clave',
      createdAt: DateTime(2026, 1, 1),
    );
    // Lo que no está en el catálogo de este aparato no se le cuenta a otro.
    await harnessDb.into(harnessDb.vodStreams).insert(
        VodStreamsCompanion.insert(
            streamId: '4711',
            name: 'Dune',
            streamIcon: '',
            categoryId: 'c',
            rating: '',
            rating5based: 0,
            containerExtension: 'mp4',
            playlistId: 'x',
            tmdbId: const Value(438631)));
    provider = FakeProvider();
    salon = PairDevice('Salón', 'tv-salon', provider, pin: '111111');
    there = _RealHost('Dormitorio', provider, media);
    dormitorio = PairDevice('Dormitorio', 'tv-dormitorio', provider,
        pin: '222222', host: there);
    await salon.start();
    await dormitorio.start();
    await salon.pairWith(dormitorio);
  }

  tearDown(() async {
    await there.close();
    await salon.stop();
    await dormitorio.stop();
    await stalled?.close();
    stalled = null;
    PlayerState.currentContent = null;
    await tearDownHarness();
  });

  test('con vídeo real: «abriendo» hasta que avanza; entonces el salón suelta',
      () async {
    await start(File('test/fixtures/pelicula_40s.mp4').absolute.path);
    salon.host.watch(movie());
    final states = <String>[];
    dormitorio.onCall = (name) async {
      if (name == 'player.now' && there.player != null) {
        states.add((await there.app.nowPlaying((_) => ''))?.state ?? 'nada');
      }
      return null;
    };
    final c = salon.controller([dormitorio],
        draft: HandoffDraft(movie()),
        confirmFor: const Duration(seconds: 15));
    await c.start();
    await c.choose(c.devices.single);
    expect(c.outcome!.code, HandoffCode.opened);
    expect(c.outcome!.stoppedHere, isTrue);
    expect(states, contains(HandoffReply.nowPlaying));
    expect(there.player!.state.position, greaterThan(Duration.zero),
        reason: 'el destino reproduce de verdad');
    expect(provider.log, ['abre Salón', 'abre Dormitorio', 'cierra Salón']);
    expect(provider.max, 2);
    c.dispose();
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('el destino abre pero no recibe ni un byte: nunca dice '
      '«reproduciendo», el salón no suelta y se reanuda', () async {
    // Un servidor que acepta la conexión y se calla.
    final server = stalled = await ServerSocket.bind('127.0.0.1', 0);
    server.listen((_) {});
    await start('http://127.0.0.1:${server.port}/pelicula.mp4');
    salon.host.watch(movie());
    final states = <String>{};
    dormitorio.onCall = (name) async {
      if (name == 'player.now' && there.player != null) {
        states.add((await there.app.nowPlaying((_) => ''))?.state ?? 'nada');
      }
      return null;
    };
    final c = salon.controller([dormitorio],
        draft: HandoffDraft(movie()), confirmFor: const Duration(seconds: 4));
    await c.start();
    await c.choose(c.devices.single);
    expect(c.outcome!.code, HandoffLocal.noPlayback);
    expect(states, {HandoffReply.opening});
    expect(salon.host.stops, 0);
    expect(salon.host.resumes, 1);
    expect(salon.host.streaming, isTrue);
    expect(there.released, 1, reason: 'se le pide que cierre lo que abrió');
    expect(there.player, isNull);
    c.dispose();
  }, timeout: const Timeout(Duration(seconds: 60)));
}
