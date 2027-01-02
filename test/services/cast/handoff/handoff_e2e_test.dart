// Dos aparatos de verdad en 127.0.0.1: cada uno con su servidor (el mismo del
// envío teléfono → TV), su lista y sus emparejados. Uno envía al otro, lo trae
// de vuelta, y un tercero intenta colarse.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/handoff_controller.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/cast/cast_tls.dart';
import 'package:rensi_iptv/services/cast/handoff_client.dart';
import 'package:rensi_iptv/services/cast/handoff_pending.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/event_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_events.dart';

const _url = 'http://proveedor.example:8080';
const _user = 'usuario-secreto';
const _pass = 'clave-secreta';
final _source = castSourceKey(url: _url, username: _user);

HandoffRef _movie([String id = '4711']) =>
    HandoffRef(contentType: 'vod', id: id, title: 'Dune', source: _source);

/// Lo que hace la app de un aparato, sin reproductor: su lista y lo que ve.
class _Host implements HandoffHost {
  _Host({Set<String>? sources, Set<String>? ids, this.m3u = const []})
      : sources = sources ?? {_source},
        ids = ids ?? {'4711', '9'};

  Set<String> sources;
  Set<String> ids;

  /// Direcciones de su lista M3U (con su usuario y su clave: no salen de aquí).
  final List<String> m3u;
  bool parental = false;
  HandoffReply? playing;

  /// Abre pero no llega a verse nada.
  bool stuck = false;

  /// Lo reproduce pero no lo cuenta (título oculto).
  bool hidden = false;
  final opened = <({HandoffRef ref, int posMs, String from})>[];
  int released = 0, paused = 0, resumed = 0;
  String releasedTo = '';

  String _check(HandoffRef ref, String Function(String) urlKey) {
    if (!sources.contains(ref.source)) return HandoffCode.noSource;
    final found = ref.id.isNotEmpty
        ? ids.contains(ref.id)
        : m3u.any((u) => urlKey(u) == ref.urlKey);
    return found ? HandoffCode.opened : HandoffCode.notFound;
  }

  @override
  Future<String> canOpen(HandoffRef ref, String Function(String) urlKey) async =>
      _check(ref, urlKey);

  @override
  Future<String> open(HandoffRef ref,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = ''}) async {
    final code = _check(ref, urlKey);
    if (code != HandoffCode.opened) return code;
    if (parental) return HandoffCode.parental;
    opened.add((ref: ref, posMs: posMs, from: from));
    playing = HandoffReply(HandoffCode.playing,
        ref: hidden ? null : ref,
        posMs: hidden ? 0 : posMs,
        state: stuck ? HandoffReply.opening : HandoffReply.nowPlaying);
    return code;
  }

  @override
  Future<HandoffReply?> nowPlaying(String Function(String) urlKey) async =>
      playing;

  @override
  Future<void> release({String to = ''}) async {
    released++;
    releasedTo = to;
    playing = null;
  }

  @override
  void pauseLocal() => paused++;
  @override
  void resumeLocal() => resumed++;
}

class _Trust implements HandoffTrust {
  final tokens = <String, String>{};
  @override
  Future<Set<String>> ids() async => tokens.keys.toSet();
  @override
  Future<String?> tokenFor(String id) async => tokens[id];
  @override
  Future<void> save(String id, String token, {String name = ''}) async =>
      tokens[id] = token;
}

/// Un aparato con la app: recibe (servidor) y envía (cliente).
class _Device {
  _Device(this.name, this.id, {this.pin = '123456', CastTls? tls, _Host? host})
      : host = host ?? _Host() {
    server = CastReceiverServer(
      deviceName: name,
      pin: pin,
      tvId: id,
      tls: tls,
      onIssueToken: issued.add,
      maxCallsPerMinute: 12,
      helloBuilder: v1
          ? null
          : () => CastHello(
              name: name,
              deviceId: id,
              senderId: 'emisor-$id',
              caps: {if (on) CastCap.commands}),
    );
    commands
      ..registerAll(handoffCommands(this.host,
          enabled: () => on, selfId: () => 'emisor-$id'))
      ..registerAll(eventCommands(events));
    events.define(HubTopic.player, (c) => on && c.can('bring'));
    feed = PlayerFeed(events, (_) => this.host.playing?.toJson(),
        interval: const Duration(milliseconds: 40));
    server.onPeerGone.listen(events.unsubscribe);
    server.onCall.listen((e) async {
      requests.add(e.name);
      await e.reply((await commands.dispatch(
              CommandContext(
                  role: role,
                  face: CommandFace.tv,
                  deviceName: e.peer.name,
                  deviceId: e.peer.hello?.deviceId ?? '',
                  urlKey: e.urlKey,
                  connection: e.peer.socket,
                  send: (ev, d) => server.sendEvent(e.peer.socket, ev, d)),
              e.name,
              e.args))
          .toJson());
    });
  }

  final String name, id, pin;
  final _Host host;
  final trust = _Trust();
  final issued = <String>[];
  final requests = <String>[];
  final commands = AppCommands();
  late final events = commands.events;
  late final PlayerFeed feed;

  /// El papel del pase de quien llama.
  CommandRole role = CommandRole.device;
  late final CastReceiverServer server;

  /// «Enviar y traer entre aparatos» encendido.
  bool on = true;

  /// App anterior al relevo: ni saluda.
  static bool v1 = false;
  int stopped = 0;
  int channels = 0;

  Future<void> start() => server.startServer();

  CastDevice get asDevice => CastDevice(
      name: name,
      host: '127.0.0.1',
      port: server.port,
      secure: server.tls != null,
      tvId: id);

  HandoffClient client({int attempts = 3}) => HandoffClient(
        newChannel: () {
          channels++;
          return CastSenderChannel();
        },
        trust: trust,
        identity: HandoffIdentity(name: name, deviceId: 'emisor-$id'),
        attempts: attempts,
        connectTimeout: const Duration(seconds: 1),
        retryPause: const Duration(milliseconds: 150),
        replyTimeout: const Duration(seconds: 3),
      );

  /// El panel de este aparato, con [found] en la red.
  HandoffController controller(
    List<_Device> found, {
    HandoffDraft? draft,
    bool playingHere = true,
  }) =>
      HandoffController(
        mode: draft == null ? HandoffMode.bring : HandoffMode.send,
        draft: draft,
        discover: () async => [for (final d in found) d.asDevice],
        newClient: client,
        host: host,
        positionMs: playingHere ? () => 90000 : null,
        stopLocal: playingHere ? () async => stopped++ : null,
        ownId: id,
        confirmEvery: const Duration(milliseconds: 20),
        confirmFor: const Duration(seconds: 2),
      );

  Future<void> stop() async {
    feed.dispose();
    await server.stop();
    server.dispose();
  }
}

/// Un cliente a mano, para mandar exactamente los bytes que se quieran.
class _Raw {
  _Raw(this.ws) {
    ws.listen((data) {
      final m = decodeMsg(data as String);
      inbox.add(m);
      _arrived.add(null);
    }, onDone: () => closed = true);
  }
  final WebSocket ws;
  final inbox = <Map<String, dynamic>>[];
  final _arrived = StreamController<void>.broadcast();
  bool closed = false;
  SecretKey? key;

  static Future<_Raw> connect(int port) async =>
      _Raw(await WebSocket.connect('ws://127.0.0.1:$port'));

  Future<Map<String, dynamic>> next(String type) async {
    for (var i = 0; i < 300; i++) {
      final at = inbox.indexWhere((m) => m['t'] == type);
      if (at >= 0) return inbox.removeAt(at);
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw TimeoutException('sin «$type»: $inbox');
  }

  Future<bool> pair(String secret, {String name = 'Intruso'}) async {
    final c = await next(MsgType.pairChallenge);
    final k = await CastCrypto.deriveSessionKey(
        secret, base64.decode(c['salt'] as String));
    ws.add(encodeMsg(MsgType.pairProof, {
      'proof':
          await CastCrypto.proof(k, base64.decode(c['nonce'] as String)),
    }));
    final ok = (await next(MsgType.pairResult))['ok'] == true;
    if (!ok) return false;
    key = k;
    ws.add(encodeMsg(
        MsgType.hello, CastHello(name: name, deviceId: 'raw-$name').toJson()));
    await next(MsgType.hello);
    return true;
  }

  Future<String> frame(int n, {Map<String, dynamic>? body, SecretKey? with_}) async =>
      encodeMsg(
          MsgType.cmd,
          await HandoffCodec.seal(with_ ?? key!,
              dir: HandoffCodec.request,
              n: n,
              body: body ??
                  {
                    'm': HandoffCommands.open,
                    'a': {'ref': _movie().toJson()}
                  }));

  Future<HandoffReply> result() async => HandoffReply.fromResult(
      await HandoffCodec.open(key!, await next(MsgType.cmdResult),
          dir: HandoffCodec.response, after: 0));
}

void main() {
  late _Device salon, dormitorio;

  setUp(() async {
    _Device.v1 = false;
    HttpOverrides.global = null;
    salon = _Device('Salón', 'tv-salon', pin: '111111');
    dormitorio = _Device('Dormitorio', 'tv-dormitorio', pin: '222222');
    await salon.start();
    await dormitorio.start();
  });
  tearDown(() async {
    await salon.stop();
    await dormitorio.stop();
  });

  group('enviar', () {
    test('la primera vez pide el código del otro; después abre allí la '
        'película en la misma posición y aquí deja de reproducir', () async {
      final c = dormitorio.controller([salon, dormitorio],
          draft: HandoffDraft(_movie()));
      await c.start();
      expect([for (final d in c.devices) d.name], ['Salón'],
          reason: 'no se ofrece a sí mismo');
      expect(c.isTrusted(c.devices.single), isFalse);

      await c.choose(c.devices.single);
      expect(c.phase, HandoffPhase.pin);
      expect(salon.host.opened, isEmpty, reason: 'sin emparejar no abre nada');

      await c.submitPin('000000');
      expect(c.phase, HandoffPhase.pin);
      expect(c.wrongPin, isTrue);
      expect(salon.host.opened, isEmpty);

      await c.submitPin('111111');
      expect(c.phase, HandoffPhase.done);
      expect(c.outcome!.code, HandoffCode.opened);
      expect(c.outcome!.device, 'Salón');
      final got = salon.host.opened.single;
      expect(got.ref.id, '4711');
      expect(got.ref.contentType, 'vod');
      expect(got.posMs, 90000);
      expect(got.from, 'Dormitorio');
      // La cuenta tiene pocas conexiones: el origen suelta la suya.
      expect(dormitorio.host.paused, 1);
      expect(dormitorio.stopped, 1);
      expect(dormitorio.host.resumed, 0);
      expect(dormitorio.trust.tokens.keys, ['tv-salon']);
      c.dispose();
    });

    test('ya emparejados no vuelve a pedir código', () async {
      final first = dormitorio.controller([salon],
          draft: HandoffDraft(_movie()));
      await first.start();
      await first.choose(first.devices.single);
      await first.submitPin('111111');
      first.dispose();

      final c = dormitorio.controller([salon],
          draft: HandoffDraft(_movie('9')));
      await c.start();
      expect(c.isTrusted(c.devices.single), isTrue);
      await c.choose(c.devices.single);
      expect(c.outcome!.code, HandoffCode.opened);
      expect(salon.host.opened.last.ref.id, '9');
      expect(salon.issued, hasLength(1), reason: 'un solo emparejamiento');
      c.dispose();
    });

    test('desde la ficha (nada sonando aquí) no hay nada que parar', () async {
      final c = dormitorio.controller([salon],
          draft: HandoffDraft(_movie()), playingHere: false);
      expect(c.stopsHere, isFalse);
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.opened);
      expect(salon.host.opened.single.posMs, 0);
      expect(dormitorio.host.paused, 0);
      c.dispose();
    });

    test('el otro no tiene esa lista: lo dice, y aquí sigue reproduciendo',
        () async {
      salon.host.sources = {castSourceKey(url: 'http://otro', username: 'x')};
      final c = dormitorio.controller([salon], draft: HandoffDraft(_movie()));
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.noSource);
      expect(c.outcome!.ok, isFalse);
      expect(salon.host.opened, isEmpty);
      expect(dormitorio.stopped, 0);
      expect(dormitorio.host.resumed, 1, reason: 'se reanuda lo pausado');
      c.dispose();
    });

    test('tiene la lista pero no el título: no encontrado', () async {
      final c = dormitorio.controller([salon],
          draft: HandoffDraft(_movie('31337')));
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.notFound);
      expect(dormitorio.stopped, 0);
      c.dispose();
    });

    test('protegido con PIN parental en el otro: se pide allí y aquí no se '
        'corta', () async {
      salon.host.parental = true;
      final c = dormitorio.controller([salon], draft: HandoffDraft(_movie()));
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.parental);
      expect(salon.host.opened, isEmpty);
      expect(dormitorio.stopped, 0);
      expect(dormitorio.host.resumed, 1);
      c.dispose();
    });

    test('lista M3U: el otro lo encuentra por la huella de la dirección, que '
        'nunca viaja', () async {
      const address = '$_url/$_user/$_pass/77.ts';
      await salon.stop();
      salon = _Device('Salón', 'tv-salon',
          pin: '111111', host: _Host(ids: {}, m3u: ['$_url/x/y/1.ts', address]));
      await salon.start();
      final c = dormitorio.controller([salon],
          draft: HandoffDraft(
              HandoffRef(contentType: 'live', title: 'La 1', source: _source),
              url: address));
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.opened);
      final wire = jsonEncode(salon.host.opened.single.ref.toJson());
      for (final secret in [_user, _pass, 'proveedor', '77.ts', 'http']) {
        expect(wire.contains(secret), isFalse, reason: secret);
      }
      c.dispose();
    });
  });

  group('envíos cruzados', () {
    setUp(HandoffOutgoing.reset);

    test('A→B y B→A a la vez acaban en UN flujo: sigue el del aparato de id '
        'menor; el otro recibe «busy» y se queda con lo que le llegó',
        () async {
      final d = dormitorio.client(), s = salon.client();
      expect(await d.connect(salon.asDevice), HandoffLink.needsPin);
      expect(await d.pair('111111'), HandoffLink.ready);
      expect(await s.connect(dormitorio.asDevice), HandoffLink.needsPin);
      expect(await s.pair('222222'), HandoffLink.ready);
      expect(d.peerSenderId, 'emisor-tv-salon',
          reason: 'el receptor dice con qué id envía él');

      // 'emisor-tv-dormitorio' < 'emisor-tv-salon': sigue el del dormitorio.
      final both =
          await Future.wait([d.push(_movie('4711')), s.push(_movie('9'))]);
      expect(both[0].code, HandoffCode.opened);
      expect(both[1].code, HandoffCode.busy);
      expect(salon.host.opened.single.ref.id, '4711');
      expect(dormitorio.host.opened, isEmpty,
          reason: 'un solo flujo: en el dormitorio no se abrió nada');
      expect(HandoffOutgoing.sendingTo('emisor-tv-salon'), isFalse);

      // Sin cruce, el salón envía al dormitorio como siempre.
      expect((await s.push(_movie('9'))).code, HandoffCode.opened);
      expect(dormitorio.host.opened.single.ref.id, '9');
      await d.close();
      await s.close();
    });

    test('la regla, suelta: solo rechaza quien tiene el id menor y está '
        'enviando justo a quien le envía', () {
      HandoffOutgoing.begin('b');
      expect(HandoffOutgoing.refusesFrom('b', 'a'), isTrue);
      expect(HandoffOutgoing.refusesFrom('b', 'c'), isFalse, reason: 'cede');
      expect(HandoffOutgoing.refusesFrom('x', 'a'), isFalse, reason: 'otro');
      expect(HandoffOutgoing.refusesFrom('', 'a'), isFalse);
      expect(HandoffOutgoing.refusesFrom('b', ''), isFalse);
      HandoffOutgoing.end('b');
      expect(HandoffOutgoing.refusesFrom('b', 'a'), isFalse);
    });
  });

  group('traer aquí', () {
    test('lo que se ve en el otro sigue aquí en su posición, y el otro lo '
        'suelta cuando aquí ya se ve', () async {
      salon.host.playing = HandoffReply(HandoffCode.playing,
          ref: _movie('9'), posMs: 1234567);
      final c = dormitorio.controller([salon]);
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.opened);
      expect(salon.host.released, 1);
      expect(salon.host.releasedTo, 'Dormitorio');
      final here = dormitorio.host.opened.single;
      expect(here.ref.id, '9');
      expect(here.posMs, 1234567);
      c.dispose();
    });

    test('si aquí no está esa lista, el otro sigue como estaba', () async {
      salon.host.playing =
          HandoffReply(HandoffCode.playing, ref: _movie(), posMs: 5000);
      dormitorio.host.sources = {};
      final c = dormitorio.controller([salon]);
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.noSource);
      expect(salon.host.released, 0);
      expect(salon.host.playing, isNotNull);
      expect(dormitorio.host.opened, isEmpty);
      c.dispose();
    });

    test('nada sonando en el otro', () async {
      final c = dormitorio.controller([salon]);
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.nothing);
      expect(salon.host.released, 0);
      c.dispose();
    });
  });

  group('confianza, versiones y aparatos que no contestan', () {
    Future<void> pairOnce() async {
      final c = dormitorio.controller([salon], draft: HandoffDraft(_movie()));
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('111111');
      expect(c.outcome!.code, HandoffCode.opened);
      c.dispose();
    }

    test('olvidado en el otro: el token deja de valer y vuelve a pedir código',
        () async {
      await pairOnce();
      salon.server.revokeToken(salon.issued.single);
      final c = dormitorio.controller([salon], draft: HandoffDraft(_movie()));
      await c.start();
      await c.choose(c.devices.single);
      expect(c.phase, HandoffPhase.pin);
      expect(salon.host.opened, hasLength(1), reason: 'solo el de antes');
      c.dispose();
    });

    test('apagado en el otro: no lo anuncia y, si aun así llega, contesta '
        '«apagado»', () async {
      await pairOnce();
      salon.on = false;
      final c = dormitorio.controller([salon], draft: HandoffDraft(_movie()));
      await c.start();
      await c.choose(c.devices.single);
      expect(c.outcome!.code, HandoffCode.unsupported);
      expect(dormitorio.stopped, 1, reason: 'solo el envío de antes');

      // Un aparato que se salta el anuncio.
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair(salon.issued.single), isTrue);
      raw.ws.add(await raw.frame(1));
      expect((await raw.result()).code, HandoffCode.off);
      expect(salon.host.opened, hasLength(1));
      await raw.ws.close();
      c.dispose();
    });

    test('el otro tiene una app anterior al relevo: se dice, sin esperas',
        () async {
      _Device.v1 = true;
      final viejo = _Device('Cocina', 'tv-cocina', pin: '333333');
      await viejo.start();
      addTearDown(viejo.stop);
      final c = dormitorio.controller([viejo], draft: HandoffDraft(_movie()));
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('333333');
      expect(c.outcome!.code, HandoffCode.unsupported);
      expect(dormitorio.stopped, 0);
      c.dispose();
    });

    test('un mensaje de una versión más nueva se contesta «versión»', () async {
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair('111111'), isTrue);
      raw.ws.add(encodeMsg(MsgType.cmd, {
        'box': await CastCrypto.encryptJson(raw.key!, {
          'v': kHandoffVersion + 1,
          'dir': HandoffCodec.request,
          'n': 1,
          'm': 'teletransporte.total',
        }),
      }));
      expect((await raw.result()).code, HandoffCode.version);
      expect(salon.host.opened, isEmpty);
      await raw.ws.close();
    });

    test('una orden que esta versión no tiene se contesta «desconocida»; una '
        'que el papel no puede usar, «prohibida»', () async {
      salon.commands.register(AppCommand(
          name: 'backup.read',
          roles: const {CommandRole.owner},
          run: (_, __) => const CommandResult.ok({'secreto': 1})));
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair('111111'), isTrue);
      raw.ws.add(await raw.frame(1, body: {'m': 'tracks.set'}));
      expect((await raw.result()).code, CommandError.unknown);
      raw.ws.add(await raw.frame(2, body: {'m': 'backup.read'}));
      expect((await raw.result()).code, CommandError.forbidden);
      raw.ws.add(await raw.frame(3,
          body: {'m': HandoffCommands.open, 'a': {'ref': 'http://x/1'}}));
      expect((await raw.result()).code, CommandError.bad);
      expect(salon.host.opened, isEmpty);
      await raw.ws.close();
    });

    test('dormido o fuera de la red: reintentos acotados y «no responde»',
        () async {
      final port = salon.server.port;
      await salon.server.stop();
      final c = dormitorio.controller([], draft: HandoffDraft(_movie()));
      final before = dormitorio.channels;
      await c.choose(CastDevice(
          name: 'Salón',
          host: '127.0.0.1',
          port: port,
          secure: false,
          tvId: 'tv-salon'));
      expect(c.outcome!.code, HandoffCode.unreachable);
      expect(dormitorio.channels - before, 3, reason: 'tres intentos, no más');
      expect(dormitorio.stopped, 0);
      expect(dormitorio.host.paused, 0);
      c.dispose();
    });

    test('tarda en despertar: un reintento lo alcanza', () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final tarde = _Device('Terraza', 'tv-terraza', pin: '444444');
      addTearDown(tarde.stop);
      unawaited(Future<void>.delayed(const Duration(milliseconds: 120),
          () => tarde.server.startServer(preferredPort: port)));
      final c = dormitorio.controller([], draft: HandoffDraft(_movie()));
      await c.choose(CastDevice(
          name: 'Terraza', host: '127.0.0.1', port: port, secure: false));
      expect(c.phase, HandoffPhase.pin);
      c.dispose();
    });

    test('una TV no se envía a sí misma', () async {
      final c = dormitorio.controller([], draft: HandoffDraft(_movie()));
      await c.choose(dormitorio.asDevice);
      expect(c.outcome!.code, HandoffCode.self);
      expect(dormitorio.host.opened, isEmpty);
      c.dispose();
    });

    test('por wss con el certificado del otro fijado', () async {
      final tls = CastTls.generate();
      final seguro = _Device('Despacho', 'tv-despacho', pin: '555555', tls: tls);
      await seguro.start();
      addTearDown(seguro.stop);
      final c = dormitorio.controller([seguro], draft: HandoffDraft(_movie()));
      await c.start();
      await c.choose(c.devices.single);
      await c.submitPin('555555');
      expect(c.outcome!.code, HandoffCode.opened);
      expect(seguro.host.opened.single.from, 'Dormitorio');
      c.dispose();
    });
  });

  group('avisos en tiempo real', () {
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 200 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ok(), isTrue);
    }

    test('quien se suscribe a «player» recibe lo que se ve y sus cambios, '
        'autenticado; al irse deja de alimentarse', () async {
      final client = dormitorio.client();
      expect(await client.connect(salon.asDevice), HubLink.needsPin);
      expect(await client.pair('111111'), HubLink.ready);
      final got = <Map<String, dynamic>>[];
      client.events.listen(got.add);
      expect(salon.events.hasSubscribers(HubTopic.player), isFalse);
      final r = await client.call(
          EventCommands.subscribe, {'topics': [HubTopic.player, 'inventado']});
      expect(r['ok'], isTrue);
      expect((r['r'] as Map)['topics'], [HubTopic.player]);

      await until(() => got.isNotEmpty);
      expect(got.single['ev'], HubTopic.player);
      expect(got.single['d'], isEmpty, reason: 'nada sonando');

      salon.host.playing =
          HandoffReply(HandoffCode.playing, ref: _movie('9'), posMs: 1000);
      await until(() => got.length == 2);
      final d = got.last['d'] as Map;
      expect(d['code'], HandoffCode.playing);
      expect((d['ref'] as Map)['id'], '9');
      expect(d['pos'], 1000);

      // Sin cambios no se repite.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(got, hasLength(2));

      await client.close();
      await until(() => !salon.events.hasSubscribers(HubTopic.player));
    });

    test('una visita no puede suscribirse', () async {
      salon.role = CommandRole.guest;
      final client = dormitorio.client();
      await client.connect(salon.asDevice);
      await client.pair('111111');
      final r = await client
          .call(EventCommands.subscribe, {'topics': [HubTopic.player]});
      expect(r['ok'], isFalse);
      expect(r['e'], CommandError.forbidden);
      expect(salon.events.hasSubscribers(HubTopic.player), isFalse);
      await client.close();
    });
  });

  group('el origen solo suelta cuando el destino YA reproduce', () {
    test('mientras el destino dice «abriendo», el envío no se da por hecho',
        () async {
      final client = dormitorio.client();
      await client.connect(salon.asDevice);
      await client.pair('111111');
      var done = false;
      salon.host.stuck = true;
      final sent = client
          .push(_movie(), every: const Duration(milliseconds: 20))
          .then((r) {
        done = true;
        return r;
      });
      for (var i = 0; i < 50 && salon.host.opened.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      salon.host.playing = HandoffReply(HandoffCode.playing,
          ref: _movie(), state: HandoffReply.opening);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(done, isFalse, reason: 'aún no se ve nada allí');
      salon.host.playing = HandoffReply(HandoffCode.playing,
          ref: _movie(), state: HandoffReply.nowPlaying);
      expect((await sent).code, HandoffCode.opened);
      expect(salon.host.released, 0);
      await client.close();
    });

    test('el destino reproduce lo enviado pero no lo cuenta (lo tiene oculto): '
        'dice «reproduce» sin referencia, y el envío se da por hecho sin '
        'pedirle que lo suelte', () async {
      final client = dormitorio.client();
      await client.connect(salon.asDevice);
      await client.pair('111111');
      salon.host.hidden = true;
      final r = await client.push(_movie(),
          confirmWithin: const Duration(milliseconds: 300),
          every: const Duration(milliseconds: 20));
      expect(r.code, HandoffCode.opened);
      expect(salon.host.released, 0);
      // Y no hay nada que traerse de ahí.
      expect((await client.pull()).code, HandoffCode.nothing);
      final raw = await client.playingNow();
      expect(raw.untold, isTrue);
      expect(raw.reallyPlaying, isTrue);
      await client.close();
    });

    test('si no llega a verse a tiempo: se le pide que lo suelte y el origen '
        'sigue con lo suyo', () async {
      final client = dormitorio.client();
      await client.connect(salon.asDevice);
      await client.pair('111111');
      salon.host.stuck = true;
      // Por debajo del freno del receptor (20 órdenes por segundo): a 20 ms
      // la petición de soltar podía caer en el freno (`rate`) y no llegar.
      final r = await client.push(_movie(),
          confirmWithin: const Duration(milliseconds: 400),
          every: const Duration(milliseconds: 70));
      expect(r.code, HandoffCode.timeout);
      expect(salon.host.released, 1);
      await client.close();
    });
  });

  group('canario por el canal cifrado', () {
    test('una orden o un aviso con algo del proveedor no cruza el cable',
        () async {
      const secret = 'clave-canario-9';
      salon.commands
        ..secrets = (() => [secret])
        ..register(AppCommand(
            name: 'fuga.total',
            roles: CommandRoles.everyone,
            run: (_, __) => const CommandResult.ok(
                {'u': 'http://proveedor.example/live/u/clave-canario-9/1.ts'})));
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair('111111'), isTrue);
      raw.ws.add(await raw.frame(1, body: {'m': 'fuga.total'}));
      final clear = await HandoffCodec.open(
          raw.key!, await raw.next(MsgType.cmdResult),
          dir: HandoffCodec.response, after: 0);
      expect(clear['ok'], isFalse);
      expect('$clear', isNot(contains('canario')));
      expect('$clear', isNot(contains('://')));
      await raw.ws.close();
    });
  });

  group('intrusos', () {
    test('sin emparejar: ni abre, ni se le cuenta lo que se ve', () async {
      salon.host.playing =
          HandoffReply(HandoffCode.playing, ref: _movie(), posMs: 1);
      final raw = await _Raw.connect(salon.server.port);
      await raw.next(MsgType.pairChallenge);
      final guess = await CastCrypto.deriveSessionKey('000000', [1, 2, 3]);
      raw.ws.add(await raw.frame(1, with_: guess));
      raw.ws.add(await raw.frame(2,
          with_: guess, body: {'m': HandoffCommands.now}));
      expect((await raw.next(MsgType.error))['e'], 'not_paired');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(raw.inbox.where((m) => m['t'] == MsgType.cmdResult), isEmpty);
      expect(salon.host.opened, isEmpty);
      expect(salon.requests, isEmpty);
      await raw.ws.close();
    });

    test('emparejado con código equivocado tampoco', () async {
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair('999999'), isFalse);
      raw.ws.add(await raw.frame(1,
          with_: await CastCrypto.deriveSessionKey('999999', [1])));
      expect((await raw.next(MsgType.error))['e'], 'not_paired');
      expect(salon.requests, isEmpty);
      await raw.ws.close();
    });

    test('suplantación: un emparejado no puede fabricar mensajes con otra '
        'clave, ni en claro', () async {
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair('111111'), isTrue);
      raw.ws.add(await raw.frame(1,
          with_: await CastCrypto.deriveSessionKey('111111', [9, 9])));
      expect((await raw.next(MsgType.error))['e'], 'cmd');
      raw.ws.add(encodeMsg(MsgType.cmd, {
        'm': HandoffCommands.open,
        'a': {'ref': _movie().toJson()},
        'n': 5,
        'dir': HandoffCodec.request,
      }));
      expect((await raw.next(MsgType.error))['e'], 'cmd');
      expect(salon.host.opened, isEmpty);
      expect(salon.requests, isEmpty);
      await raw.ws.close();
    });

    test('repetición: el mismo mensaje dos veces abre una sola', () async {
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair('111111'), isTrue);
      final frame = await raw.frame(1);
      raw.ws.add(frame);
      expect((await raw.result()).code, HandoffCode.opened);
      raw.ws.add(frame);
      expect((await raw.next(MsgType.error))['e'], 'cmd');
      // Uno nuevo con un contador ya usado tampoco.
      raw.ws.add(await raw.frame(1));
      expect((await raw.next(MsgType.error))['e'], 'cmd');
      expect(salon.host.opened, hasLength(1));
      await raw.ws.close();
    });

    test('repetición en otra conexión del mismo aparato: no vale', () async {
      final one = await _Raw.connect(salon.server.port);
      expect(await one.pair('111111'), isTrue);
      final captured = await one.frame(1);
      one.ws.add(captured);
      expect((await one.result()).code, HandoffCode.opened);
      await one.ws.close();

      final two = await _Raw.connect(salon.server.port);
      expect(await two.pair(salon.issued.single), isTrue,
          reason: 'mismo aparato, con su token');
      two.ws.add(captured);
      expect((await two.next(MsgType.error))['e'], 'cmd');
      expect(salon.host.opened, hasLength(1));
      await two.ws.close();
    });

    test('reflejo: la respuesta del otro devuelta como petición no pasa',
        () async {
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair('111111'), isTrue);
      raw.ws.add(await raw.frame(1, body: {'m': HandoffCommands.now}));
      final answer = await raw.next(MsgType.cmdResult);
      raw.ws.add(encodeMsg(MsgType.cmd, {'box': answer['box']}));
      expect((await raw.next(MsgType.error))['e'], 'cmd');
      expect(salon.requests, hasLength(1));
      await raw.ws.close();
    });

    test('una respuesta falsa no engaña a quien envía: se queda sin '
        'respuesta y aquí sigue', () async {
      // Un aparato que se hace pasar por el Salón: acepta cualquier prueba y
      // contesta «abierto» sin tener la clave.
      final fake = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => fake.close(force: true));
      final seen = <String>[];
      fake.listen((req) async {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.add(encodeMsg(MsgType.pairChallenge, {
          'salt': base64.encode(List.filled(16, 1)),
          'nonce': base64.encode(List.filled(16, 2)),
          'device': 'Salón',
          'tvId': 'tv-salon',
          'certfp': '',
        }));
        ws.listen((data) async {
          seen.add(data as String);
          final m = decodeMsg(data);
          if (m['t'] == MsgType.pairProof) {
            ws.add(encodeMsg(MsgType.pairResult, {'ok': true, 'pv': 2}));
          } else if (m['t'] == MsgType.hello) {
            ws.add(encodeMsg(
                MsgType.hello,
                const CastHello(
                    name: 'Salón',
                    deviceId: 'tv-salon',
                    caps: {CastCap.commands}).toJson()));
          } else if (m['t'] == MsgType.cmd) {
            ws.add(encodeMsg(MsgType.cmdResult, {
              'box': await CastCrypto.encryptJson(
                  await CastCrypto.deriveSessionKey('x', [1]), {
                'v': 1,
                'dir': HandoffCodec.response,
                'n': 1,
                're': 1,
                'ok': true,
                'r': {'code': HandoffCode.opened},
              }),
            }));
            ws.add(encodeMsg(MsgType.cmdResult,
                {'ok': true, 'r': {'code': HandoffCode.opened}, 're': 1, 'n': 2}));
          }
        });
      });
      dormitorio.trust.tokens['tv-salon'] = base64.encode(List.filled(32, 5));
      final c = dormitorio.controller([], draft: HandoffDraft(_movie()));
      await c.choose(CastDevice(
          name: 'Salón',
          host: '127.0.0.1',
          port: fake.port,
          secure: false,
          tvId: 'tv-salon'));
      expect(c.outcome!.code, HandoffCode.timeout);
      expect(c.outcome!.ok, isFalse);
      expect(dormitorio.stopped, 0, reason: 'no se corta lo de aquí');
      expect(dormitorio.host.resumed, 1);
      // Y el impostor no ha podido leer qué se enviaba.
      final all = seen.join();
      expect(all.contains('4711'), isFalse);
      expect(all.contains('Dune'), isFalse);
      expect(all.contains(_source), isFalse);
      c.dispose();
    });

    test('demasiadas peticiones seguidas: se frenan sin llegar a la app',
        () async {
      final raw = await _Raw.connect(salon.server.port);
      expect(await raw.pair('111111'), isTrue);
      final codes = <String>[];
      for (var n = 1; n <= 14; n++) {
        raw.ws.add(await raw.frame(n, body: {'m': HandoffCommands.now}));
        codes.add((await raw.result()).code);
      }
      expect(codes.take(12), everyElement(HandoffCode.nothing));
      expect(codes.skip(12), everyElement(CommandError.rate));
      expect(salon.requests, hasLength(12));
      await raw.ws.close();
    });
  });
}
