// Batería de contrato (B7): la MISMA orden pedida por la puerta cifrada (otro
// aparato con la app) y por la puerta HTTP (un navegador) contesta lo mismo,
// salvo lo que el contrato dice que cambia: el papel. Un registro, dos puertas.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/event_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_client.dart';
import 'package:rensi_iptv/services/local_hub/hub_events.dart';
import 'package:rensi_iptv/services/local_hub/hub_gate.dart';
import 'package:rensi_iptv/services/local_hub/hub_sessions.dart';
import 'package:rensi_iptv/services/local_hub/lan_listener.dart';

class _Host implements HandoffHost {
  HandoffReply? playing;
  int opened = 0, released = 0;
  @override
  Future<String> canOpen(HandoffRef ref, String Function(String) urlKey) async =>
      HandoffCode.opened;
  @override
  Future<String> open(HandoffRef ref,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = ''}) async {
    opened++;
    return ref.id == 'oculto' ? HandoffCode.notFound : HandoffCode.opened;
  }

  @override
  Future<HandoffReply?> nowPlaying(String Function(String) urlKey) async =>
      playing;
  @override
  Future<void> release({String to = ''}) async => released++;
  @override
  void pauseLocal() {}
  @override
  void resumeLocal() {}
}

class _Trust implements HubTrust {
  final tokens = <String, String>{};
  @override
  Future<Set<String>> ids() async => tokens.keys.toSet();
  @override
  Future<String?> tokenFor(String id) async => tokens[id];
  @override
  Future<void> save(String id, String token, {String name = ''}) async =>
      tokens[id] = token;
}

final _source = castSourceKey(url: 'http://h', username: 'u');
Map<String, dynamic> _ref([String id = '7']) =>
    HandoffRef(contentType: 'vod', id: id, source: _source).toJson();

void main() {
  late AppCommands commands;
  late HubSessions sessions;
  late _Host host;
  late CastReceiverServer server;
  late LanListener lan;
  late HubGate gate;
  late HubClient app;
  late WebSocket web;
  late StreamIterator<dynamic> webIn;
  late HttpClient http;
  var on = true;
  var locked = false;
  var nextId = 0;

  setUp(() async {
    HttpOverrides.global = null;
    on = true;
    locked = false;
    host = _Host();
    commands = AppCommands()
      ..registerAll(handoffCommands(host, enabled: () => on))
      ..locked = (() async => locked)
      ..secrets = (() => ['clave-canario-9']);
    commands
      ..registerAll(eventCommands(commands.events))
      ..register(AppCommand(
          name: 'fuga.total',
          roles: CommandRoles.everyone,
          run: (_, __) async => const CommandResult.ok(
              {'u': 'http://x.example/u/clave-canario-9'})))
      ..register(AppCommand(
          name: 'solo.aparatos',
          roles: CommandRoles.devices,
          run: (_, __) async => const CommandResult.ok({'si': true})))
      ..events.define(HubTopic.player, (c) => on && c.can(HubPermission.bring));
    late final HubGate g;
    sessions = HubSessions(onRevoked: (t) {
      server.revokeToken(t);
      g.dropToken(t);
    });

    // Puerta cifrada.
    server = CastReceiverServer(
      deviceName: 'Salón',
      pin: '123456',
      tvId: 'salon',
      onIssueToken: (t) => sessions.add(t),
      helloBuilder: () =>
          CastHello(name: 'Salón', deviceId: 'salon', caps: {CastCap.commands}),
    );
    server.onCall.listen((e) async {
      CommandContext? context() {
        final s = sessions.find(e.peer.token);
        if (s == null || s.role != CommandRole.device) return null;
        return CommandContext(
            role: s.role,
            face: CommandFace.app,
            deviceName: e.peer.name,
            allowed: s.allowed,
            urlKey: e.urlKey,
            connection: e.peer.socket,
            send: (ev, d) => server.sendEvent(e.peer.socket, ev, d),
            refresh: context);
      }

      final c = context();
      await e.reply((c == null
              ? const CommandResult.error(CommandError.forbidden)
              : await commands.dispatch(c, e.name, e.args))
          .toJson());
    });
    await server.startServer();
    app = HubClient(
        newChannel: CastSenderChannel.new,
        trust: _Trust(),
        identity: const HubIdentity(name: 'Móvil', deviceId: 'movil'),
        connectTimeout: const Duration(seconds: 1),
        replyTimeout: const Duration(seconds: 3));
    expect(
        await app.connect(CastDevice(
            name: 'Salón',
            host: '127.0.0.1',
            port: server.port,
            secure: false,
            tvId: 'salon')),
        HubLink.needsPin);
    expect(await app.pair('123456'), HubLink.ready);

    // Puerta HTTP.
    gate = g = HubGate(commands: commands, sessions: sessions);
    lan = (await LanListener.open(addresses: [InternetAddress.loopbackIPv4]))!;
    lan.requests.listen(gate.handle);
    final base = lan.bases().single;
    final origin = 'http://${base.host}:${base.port}';
    http = HttpClient();
    final invite = gate.invite();
    final req = await http.postUrl(base.replace(path: '/api/v1/pair'));
    req.headers
      ..set('origin', origin)
      ..set('content-type', 'application/json');
    req.add(utf8.encode(jsonEncode({'s': invite.secret, 'name': 'Portátil'})));
    final res = await req.close();
    expect(res.statusCode, 200);
    final cookie =
        res.headers[HttpHeaders.setCookieHeader]!.first.split(';').first;
    await res.drain<void>();
    web = await WebSocket.connect('ws://${base.host}:${base.port}/api/v1/ws',
        headers: {'cookie': cookie, 'origin': origin});
    webIn = StreamIterator<dynamic>(web);
  });

  tearDown(() async {
    await app.close();
    await web.close();
    http.close(force: true);
    await gate.close();
    await lan.close();
    await server.stop();
    server.dispose();
    commands.events.dispose();
    sessions.dispose();
  });

  Map<String, dynamic> shape(Map<dynamic, dynamic> r) => {
        'ok': r['ok'],
        if (r['e'] != null) 'e': r['e'],
        if (r['r'] != null) 'r': r['r'],
      };

  Future<Map<String, dynamic>> viaApp(String m,
          [Map<String, dynamic> a = const {}]) async =>
      shape(await app.call(m, a));

  Future<Map<String, dynamic>> viaWeb(String m,
      [Map<String, dynamic> a = const {}]) async {
    final i = ++nextId;
    web.add(jsonEncode({'i': i, 'm': m, if (a.isNotEmpty) 'a': a}));
    while (await webIn.moveNext()) {
      final j = jsonDecode(webIn.current as String) as Map<String, dynamic>;
      if (j['i'] == i) return shape(j);
    }
    throw StateError('socket cerrado');
  }

  test('lo mismo por las dos puertas: éxito, argumentos malos, desconocida, '
      'no encontrado, nada sonando, retirar lo que no hay y lo que suena',
      () async {
    final cases = <(String, Map<String, dynamic>)>[
      (HandoffCommands.open, {'ref': _ref()}),
      (HandoffCommands.open, {'ref': _ref('oculto')}),
      (HandoffCommands.open, {}),
      (HandoffCommands.open, {'ref': 'http://h/movie/u/p/7.mkv'}),
      (HandoffCommands.open, {'ref': _ref(), 'pos': 'mucho'}),
      (HandoffCommands.now, {}),
      (HandoffCommands.release, {}),
      (HandoffCommands.cancel, {'id': 'no-hay'}),
      ('no.existe', {}),
      ('fuga.total', {}),
      (EventCommands.unsubscribe, {}),
    ];
    for (final (m, a) in cases) {
      expect(await viaWeb(m, a), await viaApp(m, a), reason: '$m $a');
    }
    expect((await viaWeb('fuga.total')).toString(),
        isNot(contains('clave-canario-9')));
    host.playing = HandoffReply(HandoffCode.playing,
        ref: HandoffRef.fromJson(_ref()), posMs: 9000, state: 'playing');
    expect(await viaWeb(HandoffCommands.now), await viaApp(HandoffCommands.now));
    expect((await viaWeb(HandoffCommands.now))['r'],
        containsPair('st', 'playing'));
  });

  test('lo que SÍ cambia con la puerta: el papel', () async {
    expect((await viaApp('solo.aparatos'))['ok'], isTrue);
    expect((await viaWeb('solo.aparatos'))['e'], CommandError.forbidden);
  });

  test('las reglas de la base valen igual por las dos: interruptor, bloqueo '
      'con PIN y permisos del pase', () async {
    on = false;
    expect((await viaApp(HandoffCommands.now))['e'], CommandError.off);
    expect((await viaWeb(HandoffCommands.now))['e'], CommandError.off);
    on = true;
    locked = true;
    expect((await viaApp(HandoffCommands.now))['e'], CommandError.locked);
    expect((await viaWeb(HandoffCommands.now))['e'], CommandError.locked);
    locked = false;
    for (final s in sessions.all) {
      sessions.setAllowed(s.id, {HubPermission.send});
    }
    for (final via in [viaApp, viaWeb]) {
      expect((await via(HandoffCommands.now))['e'], CommandError.forbidden);
      expect((await via(HandoffCommands.open, {'ref': _ref()}))['ok'], isTrue);
      expect(
          (await via(EventCommands.subscribe, {
            'topics': [HubTopic.player]
          }))['e'],
          CommandError.forbidden);
    }
  });

  test('«Olvidar» corta las dos puertas', () async {
    sessions.revokeAll();
    expect(await webIn.moveNext().timeout(const Duration(seconds: 3)), isFalse);
    expect((await app.call(HandoffCommands.now))['ok'], isNot(true));
    expect(host.released, 0);
  });
}
