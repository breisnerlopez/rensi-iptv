// Canal del emisor (lado móvil), en Dart puro: abre el WebSocket de control con
// la TV, se empareja, negocia versión y envía el LOAD y las órdenes. El móvil no
// reproduce: solo controla. phone_sender_service.dart añade el descubrimiento
// mDNS (plugin de Flutter); tool/cast_probe.dart lo usa tal cual.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'cast_handoff.dart';
import 'cast_protocol.dart';
import 'cast_protocol_v2.dart';

/// La TV que contesta en la dirección que ella misma enseña en Ajustes
/// («192.168.1.50» o «192.168.1.50:41000»), para cuando la búsqueda por la
/// red no la encuentra. null si eso no es una dirección.
CastDevice? castDeviceAtAddress(String text) {
  final uri = Uri.tryParse('tcp://${text.trim()}');
  if (uri == null || uri.host.isEmpty || uri.path.isNotEmpty) return null;
  if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) return null;
  if (!RegExp(r'^[\w.-]+$').hasMatch(uri.host)) return null;
  return CastDevice(
    name: uri.host,
    host: uri.host,
    port: uri.hasPort ? uri.port : kCastDefaultPort,
  );
}

/// Un Android TV descubierto en la LAN.
class CastDevice {
  final String name;
  final String host;
  final int port;

  /// La TV sirve wss:// (nuestra app siempre lo hace). En pruebas por loopback
  /// se usa ws:// (secure=false).
  final bool secure;

  /// Id estable de la TV (el del emparejamiento). '' si es una versión antigua
  /// que no lo anuncia.
  final String tvId;

  /// Otras direcciones de la misma TV (cable y Wi-Fi a la vez).
  final List<String> otherHosts;
  List<String> get hosts => {host, ...otherHosts}.toList();

  /// La misma TV, sabiendo que contesta en [host].
  CastDevice reachedAt(String host) => host == this.host
      ? this
      : CastDevice(
          name: name,
          host: host,
          port: port,
          secure: secure,
          tvId: tvId,
          otherHosts: [for (final h in hosts) if (h != host) h],
        );

  /// La misma TV con el nombre que dice tener. A la que se llega escribiendo su
  /// dirección no se le conoce otro.
  CastDevice named(String real) => real.isEmpty || !hosts.contains(name)
      ? this
      : CastDevice(
          name: real,
          host: host,
          port: port,
          secure: secure,
          tvId: tvId,
          otherHosts: otherHosts,
        );

  CastDevice(
      {required this.name,
      required this.host,
      required this.port,
      this.secure = true,
      this.tvId = '',
      this.otherHosts = const []});
}

/// LOAD v2: una cola con su punto de partida.
class CastLoadSpec {
  final String contentType;

  /// Credenciales Xtream con las que la TV arma las URL ('' si cada elemento
  /// trae la suya).
  final String url;
  final String username;
  final String password;
  final List<CastQueueItem> queue;
  final int index;
  final String title;
  final CastMeta? meta;
  final int startPositionMs;
  final int positionAgeMs;
  final bool autoNext;
  final String audioLang;
  final String subtitleLang;
  final bool standalone;
  final String providerId;
  final String deviceId;
  final String seriesId;
  final String source;

  const CastLoadSpec({
    required this.contentType,
    this.url = '',
    this.username = '',
    this.password = '',
    required this.queue,
    this.index = 0,
    this.title = '',
    this.meta,
    this.startPositionMs = 0,
    this.positionAgeMs = -1,
    this.autoNext = true,
    this.audioLang = '',
    this.subtitleLang = '',
    this.standalone = false,
    this.providerId = '',
    this.deviceId = '',
    this.seriesId = '',
    this.source = '',
  });
}

class CastSenderChannel {
  WebSocket? _ws;
  StreamSubscription? _sub;

  // Estado del reto de emparejamiento recibido de la TV.
  List<int>? _salt;
  List<int>? _nonce;
  List<int>? _certfp; // fingerprint del cert que la TV firma en el reto
  Uint8List? _capturedFp; // fingerprint del cert TLS realmente presentado (wss)
  SecretKey? _sessionKey;
  Completer<bool>? _pairResult; // recreado por cada intento (PIN o token)
  final _challengeReady = Completer<void>();

  /// Id estable de la TV (llega en el reto). Para recordar la confianza.
  String? tvId;

  /// Token de larga duración que la TV emite al emparejar con PIN (para
  /// persistirlo y reutilizarlo sin PIN durante 7 días).
  String? issuedToken;

  final _stateController = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get onState => _stateController.stream;

  final _tracksController = StreamController<Map<String, dynamic>>.broadcast();

  /// Pistas de audio/subtítulo que reporta la TV (respuesta a getTracks).
  Stream<Map<String, dynamic>> get onTracks => _tracksController.stream;

  final _historyController =
      StreamController<List<HistorySyncItem>>.broadcast();

  /// Feature H (fase 5) — deltas de "continuar viendo" que la TV RESPONDE tras
  /// recibir los nuestros (su historial `__cast__`). El controlador los mezcla
  /// en la playlist real del móvil.
  Stream<List<HistorySyncItem>> get onHistorySync => _historyController.stream;

  /// Se invoca si el socket se cierra (para que el controlador reconecte).
  void Function()? onDisconnected;

  /// Se invoca cuando la TV avisa que la reproducción se detuvo/cerró en su
  /// lado (mensaje `ended`), para que el móvil pase a idle en vez de intentar
  /// reconectar contra una TV que ya no reproduce nada.
  void Function()? onEnded;

  /// Se invoca cuando la TV avisa que el título terminó de reproducirse (fin de
  /// archivo, mensaje `completed`), para que el móvil pueda auto-avanzar al
  /// siguiente episodio de la cola. Distinto de [onEnded] (BACK/stop → idle):
  /// aquí la sesión SIGUE viva y el móvil decide si reenvía un LOAD.
  void Function()? onCompleted;

  /// Se invoca cuando la TV avisa que OTRO dispositivo tomó el control
  /// (mensaje `superseded`): esta sesión quedó cedida. El móvil debe pasar a
  /// idle EN SILENCIO (sin error, sin reconectar) — el cierre de socket que
  /// llega justo después NO debe tratarse como caída.
  void Function()? onSuperseded;

  /// true tras recibir `superseded`: el `onDone` posterior del socket no debe
  /// disparar [onDisconnected] (evita que el móvil pelee por recuperar la TV).
  bool _superseded = false;

  // ── Protocolo v2 ──────────────────────────────────────────────────────────

  /// Lo que este móvil dice de sí mismo. Debe fijarse antes de emparejar; sin
  /// él la sesión es v1.
  CastHello? localHello;

  /// Saludo de la TV, o null si es v1.
  CastHello? get peerHello => _peerHello;
  CastHello? _peerHello;
  Completer<void>? _helloReady;

  bool get isV2 => _peerHello?.isV2 ?? false;

  final _itemController = StreamController<Map<String, dynamic>>.broadcast();
  final _itemEndController = StreamController<CastItemEnd>.broadcast();
  final _queueController = StreamController<Map<String, dynamic>>.broadcast();
  final _configController = StreamController<Map<String, dynamic>>.broadcast();

  /// La TV cambió de elemento (`qi`, `qn` y los campos de la cola).
  Stream<Map<String, dynamic>> get onItem => _itemController.stream;

  /// Un elemento terminó o se dejó. Se confirma con [ackItemEnd].
  Stream<CastItemEnd> get onItemEnd => _itemEndController.stream;

  /// La cola de la TV (`qi`, `items`).
  Stream<Map<String, dynamic>> get onQueue => _queueController.stream;

  final _remoteBusyController = StreamController<void>.broadcast();

  /// La TV no aplicó una tecla del modo Mando: tiene una pregunta que solo
  /// se contesta delante de ella.
  Stream<void> get onRemoteBusy => _remoteBusyController.stream;

  /// Resultado de [sendConfig] (`ok`).
  Stream<Map<String, dynamic>> get onConfigResult => _configController.stream;

  /// Nombre del aparato que nos quitó el control, si lo dijo.
  String supersededBy = '';

  /// Latido de la conexión de control: dart:io envía un frame ping cada
  /// [_kPingInterval] y, si no llega el pong en el mismo lapso, CIERRA el socket
  /// (disparando el `onDone` de abajo → reconexión). Sin esto, durante la
  /// reproducción el móvil no manda nada por el canal, y un socket ocioso muere
  /// en silencio a los pocos minutos por el NAT/power-save del Wi-Fi: el
  /// medio-abierto NO se detecta, así que el móvil se cree conectado y manda
  /// `stop`/comandos al vacío. Los frames ping/pong son transparentes al
  /// protocolo (viven a nivel de dart:io; el stream de mensajes de `.listen` no
  /// los ve). ~12s mantiene el socket caliente muy por debajo de los timeouts
  /// típicos de NAT (30-60s) y detecta una caída en ≤2×intervalo.
  static const _kPingInterval = Duration(seconds: 12);

  /// Abre el WebSocket con la TV y espera el reto de emparejamiento.
  /// Con [secure] usa wss:// y captura el cert presentado para pinearlo (el
  /// pinning se cierra en pair(), atado al PIN).
  Future<void> connect(String host, int port, {bool secure = false}) async {
    if (secure) {
      final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
        ..badCertificateCallback = (cert, h, p) {
          // TOFU: aceptamos el cert y validamos por el proof atado al PIN.
          _capturedFp = Uint8List.fromList(crypto.sha256.convert(cert.der).bytes);
          return true;
        };
      _ws = await WebSocket.connect('wss://$host:$port', customClient: client);
    } else {
      _ws = await WebSocket.connect('ws://$host:$port');
    }
    // Latido: mantiene vivo el socket ocioso y detecta el medio-abierto (ver arriba).
    _ws!.pingInterval = _kPingInterval;
    _sub = _ws!.listen(_onMessage, onDone: () {
      _waiting?.cancel();
      _failCalls(HandoffCode.unreachable);
      if (_pairResult?.isCompleted == false) _pairResult!.complete(false);
      // Tras `superseded` el cierre es esperado (nos cedieron el control): NO
      // notificar caída, o el controlador intentaría reconectar contra la TV.
      if (_superseded) return;
      onDisconnected?.call();
    });
    await _challengeReady.future
        .timeout(const Duration(seconds: 5), onTimeout: () {
      throw TimeoutException('sin reto de emparejamiento de la TV');
    });
    // La TV retira el código de quien calla: avisa de que hay alguien leyéndolo.
    _waiting = Timer.periodic(const Duration(seconds: 5),
        (_) => _send(MsgType.pairWait, const {}));
  }

  Timer? _waiting;

  /// Prueba el PIN. Devuelve true si la TV lo acepta.
  /// Empareja con el PIN (primera vez con esa TV).
  Future<bool> pair(String pin) => _pairWithSecret(pin);

  /// Reanuda la confianza SIN PIN usando un token guardado (cumple el rol de
  /// "secreto" en el mismo emparejamiento). Devuelve false si la TV ya no lo
  /// reconoce (venció o reinstaló) → el controlador cae al PIN.
  Future<bool> resume(String token) => _pairWithSecret(token);

  Future<bool> _pairWithSecret(String secret) async {
    if (_salt == null || _nonce == null) {
      throw StateError('connect() debe completarse antes de emparejar');
    }
    final certfp = _certfp ?? const <int>[];
    // Anti-MITM: si vamos por wss, el cert TLS presentado debe coincidir con el
    // fingerprint que la TV firmó en el reto; si no, hay un intermediario.
    if (_capturedFp != null && !CastCrypto.bytesEqual(_capturedFp!, certfp)) {
      return false;
    }
    final result = _pairResult = Completer<bool>();
    _sessionKey = await CastCrypto.deriveSessionKey(secret, _salt!);
    final proof = await CastCrypto.proof(_sessionKey!, _nonce!, certfp);
    _ws!.add(encodeMsg(MsgType.pairProof, {'proof': proof}));
    final ok = await result.future
        .timeout(const Duration(seconds: 5), onTimeout: () => false);
    if (ok) {
      _waiting?.cancel();
      await _negotiate();
    }
    return ok;
  }

  /// Saluda a una TV que dijo ser v2 y espera su respuesta. Con una TV v1 (no
  /// trae versión en `pair_result`) no hay espera ninguna.
  Future<void> _negotiate() async {
    final hello = localHello;
    if (hello == null || _pairVersion < 2) return;
    final ready = _helloReady = Completer<void>();
    _ws!.add(encodeMsg(MsgType.hello, hello.toJson()));
    await ready.future
        .timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  int _pairVersion = 1;

  /// Envía un LOAD: la TV reproducirá el contenido. Las credenciales viajan
  /// cifradas con la clave de sesión (AES-GCM).
  Future<void> sendLoad({
    required String channelId,
    String contentType = 'live',
    required String url,
    required String username,
    required String password,
    String title = '',
    String ext = '',
    CastMeta? meta,
    int startPositionMs = 0,
    bool standalone = false,
    String pid = '',
    String deviceId = '',
    String? seriesId,
  }) async {
    if (_sessionKey == null) throw StateError('no emparejado');
    final creds = await CastCrypto.encryptJson(_sessionKey!, {
      'url': url,
      'user': username,
      'pass': password,
    });
    _ws!.add(encodeMsg(MsgType.load, {
      'id': channelId,
      'ct': contentType,
      'title': title,
      'ext': ext,
      'creds': creds,
      // Feature H (fase 5) — id ESTABLE del móvil, para que la TV particione su
      // historial de casting por-dispositivo (`__cast__:<deviceId>`) y le
      // sincronice el progreso SOLO a este móvil. Se omite si es vacío → la TV
      // cae al `__cast__` plano (compat. hacia atrás: móvil/receptor viejo).
      if (deviceId.isNotEmpty) 'did': deviceId,
      // Posición de resume (ms). Se omite si es 0 → LOAD idéntico al de siempre
      // (compat. hacia atrás: un receptor viejo lo ignora; uno nuevo cae a 0).
      if (startPositionMs > 0) 'pos': startPositionMs,
      // Feature H — persistencia standalone en la TV. Solo se adjuntan cuando el
      // móvil tiene el permiso maestro Y el consentimiento por-(TV,proveedor) Y
      // el contenido es VOD/serie Xtream (lo decide el controlador). Se omiten si
      // no aplica → LOAD idéntico al de siempre (compat. hacia atrás).
      if (standalone && pid.isNotEmpty) ...{'standalone': true, 'pid': pid},
      // Feature H (mejora) — seriesId de un episodio de serie, para que la TV
      // pueda resolver la lista COMPLETA de episodios y auto-avanzar sola al
      // reanudar en standalone. Se omite si es vacío/null → LOAD idéntico al de
      // siempre (compat. hacia atrás: la TV cae a reanudar sólo ese episodio).
      if (seriesId != null && seriesId.isNotEmpty) 'sid': seriesId,
      // Metadatos TMDb OPCIONALES (sinopsis/reparto para el panel de pausa de la
      // TV). Público, sin cifrar. Se omite si no hay nada útil que enviar → un
      // LOAD idéntico al de siempre (compat. hacia atrás).
      if (meta != null && !meta.isEmpty) 'meta': meta.toJson(),
    }));
  }

  /// El otro aparato admite un LOAD sin credenciales con prueba.
  bool get peerLoadProof =>
      _peerHello?.caps.contains(CastCap.loadProof) ?? false;

  final _rawErrors = StreamController<String>.broadcast();

  /// Código de cada error que manda el otro aparato (pruebas).
  Stream<String> get onRawError => _rawErrors.stream;

  final _loadRefusals =
      StreamController<({String code, int ttl})>.broadcast();

  /// La TV no reproduce (aún) lo enviado: `parental` con `ttl` > 0 = está
  /// pidiendo su PIN y espera esos segundos; sin `ttl` = no se reproduce
  /// (`parental`, `locked`, `busy`, `rejected`).
  Stream<({String code, int ttl})> get onLoadRefusal => _loadRefusals.stream;

  Future<List<int>> sessionKeyBytesForTest() async =>
      _keyBytes ??= await _sessionKey!.extractBytes();

  /// Un LOAD sin credenciales con la prueba que se diga: lo que mandaría un
  /// cliente modificado. Solo para las pruebas hostiles.
  Future<void> sendRawBareLoad(
      {required String id, required String proof}) async {
    final key = _sessionKey!;
    _bareLoad = null;
    _ws!.add(encodeMsg(MsgType.load, {
      'id': id,
      'ct': 'vod',
      'title': '',
      'ext': 'mkv',
      'creds':
          await CastCrypto.encryptJson(key, {'url': '', 'user': '', 'pass': ''}),
      if (proof.isNotEmpty) 'sp': proof,
      'q': await encryptCastQueue(key, [CastQueueItem(id: id, title: '')]),
      'qi': 0,
    }));
  }

  /// El último LOAD enviado sin credenciales, por si hay que repetirlo con
  /// ellas.
  CastLoadSpec? _bareLoad;

  /// Cuántos LOAD se repitieron con credenciales (pruebas, diagnóstico).
  int loadsResent = 0;

  /// LOAD v2 con cola. Solo para una TV v2. Los campos v1 (`id`, `ct`, `title`,
  /// `ext`, `creds`…) también van, descritos en [sendLoad].
  Future<void> sendQueueLoad(CastLoadSpec s) => _sendQueueLoad(s);

  Future<void> _sendQueueLoad(CastLoadSpec s,
      {bool withCredentials = false}) async {
    final key = _sessionKey;
    if (key == null) throw StateError('no emparejado');
    final item = s.queue[s.index];
    final fileUrl = s.contentType == 'file' ? item.url : '';
    // A una TV que lo admite se le manda primero SIN dirección, usuario ni
    // clave, con la prueba de que aquí se tiene esa lista: si ella también la
    // tiene, usa los suyos y no viajan. Si no (`need_creds`), se repite con
    // ellos, como siempre. A una TV anterior se le mandan directamente.
    final bare = !withCredentials &&
        fileUrl.isEmpty &&
        peerLoadProof &&
        s.url.isNotEmpty &&
        s.username.isNotEmpty;
    _bareLoad = bare ? s : null;
    final proof = bare
        ? loadSourceProof(_keyBytes ??= await key.extractBytes(),
            url: s.url, username: s.username, password: s.password)
        : '';
    _ws!.add(encodeMsg(MsgType.load, {
      'id': item.id,
      'ct': s.contentType,
      'title': s.title.isNotEmpty ? s.title : item.title,
      'ext': item.ext,
      'creds': await CastCrypto.encryptJson(key, {
        'url': bare ? '' : (fileUrl.isNotEmpty ? fileUrl : s.url),
        'user': bare ? '' : s.username,
        'pass': bare ? '' : s.password,
      }),
      if (proof.isNotEmpty) 'sp': proof,
      'q': await encryptCastQueue(key, s.queue),
      'qi': s.index,
      'an': s.autoNext,
      if (s.deviceId.isNotEmpty) 'did': s.deviceId,
      if (s.startPositionMs > 0) 'pos': s.startPositionMs,
      if (s.positionAgeMs >= 0) 'age': s.positionAgeMs,
      if (s.audioLang.isNotEmpty) 'alang': s.audioLang,
      if (s.subtitleLang.isNotEmpty) 'slang': s.subtitleLang,
      if (s.standalone && s.providerId.isNotEmpty) ...{
        'standalone': true,
        'pid': s.providerId,
      },
      if (s.seriesId.isNotEmpty) 'sid': s.seriesId,
      if (s.source.isNotEmpty) 'src': s.source,
      if (s.meta != null && !s.meta!.isEmpty) 'meta': s.meta!.toJson(),
    }));
  }

  /// Orden que añade elementos a la cola ([CmdType.queueAppend] o
  /// [CmdType.queueInsert]), en tandas de [kCastMaxQueue].
  Future<void> sendQueueItems(String cmd, List<CastQueueItem> items,
      {int? at}) async {
    final key = _sessionKey;
    if (key == null || items.isEmpty) return;
    for (var i = 0; i < items.length; i += kCastMaxQueue) {
      final end = i + kCastMaxQueue;
      final part = items.sublist(i, end < items.length ? end : items.length);
      final q = await encryptCastQueue(key, part);
      sendCommand(cmd, {'q': q, if (at != null) 'at': at + i});
    }
  }

  /// Envío tolerante: con el socket a medio cerrar, `add` lanza. La orden se
  /// pierde y la reconexión se encarga del resto.
  void _send(String type, Map<String, dynamic> body) {
    try {
      _ws?.add(encodeMsg(type, body));
    } catch (_) {/* cerrándose */}
  }

  void ackItemEnd(String key) => _send(MsgType.ack, {'k': key});

  /// Tecla del modo Mando (`up`, `down`, `left`, `right`, `ok`, `back`) o texto
  /// para el campo que tenga el foco en la TV.
  void sendRemoteKey(String key, {String? text}) =>
      _send(MsgType.remoteKey, {
        'k': key,
        if (text != null) 'text': text,
      });

  /// Copia de seguridad completa hacia la TV, cifrada con la clave de sesión.
  Future<void> sendConfig(List<int> backup) async {
    final key = _sessionKey;
    if (key == null) throw StateError('no emparejado');
    _ws!.add(encodeMsg(MsgType.config,
        {'data': await CastCrypto.encryptBytes(key, gzip.encode(backup))}));
  }

  void sendCommand(String cmd, [Map<String, dynamic> extra = const {}]) {
    // «Parar» justo después de enviar: si la TV pide repetir el LOAD con
    // credenciales, ya no se repite (volvería a sonar lo que se paró).
    if (cmd == CmdType.stop) _bareLoad = null;
    _send(MsgType.command, {'c': cmd, ...extra});
  }

  /// Feature H (fase 5) — envía los deltas de "continuar viendo" del móvil por
  /// el canal EMPAREJADO (la TV los mezcla en `__cast__` y responde con los
  /// suyos). No-op si el socket no está listo. Best-effort: nunca lanza.
  void sendHistorySync(List<HistorySyncItem> items, {bool done = true}) {
    _send(MsgType.historySync, encodeHistorySyncBody(items, done: done));
  }

  // ── Servicio de control (lib/services/commands/) ──────────────────────────

  /// El otro aparato atiende órdenes del servicio de control.
  bool get peerCommands => _peerHello?.caps.contains(CastCap.commands) ?? false;

  int _callN = 0;
  int _callSeen = 0;
  final Map<int, Completer<Map<String, dynamic>>> _callWaiting = {};
  List<int>? _keyBytes;

  final _eventController = StreamController<Map<String, dynamic>>.broadcast();

  /// Avisos del otro aparato (`{ev, d}`), ya autenticados.
  Stream<Map<String, dynamic>> get onEvent => _eventController.stream;

  /// Huella de [url] con la clave de esta conexión.
  Future<String> handoffUrlKeyOf(String url) async {
    final key = _sessionKey;
    if (key == null) throw StateError('no emparejado');
    return handoffUrlKey(_keyBytes ??= await key.extractBytes(), url);
  }

  /// Lo mismo sin esperar; solo tras una primera llamada a [handoffUrlKeyOf].
  String handoffUrlKeySync(String url) => handoffUrlKey(_keyBytes!, url);

  /// Recién emparejado con código: pide al otro que retire el pase [old] que
  /// este aparato tenía con él, demostrando que lo tenía. Sin él, cada
  /// emparejado dejaba una entrada más en su lista hasta «Olvidar». Nunca
  /// lanza; un receptor anterior no conoce la orden y no pasa nada.
  Future<void> retireOldPass(String? old) async {
    final fresh = issuedToken;
    if (old == null || old.isEmpty || fresh == null || old == fresh) return;
    if (!(_peerHello?.caps.contains(CastCap.passRetire) ?? false)) return;
    try {
      await call(kPassRetireOrder, {'p': passRetireProof(old, fresh)},
          const Duration(seconds: 5));
    } catch (_) {}
  }

  /// Pide la orden [name] y espera su respuesta autenticada: `{ok, e?, r?}`.
  /// Sin respuesta a tiempo, `{ok: false, e: timeout}`; no lanza por eso.
  Future<Map<String, dynamic>> call(
    String name, [
    Map<String, dynamic> args = const {},
    Duration timeout = const Duration(seconds: 12),
  ]) async {
    final key = _sessionKey;
    if (key == null) throw StateError('no emparejado');
    final n = ++_callN;
    final done = _callWaiting[n] = Completer<Map<String, dynamic>>();
    try {
      _send(
          MsgType.cmd,
          await HandoffCodec.seal(key,
              dir: HandoffCodec.request,
              n: n,
              body: {'m': name, if (args.isNotEmpty) 'a': args}));
      return await done.future.timeout(timeout,
          onTimeout: () => const {'ok': false, 'e': HandoffCode.timeout});
    } finally {
      _callWaiting.remove(n);
    }
  }

  Future<void> _onSealed(Map<String, dynamic> msg) async {
    final key = _sessionKey;
    if (key == null) return;
    try {
      final clear = await HandoffCodec.open(key, msg,
          dir: HandoffCodec.response, after: _callSeen);
      _callSeen = wireInt(clear['n']);
      if (msg['t'] == MsgType.event) {
        if (!_eventController.isClosed) _eventController.add(clear);
        return;
      }
      final waiting = _callWaiting[wireInt(clear['re'], -1)];
      if (waiting != null && !waiting.isCompleted) waiting.complete(clear);
    } on HandoffAuthError {
      // No lo firmó el aparato emparejado: como si no hubiera llegado.
    }
  }

  /// Los mensajes en caja se abren en orden: su contador solo crece.
  Future<void> _sealedChain = Future.value();

  void _failCalls(String code) {
    for (final w in _callWaiting.values.toList()) {
      if (!w.isCompleted) w.complete({'ok': false, 'e': code});
    }
  }

  void _onMessage(dynamic data) {
    final msg = decodeMsg(data as String);
    switch (msg['t']) {
      case MsgType.cmdResult:
      case MsgType.event:
        _sealedChain = _sealedChain.then((_) => _onSealed(msg));
        break;
      case MsgType.error:
        // El otro no aceptó la caja: no va a haber respuesta.
        if (!_rawErrors.isClosed) {
          _rawErrors.add('${msg['code'] ?? msg['e'] ?? ''}');
        }
        if (msg['e'] == 'cmd') _failCalls(HandoffCode.rejected);
        if (msg['e'] == 'load' &&
            msg['code'] != CastErrorCode.needCreds &&
            !_loadRefusals.isClosed) {
          _loadRefusals.add((
            code: wireString(msg['code']),
            ttl: wireInt(msg['ttl']).clamp(0, 600),
          ));
        }
        // La TV no tiene esa lista: el mismo LOAD, ahora con credenciales.
        final bare = _bareLoad;
        if (msg['code'] == CastErrorCode.needCreds && bare != null) {
          _bareLoad = null;
          loadsResent++;
          unawaited(_sendQueueLoad(bare, withCredentials: true)
              .catchError((_) {}));
        }
        break;
      case MsgType.pairChallenge:
        _salt = base64.decode(msg['salt'] as String);
        _nonce = base64.decode(msg['nonce'] as String);
        tvId = msg['tvId'] as String?;
        final fp = msg['certfp'] as String?;
        _certfp = (fp != null && fp.isNotEmpty) ? base64.decode(fp) : const [];
        if (!_challengeReady.isCompleted) _challengeReady.complete();
        break;
      case MsgType.pairResult:
        final tk = msg['token'] as String?;
        if (tk != null && tk.isNotEmpty) issuedToken = tk;
        _pairVersion = wireInt(msg['pv'], 1);
        if (_pairResult?.isCompleted == false) {
          _pairResult!.complete(msg['ok'] == true);
        }
        break;
      case MsgType.state:
        _stateController.add(msg);
        break;
      case MsgType.tracks:
        _tracksController.add(msg);
        break;
      case MsgType.ended:
        onEnded?.call();
        break;
      case MsgType.completed:
        onCompleted?.call();
        break;
      case MsgType.superseded:
        _superseded = true;
        supersededBy = wireString(msg['by']);
        onSuperseded?.call();
        break;
      case MsgType.hello:
        _peerHello = CastHello.fromJson(msg);
        if (_helloReady?.isCompleted == false) _helloReady!.complete();
        break;
      case MsgType.item:
        _itemController.add(msg);
        break;
      case MsgType.itemEnd:
        _itemEndController.add(CastItemEnd.fromJson(msg));
        break;
      case MsgType.queue:
        _queueController.add(msg);
        break;
      case MsgType.configResult:
        _configController.add(msg);
        break;
      case MsgType.remoteBusy:
        _remoteBusyController.add(null);
        break;
      case MsgType.historySync:
        // La TV respondió con sus deltas de `__cast__`. Parseo DEFENSIVO (capa
        // + tolera tipos del wire): un lote gigante/mal formado no debe tumbar
        // el móvil ni el casting.
        _historyController.add(parseHistorySyncItems(msg));
        break;
    }
  }

  Future<void> close() async {
    _waiting?.cancel();
    await _sub?.cancel();
    await _ws?.close();
    await _stateController.close();
    await _tracksController.close();
    await _historyController.close();
    await _itemController.close();
    await _itemEndController.close();
    await _queueController.close();
    await _configController.close();
    await _remoteBusyController.close();
    await _eventController.close();
  }
}
