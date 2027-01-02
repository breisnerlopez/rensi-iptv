// Servidor del receptor de casting (lado TV), en Dart puro.
//
// - Levanta un servidor WebSocket (dart:io) en la LAN.
// - Empareja por PIN o por token de confianza (ver CastCrypto) y solo tras
//   emparejar acepta un LOAD.
// - Con un móvil v2 negocia versión y capacidades (`hello`).
//
// No reproduce ni conoce la interfaz: CastReceiverSession gobierna la cola y
// tv_receiver_service.dart añade el anuncio mDNS (plugin de Flutter).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import '../../security/lan_guard.dart';
import 'cast_handoff.dart';
import 'cast_protocol.dart';
import 'cast_protocol_v2.dart';
import 'cast_socket_guard.dart';
import 'cast_tls.dart';

/// Quién está al otro lado de un socket emparejado.
class CastPeer {
  final WebSocket socket;

  /// Token de confianza con el que entró (vacío si no se conoce).
  String token = '';

  /// Saludo v2 del móvil. Null = móvil v1 (o v2 que aún no saludó).
  CastHello? hello;
  CastPeer(this.socket);

  bool get isV2 => hello?.isV2 ?? false;
  String get name => hello?.name ?? '';
}

/// Petición de reproducción que llega desde el móvil (credenciales ya
/// descifradas). El receptor construye la URL igual que el móvil.
class CastLoadRequest {
  final String channelId;
  final String contentType; // 'live' | 'vod' | 'series'
  final String url;
  final String username;
  final String password;
  final String title;

  /// container_extension (mp4/mkv/…) para VOD/series. Vacío en vivo.
  final String ext;

  /// Posición (ms) desde la que reanudar la reproducción en la TV. 0 → desde el
  /// principio (LOAD sin `pos`, o build vieja del móvil). El host lo pasa al
  /// PlayerWidget como resume inicial.
  final int startPositionMs;

  /// Metadatos TMDb OPCIONALES que el móvil resolvió y envió con el LOAD
  /// (sinopsis + reparto para el panel de pausa). Null cuando el móvil no envió
  /// nada (build vieja, sin clave TMDb o sin coincidencia): la TV cae al
  /// comportamiento actual (TmdbEnrichment/solo-título).
  final CastMeta? meta;

  /// Feature H — el móvil pide que la TV PERSISTA las credenciales de este LOAD
  /// (cifradas, indexadas por [providerId]) para reproducción standalone. False
  /// salvo que el móvil tenga permiso maestro + consentimiento explícito para
  /// este (TV, proveedor) y el contenido sea VOD/serie Xtream. Compat. hacia
  /// atrás: un LOAD sin `standalone` decodifica a false (no persiste nada).
  final bool standalone;

  /// Id de la playlist del móvil (opaco, NO derivado de las credenciales) con el
  /// que indexar las credenciales persistidas cuando [standalone] es true. Vacío
  /// cuando no aplica.
  final String providerId;

  /// Feature H (fase 5) — id ESTABLE del móvil que envió este LOAD. La TV
  /// particiona su historial de casting por-dispositivo (`__cast__:<deviceId>`)
  /// y sincroniza el progreso de vuelta SOLO a este móvil. Vacío cuando el móvil
  /// no lo envió (build vieja) → la TV cae al `__cast__` plano. Clave de
  /// PARTICIÓN, no control de seguridad: el emparejamiento ya gatea quién conecta.
  final String deviceId;

  /// Feature H (mejora) — seriesId del episodio (VOD/serie Xtream). Vacío salvo
  /// que el móvil castee un episodio de serie. La TV lo persiste en la fila de
  /// historial `__cast__` (vía seriesStream) para poder resolver la lista
  /// COMPLETA de episodios y AUTO-AVANZAR sola por la serie al reanudar en
  /// standalone. Compat. hacia atrás: ausente → la TV reanuda sólo ese episodio.
  final String seriesId;

  // ── Protocolo v2 ──────────────────────────────────────────────────────────

  /// Cola completa. Vacía en un LOAD v1 (un solo título).
  final List<CastQueueItem> queue;

  /// Índice de [queue] por el que empezar.
  final int queueIndex;

  /// Encadenar el siguiente elemento al terminar.
  final bool autoNext;

  /// Preferencias de idioma del móvil ('' = las de la TV).
  final String audioLang;
  final String subtitleLang;

  /// Antigüedad (ms) de la posición [startPositionMs] en el historial del
  /// móvil; -1 = desconocida. Con ella la TV decide qué progreso es más
  /// reciente sin fiarse de que los dos relojes coincidan.
  final int positionAgeMs;

  /// Huella de la fuente ([castSourceKey]).
  final String source;

  /// El móvil que lo envía (null en v1).
  final CastHello? sender;

  /// La conexión que lo envió: a ella se le contesta si no se admite.
  final CastPeer? peer;

  /// Con un servidor que espera a la puerta (`deferControl`): da el control a
  /// quien lo envió (expulsa al anterior). Se llama al admitirlo; si se
  /// rechaza, quien controlaba sigue controlando.
  final void Function()? takeControl;

  bool get isV2 => sender != null;

  CastLoadRequest({
    required this.channelId,
    required this.contentType,
    required this.url,
    required this.username,
    required this.password,
    required this.title,
    this.ext = '',
    this.meta,
    this.startPositionMs = 0,
    this.standalone = false,
    this.providerId = '',
    this.deviceId = '',
    this.seriesId = '',
    this.queue = const [],
    this.queueIndex = 0,
    this.autoNext = true,
    this.audioLang = '',
    this.subtitleLang = '',
    this.positionAgeMs = -1,
    this.source = '',
    this.sender,
    this.peer,
    this.takeControl,
  });

  /// La cola a reproducir: la enviada, o el título suelto de un LOAD v1.
  List<CastQueueItem> get effectiveQueue => queue.isNotEmpty
      ? queue
      : [
          CastQueueItem(
            id: channelId,
            title: title,
            ext: ext,
            image: meta?.posterUrl ?? '',
            url: contentType == 'file' ? url : '',
          ),
        ];

  /// URL reproducible de un elemento de la cola.
  String urlFor(CastQueueItem it) => it.url.isNotEmpty
      ? it.url
      : _streamUrl(it.id, it.ext.isNotEmpty ? '.${it.ext}' : '');

  /// URL de stream Xtream (misma forma que lib/utils/build_media_url.dart).
  String get mediaUrl =>
      _streamUrl(channelId, ext.isNotEmpty ? '.$ext' : '');

  String _streamUrl(String id, String suffix) {
    switch (contentType) {
      case 'file':
        // Archivo local servido por el móvil en la LAN: la URL ya es el media
        // completo (http://<ip>:<port>/f), no se arma URL Xtream.
        return url;
      case 'vod':
        return '$url/movie/$username/$password/$id$suffix';
      case 'series':
        return '$url/series/$username/$password/$id$suffix';
      default:
        return '$url/$username/$password/$id';
    }
  }
}

/// Feature H (fase 5) — evento de historySync entregado a la UI de la TV. Lleva
/// el socket ORIGEN y su [deviceId] (el del LOAD autenticado de ESE socket) para
/// que la respuesta se ate al socket correcto y se mezcle en su partición, sin
/// depender del `_activeWs` global (spoofeable/mutable por un LOAD concurrente).
typedef HistorySyncEvent = (
  WebSocket socket,
  String deviceId,
  List<HistorySyncItem> items,
);

/// Clave que el servidor añade a cada orden con el [CastPeer] que la envió. La
/// pone él siempre, así que un móvil no puede suplantarla.
const String kCastFrom = '_from';

/// Copia de seguridad recibida de un móvil (ya descifrada).
class CastConfigTransfer {
  final CastPeer peer;
  final List<int> bytes;
  const CastConfigTransfer(this.peer, this.bytes);
}

/// Una orden del servicio de control pedida por un aparato emparejado, ya
/// autenticada (venía en su caja, con su contador).
class CastCallEvent {
  final CastPeer peer;

  /// Nombre de la orden (`item.open`…) y sus argumentos.
  final String name;
  final Map<String, dynamic> args;

  /// Contesta por el mismo socket y en la misma caja. Una sola vez. El mapa es
  /// `{ok, e?, r?}` (CommandResult.toJson).
  final Future<void> Function(Map<String, dynamic> result) reply;

  /// Huella de una dirección con la clave de ESTA conexión.
  final String Function(String url) urlKey;
  const CastCallEvent(this.peer, this.name, this.args, this.reply, this.urlKey);
}

class CastReceiverServer {
  CastReceiverServer({
    required this.deviceName,
    String? pin,
    this.tls,
    this.tvId = '',
    this.knownTokens = const [],
    this.onIssueToken,
    this.pinMaxAttempts = 5,
    this.pinAttemptWindow = const Duration(minutes: 15),
    this.pinLockoutBase = const Duration(seconds: 30),
    this.pinLockoutMax = const Duration(minutes: 15),
    this.helloBuilder,
    this.onPeerIdentified,
    this.onPinChanged,
    this.silentPairing = const Duration(seconds: 18),
    this.maxPairing = const Duration(seconds: 90),
    this.sourceResolver,
    this.deferControl = false,
    this.maxCallsPerSecond = 20,
    this.maxCallsPerMinute = 300,
  })  : _fixedPin = pin != null,
        _pin = pin ?? _genPin(),
        // Conjunto VIVO de tokens que esta sesión honra sin PIN: parte de los
        // persistidos y CRECE al emitir uno nuevo (ver pairProof). Sin esto, un
        // móvil emparejado por PIN durante ESTE arranque de la TV volvería a
        // pedir PIN en su siguiente conexión (el token recién emitido no estaba
        // en la lista fija cargada al arrancar), rompiendo la confianza de 7 días.
        _liveTokens = [...knownTokens];

  final String deviceName;

  /// Código de 6 dígitos que muestra la TV. Vale para un emparejamiento:
  /// después (y al olvidar un teléfono) cambia, y quien lo recuerde no entra.
  String get pin => _pin;
  String _pin;
  final bool _fixedPin; // dado por quien construye (pruebas): no rota

  void renewPin() {
    _pinFailsSinceNew = 0;
    if (_fixedPin) return;
    _pin = _genPin();
    onPinChanged?.call();
  }

  /// El código cambió: si está a la vista hay que repintarlo.
  final void Function()? onPinChanged;

  /// Un socket sin emparejar que no da señales deja de contar (y de enseñar el
  /// código) pasado este tiempo. El teléfono las da mientras pide el código.
  final Duration silentPairing;

  /// Tope para emparejarse; después se cierra la conexión.
  final Duration maxPairing;

  // Sin emparejar solo hacen falta la prueba y las señales de vida.
  static const _maxUnpairedMessage = 4 << 10;
  static const _maxUnpairedTotal = 32 << 10;

  /// El mensaje más grande legítimo es una copia de seguridad.
  static const _maxPairedMessage = 16 << 20;
  static const _maxConfigBytes = 64 << 20;
  static const _maxPending = 8;
  static const _maxPendingPerPeer = 3;

  /// Conexiones sin emparejar que un aparato puede abrir por minuto: cada una
  /// enseña el código en la pantalla.
  static const _maxUnpairedPerMinute = 10;
  final Map<String, List<DateTime>> _unpairedOpens = {};
  final Map<String, int> _openUnpaired = {};

  /// Saludo v2 de esta TV, evaluado en cada emparejamiento (capacidades, Trakt
  /// y sesión en curso cambian). Null = se comporta como un receptor v1.
  final CastHello Function()? helloBuilder;

  /// Un móvil v2 se identificó tras emparejar: permite guardar su nombre junto
  /// al token de confianza.
  final void Function(String token, CastHello hello)? onPeerIdentified;

  /// Id estable de esta TV (para que el móvil recuerde la confianza por-TV).
  final String tvId;

  /// Tokens de confianza vigentes (dispositivos ya emparejados en los últimos
  /// 7 días). Un móvil con uno de estos empareja sin PIN.
  final List<String> knownTokens;

  /// Se invoca al emitir un token nuevo (emparejamiento con PIN) para que la
  /// capa de UI lo persista.
  final void Function(String token)? onIssueToken;

  /// AC2 — anti-fuerza-bruta del PIN CROSS-SOCKET. Nº de intentos de proof
  /// fallidos (por peer, dentro de [pinAttemptWindow]) que dispara un bloqueo.
  /// El límite por-socket (3, ver [_handleSocket]) NO frena la fuerza bruta:
  /// el atacante reabre un socket y el contador local se reinicia. Este límite
  /// vive en la INSTANCIA del servicio y se indexa por IP remota, así que
  /// sobrevive a la reconexión.
  final int pinMaxAttempts;

  /// Ventana deslizante sobre la que se cuentan los fallos hacia [pinMaxAttempts].
  final Duration pinAttemptWindow;

  /// Enfriamiento base tras superar [pinMaxAttempts]. Crece exponencialmente por
  /// cada bloqueo consecutivo del mismo peer (backoff), tope [pinLockoutMax].
  final Duration pinLockoutBase;

  /// Tope del enfriamiento por backoff exponencial.
  final Duration pinLockoutMax;

  /// Estado del guardia anti-fuerza-bruta por peer (IP remota). Vive en la
  /// instancia (no por-socket) para que reconectar no reinicie el contador.
  final Map<String, _PinAttemptGuard> _pinGuards = {};

  /// Tokens que ESTA sesión acepta sin PIN: los persistidos + los emitidos en
  /// este arranque. Se consulta al validar un `resume` (ver [_handleSocket]).
  final List<String> _liveTokens;

  /// Cert TLS para servir wss:// con cert-pinning. Si es null, sirve ws:// plano
  /// (útil en pruebas por loopback; el fingerprint atado al proof queda vacío).
  final CastTls? tls;

  List<int> get _certfp => tls?.fingerprint ?? const [];

  /// Uno por dirección, todos en el mismo puerto.
  final _servers = <String, HttpServer>{};
  // Destinatario por defecto de los mensajes: quien controla la reproducción o,
  // si nadie lo hace, el último emparejado. Una orden o consulta no lo mueve.
  WebSocket? _activeWs;
  // Socket que CONTROLA la reproducción (el del último LOAD válido). Modelo
  // last-load-wins: cuando OTRO socket toma el control, al anterior se le manda
  // `superseded` y se le cierra → soporte multi-dispositivo (toma de control).
  WebSocket? _controllingWs;

  /// Sockets emparejados, con lo que se sabe de cada uno.
  final Map<WebSocket, CastPeer> _peers = {};

  CastPeer? peerFor(WebSocket socket) => _peers[socket];

  /// Sockets abiertos que aún no se han emparejado. La interfaz muestra el PIN
  /// mientras haya alguno.
  final Set<WebSocket> _pending = {};
  final _pendingController = StreamController<int>.broadcast();
  Stream<int> get onPendingPairing => _pendingController.stream;

  void _setPending(WebSocket ws, bool pending) {
    final changed = pending ? _pending.add(ws) : _pending.remove(ws);
    if (changed && !_pendingController.isClosed) {
      _pendingController.add(_pending.length);
    }
  }

  /// El móvil al que van los mensajes de estado, o null si no hay ninguno.
  CastPeer? get activePeer => _peers[_activeWs];

  final _peerController = StreamController<CastPeer>.broadcast();
  final _configController = StreamController<CastConfigTransfer>.broadcast();

  /// Un móvil v2 completó el saludo. Se emite después de responderle, así que
  /// quien escucha ya puede mandarle estado.
  Stream<CastPeer> get onPeerReady => _peerController.stream;

  /// Copias de seguridad enviadas por un móvil emparejado.
  Stream<CastConfigTransfer> get onConfig => _configController.stream;

  final _callController = StreamController<CastCallEvent>.broadcast();

  /// Órdenes de aparatos emparejados. Sin nadie escuchando se contesta `off`.
  Stream<CastCallEvent> get onCall => _callController.stream;

  final _goneController = StreamController<WebSocket>.broadcast();

  /// Un socket emparejado se cerró (para soltar lo que colgaba de él).
  Stream<WebSocket> get onPeerGone => _goneController.stream;

  /// Órdenes que un aparato puede pedir por segundo (ráfaga) y por minuto.
  final int maxCallsPerSecond;
  final int maxCallsPerMinute;

  /// La lista de ESTE aparato que casa con la prueba de un LOAD sin
  /// credenciales, o null. [matches] dice si una lista (dirección, usuario,
  /// clave) es la que probó tener quien envía: solo casa si él tiene también la
  /// clave, así que no gana nada que no pudiera mandar él mismo.
  final Future<({String url, String username, String password})?> Function(
          bool Function(String url, String username, String password) matches)?
      sourceResolver;

  /// Quien usa el servidor decide si admite cada envío (`CastLoadGate`): el
  /// control no pasa a quien envía hasta `CastLoadRequest.takeControl`.
  final bool deferControl;

  /// Pruebas falladas que se le aguantan a una conexión antes de no mirar más:
  /// la respuesta «casa / no casa» no puede servir para probar claves.
  static const maxFailedProofs = 5;

  /// Avisa a [socket] de [event], en la caja de su conexión. Sin efecto si no
  /// está emparejado o ya se fue.
  Future<void> sendEvent(
      WebSocket socket, String event, Map<String, dynamic> data) async {
    final seal = _sealers[socket];
    if (seal != null) await seal(MsgType.event, {'ev': event, 'd': data});
  }

  /// Cómo cerrar un mensaje para cada socket emparejado (clave y contador son
  /// de su conexión).
  final Map<WebSocket,
          Future<void> Function(String type, Map<String, dynamic> body)>
      _sealers = {};

  final _loadController = StreamController<CastLoadRequest>.broadcast();
  final _commandController = StreamController<Map<String, dynamic>>.broadcast();
  final _connectController = StreamController<void>.broadcast();
  final _historyController = StreamController<HistorySyncEvent>.broadcast();

  /// LOADs recibidos (tras emparejar). La UI de la TV se suscribe para reproducir.
  Stream<CastLoadRequest> get onLoad => _loadController.stream;

  /// Comandos de control remoto (mensaje completo: `c` + campos como `id`).
  Stream<Map<String, dynamic>> get onCommand => _commandController.stream;

  /// Feature H (fase 5) — deltas de "continuar viendo" que un móvil EMPAREJADO
  /// envía. El evento lleva TAMBIÉN el socket ORIGEN y el deviceId establecido
  /// por el LOAD de ESE socket (no un deviceId del payload, que sería
  /// spoofeable). El host mezcla en `__cast__:<deviceId>` y RESPONDE con los
  /// suyos vía [sendMessageTo] al MISMO socket — nunca al `_activeWs` "activo"
  /// (que un LOAD de otro móvil pudo reasignar mientras el merge estaba en
  /// vuelo). Solo emite tras emparejar (ver [_handleSocket]).
  Stream<HistorySyncEvent> get onHistorySync => _historyController.stream;

  /// Envía un mensaje al móvil que CONTROLA la reproducción (state/tracks/ended…).
  /// Va al `_activeWs` (el dueño actual, reasignado en cada LOAD/command). NO
  /// usar para responder a un historySync: esa respuesta debe atarse al socket
  /// ORIGEN (ver [sendMessageTo]), porque un LOAD concurrente de otro móvil pudo
  /// mover `_activeWs` mientras se procesaba el sync → fuga cruzada.
  ///
  /// Solo le llega al aparato que hizo el último envío: si se fue, a nadie. Un
  /// móvil v1 no dice quién es, así que se le reconoce por su token.
  void sendMessage(String type, Map<String, dynamic> body) {
    final ws = _peers[_activeWs]?.token == _loadToken
        ? _activeWs
        : _peers.values.where((p) => p.token == _loadToken).lastOrNull?.socket;
    // Tolerante: entre que el socket empieza a cerrarse y el aviso de cierre,
    // `add` lanza, y esa excepción cortaba el avance de la TV a mitad.
    if (ws != null) sendMessageTo(ws, type, body);
  }

  /// Token del aparato que hizo el último envío.
  String? _loadToken;

  /// [peer] es quien envió lo que suena, o quien lo controla ahora.
  bool owns(CastPeer peer, String deviceId) =>
      identical(peer.socket, _controllingWs) ||
      peer.token == _loadToken ||
      deviceId.isNotEmpty && peer.hello?.deviceId == deviceId;

  /// Sigue conectado quien envió lo que suena.
  bool ownerConnected(String deviceId) =>
      _peers.values.any((p) => owns(p, deviceId));

  /// Envía un mensaje al móvil [deviceId] y a ningún otro. Sin él conectado, el
  /// mensaje se pierde (lo recupera al reconectar).
  void sendToDevice(String deviceId, String type, Map<String, dynamic> body) {
    final owner = _peers[_controllingWs];
    if (owner?.hello?.deviceId == deviceId) {
      return sendMessageTo(owner!.socket, type, body);
    }
    for (final p in _peers.values.toList().reversed) {
      if (p.hello?.deviceId == deviceId) {
        return sendMessageTo(p.socket, type, body);
      }
    }
  }

  /// Envía un mensaje a UN socket concreto (no al `_activeWs` global). Es lo que
  /// hace la respuesta de historySync socket-bound: la contestación al lote de
  /// un móvil vuelve EXACTAMENTE por su propio socket, aunque entretanto otro
  /// móvil haya tomado el control (reasignando `_activeWs`). Si [socket] ya se
  /// cerró (el móvil se desconectó o fue `superseded`), `add` lanza y aquí se
  /// traga: la respuesta va a su dueño o a NADIE, jamás a otro socket.
  void sendMessageTo(WebSocket socket, String type, Map<String, dynamic> body) {
    try {
      socket.add(encodeMsg(type, body));
    } catch (_) {/* socket cerrado: no-op (nunca al socket equivocado) */}
  }

  /// Se emite cuando un móvil abre el canal (para mostrar el PIN en la TV).
  Stream<void> get onClientConnected => _connectController.stream;

  int get port => _servers.isEmpty ? 0 : _servers.values.first.port;

  /// Arranca el servidor en [preferredPort] (0 = efímero; si está ocupado cae
  /// también a uno efímero). Devuelve el puerto ligado.
  ///
  /// Escucha solo en [addresses]; sin ellas, solo este aparato puede conectar.
  Future<int> startServer(
      {int preferredPort = 0, List<InternetAddress>? addresses}) async {
    final at = addresses ?? [InternetAddress.loopbackIPv4];
    await _listenOn(at, preferredPort);
    // El puerto de siempre está ocupado: cualquiera, pero el mismo en todas.
    if (_portTaken && preferredPort != 0) {
      await _listenOn(const [], 0);
      await _listenOn(at, 0);
    }
    if (_servers.isEmpty) {
      throw const SocketException('sin dirección en la que escuchar');
    }
    return port;
  }

  /// Direcciones de red en las que escucha ahora.
  List<InternetAddress> get addresses => [
        for (final a in _wanted)
          if (_servers.containsKey(a.address)) a
      ];
  List<InternetAddress> _wanted = const [];
  bool _portTaken = false;

  /// Pasa a escuchar en [to] sin tocar lo que sigue igual ni las conexiones
  /// abiertas: enchufar el cable no corta a quien está por Wi-Fi.
  Future<void> moveTo(List<InternetAddress> to) => _listenOn(to, port);

  Future<void> _listenOn(List<InternetAddress> to, int port) async {
    _wanted = to;
    _portTaken = false;
    final want = {
      for (final a in to) a.address: a,
      // La granja llega por `adb forward`, que entra por la propia TV.
      if (const bool.fromEnvironment('RENSI_QA'))
        '127.0.0.1': InternetAddress.loopbackIPv4,
    };
    for (final gone in {..._servers.keys}.difference(want.keys.toSet())) {
      await _servers.remove(gone)?.close(force: true);
    }
    for (final MapEntry(key: ip, value: address) in want.entries) {
      if (_servers.containsKey(ip)) continue;
      try {
        final server =
            await _bind(address, _servers.isEmpty ? port : this.port);
        // Quien abre y se va sin saludar no es un fallo del servidor.
        server.lanOnly.listen(_handleHttpRequest, onError: (_) {});
        _servers[ip] = server;
      } on SocketException {
        // ¿El puerto, o es que esa interfaz se acaba de ir? Entonces bastan las
        // demás.
        try {
          await (await ServerSocket.bind(address, 0)).close();
          _portTaken = true;
        } on SocketException {/* se fue */}
      }
    }
  }

  Future<HttpServer> _bind(InternetAddress address, int port) {
    final cert = tls;
    if (cert == null) {
      return HttpServer.bind(address, port);
    }
    final ctx = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(cert.certPem.codeUnits)
      ..usePrivateKeyBytes(cert.keyPem.codeUnits);
    return HttpServer.bindSecure(address, port, ctx);
  }

  Future<void> stop() async {
    final servers = _servers.values.toList();
    _servers.clear();
    for (final server in servers) {
      await server.close(force: true);
    }
    for (final ws in _peers.keys.toList()) {
      unawaited(ws.close().catchError((_) {}));
    }
  }

  /// Olvida un dispositivo: su token deja de valer y, si está conectado, se le
  /// corta el canal.
  /// Hay ahora mismo una conexión abierta con ese pase.
  bool isTokenConnected(String token) =>
      _peers.values.any((p) => p.token == token);

  void revokeToken(String token) {
    _liveTokens.remove(token);
    renewPin();
    for (final p in _peers.values.where((p) => p.token == token).toList()) {
      unawaited(p.socket.close().catchError((_) {}));
    }
  }

  void dispose() {
    _loadController.close();
    _commandController.close();
    _connectController.close();
    _historyController.close();
    _peerController.close();
    _pendingController.close();
    _configController.close();
    _callController.close();
    _goneController.close();
  }

  Future<void> _handleHttpRequest(HttpRequest req) async {
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    // Peer (IP remota) para el guardia anti-fuerza-bruta cross-socket (AC2).
    // Se resuelve ANTES del upgrade (connectionInfo sigue disponible aquí).
    final peer = req.connectionInfo?.remoteAddress.address ?? 'unknown';
    if (!_admit(peer)) {
      req.response.statusCode = HttpStatus.tooManyRequests;
      await req.response.close();
      return;
    }
    final limits = CastSocketLimits(
        maxMessage: _maxUnpairedMessage, maxTotal: _maxUnpairedTotal);
    _openUnpaired[peer] = (_openUnpaired[peer] ?? 0) + 1;
    try {
      _handleSocket(await upgradeGuarded(req, limits), peer, limits);
    } catch (_) {
      _leaveUnpaired(peer); // se fue a mitad del saludo
    }
  }

  /// Limita las conexiones sin emparejar, en total y por aparato.
  bool _admit(String peer) {
    final now = DateTime.now();
    _unpairedOpens.removeWhere((_, times) {
      times.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
      return times.isEmpty;
    });
    final total = _openUnpaired.values.fold(0, (a, b) => a + b);
    final recent = _unpairedOpens.putIfAbsent(peer, () => []);
    if (total >= _maxPending ||
        (_openUnpaired[peer] ?? 0) >= _maxPendingPerPeer ||
        recent.length >= _maxUnpairedPerMinute) {
      return false;
    }
    recent.add(now);
    return true;
  }

  void _leaveUnpaired(String peer) {
    final left = (_openUnpaired[peer] ?? 0) - 1;
    left > 0 ? _openUnpaired[peer] = left : _openUnpaired.remove(peer);
  }

  /// Latido de la conexión de control (mismo motivo/valor que el emisor móvil,
  /// ver [PhoneSenderService]). dart:io envía un ping cada [_kPingInterval] y
  /// cierra el socket si no llega el pong: mantiene vivo el canal ocioso a
  /// través de NAT/power-save y limpia un socket medio-abierto (su `onDone`
  /// suelta `_controllingWs`/`_activeWs`). Frames transparentes al protocolo.
  static const _kPingInterval = Duration(seconds: 12);

  void _handleSocket(WebSocket ws, String peer, CastSocketLimits limits) {
    // Latido: mantiene vivo el socket ocioso durante la reproducción (el móvil
    // no manda nada por el canal) y detecta el medio-abierto (ver arriba).
    ws.pingInterval = _kPingInterval;
    if (!_connectController.isClosed) _connectController.add(null);
    _setPending(ws, true);
    // Estado de emparejamiento POR conexión.
    final salt = randomBytes(16);
    final nonce = randomBytes(16);
    SecretKey? sessionKey;
    var paired = false;
    var attempts = 0;
    final peerInfo = CastPeer(ws);

    Timer? silence;
    void listenForSilence() {
      silence?.cancel();
      silence = Timer(silentPairing, () => _setPending(ws, false));
    }

    listenForSilence();
    final deadline = Timer(maxPairing, () {
      unawaited(ws.close().catchError((_) {}));
      _releaseSocket(ws);
    });
    var counted = true;
    void leavePairing() {
      silence?.cancel();
      deadline.cancel();
      if (counted) _leaveUnpaired(peer);
      counted = false;
    }

    // Órdenes en caja: contadores de esta conexión (lo ya visto no se acepta
    // otra vez) y la clave en bytes, para las huellas de dirección.
    var handoffSeen = 0;
    var handoffSent = 0;
    final handoffTimes = <DateTime>[];
    var failedProofs = 0;
    List<int>? keyBytes;
    Future<void> sealed(String type, Map<String, dynamic> body) async {
      final key = sessionKey;
      if (key == null) return;
      sendMessageTo(
          ws,
          type,
          await HandoffCodec.seal(key,
              dir: HandoffCodec.response, n: ++handoffSent, body: body));
    }

    void onPaired(String token) {
      paired = true;
      leavePairing();
      _unpairedOpens.remove(peer);
      limits
        ..maxMessage = _maxPairedMessage
        ..maxTotal = null;
      // Emparejarse no quita el estado a quien controla la reproducción.
      // Un móvil que reconecta antes de que caiga su conexión vieja la releva:
      // uno v1 no se identifica de otro modo.
      final old = _peers[_controllingWs];
      if (old != null && old.token == token) {
        _controllingWs = ws;
        unawaited(old.socket.close().catchError((_) {}));
      }
      _activeWs = _controllingWs ?? ws;
      _peers[ws] = peerInfo..token = token;
      _sealers[ws] = sealed;
      _setPending(ws, false);
    }

    // Feature H (fase 5) — deviceId ESTABLECIDO por el LOAD de ESTE socket. Vive
    // en el estado por-conexión (esta clausura), así que es intrínsecamente
    // socket-bound y NO spoofeable: un historySync solo puede mezclarse/
    // responderse bajo la partición del deviceId que ESTE socket autenticó en su
    // LOAD, nunca uno embebido en el payload del sync. Vacío hasta el 1er LOAD →
    // `__cast__` plano (compat. hacia atrás). Se descarta con la clausura al
    // cerrarse el socket (nada que limpiar en un mapa global).
    var loadDeviceId = '';

    // Reto de emparejamiento en cuanto conecta.
    ws.add(encodeMsg(MsgType.pairChallenge, {
      'salt': base64.encode(salt),
      'nonce': base64.encode(nonce),
      'device': deviceName,
      'tvId': tvId,
      'certfp': base64.encode(_certfp),
    }));

    Future<void> handle(dynamic data) async {
      try {
        final msg = decodeMsg(data as String);
        switch (msg['t']) {
          case MsgType.pairProof:
            // AC2 — guardia anti-fuerza-bruta CROSS-SOCKET: si este peer está
            // bloqueado (superó [pinMaxAttempts] en la ventana), se rechaza el
            // proof ANTES de derivar clave alguna (sin gastar crypto ni filtrar
            // timing) y se cierra el socket. Reconectar no ayuda: el estado vive
            // en la instancia indexado por IP.
            if (_peerLockedOut(peer)) {
              ws.add(encodeMsg(MsgType.error, {'e': 'locked_out'}));
              await ws.close();
              return;
            }
            attempts++;
            final proofB64 = msg['proof'] as String;
            // Tope ENTRE TODAS las direcciones: pasado, el código deja de
            // probarse durante ese minuto (los pases ya emitidos siguen
            // entrando). Repartir los intentos entre muchas direcciones no
            // da más de [maxPinFailsPerMinute] pruebas por minuto.
            final tryPin = !_pinTrialsPaused();
            // 1) Intento con el PIN → si acierta, emparejado y se EMITE un token
            //    de confianza (para no volver a pedir PIN durante 7 días).
            final pinKey =
                tryPin ? await CastCrypto.deriveSessionKey(pin, salt) : null;
            if (pinKey != null &&
                await CastCrypto.verifyProof(pinKey, nonce, proofB64, _certfp)) {
              sessionKey = pinKey;
              _clearPinGuard(peer); // emparejamiento OK → se olvidan los fallos
              final token = base64.encode(randomBytes(32));
              // Persistir (para próximos arranques) Y honrarlo YA en esta sesión:
              // así una reconexión posterior del mismo móvil reanuda sin PIN.
              onIssueToken?.call(token);
              _liveTokens.add(token);
              onPaired(token);
              renewPin();
              ws.add(encodeMsg(MsgType.pairResult,
                  {'ok': true, 'token': token, ..._versionField}));
            } else {
              // 2) Intento con los tokens de confianza vigentes (sin PIN):
              //    los persistidos MÁS los emitidos en este arranque. Se itera
              //    sobre una COPIA: hay `await` en el cuerpo y otro socket puede
              //    hacer `_liveTokens.add` en paralelo → sin la copia saltaría
              //    ConcurrentModificationError (pairing espurio fallido).
              for (final t in [..._liveTokens]) {
                final tk = await CastCrypto.deriveSessionKey(t, salt);
                if (await CastCrypto.verifyProof(tk, nonce, proofB64, _certfp)) {
                  sessionKey = tk;
                  onPaired(t);
                  break;
                }
              }
              ws.add(encodeMsg(MsgType.pairResult,
                  {'ok': paired, if (paired) ..._versionField}));
              if (paired) {
                // Reanudó con un token de confianza vigente → limpia el guardia.
                _clearPinGuard(peer);
              } else {
                // Fallo real (ni PIN ni token): cuenta hacia el bloqueo
                // cross-socket por peer. Si ESTE fallo dispara el bloqueo, se
                // avisa y se cierra ya; si no, sigue el corte por-socket a los 3.
                final lockedNow = _registerPinFailure(peer);
                _countPinFailure();
                if (lockedNow) {
                  ws.add(encodeMsg(MsgType.error, {'e': 'locked_out'}));
                  await ws.close();
                } else if (attempts >= 3) {
                  ws.add(encodeMsg(MsgType.error, {'e': 'too_many_attempts'}));
                  await ws.close();
                }
              }
            }
            break;

          case MsgType.pairWait:
            if (paired) return;
            _setPending(ws, true);
            listenForSilence();
            break;

          case MsgType.hello:
            final build = helloBuilder;
            if (!paired || build == null) return;
            final theirs = peerInfo.hello = CastHello.fromJson(msg);
            if (loadDeviceId.isEmpty) loadDeviceId = theirs.deviceId;
            final mine = build();
            // El dueño de la sesión vuelve (reconexión): recupera el control sin
            // reenviar nada. Un móvil ajeno que solo se empareja no le quita al
            // dueño sus mensajes de estado.
            final owner = mine.session?.ownerDeviceId ?? '';
            if (owner.isNotEmpty && owner == theirs.deviceId) {
              _controllingWs = ws;
              _activeWs = ws;
            } else if (_controllingWs != null) {
              _activeWs = _controllingWs;
            }
            final own = owner.isNotEmpty && owner == theirs.deviceId;
            ws.add(encodeMsg(
                MsgType.hello, (own ? mine : mine.withoutDetails()).toJson()));
            if (peerInfo.token.isNotEmpty) {
              onPeerIdentified?.call(peerInfo.token, theirs);
            }
            if (!_peerController.isClosed) _peerController.add(peerInfo);
            break;

          case MsgType.config:
            if (!paired || sessionKey == null) return;
            final enc = wireMap(msg['data']);
            if (enc == null) return;
            final bytes = castGunzip(
                await CastCrypto.decryptBytes(sessionKey!, enc),
                max: _maxConfigBytes);
            if (!_configController.isClosed) {
              _configController.add(CastConfigTransfer(peerInfo, bytes));
            }
            break;

          case MsgType.cmd:
            final key = sessionKey;
            if (!paired || key == null) {
              ws.add(encodeMsg(MsgType.error, {'e': 'not_paired'}));
              return;
            }
            final Map<String, dynamic> clear;
            try {
              clear = await HandoffCodec.open(key, msg,
                  dir: HandoffCodec.request, after: handoffSeen);
            } on HandoffAuthError {
              // Ni falsificado ni repetido: no llega a la app.
              sendMessageTo(ws, MsgType.error, {'e': 'cmd'});
              return;
            }
            final n = handoffSeen = wireInt(clear['n']);
            var answered = false;
            Future<void> reply(Map<String, dynamic> result) async {
              if (answered) return;
              answered = true;
              await sealed(MsgType.cmdResult, {...result, 're': n});
            }

            Future<void> refuse(String code) =>
                reply({'ok': false, 'e': code});
            final now = DateTime.now();
            handoffTimes.removeWhere(
                (t) => now.difference(t) > const Duration(minutes: 1));
            handoffTimes.add(now);
            final burst = handoffTimes
                .where((t) => now.difference(t) < const Duration(seconds: 1))
                .length;
            if (wireInt(clear['v'], 1) > kHandoffVersion) {
              return refuse(HandoffCode.version);
            }
            if (handoffTimes.length > maxCallsPerMinute ||
                burst > maxCallsPerSecond) {
              return refuse('rate');
            }
            final name = wireString(clear['m']);
            // Sin saludo no se sabe de quién es: no hay a quién nombrar en el
            // aviso ni en la lista de emparejados.
            if (peerInfo.hello == null ||
                name.isEmpty ||
                !_callController.hasListener ||
                _callController.isClosed) {
              return refuse(HandoffCode.off);
            }
            final bytes = keyBytes ??= await key.extractBytes();
            _callController.add(CastCallEvent(
                peerInfo,
                name,
                wireMap(clear['a']) ?? const {},
                reply,
                (url) => handoffUrlKey(bytes, url)));
            break;

          case MsgType.remoteKey:
            if (!paired) return;
            // No mueve `_activeWs`: navegar por la TV no es tomar el control de
            // lo que reproduce.
            _commandController.add({...msg, 'c': MsgType.remoteKey, kCastFrom: peerInfo});
            break;

          case MsgType.ack:
            if (!paired) return;
            _commandController.add({...msg, 'c': MsgType.ack, kCastFrom: peerInfo});
            break;

          case MsgType.load:
            if (!paired || sessionKey == null) {
              ws.add(encodeMsg(MsgType.error, {'e': 'not_paired'}));
              return;
            }
            // Toma de control multi-dispositivo (last-load-wins): si OTRO socket
            // controlaba, este LOAD se lo arrebata. Avisar al anterior con
            // `superseded` ANTES de cerrarlo, para que su móvil vaya a idle en
            // silencio (no lo trata como caída → no dispara reconexión). Un
            // pequeño respiro deja salir el frame antes del cierre.
            // Se lee entero antes de tomar el control: un envío ilegible no debe
            // echar a quien está reproduciendo.
            var creds = await CastCrypto.decryptJson(
                sessionKey!, msg['creds'] as Map<String, dynamic>);
            final ct = (msg['ct'] as String?) ?? 'live';
            // Sin credenciales y con una prueba: si casa con una lista de aquí
            // (quien envía tiene su dirección, su usuario Y su clave), se usan
            // las de aquí. Si no casa, que lo mande con ellas, como siempre.
            final proof = wireString(msg['sp']);
            if ((creds['url'] as String? ?? '').isEmpty &&
                (creds['user'] as String? ?? '').isEmpty &&
                ct != 'file' &&
                proof.isNotEmpty) {
              final bytes = keyBytes ??= await sessionKey!.extractBytes();
              final own = failedProofs >= maxFailedProofs
                  ? null
                  : await sourceResolver?.call((url, username, password) =>
                      _sameText(
                          proof,
                          loadSourceProof(bytes,
                              url: url,
                              username: username,
                              password: password)));
              if (own == null) {
                failedProofs++;
                sendMessageTo(ws, MsgType.error,
                    {'e': 'load', 'code': CastErrorCode.needCreds});
                return;
              }
              creds = {
                'url': own.url,
                'user': own.username,
                'pass': own.password,
              };
            }
            final rawUrl = creds['url'] as String;
            final url = castUrlAllowed(rawUrl) ? rawUrl : '';
            // Cola v2. Ilegible o vacía → se reproduce el título suelto.
            var queue = const <CastQueueItem>[];
            if (msg['q'] != null) {
              try {
                queue = await decryptCastQueue(sessionKey!, msg['q']);
              } catch (_) {/* cola ilegible: queda el título suelto */}
            }
            // Sin servidor solo se puede abrir lo que trae su propia dirección.
            if (url.isEmpty) {
              queue = [for (final it in queue) if (it.url.isNotEmpty) it];
              if (queue.isEmpty) throw const FormatException('url');
            }
            final loadId = msg['id'];
            var taken = false;
            void take() {
              if (taken) return;
              taken = true;
              final prev = _controllingWs;
              if (prev != null && !identical(prev, ws)) {
                sendMessageTo(prev, MsgType.superseded,
                    {if (peerInfo.name.isNotEmpty) 'by': peerInfo.name});
                Future<void>.delayed(const Duration(milliseconds: 150), () {
                  prev.close().catchError((_) {});
                });
              }
              _loadToken = peerInfo.token;
              _controllingWs = ws;
              _activeWs = ws; // el control (state/tracks) va al dueño actual
              if (ws.readyState == WebSocket.open) {
                ws.add(encodeMsg(
                    MsgType.state, {'status': 'loading', 'id': loadId}));
              }
            }

            // Con puerta, el control no cambia de manos hasta que se admite.
            if (!deferControl) take();
            // Metadatos TMDb opcionales (público, sin cifrar). Se parsea en su
            // PROPIO try/catch: un `meta` malformado (tipos inválidos de un peer)
            // NUNCA debe abortar el LOAD — sin meta ese mismo LOAD sí reproduce.
            // Ante cualquier fallo → meta null y el LOAD sigue normal. (Defensa en
            // profundidad: CastMeta.fromJson ya es tolerante de por sí.)
            CastMeta? meta;
            final rawMeta = msg['meta'];
            if (rawMeta is Map<String, dynamic>) {
              try {
                meta = CastMeta.fromJson(rawMeta);
              } catch (_) {
                meta = null;
              }
            }
            var queueIndex = queue.indexWhere((it) => it.id == msg['id']);
            if (queueIndex < 0) {
              queueIndex = queue.isEmpty
                  ? 0
                  : wireInt(msg['qi']).clamp(0, queue.length - 1);
            }
            _loadController.add(CastLoadRequest(
              channelId: msg['id'] as String,
              contentType: ct,
              url: url,
              username: creds['user'] as String,
              password: creds['pass'] as String,
              title: (msg['title'] as String?) ?? '',
              ext: (msg['ext'] as String?) ?? '',
              meta: meta,
              // Resume: tolerante a tipos del wire (un `pos` no-numérico → 0),
              // nunca aborta el LOAD.
              startPositionMs: (msg['pos'] as num?)?.toInt() ?? 0,
              // Feature H — persistencia standalone. Tolerante a tipos del wire:
              // `standalone` no-bool → false; `pid` no-String → ''. Un LOAD sin
              // estos campos (móvil viejo / no autorizado) no persiste nada.
              standalone: msg['standalone'] == true,
              providerId: (msg['pid'] as String?) ?? '',
              // Feature H (fase 5) — id del móvil para particionar el historial de
              // casting. Tolerante a tipos del wire (`did` no-String → ''); un
              // LOAD sin él (móvil viejo) cae al `__cast__` plano.
              deviceId: loadDeviceId = (msg['did'] as String?) ?? '',
              // Feature H (mejora) — seriesId para el auto-avance standalone de
              // series. Tolerante a tipos del wire (`sid` no-String → ''); un
              // LOAD sin él (móvil viejo / no es serie) → la TV reanuda sólo el
              // episodio, sin encadenar. `wireString` (no `as String?`): un
              // `sid` NO-null y NO-String (p.ej. un número de un peer) haría
              // lanzar el cast `as String?` — un TypeError que abortaría el
              // LOAD entero, justo lo que esta tolerancia promete evitar.
              seriesId: wireString(msg['sid']),
              queue: queue,
              queueIndex: queueIndex,
              autoNext: wireBool(msg['an'], true),
              audioLang: wireString(msg['alang']),
              subtitleLang: wireString(msg['slang']),
              positionAgeMs: wireInt(msg['age'], -1),
              source: wireString(msg['src']),
              sender: peerInfo.hello,
              peer: peerInfo,
              takeControl: deferControl ? take : null,
            ));
            break;

          case MsgType.command:
            if (!paired) return;
            // Órdenes que llevan una cola cifrada: se entregan ya descifradas.
            if (msg['q'] != null && sessionKey != null) {
              msg['items'] = await decryptCastQueue(sessionKey!, msg['q']);
            }
            _commandController.add({...msg, kCastFrom: peerInfo});
            break;

          case MsgType.historySync:
            // Feature H (fase 5) — SOLO sobre el canal emparejado. El móvil nos
            // manda sus deltas; el host los mezcla en la partición de ESTE socket
            // y responde por ESTE MISMO socket. Se emite el evento con el socket
            // ORIGEN y su `loadDeviceId` (el del LOAD autenticado de esta
            // conexión) — NO se toca `_activeWs`: si otro móvil hace un LOAD
            // mientras el merge está en vuelo, su reasignación de `_activeWs` NO
            // debe desviar esta respuesta (era la fuga cruzada entre
            // dispositivos). Parseo DEFENSIVO (capado, tolerante).
            if (!paired) return;
            _historyController.add((ws, loadDeviceId, parseHistorySyncItems(msg)));
            break;
        }
      } catch (e) {
        // Por sendMessageTo: el socket pudo cerrarse mientras se procesaba.
        sendMessageTo(ws, MsgType.error,
            {'e': e.runtimeType.toString(), 'code': CastErrorCode.badLoad});
      }
    }

    // En serie: varios mensajes esperan a descifrar algo, y una orden no debe
    // adelantar al LOAD o a la cola que la precede.
    var chain = Future<void>.value();
    void gone() {
      leavePairing();
      _releaseSocket(ws);
    }

    ws.listen((data) => chain = chain.then((_) => handle(data)),
        onDone: gone, onError: (_) => gone());
  }

  /// Un socket de control se cerró — BACK/stop del móvil, o el [pingInterval]
  /// mató un medio-abierto (NAT/Wi-Fi power-save). Suelta las referencias
  /// globales que apuntaban a ÉL para no dejar `_controllingWs`/`_activeWs`
  /// colgando de un socket muerto. Sin esto, tras una caída silenciosa del
  /// controlador un 2º móvil que tomara el control mandaría `superseded` al
  /// socket MUERTO del 1º (tragado por el try/catch de [_handleSocket]) en vez de
  /// a su socket vivo, y el 1º nunca se enteraría de que perdió el control. Solo
  /// limpia si la referencia sigue siendo ESTE socket: un LOAD posterior de otra
  /// conexión (toma de control) ya pudo reasignar `_controllingWs`/`_activeWs`, y
  /// el cierre diferido del socket cedido (`superseded`) no debe borrar al nuevo
  /// dueño.
  void _releaseSocket(WebSocket ws) {
    if (_peers.containsKey(ws) && !_goneController.isClosed) {
      _goneController.add(ws);
    }
    _peers.remove(ws);
    _sealers.remove(ws);
    _setPending(ws, false);
    if (identical(_controllingWs, ws)) _controllingWs = null;
    if (identical(_activeWs, ws)) _activeWs = null;
  }

  Map<String, dynamic> get _versionField =>
      helloBuilder == null ? const {} : const {'pv': kCastProtocolVersion};

  static String _genPin() {
    // 6 dígitos con bytes CSPRNG (no Random()).
    final b = randomBytes(4);
    final n = (b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]) & 0x7fffffff;
    return (n % 1000000).toString().padLeft(6, '0');
  }

  /// True si [peer] está en enfriamiento por bloqueo (AC2). Un enfriamiento ya
  /// vencido se limpia aquí (perezosamente) — pero se conserva el contador de
  /// rondas de bloqueo, para que el backoff siga creciendo si el mismo peer
  /// reincide enseguida.
  bool _peerLockedOut(String peer) {
    final g = _pinGuards[peer];
    final until = g?.lockedUntil;
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    g!.lockedUntil = null;
    g.failsInWindow = 0;
    g.windowStart = null;
    return false;
  }

  /// Registra un intento de PIN fallido para [peer]. Devuelve true si ESTE
  /// fallo alcanzó [pinMaxAttempts] dentro de [pinAttemptWindow] y disparó un
  /// bloqueo. El enfriamiento crece por backoff exponencial (base
  /// [pinLockoutBase], tope [pinLockoutMax]) por cada ronda consecutiva.
  bool _registerPinFailure(String peer) {
    final now = DateTime.now();
    final g = _pinGuards.putIfAbsent(peer, _PinAttemptGuard.new);
    if (g.windowStart == null ||
        now.difference(g.windowStart!) > pinAttemptWindow) {
      g.windowStart = now;
      g.failsInWindow = 0;
    }
    g.failsInWindow++;
    if (g.failsInWindow >= pinMaxAttempts) {
      g.lockoutRounds++;
      final shift = (g.lockoutRounds - 1).clamp(0, 20);
      final backoff = pinLockoutBase * (1 << shift);
      g.lockedUntil =
          now.add(backoff > pinLockoutMax ? pinLockoutMax : backoff);
      g.failsInWindow = 0;
      g.windowStart = null;
      return true;
    }
    return false;
  }

  /// Fallos del código por minuto, entre todas las direcciones, a partir de
  /// los cuales deja de probarse (como los 20/min de la página web).
  static const maxPinFailsPerMinute = 20;

  /// Fallos, vengan de donde vengan, tras los que el código cambia: quien lo
  /// va adivinando vuelve a empezar, y en la TV se ve el nuevo.
  static const pinFailsBeforeRenew = 10;

  final List<DateTime> _recentPinFails = [];
  int _pinFailsSinceNew = 0;

  bool _pinTrialsPaused() {
    final now = DateTime.now();
    _recentPinFails
        .removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    return _recentPinFails.length >= maxPinFailsPerMinute;
  }

  void _countPinFailure() {
    _recentPinFails.add(DateTime.now());
    if (++_pinFailsSinceNew >= pinFailsBeforeRenew) renewPin();
  }

  /// Olvida los fallos de [peer] tras un emparejamiento válido (PIN o token).
  void _clearPinGuard(String peer) => _pinGuards.remove(peer);
}

/// Estado por peer del guardia anti-fuerza-bruta del PIN (AC2). Vive en la
/// instancia del [CastReceiverServer], indexado por IP remota, para que el
/// límite sea CROSS-SOCKET: reconectar no reinicia el contador.
class _PinAttemptGuard {
  /// Fallos acumulados dentro de la ventana actual.
  int failsInWindow = 0;

  /// Inicio de la ventana deslizante en curso (null = sin ventana activa).
  DateTime? windowStart;

  /// Cuántas veces consecutivas este peer ha sido bloqueado (para el backoff).
  int lockoutRounds = 0;

  /// Instante hasta el que el peer está bloqueado (null = no bloqueado).
  DateTime? lockedUntil;
}

/// Comparación que tarda lo mismo acierte o no.
bool _sameText(String a, String b) {
  var diff = a.length ^ b.length;
  for (var i = 0; i < a.length && i < b.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
