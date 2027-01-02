// Dos (o más) aparatos de verdad en 127.0.0.1 con un proveedor de mentira que
// cuenta los flujos abiertos: lo que hace falta para probar que al pasar algo
// de un aparato a otro nunca se supera el límite de conexiones de la cuenta.
import 'dart:async';

import 'package:rensi_iptv/controllers/handoff_controller.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/cast/handoff_client.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_commands.dart';

const pairUrl = 'http://proveedor.example:8080';
const pairUser = 'usuario-secreto';
final pairSource = castSourceKey(url: pairUrl, username: pairUser);

HandoffRef movie([String id = '4711']) => HandoffRef(
    contentType: 'vod', id: id, title: 'Dune', source: pairSource);
HandoffRef channel([String id = '9']) => HandoffRef(
    contentType: 'live', id: id, title: 'La 1', source: pairSource);

/// El proveedor: cuenta los flujos abiertos y rechaza el que pasa del límite.
class FakeProvider {
  FakeProvider({this.limit = 3});
  final int limit;
  int open = 0;

  /// El máximo de flujos abiertos a la vez que se ha llegado a ver.
  int max = 0;

  /// Intentos rechazados por pasar del límite.
  int refused = 0;

  /// Lo ocurrido, en orden: «abre Salón», «cierra Dormitorio»…
  final log = <String>[];

  bool tryOpen(String who) {
    if (open >= limit) {
      refused++;
      log.add('rechaza $who');
      return false;
    }
    open++;
    if (open > max) max = open;
    log.add('abre $who');
    return true;
  }

  void close(String who) {
    open--;
    log.add('cierra $who');
  }
}

/// La app de un aparato, sin pantalla: su lista, lo que ve y su flujo.
class PairHost implements HandoffHost {
  PairHost(this.name, this.provider, {Set<String>? sources, Set<String>? ids})
      : sources = sources ?? {pairSource},
        ids = ids ?? {'4711', '9'};

  final String name;
  final FakeProvider provider;
  Set<String> sources;
  Set<String> ids;

  /// Pide el PIN parental antes de abrir.
  bool parental = false;

  /// Lo que hay en su reproductor (aunque no haya llegado a reproducir).
  HandoffRef? ref;
  int posMs = 0;

  /// Tiene un flujo abierto con el proveedor y la imagen se mueve.
  bool streaming = false;
  bool paused = false;

  final opened = <({HandoffRef ref, int posMs, String from})>[];
  int released = 0, pauses = 0, resumes = 0, stops = 0;
  String releasedTo = '';

  /// Empieza a ver [r] a mano (abre su flujo).
  void watch(HandoffRef r, {int at = 0}) {
    _close();
    ref = r;
    posMs = at;
    streaming = provider.tryOpen(name);
    paused = false;
  }

  void _close() {
    if (streaming) provider.close(name);
    streaming = false;
    ref = null;
  }

  /// Lo que hace `stopLocal` en la app: cierra el reproductor de aquí.
  Future<void> stop() async {
    stops++;
    _close();
  }

  String _check(HandoffRef r) {
    if (!sources.contains(r.source)) return HandoffCode.noSource;
    return ids.contains(r.id) ? HandoffCode.opened : HandoffCode.notFound;
  }

  @override
  Future<String> canOpen(HandoffRef r, String Function(String) urlKey) async =>
      _check(r);

  @override
  Future<String> open(HandoffRef r,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = ''}) async {
    final code = _check(r);
    if (code != HandoffCode.opened) return code;
    if (parental) {
      pendingPin = () => _start(r, posMs, from);
      return HandoffCode.parental;
    }
    _start(r, posMs, from);
    return code;
  }

  /// Lo que se abrirá cuando escriban el PIN.
  void Function()? pendingPin;

  void _start(HandoffRef r, int posMs, String from) {
    _close();
    opened.add((ref: r, posMs: posMs, from: from));
    ref = r;
    this.posMs = posMs;
    paused = false;
    // Contesta «abierto» aunque el proveedor no le dé flujo: como la app, que
    // empuja la pantalla y el fallo llega después.
    streaming = provider.tryOpen(name);
  }

  /// En incógnito (o sin huella que dar): a otro aparato no se le dice ni
  /// que reproduce.
  bool hidden = false;

  /// Lo que abre no se le cuenta a nadie.
  bool untold = false;
  String? untoldState;

  @override
  Future<HandoffReply?> nowPlaying(String Function(String) urlKey) async {
    final r = ref;
    if (r == null || hidden) return null;
    // Aquí no deja rastro (oculto, incógnito): se dice que reproduce y nada
    // más, como hace la app.
    if (untold) {
      return HandoffReply(HandoffCode.playing,
          state: untoldState ?? HandoffReply.nowPlaying);
    }
    final at = posMs;
    if (streaming && !paused && r.contentType != 'live') posMs += 1000;
    return HandoffReply(HandoffCode.playing, ref: r, posMs: at);
  }

  @override
  Future<void> release({String to = ''}) async {
    released++;
    releasedTo = to;
    _close();
  }

  @override
  void pauseLocal() {
    pauses++;
    paused = true;
  }

  @override
  void resumeLocal() {
    resumes++;
    paused = false;
  }
}

class PairTrust implements HandoffTrust {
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
class PairDevice {
  PairDevice(this.name, this.id, FakeProvider provider,
      {this.pin = '123456', PairHost? host})
      : host = host ?? PairHost(name, provider) {
    server = CastReceiverServer(
      deviceName: name,
      pin: pin,
      tvId: id,
      onIssueToken: (_) {},
      helloBuilder: () =>
          CastHello(name: name, deviceId: id, caps: {CastCap.commands}),
    );
    commands.registerAll(handoffCommands(this.host, enabled: () => true));
    server.onCall.listen((e) async {
      requests.add(e.name);
      final override = onCall;
      final result = (override == null ? null : await override(e.name)) ??
          (await commands.dispatch(
                  CommandContext(
                      role: CommandRole.device,
                      face: CommandFace.tv,
                      deviceName: e.peer.name,
                      urlKey: e.urlKey),
                  e.name,
                  e.args))
              .toJson();
      await e.reply(result);
    });
  }

  final String name, id, pin;
  final PairHost host;
  final trust = PairTrust();
  final requests = <String>[];

  /// Avisos «puede que siga viéndose en…» que dio este aparato.
  final stillThere = <String>[];
  final commands = AppCommands();
  late final CastReceiverServer server;

  /// Contesta a mano una orden (null = que la atienda la app).
  Future<Map<String, dynamic>?> Function(String name)? onCall;

  Future<void> start() => server.startServer();

  CastDevice get asDevice =>
      CastDevice(
          name: name,
          host: '127.0.0.1',
          port: server.port,
          secure: false,
          tvId: id);

  HandoffClient client() => HandoffClient(
        newChannel: CastSenderChannel.new,
        trust: trust,
        identity: HandoffIdentity(name: name, deviceId: 'emisor-$id'),
        attempts: 2,
        connectTimeout: const Duration(seconds: 1),
        retryPause: const Duration(milliseconds: 100),
        replyTimeout: const Duration(seconds: 3),
      );

  /// El panel de este aparato, con [found] en la red. Con [draft] envía lo que
  /// se ve aquí; sin él, trae.
  HandoffController controller(
    List<PairDevice> found, {
    HandoffDraft? draft,
    bool fromPlayer = true,
    String preferId = '',
    String preferName = '',
    Future<bool> Function()? playingHere,
    Duration confirmFor = const Duration(milliseconds: 1800),
    void Function(bool moved)? onLateParental,
    Duration pinFor = const Duration(seconds: 2),
    Duration lateFor = const Duration(seconds: 4),
  }) =>
      HandoffController(
        onLateParental: onLateParental,
        mode: draft == null ? HandoffMode.bring : HandoffMode.send,
        draft: draft,
        discover: () async => [for (final d in found) d.asDevice],
        newClient: client,
        host: host,
        positionMs: fromPlayer ? () => host.posMs : null,
        stopLocal: fromPlayer && draft != null ? host.stop : null,
        playingHere: playingHere,
        ownId: id,
        preferId: preferId,
        preferName: preferName,
        // Por debajo del freno del otro aparato (20 órdenes por segundo).
        confirmEvery: const Duration(milliseconds: 70),
        confirmFor: confirmFor,
        pinFor: pinFor,
        lateFor: lateFor,
        lateEvery: const Duration(milliseconds: 150),
        undoFor: const Duration(milliseconds: 1500),
        undoTries: 5,
        undoWatch: const Duration(milliseconds: 900),
        onStillThere: stillThere.add,
        // El reproductor de aquí, se cuente fuera o no.
        localContent: () => host.streaming ? host.ref : null,
      );

  /// Ya conectado con [other] (como tras escribir su código una vez).
  Future<void> pairWith(PairDevice other) async {
    final c = client();
    final link = await c.connect(other.asDevice);
    if (link != HandoffLink.needsPin) throw StateError('sin canal: $link');
    if (await c.pair(other.pin) != HandoffLink.ready) {
      throw StateError('no se pudo conectar con ${other.name}');
    }
    await c.close();
  }

  Future<void> stop() async {
    await server.stop();
    server.dispose();
  }
}
