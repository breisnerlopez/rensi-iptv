// Apoyo de las pruebas de la página del móvil: una «TV» con la puerta HTTP de
// verdad en 127.0.0.1, las órdenes del compañero sobre anfitriones de mentira
// y los archivos de `assets/companion` servidos como lo hará la app.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/event_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_send_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_gate.dart';
import 'package:rensi_iptv/services/local_hub/hub_pages.dart';
import 'package:rensi_iptv/services/local_hub/hub_sessions.dart';
import 'package:rensi_iptv/services/local_hub/lan_listener.dart';

import '../commands/areas/companion_fakes.dart';

const pageRoot = 'assets/companion';

Map<String, String> pageManifest() {
  final j = jsonDecode(File('$pageRoot/manifest.json').readAsStringSync())
      as Map<String, dynamic>;
  return Map<String, String>.from(j['files'] as Map);
}

/// Los archivos del manifiesto, servidos por la pieza de verdad (`HubPages`),
/// igual que los carga `CastReceiverRuntime.loadCompanionPages` del paquete.
HubPages companionPages() => HubPages({
      for (final MapEntry(key: path, value: type) in pageManifest().entries)
        path: HubPage(type, File('$pageRoot$path').readAsBytesSync()),
    });

/// La otra TV de casa, para «Pasar a la otra TV»: siempre la misma y siempre
/// contesta igual (la batería se compara orden a orden).
class OtherTvs implements HandoffSendHost {
  static final bedroom = handoffTargetId('tv-dormitorio');
  final sent = <String>[];

  @override
  Future<List<HandoffSendTarget>> targets() async =>
      [(id: bedroom, name: handoffTargetName('Dormitorio'))];

  @override
  Future<String> send(String id) async {
    sent.add(id);
    return id == bedroom ? HandoffSendCode.moved : HandoffSendCode.unreachable;
  }
}

/// Una TV entera en 127.0.0.1.
class PageTv {
  PageTv._(this.tv, this.commands, this.sessions, this.gate, this.lan);

  final FakeTv tv;
  final AppCommands commands;
  final HubSessions sessions;
  final HubGate gate;
  final LanListener lan;
  bool on = true;

  Uri get base => lan.bases().single;
  String get origin => 'http://${base.host}:${base.port}';

  static Future<PageTv> start() async {
    final tv = FakeTv();
    final commands = AppCommands()..registerAll(tv.commands);
    commands.registerAll(eventCommands(commands.events));
    commands.registerAll(handoffSendCommands(OtherTvs()));
    late final HubGate g;
    late final PageTv self;
    final sessions = HubSessions(onRevoked: (t) => g.dropToken(t));
    final gate = g = HubGate(
        commands: commands,
        sessions: sessions,
        enabled: () => self.on,
        pages: companionPages().call,
        // La batería pide 40 órdenes seguidas; la página nunca va tan deprisa
        // (el freno de verdad, 20 por segundo, lo prueba hub_gate_test).
        maxCallsPerSecond: 500);
    final lan =
        (await LanListener.open(addresses: [InternetAddress.loopbackIPv4]))!;
    gate.deviceName = () => 'Salón';
    lan.requests.listen(gate.handle);
    return self = PageTv._(tv, commands, sessions, gate, lan);
  }

  Future<void> stop() async {
    await gate.close();
    await lan.close();
    commands.events.dispose();
  }
}

/// Un navegador mínimo: empareja, guarda su cookie y habla por el socket.
class PageBrowser {
  PageBrowser(this.tv);
  final PageTv tv;
  final http = HttpClient();
  String? cookie;
  WebSocket? ws;
  StreamIterator<dynamic>? _frames;
  var _next = 1;

  /// Todo lo que llegó por el socket, tal cual (para buscar fugas).
  final received = <String>[];

  Future<HttpClientResponse> get(String path) async {
    final req = await http.getUrl(tv.base.replace(path: path));
    if (cookie != null) req.headers.set('cookie', cookie!);
    return req.close();
  }

  Future<Map<String, dynamic>> pair({CommandRole role = CommandRole.web}) async {
    final invite = tv.gate.invite(role: role);
    final req = await http.postUrl(tv.base.replace(path: '/api/v1/pair'));
    req.headers.set('origin', tv.origin);
    req.headers.set('content-type', 'application/json');
    req.add(utf8.encode(jsonEncode({'s': invite.secret, 'name': 'Portátil'})));
    final res = await req.close();
    final json = jsonDecode(await utf8.decodeStream(res)) as Map<String, dynamic>;
    cookie = res.headers[HttpHeaders.setCookieHeader]?.first.split(';').first;
    return json;
  }

  Future<void> open() async {
    ws = await WebSocket.connect('ws://${tv.base.host}:${tv.base.port}/api/v1/ws',
        headers: {'cookie': cookie!, 'origin': tv.origin});
    _frames = StreamIterator(ws!);
  }

  /// Como la página: `{i, m, a}` → `{ok, e?, r?}` (sin el `i`).
  Future<Map<String, dynamic>> call(String name,
      [Map<String, dynamic> args = const {}]) async {
    final i = _next++;
    ws!.add(jsonEncode({'i': i, 'm': name, 'a': args}));
    while (await _frames!.moveNext()) {
      final text = _frames!.current as String;
      received.add(text);
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['i'] == i) return j..remove('i');
    }
    throw StateError('la TV cerró la conexión');
  }

  Future<void> close() async {
    await ws?.close();
    http.close(force: true);
  }
}
