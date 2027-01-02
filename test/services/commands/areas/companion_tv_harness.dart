// Una TV de verdad en 127.0.0.1 para las pruebas del compañero: el mismo
// servidor del envío teléfono → TV, con el registro de órdenes y una app de
// mentira debajo (companion_fakes.dart).
import 'dart:io';

import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';
import 'package:rensi_iptv/services/commands/areas/event_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_events.dart';
import 'package:rensi_iptv/services/local_hub/hub_client.dart';

import 'companion_fakes.dart';

class MemoryTrust implements HubTrust {
  final tokens = <String, String>{};
  final names = <String, String>{};
  @override
  Future<Set<String>> ids() async => tokens.keys.toSet();
  @override
  Future<String?> tokenFor(String id) async => tokens[id];
  @override
  Future<void> save(String id, String token, {String name = ''}) async {
    tokens[id] = token;
    names[id] = name;
  }
}

class TvDevice {
  TvDevice(
    this.name,
    this.id, {
    this.pin = '123456',
    this.commandsCap = true,
    int maxCallsPerSecond = 20,
    int maxCallsPerMinute = 300,
    List<AppCommand> extra = const [],
  }) {
    registry
      ..registerAll(app.commands)
      ..registerAll(eventCommands(registry.events))
      ..registerAll(extra);
    for (final topic in HubTopic.all) {
      registry.events.define(topic, (c) => app.switchOn);
    }
    _maxPerSecond = maxCallsPerSecond;
    _maxPerMinute = maxCallsPerMinute;
  }

  final String name, id, pin;

  /// Anuncia que atiende órdenes. false = app anterior al servicio.
  bool commandsCap;
  final app = FakeTv();
  final registry = AppCommands();
  final issued = <String>[];
  final requests = <String>[];
  final sockets = <WebSocket>[];
  late int _maxPerSecond, _maxPerMinute;
  CastReceiverServer? server;
  int _port = 0;
  int get port => _port;

  /// Retraso artificial antes de contestar cada orden.
  Duration delay = Duration.zero;

  Future<void> start({int? onPort}) async {
    final s = server = CastReceiverServer(
      deviceName: name,
      pin: pin,
      tvId: id,
      knownTokens: List.of(issued),
      onIssueToken: issued.add,
      maxCallsPerSecond: _maxPerSecond,
      maxCallsPerMinute: _maxPerMinute,
      helloBuilder: () => CastHello(
          name: name, deviceId: id, caps: {if (commandsCap) CastCap.commands}),
    );
    s.onPeerReady.listen((p) => sockets.add(p.socket));
    s.onCall.listen((e) async {
      requests.add(e.name);
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      await e.reply((await registry.dispatch(
              CommandContext(
                  role: CommandRole.device,
                  face: CommandFace.app,
                  deviceId: e.peer.hello?.deviceId ?? '',
                  deviceName: e.peer.name,
                  urlKey: e.urlKey,
                  connection: e.peer.socket,
                  send: (event, data) async =>
                      server?.sendEvent(e.peer.socket, event, data)),
              e.name,
              e.args))
          .toJson());
    });
    await s.startServer(preferredPort: onPort ?? 0);
    _port = s.port;
  }

  /// Avisa a todos los emparejados.
  Future<void> emit(String event, Map<String, dynamic> data) async {
    for (final ws in List.of(sockets)) {
      await server?.sendEvent(ws, event, data);
    }
  }

  /// Como hace la app: avisa a los suscritos del campo con el foco.
  Future<void> publishText() => registry.events
      .publish(HubTopic.text, (c) => textStateOf(app.field?.target, c.role));

  /// Y de lo que se ve (o de que ya no se ve nada).
  Future<void> publishPlayer() =>
      registry.events.publish(HubTopic.player, (c) async {
        final s = await app.player.snapshot((_) => '');
        return s == null ? const {} : {...s.toWire(), 'playing': s.playing};
      });

  /// «Olvidar este móvil» en la TV.
  void forgetAll() {
    for (final t in List.of(issued)) {
      server?.revokeToken(t);
    }
    issued.clear();
  }

  CastDevice get asDevice =>
      CastDevice(
          name: name,
          host: '127.0.0.1',
          port: _port,
          tvId: id,
          secure: false);

  HubClient client(
    MemoryTrust trust, {
    int attempts = 1,
    Duration replyTimeout = const Duration(seconds: 2),
    String phone = 'Pixel de prueba',
  }) =>
      HubClient(
        newChannel: CastSenderChannel.new,
        trust: trust,
        identity: HubIdentity(name: phone, deviceId: 'movil-1'),
        attempts: attempts,
        connectTimeout: const Duration(milliseconds: 800),
        retryPause: const Duration(milliseconds: 100),
        replyTimeout: replyTimeout,
      );

  /// La TV se duerme o se apaga: deja de escuchar y corta lo abierto.
  Future<void> stop() async {
    final s = server;
    server = null;
    sockets.clear();
    if (s == null) return;
    await s.stop();
    s.dispose();
  }
}
