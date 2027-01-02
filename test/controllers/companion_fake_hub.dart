// El canal con la TV, de mentira y en memoria, para probar el controlador y
// las pantallas de «Manejar la TV» sin red: se comporta como HubClient contra
// una TV con su registro de órdenes (las de verdad) y una app falsa debajo.
import 'dart:async';

import 'package:rensi_iptv/controllers/companion_controller.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';
import 'package:rensi_iptv/services/commands/areas/event_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_client.dart';
import 'package:rensi_iptv/services/local_hub/hub_events.dart';

import '../services/commands/areas/companion_fakes.dart';
import '../services/commands/areas/companion_tv_harness.dart' show MemoryTrust;

export '../services/commands/areas/companion_fakes.dart';
export '../services/commands/areas/companion_tv_harness.dart' show MemoryTrust;

class FakeTvBox {
  FakeTvBox(this.name, this.id,
      {this.pin = '111111', this.port = 48655, String? host})
      : host = host ?? '192.0.2.${20 + _made++ % 200}' {
    registry
      ..registerAll(app.commands)
      ..registerAll(eventCommands(registry.events));
    for (final topic in HubTopic.all) {
      registry.events.define(
          topic, (c) => app.switchOn && c.can(companionPermission));
    }
  }

  static int _made = 0;
  final String name, id, pin, host;
  int port;
  final app = FakeTv();
  final registry = AppCommands();

  /// Pases que esta TV reconoce.
  final tokens = <String>{};

  /// Apagada, dormida o en otra red.
  bool asleep = false;

  /// Con una versión anterior al servicio de control.
  bool noCommands = false;

  /// Sabe de órdenes, pero no de las del compañero.
  bool noCompanion = false;

  /// Lo que el dueño deja hacer a los pases (null = todo).
  Set<String>? allowed;

  /// Contesta, pero tarda.
  Duration delay = Duration.zero;
  final calls = <(String, Map<String, dynamic>)>[];
  final hubs = <FakeHub>[];
  int connects = 0;
  int _issued = 0;

  /// Esta TV sabe pasar a otra lo que se ve (`handoff.targets`/`handoff.send`,
  /// de las pantallas de TV). [targets]: las que ve; [sendCode]: cómo acaba.
  void knowsHandoffSend(List<(String, String)> targets,
      {String sendCode = 'moved'}) {
    registry
      ..register(AppCommand(
        name: 'handoff.targets',
        roles: CommandRoles.members,
        mutates: false,
        run: (c, a) => targets.isEmpty
            ? const CommandResult.error('none')
            : CommandResult.ok({
                'items': [
                  for (final (id, name) in targets) {'id': id, 'name': name}
                ],
              }),
      ))
      ..register(AppCommand(
        name: 'handoff.send',
        roles: CommandRoles.members,
        args: const {'id': CommandArg(ArgType.string, required: true, max: 16)},
        run: (c, a) {
          sent.add(a['id'] as String);
          if (sendCode != 'moved') return CommandResult.error(sendCode);
          app.player.on = false;
          return const CommandResult.ok({'code': 'moved'});
        },
      ));
  }

  final sent = <String>[];

  List<String> callsOf(String name) =>
      [for (final c in calls) if (c.$1 == name) '${c.$2}'];

  CastDevice get asDevice =>
      CastDevice(name: name, host: host, port: port, tvId: id, secure: false);

  String issue() {
    final t = 'pase-$id-${++_issued}';
    tokens.add(t);
    return t;
  }

  /// «Olvidar este móvil» en la TV: sus pases dejan de valer y se corta.
  void forgetPhones() {
    tokens.clear();
    for (final h in List.of(hubs)) {
      h.drop();
    }
  }

  /// La TV se duerme: lo abierto deja de contestar.
  void sleep() {
    asleep = true;
    for (final h in List.of(hubs)) {
      h.drop();
    }
  }

  Future<void> publishText() => registry.events
      .publish(HubTopic.text, (c) => textStateOf(app.field?.target, c.role));

  Future<void> publishPlayer() =>
      registry.events.publish(HubTopic.player, (c) async {
        final s = await app.player.snapshot((_) => '');
        return s == null ? const {} : {...s.toWire(), 'playing': s.playing};
      });
}

/// Las TV que hay en la «red» de la prueba.
class FakeNetwork {
  FakeNetwork(this.tvs);
  final List<FakeTvBox> tvs;
  final trust = MemoryTrust();
  final memory = FakeMemory();
  bool wifi = true;

  /// La wifi deja pasar la búsqueda por la red (false: las TV están y
  /// contestan en su dirección, pero no aparecen).
  bool findable = true;
  int discoveries = 0;
  Duration discoverTakes = Duration.zero;

  FakeTvBox? at(CastDevice d) {
    for (final tv in tvs) {
      if (tv.asDevice.host == d.host && tv.port == d.port) return tv;
    }
    return null;
  }

  Future<List<CastDevice>> discover() async {
    discoveries++;
    if (discoverTakes > Duration.zero) {
      await Future<void>.delayed(discoverTakes);
    }
    if (!wifi || !findable) return [];
    return [for (final tv in tvs) if (!tv.asleep) tv.asDevice];
  }

  FakeHub hub() => FakeHub(this);

  CompanionController controller({
    Duration pollEvery = const Duration(milliseconds: 60),
    Duration fastReply = const Duration(milliseconds: 400),
    Duration typingGap = const Duration(milliseconds: 20),
  }) =>
      CompanionController(
        discover: discover,
        newClient: hub,
        memory: memory,
        isOnWifi: () async => wifi,
        pollEvery: pollEvery,
        fastReply: fastReply,
        slowReply: const Duration(seconds: 1),
        typingGap: typingGap,
      );
}

class FakeMemory implements CompanionMemory {
  CastDevice? device;
  @override
  Future<CastDevice?> last() async => device;
  @override
  Future<void> remember(CastDevice d) async => device = d;
  @override
  Future<void> forget() async => device = null;
}

class FakeHub extends HubClient {
  FakeHub(this.network)
      : super(
          newChannel: CastSenderChannel.new,
          trust: network.trust,
          identity: const HubIdentity(name: 'Pixel', deviceId: 'movil-1'),
        );

  final FakeNetwork network;
  FakeTvBox? _tv;
  CastDevice? _device;
  bool _paired = false;
  final _events = StreamController<Map<String, dynamic>>.broadcast();

  @override
  CastDevice? get device => _device;
  @override
  String get peerId => _tv?.id ?? '';
  @override
  String get peerName => _tv?.name ?? '';

  /// La TV corta la conexión.
  void drop() {
    final tv = _tv;
    tv?.registry.events.unsubscribe(this);
    tv?.hubs.remove(this);
    _paired = false;
    _tv = null;
  }

  HubLink _ready(FakeTvBox tv) {
    _paired = true;
    tv.hubs.add(this);
    return tv.noCommands ? HubLink.unsupported : HubLink.ready;
  }

  @override
  Future<HubLink> connect(CastDevice device) async {
    await close();
    final tv = network.at(device);
    if (tv == null || tv.asleep || !network.wifi) return HubLink.unreachable;
    tv.connects++;
    _tv = tv;
    _device = device;
    final token = await trust.tokenFor(tv.id);
    if (token == null || !tv.tokens.contains(token)) return HubLink.needsPin;
    return _ready(tv);
  }

  @override
  Future<HubLink?> pair(String pin) async {
    final tv = _tv;
    if (tv == null || tv.asleep) return HubLink.unreachable;
    if (pin != tv.pin) return null;
    await trust.save(tv.id, tv.issue(), name: tv.name);
    return _ready(tv);
  }

  @override
  Future<Map<String, dynamic>> call(String name,
      [Map<String, dynamic> args = const {}]) async {
    final tv = _tv;
    if (tv == null || !_paired || tv.asleep) {
      return const {'ok': false, 'e': HandoffCode.unreachable};
    }
    if (tv.delay > Duration.zero) await Future<void>.delayed(tv.delay);
    if (_tv == null) return const {'ok': false, 'e': HandoffCode.unreachable};
    tv.calls.add((name, args));
    if (tv.noCompanion && CompanionCommands.names.contains(name)) {
      return const {'ok': false, 'e': CommandError.unknown};
    }
    return (await tv.registry.dispatch(
            CommandContext(
              role: CommandRole.device,
              face: CommandFace.app,
              deviceId: identity.deviceId,
              deviceName: identity.name,
              urlKey: (url) => 'k',
              allowed: tv.allowed,
              connection: this,
              send: (event, data) async {
                if (!_events.isClosed) _events.add({'ev': event, 'd': data});
              },
            ),
            name,
            args))
        .toJson();
  }

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  Future<void> close() async => drop();
}
