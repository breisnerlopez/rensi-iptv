// Protocolo v2 del casting por LAN. Se apoya en el sobre, el emparejamiento y
// el cifrado de cast_protocol.dart y añade: negociación de versión, cola de
// reproducción dueña la TV, pistas con detalle, estado completo y errores con
// código.
//
// Reglas de compatibilidad:
//  - Todo es aditivo: un extremo v1 ignora los tipos y campos que no conoce.
//  - Ningún extremo envía órdenes v2 si el otro no se anunció v2.
//  - Todo parseo es tolerante: un campo de tipo inesperado nunca lanza.
//
// Dart puro (sin Flutter): lo comparten la app y tool/cast_probe.dart.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'cast_protocol.dart';
import 'cast_socket_guard.dart';

const int kCastProtocolVersion = 2;

/// Puerto preferido del receptor. Fijo para que «Introducir dirección» y la
/// reconexión solo necesiten la IP; si está ocupado se usa uno efímero.
const int kCastDefaultPort = 48655;

/// Elementos de cola por mensaje (`load`, `queue_append`…).
const int kCastMaxQueue = 200;

/// Tope de la cola que la TV acumula.
const int kCastMaxQueueTotal = 1000;

/// Lo que un receptor sabe hacer. El emisor oculta lo que no esté.
class CastCap {
  static const queue = 'queue';
  static const queueEdit = 'queue_edit';
  static const tracks = 'tracks';
  static const rate = 'rate';
  static const subExt = 'sub_ext';
  static const subDelay = 'sub_delay';
  static const audioDelay = 'audio_delay';
  static const remote = 'remote';
  static const config = 'config';

  /// Lo dice quien PIDE en su saludo: es una TV, no un teléfono.
  static const isTv = 'tv';

  /// Acepta un LOAD sin dirección, usuario ni clave si quien lo manda PRUEBA
  /// que tiene esa misma lista (`sp`, ver [loadSourceProof]): entonces usa los
  /// suyos. No anuncia qué listas tiene.
  static const loadProof = 'load_proof';

  /// Atiende órdenes del servicio de control (lib/services/commands/).
  static const commands = 'cmd';

  /// Retira el pase anterior de quien se lo demuestre ([kPassRetireOrder]).
  /// Es del emparejado: vale también con el relevo apagado.
  static const passRetire = 'pass_retire';
}

/// Código de error del receptor (campo `err.code` de `state`).
class CastErrorCode {
  static const forbidden = 'forbidden'; // 401/403: cuenta o límite de pantallas
  static const notFound = 'not_found'; // 404/410: el enlace ya no existe
  static const unsupported = 'unsupported'; // contenedor o códec
  static const network = 'network'; // sin conexión con el servidor
  static const timeout = 'timeout'; // no arrancó a tiempo
  static const tvClosed = 'tv_closed'; // en segundo plano y sin permiso
  static const badLoad = 'bad_load'; // LOAD ilegible
  /// LOAD sin credenciales cuya prueba no casa con ninguna lista de la TV:
  /// quien envía lo repite con ellas, como siempre.
  static const needCreds = 'need_creds';
  /// La TV no reproduce el envío: pide su PIN parental y no se dio (o se
  /// está pidiendo: viene con `ttl`), la app está cerrada con PIN, la cuenta
  /// no tiene conexiones libres, o no pudo comprobarlo.
  static const parental = 'parental';
  static const locked = 'locked';
  static const busy = 'busy';
  static const rejected = 'rejected';
  static const unknown = 'unknown';

  /// Clasifica el texto de error del motor (libmpv/ffmpeg) o de HTTP.
  static String classify(String raw) {
    final s = raw.toLowerCase();
    bool has(String x) => s.contains(x);
    if (has('403') || has('401') || has('forbidden') || has('unauthorized')) {
      return forbidden;
    }
    if (has('404') || has('410') || has('not found')) return notFound;
    if (has('timed out') || has('timeout')) return timeout;
    if (has('unrecognized file format') ||
        has('no video or audio') ||
        has('codec') ||
        has('unsupported') ||
        has('decoder')) {
      return unsupported;
    }
    if (has('connection') ||
        has('network') ||
        has('resolve') ||
        has('refused') ||
        has('unreachable') ||
        has('failed to open')) {
      return network;
    }
    return unknown;
  }
}

String wireString(dynamic v) => v is String ? v : '';
int wireInt(dynamic v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
int? wireIntOrNull(dynamic v) => v is num ? v.toInt() : null;
bool wireBool(dynamic v, [bool fallback = false]) => v is bool ? v : fallback;
Map<String, dynamic>? wireMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : null;

String _cap(String s, int max) => s.length > max ? s.substring(0, max) : s;

/// Saludo de versión. La TV añade [session] si tiene una sesión abierta.
class CastHello {
  final int version;
  final Set<String> caps;

  /// Nombre legible del aparato («Salón», «Pixel de Ana»).
  final String name;

  /// Id estable del móvil (`did` del LOAD) o de la TV.
  final String deviceId;

  /// Este extremo tiene Trakt conectado (decide quién registra; ver F6.3).
  final bool trakt;

  /// Huella de la fuente activa del móvil ([castSourceKey]).
  final String source;

  /// Sesión en curso en la TV, o null.
  final CastSessionInfo? session;

  /// Solo de quien recibe: el id con el que ESTE aparato se presenta cuando
  /// es él quien envía (su `did` de entonces). Así el otro sabe que «a quien
  /// envío» y «quien me envía» son el mismo aparato (envíos cruzados).
  final String senderId;

  const CastHello({
    this.senderId = '',
    this.version = kCastProtocolVersion,
    this.caps = const {},
    this.name = '',
    this.deviceId = '',
    this.trakt = false,
    this.source = '',
    this.session,
  });

  bool get isV2 => version >= 2;

  /// Para un teléfono ajeno a la sesión: que hay algo sonando, no qué ni de quién.
  CastHello withoutDetails() => session == null
      ? this
      : CastHello(
          version: version,
          caps: caps,
          name: name,
          deviceId: deviceId,
          trakt: trakt,
          source: source,
          senderId: senderId,
          session: CastSessionInfo(id: session!.id),
        );

  Map<String, dynamic> toJson() => {
        'pv': version,
        if (caps.isNotEmpty) 'caps': caps.toList()..sort(),
        if (name.isNotEmpty) 'name': name,
        if (deviceId.isNotEmpty) 'did': deviceId,
        'trakt': trakt,
        if (source.isNotEmpty) 'src': source,
        if (senderId.isNotEmpty) 'sdid': senderId,
        if (session != null) 'ses': session!.toJson(),
      };

  factory CastHello.fromJson(Map<String, dynamic> j) {
    final caps = j['caps'];
    final ses = wireMap(j['ses']);
    return CastHello(
      version: wireInt(j['pv'], 1),
      caps: caps is List ? caps.whereType<String>().take(64).toSet() : const {},
      name: _cap(wireString(j['name']), 80),
      deviceId: _cap(wireString(j['did']), 80),
      senderId: _cap(wireString(j['sdid']), 80),
      trakt: wireBool(j['trakt']),
      source: _cap(wireString(j['src']), 80),
      session: ses == null ? null : CastSessionInfo.fromJson(ses),
    );
  }
}

/// Resumen de la sesión abierta en la TV.
class CastSessionInfo {
  final String id;

  /// Móvil que la inició: solo él la retoma al reconectar.
  final String ownerDeviceId;
  final String contentType;
  final String itemId;
  const CastSessionInfo({
    required this.id,
    this.ownerDeviceId = '',
    this.contentType = '',
    this.itemId = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'did': ownerDeviceId,
        'ct': contentType,
        'item': itemId,
      };

  factory CastSessionInfo.fromJson(Map<String, dynamic> j) => CastSessionInfo(
        id: wireString(j['id']),
        ownerDeviceId: wireString(j['did']),
        contentType: wireString(j['ct']),
        itemId: wireString(j['item']),
      );
}

const _schemes = {
  'http', 'https', 'rtsp', 'rtsps', 'rtmp', 'rtmps', 'rtmpt', 'rtmpe', //
  'rtp', 'udp', 'srt', 'mms', 'mmsh', 'mmst',
};

/// Solo direcciones de red: la TV nunca abre archivos ni bases de datos suyas
/// (`file:`, `content:`, rutas sueltas) porque un móvil se lo diga.
bool castUrlAllowed(String url) {
  final colon = url.indexOf('://');
  return colon > 0 && _schemes.contains(url.substring(0, colon).toLowerCase());
}

/// Un elemento de la cola de la TV: película, episodio, canal o archivo.
class CastQueueItem {
  /// Id de stream (Xtream), URL (M3U) o id de contenido (archivo).
  final String id;

  /// Clave con la que se guarda el historial. Vacía = [id].
  final String historyId;
  final String title;
  final String seriesTitle;
  final String ext;
  final int? season;
  final int? episode;
  final int durationMs;
  final String image;

  /// URL completa. Vacía = se arma con las credenciales Xtream del LOAD.
  final String url;

  const CastQueueItem({
    required this.id,
    this.historyId = '',
    this.title = '',
    this.seriesTitle = '',
    this.ext = '',
    this.season,
    this.episode,
    this.durationMs = 0,
    this.image = '',
    this.url = '',
  });

  String get historyKey => historyId.isEmpty ? id : historyId;

  Map<String, dynamic> toJson({bool withUrl = true}) => {
        'id': id,
        if (historyId.isNotEmpty && historyId != id) 'hid': historyId,
        if (title.isNotEmpty) 'title': title,
        if (seriesTitle.isNotEmpty) 'st': seriesTitle,
        if (ext.isNotEmpty) 'ext': ext,
        if (season != null) 's': season,
        if (episode != null) 'e': episode,
        if (durationMs > 0) 'dur': durationMs,
        if (image.isNotEmpty) 'thumb': image,
        if (withUrl && url.isNotEmpty) 'url': url,
      };

  factory CastQueueItem.fromJson(Map<String, dynamic> j) {
    final url = _cap(wireString(j['url']), 4096);
    String http(dynamic v) {
      final s = _cap(wireString(v), 4096);
      return s.startsWith('http://') || s.startsWith('https://') ? s : '';
    }

    return CastQueueItem(
      id: _cap(wireString(j['id']), 4096),
      historyId: _cap(wireString(j['hid']), 4096),
      title: _cap(wireString(j['title']), 300),
      seriesTitle: _cap(wireString(j['st']), 300),
      ext: _cap(wireString(j['ext']), 12),
      season: wireIntOrNull(j['s']),
      episode: wireIntOrNull(j['e']),
      durationMs: wireInt(j['dur']),
      image: http(j['thumb']),
      url: castUrlAllowed(url) ? url : '',
    );
  }
}

/// Parseo tolerante de una lista de elementos: descarta los que no traen id y
/// los repetidos (los ids identifican dentro de la cola), y capa a [max].
List<CastQueueItem> parseCastQueue(dynamic raw, {int max = kCastMaxQueue}) {
  if (raw is! List) return const [];
  final out = <CastQueueItem>[];
  final seen = <String>{};
  var scanned = 0;
  for (final e in raw) {
    if (++scanned > max * 2 || out.length >= max) break;
    if (e is! Map) continue;
    final it = CastQueueItem.fromJson(Map<String, dynamic>.from(e));
    if (it.id.isEmpty || !seen.add(it.id)) continue;
    out.add(it);
  }
  return out;
}

/// La cola viaja comprimida y cifrada: lleva URLs con credenciales (M3U) y así
/// 200 elementos caben de sobra en 64 KB.
Future<Map<String, String>> encryptCastQueue(
    SecretKey key, List<CastQueueItem> items) async {
  final json = jsonEncode([for (final it in items) it.toJson()]);
  return CastCrypto.encryptBytes(key, gzip.encode(utf8.encode(json)));
}

Future<List<CastQueueItem>> decryptCastQueue(SecretKey key, dynamic enc) async {
  final map = wireMap(enc);
  if (map == null) return const [];
  final clear = await CastCrypto.decryptBytes(key, map);
  return parseCastQueue(jsonDecode(utf8.decode(castGunzip(clear, max: 4 << 20))));
}

/// Una pista con el detalle que muestra el móvil.
class CastTrackInfo {
  final String id;
  final String label;
  final String lang;
  final String codec;
  final int channels;
  final bool forced;
  final bool isDefault;
  final bool selected;
  const CastTrackInfo({
    required this.id,
    this.label = '',
    this.lang = '',
    this.codec = '',
    this.channels = 0,
    this.forced = false,
    this.isDefault = false,
    this.selected = false,
  });

  /// `id`, `label` y `sel` son los del protocolo v1.
  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label.isNotEmpty ? label : (lang.isNotEmpty ? lang : id),
        'sel': selected,
        if (lang.isNotEmpty) 'lang': lang,
        if (codec.isNotEmpty) 'codec': codec,
        if (channels > 0) 'ch': channels,
        if (forced) 'forced': true,
        if (isDefault) 'default': true,
      };

  factory CastTrackInfo.fromJson(Map<String, dynamic> j) => CastTrackInfo(
        id: wireString(j['id']),
        label: wireString(j['label']),
        lang: wireString(j['lang']),
        codec: wireString(j['codec']),
        channels: wireInt(j['ch']),
        forced: wireBool(j['forced']),
        isDefault: wireBool(j['default']),
        selected: wireBool(j['sel']),
      );
}

/// Error del receptor.
class CastPlaybackError {
  final String code;
  final String itemId;
  const CastPlaybackError(this.code, {this.itemId = ''});
}

/// Estado completo del receptor (cuerpo de `state`). Los campos v1 (`status`,
/// `playing`, `pos`, `dur`, `id`, `vol`) conservan nombre y significado.
class CastReceiverState {
  final String itemId;
  final int index; // qi
  final int count; // qn
  final bool playing;
  final bool buffering;
  final int posMs;
  final int durMs;
  final int bufferedMs; // hasta dónde hay búfer (posición absoluta)
  final double rate;
  final double volume;
  final int subDelayMs;
  final int audioDelayMs;
  final bool autoNext;
  final String? errorCode;
  final Set<String>? caps;

  /// Identificador del visionado ([CastItemEnd.key]).
  final String playId;

  /// La TV registra esta sesión en Trakt.
  final bool tvReports;

  /// No registrar en ningún aparato, ni en el historial del móvil. Con `rep` a
  /// verdadero al enviarlo, un móvil anterior a este campo tampoco va a Trakt.
  final bool private;

  /// La TV está en pausa preguntando «¿Sigues ahí?».
  final bool asking;

  const CastReceiverState({
    this.itemId = '',
    this.index = 0,
    this.count = 0,
    this.playing = false,
    this.buffering = false,
    this.posMs = 0,
    this.durMs = 0,
    this.bufferedMs = 0,
    this.rate = 1,
    this.volume = 100,
    this.subDelayMs = 0,
    this.audioDelayMs = 0,
    this.autoNext = true,
    this.errorCode,
    this.caps,
    this.playId = '',
    this.tvReports = false,
    this.private = false,
    this.asking = false,
  });

  Map<String, dynamic> toJson() => {
        'status': errorCode != null
            ? 'error'
            : buffering
                ? 'buffering'
                : 'playing',
        'playing': playing,
        'pos': posMs,
        'dur': durMs,
        'id': itemId,
        'vol': volume,
        'qi': index,
        'qn': count,
        'buffering': buffering,
        if (bufferedMs > 0) 'buf': bufferedMs,
        'rate': rate,
        if (subDelayMs != 0) 'sd': subDelayMs,
        if (audioDelayMs != 0) 'ad': audioDelayMs,
        'an': autoNext,
        if (errorCode != null) 'err': {'code': errorCode},
        if (playId.isNotEmpty) 'k': playId,
        'rep': tvReports || private,
        if (private) 'prv': true,
        if (asking) 'ask': true,
        if (caps != null) 'caps': caps!.toList()..sort(),
      };

  factory CastReceiverState.fromJson(Map<String, dynamic> j) {
    final err = wireMap(j['err']);
    final caps = j['caps'];
    return CastReceiverState(
      itemId: wireString(j['id']),
      index: wireInt(j['qi']),
      count: wireInt(j['qn']),
      playing: wireBool(j['playing']),
      buffering: wireBool(j['buffering']),
      posMs: wireInt(j['pos']),
      durMs: wireInt(j['dur']),
      bufferedMs: wireInt(j['buf']),
      rate: j['rate'] is num ? (j['rate'] as num).toDouble() : 1,
      volume: j['vol'] is num ? (j['vol'] as num).toDouble() : 100,
      subDelayMs: wireInt(j['sd']),
      audioDelayMs: wireInt(j['ad']),
      autoNext: wireBool(j['an'], true),
      errorCode: err == null
          ? null
          : (wireString(err['code']).isEmpty
              ? CastErrorCode.unknown
              : wireString(err['code'])),
      caps: caps is List ? caps.whereType<String>().toSet() : null,
      playId: wireString(j['k']),
      tvReports: wireBool(j['rep']),
      private: wireBool(j['prv']),
      asking: wireBool(j['ask']),
    );
  }
}

/// Por qué se dejó un elemento.
class CastEndReason {
  static const eof = 'eof';
  static const skipped = 'skipped';
  static const stopped = 'stopped';
  static const replaced = 'replaced';
  static const error = 'error';
}

/// Cierre de un elemento, con lo necesario para escribir el historial del móvil
/// aunque llegue horas después. [agoMs] y no una hora absoluta: muchas TV
/// arrancan con el reloj mal.
class CastItemEnd {
  final String key;
  final CastQueueItem item;
  final String contentType;
  final String seriesId;
  final int posMs;
  final int durMs;
  final String reason;
  final int agoMs;

  /// La TV ya lo registra en Trakt: el móvil no debe hacerlo.
  final bool tvReports;

  /// Como en [CastReceiverState.private].
  final bool private;

  /// Se cortó pero la TV va a reintentar: sirve para guardar la posición, no es
  /// el final del visionado.
  final bool partial;
  const CastItemEnd({
    required this.key,
    required this.item,
    required this.contentType,
    this.seriesId = '',
    required this.posMs,
    required this.durMs,
    required this.reason,
    this.agoMs = 0,
    this.tvReports = false,
    this.private = false,
    this.partial = false,
  });

  /// El visionado al que pertenece: varios cierres del mismo llevan `~n`.
  String get playId => key.split('~').first;

  /// Un fallo cerca del final también cuenta: los créditos no cambian nada.
  bool get completed =>
      !partial &&
      (reason == CastEndReason.eof || castIsCompleted(posMs, durMs));

  Map<String, dynamic> toJson() => {
        'k': key,
        ...item.toJson(withUrl: false),
        'ct': contentType,
        if (seriesId.isNotEmpty) 'sid': seriesId,
        'pos': posMs,
        'dur': durMs,
        'why': reason,
        'ago': agoMs,
        'rep': tvReports || private,
        if (private) 'prv': true,
        if (partial) 'mid': true,
      };

  factory CastItemEnd.fromJson(Map<String, dynamic> j) => CastItemEnd(
        key: wireString(j['k']),
        // `dur` es la duración real en este mensaje, igual que en la cola.
        item: CastQueueItem.fromJson(j),
        contentType: wireString(j['ct']),
        seriesId: wireString(j['sid']),
        posMs: wireInt(j['pos']),
        durMs: wireInt(j['dur']),
        reason: wireString(j['why']),
        agoMs: wireInt(j['ago']),
        tvReports: wireBool(j['rep']),
        private: wireBool(j['prv']),
        partial: wireBool(j['mid']),
      );
}

/// Umbral de «visto» del casting: 90 % (el de Trakt es 80 % y lo aplica Trakt).
bool castIsCompleted(int posMs, int durMs) =>
    durMs > 0 && posMs >= durMs * 0.9;

/// Huella de una fuente: dos aparatos con la misma cuenta la calculan igual
/// aunque su id local de lista sea distinto.
///
/// OJO: es un SHA-256 sin sal de dirección y usuario, igual en todas las
/// casas: quien conozca (o adivine) la dirección y el usuario puede comprobar
/// que son esos, así que no es un secreto ni debe tratarse como anónima. Viene
/// del protocolo publicado (saludo y LOAD de la 2.24.1) y se mantiene por
/// compatibilidad; lo nuevo no se apoya en ella para decidir nada: ver
/// [loadSourceProof].
String castSourceKey({String? url, String? username}) {
  var u = (url ?? '').trim().toLowerCase();
  if (u.isEmpty) return '';
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  final digest = crypto.sha256.convert(utf8.encode('$u|${username ?? ''}'));
  return digest.toString().substring(0, 32);
}

/// Orden con la que un aparato recién emparejado pide retirar SU pase
/// anterior: `{p: passRetireProof(viejo, nuevo)}`. Siempre contesta `ok`.
const kPassRetireOrder = 'pass.retire';

/// Prueba de que quien tiene el pase [fresh] tenía también [old], sin
/// enseñarlo: HMAC-SHA256 con el pase viejo como clave sobre el nuevo. El
/// nuevo lo genera el receptor en cada emparejado, así que la prueba no sirve
/// para ningún otro pase.
String passRetireProof(String old, String fresh) {
  final mac = crypto.Hmac(crypto.sha256, utf8.encode(old))
      .convert(utf8.encode('rensi-pass-retire\n$fresh'));
  return base64Url.encode(mac.bytes).replaceAll('=', '');
}

/// Prueba de que quien envía tiene la lista entera —dirección, usuario Y
/// clave—, atada a ESTA conexión: HMAC-SHA256 con la clave de la sesión. No
/// se puede calcular sin la clave de la lista, no sirve en otra conexión y no
/// permite reconocer la misma lista en otra casa.
String loadSourceProof(List<int> sessionKeyBytes,
    {required String url, required String username, required String password}) {
  var u = url.trim().toLowerCase();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  final mac = crypto.Hmac(crypto.sha256, sessionKeyBytes)
      .convert(utf8.encode('rensi-load-src\n$u\n$username\n$password'));
  return base64Url.encode(mac.bytes).replaceAll('=', '');
}
