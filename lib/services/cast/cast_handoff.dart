// Relevo entre aparatos por la red local: «Enviar a…» y «Traer aquí».
//
// Va por el mismo canal que el envío del teléfono a la TV (mismo
// descubrimiento, mismo emparejamiento, mismos aparatos de confianza; ver
// cast_protocol.dart) como órdenes del servicio de control
// (lib/services/commands/areas/handoff_commands.dart). Aquí están la
// referencia que viaja y la caja autenticada de TODAS las órdenes.
//
// Qué viaja: una REFERENCIA al contenido (tipo, id del catálogo, huella de la
// lista) y la posición. Nunca el servidor, el usuario, la clave ni una URL: el
// aparato que recibe lo resuelve con SU lista y, si no la tiene, lo dice.
//
// Cómo se autentica: cada mensaje va en una caja AES-GCM con la clave de la
// sesión, que solo tienen los dos aparatos emparejados y es distinta en cada
// conexión. Dentro lleva el sentido y un contador creciente, así que un mensaje
// falsificado, devuelto a quien lo envió o repetido se descarta.
//
// Dart puro (sin Flutter).
import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'cast_protocol.dart';
import 'cast_protocol_v2.dart';

/// Versión del relevo. Un aparato que recibe una mayor contesta
/// [HandoffCode.version] en vez de adivinar.
const int kHandoffVersion = 1;

/// Resultado (campo `code`). Los últimos no viajan: los pone quien envía.
class HandoffCode {
  static const opened = 'opened';

  /// El contenido está protegido allí: se ha pedido el PIN en su pantalla.
  static const parental = 'parental';

  /// Ese aparato no tiene esta lista.
  static const noSource = 'no_source';

  /// La tiene, pero ahora mismo usa otra.
  static const otherSource = 'other_source';

  /// Tiene la lista, y en ella no está el título.
  static const notFound = 'not_found';
  static const rejected = 'rejected';

  /// Tiene apagado el relevo entre aparatos.
  static const off = 'off';
  static const busy = 'busy';

  /// Respuesta a `pull`: esto es lo que se ve.
  static const playing = 'playing';

  /// Respuesta a `pull`: nada (o nada que se pueda contar).
  static const nothing = 'nothing';
  static const released = 'released';

  /// El mensaje es de una versión que este aparato no entiende.
  static const version = 'version';

  // ── Solo locales ──────────────────────────────────────────────────────────

  /// El otro aparato no anuncia el relevo (app antigua o apagado).
  static const unsupported = 'unsupported';

  /// Dormido o fuera de la red.
  static const unreachable = 'unreachable';
  static const timeout = 'timeout';

  /// El aparato elegido es este mismo.
  static const self = 'self';

  static bool isFailure(String code) =>
      code != opened && code != playing && code != released;
}

final _safeId = RegExp(r'^[A-Za-z0-9_.\-]{1,64}$');
final _sourceKey = RegExp(r'^[0-9a-f]{32}$');
final _urlKey = RegExp(r'^[A-Za-z0-9_\-]{43}$');

String _clean(String s, int max) {
  // Un título nunca es una dirección: si lo parece, no viaja.
  if (s.contains('://')) return '';
  return s.length > max ? s.substring(0, max) : s;
}

/// Referencia a un título o canal, sin nada que permita llegar a él salvo tener
/// la misma lista.
class HandoffRef {
  /// `live`, `vod` o `series` (un episodio).
  final String contentType;

  /// Id del catálogo Xtream. Vacío en una lista M3U, donde el id es la propia
  /// dirección: ahí se usa [urlKey].
  final String id;

  /// Huella de la dirección con la clave de la sesión ([handoffUrlKey]). Solo
  /// sirve para comparar con las direcciones que ya tiene el otro aparato.
  final String urlKey;
  final String seriesId;
  final int? season;
  final int? episode;
  final String title;
  final String seriesTitle;

  /// Huella de la lista ([castSourceKey]).
  final String source;

  const HandoffRef({
    required this.contentType,
    this.id = '',
    this.urlKey = '',
    this.seriesId = '',
    this.season,
    this.episode,
    this.title = '',
    this.seriesTitle = '',
    required this.source,
  });

  static const _types = {'live', 'vod', 'series'};

  /// Bien formada: lo único que se acepta enviar o recibir.
  bool get isValid =>
      _types.contains(contentType) &&
      _sourceKey.hasMatch(source) &&
      (id.isEmpty ? _urlKey.hasMatch(urlKey) : _safeId.hasMatch(id)) &&
      (urlKey.isEmpty || _urlKey.hasMatch(urlKey)) &&
      (seriesId.isEmpty || _safeId.hasMatch(seriesId));

  HandoffRef withUrlKey(String key) => HandoffRef(
        contentType: contentType,
        urlKey: key,
        seriesId: seriesId,
        season: season,
        episode: episode,
        title: title,
        seriesTitle: seriesTitle,
        source: source,
      );

  Map<String, dynamic> toJson() => {
        'ct': contentType,
        if (id.isNotEmpty) 'id': id,
        if (urlKey.isNotEmpty) 'uk': urlKey,
        if (seriesId.isNotEmpty) 'sid': seriesId,
        if (season != null) 's': season,
        if (episode != null) 'e': episode,
        if (_clean(title, 300).isNotEmpty) 'title': _clean(title, 300),
        if (_clean(seriesTitle, 300).isNotEmpty)
          'st': _clean(seriesTitle, 300),
        'src': source,
      };

  /// Tolerante con los tipos; null si no queda una referencia válida.
  static HandoffRef? fromJson(Map<String, dynamic>? j) {
    if (j == null) return null;
    final ref = HandoffRef(
      contentType: wireString(j['ct']),
      id: wireString(j['id']),
      urlKey: wireString(j['uk']),
      seriesId: wireString(j['sid']),
      season: wireIntOrNull(j['s']),
      episode: wireIntOrNull(j['e']),
      title: _clean(wireString(j['title']), 300),
      seriesTitle: _clean(wireString(j['st']), 300),
      source: wireString(j['src']),
    );
    return ref.isValid ? ref : null;
  }
}

/// Lo que se quiere enviar, como lo conoce este aparato. [url] NO viaja: solo
/// se usa aquí para calcular [HandoffRef.urlKey] una vez emparejado.
class HandoffDraft {
  final HandoffRef ref;
  final String url;
  const HandoffDraft(this.ref, {this.url = ''});

  bool get needsUrlKey => ref.id.isEmpty;
}

/// Huella de [url] con la clave de la sesión: no se puede calcular ni comprobar
/// sin estar emparejado, y no vale para otra conexión.
String handoffUrlKey(List<int> sessionKey, String url) => base64Url
    .encode(crypto.Hmac(crypto.sha256, sessionKey)
        .convert(utf8.encode('rensi-handoff-url\n$url'))
        .bytes)
    .replaceAll('=', '');

/// Respuesta a un mensaje de relevo.
class HandoffReply {
  final String code;

  /// Solo en [HandoffCode.playing].
  final HandoffRef? ref;
  final int posMs;

  /// Solo en [HandoffCode.playing]: [opening] mientras abre, [nowPlaying]
  /// desde la primera imagen o sonido de verdad. Vacío si quien contesta es
  /// anterior a este campo.
  final String state;
  static const opening = 'opening';
  static const nowPlaying = 'playing';

  /// Reproduce algo que no cuenta (oculto, sin rastro): no hay qué traerse.
  bool get untold => code == HandoffCode.playing && ref == null;

  /// Ya se ve (o no se sabe, y se da por bueno como antes).
  bool get reallyPlaying => code == HandoffCode.playing && state != opening;

  /// Solo con `parental`: el nombre de la pregunta que quedó esperando en el
  /// otro aparato (para retirarla con `handoff.cancel`) y lo que le queda.
  final String pendingId;
  final int pendingSeconds;

  const HandoffReply(this.code,
      {this.ref,
      this.posMs = 0,
      this.state = '',
      this.pendingId = '',
      this.pendingSeconds = 0});

  bool get ok => !HandoffCode.isFailure(code);

  Map<String, dynamic> toJson() => {
        'code': code,
        if (ref != null) 'ref': ref!.toJson(),
        if (posMs > 0) 'pos': posMs,
        if (state.isNotEmpty) 'st': state,
      };

  /// De la respuesta de una orden (`{ok, e?, r?}`).
  factory HandoffReply.fromResult(Map<String, dynamic> result) {
    if (result['ok'] != true) {
      final e = wireString(result['e']);
      final r = wireMap(result['r']);
      return HandoffReply(e.isEmpty ? HandoffCode.rejected : e,
          pendingId: wireString(r?['id']),
          pendingSeconds: wireInt(r?['ttl']).clamp(0, 600));
    }
    return HandoffReply.fromJson(wireMap(result['r']) ?? const {});
  }

  factory HandoffReply.fromJson(Map<String, dynamic> j) {
    final code = wireString(j['code']);
    final ref = HandoffRef.fromJson(wireMap(j['ref']));
    // «Reproduce» sin referencia solo vale si dice cómo va (`st`): es un
    // aparato que reproduce algo que no cuenta. Sin nada, no hay nada.
    if (code == HandoffCode.playing &&
        ref == null &&
        wireString(j['st']).isEmpty) {
      return const HandoffReply(HandoffCode.nothing);
    }
    return HandoffReply(
      code.isEmpty ? HandoffCode.rejected : code,
      ref: ref,
      posMs: wireInt(j['pos']).clamp(0, 1 << 40),
      state: wireString(j['st']) == opening
          ? opening
          : (wireString(j['st']) == nowPlaying ? nowPlaying : ''),
    );
  }
}

/// El mensaje no viene de quien debe, o ya se vio.
class HandoffAuthError implements Exception {
  final String why;
  const HandoffAuthError(this.why);
  @override
  String toString() => 'HandoffAuthError($why)';
}

/// Caja autenticada de los mensajes de relevo.
class HandoffCodec {
  /// De quien pide a quien recibe, y la vuelta.
  static const request = 'c2s';
  static const response = 's2c';

  /// Cierra [body] con [key]. [n] debe crecer en cada mensaje del mismo
  /// sentido dentro de una conexión.
  static Future<Map<String, dynamic>> seal(
    SecretKey key, {
    required String dir,
    required int n,
    required Map<String, dynamic> body,
  }) async =>
      {
        'box': await CastCrypto.encryptJson(
            key, {...body, 'v': kHandoffVersion, 'dir': dir, 'n': n}),
      };

  /// Abre un mensaje. Lanza [HandoffAuthError] si no lo cerró quien tiene
  /// [key], si va en el otro sentido o si su contador no supera [after].
  static Future<Map<String, dynamic>> open(
    SecretKey key,
    Map<String, dynamic> msg, {
    required String dir,
    required int after,
  }) async {
    final box = wireMap(msg['box']);
    if (box == null) throw const HandoffAuthError('sin caja');
    final Map<String, dynamic> clear;
    try {
      clear = await CastCrypto.decryptJson(key, box);
    } catch (_) {
      throw const HandoffAuthError('clave');
    }
    if (wireString(clear['dir']) != dir) {
      throw const HandoffAuthError('sentido');
    }
    if (wireInt(clear['n'], -1) <= after) {
      throw const HandoffAuthError('repetido');
    }
    return clear;
  }
}

/// Lo que hace la app con un relevo, en el aparato que recibe y en el que
/// envía. El receptor de la TV y las pantallas hablan con esto; las pruebas
/// ponen uno de mentira.
abstract class HandoffHost {
  /// Abre [ref] con la lista de este aparato. Devuelve un [HandoffCode]. Con
  /// [from] avisa en pantalla de quién lo envió y deja deshacerlo.
  Future<String> open(
    HandoffRef ref, {
    required int posMs,
    required String Function(String url) urlKey,
    String from = '',
  });

  /// [HandoffCode.opened] si [ref] se puede abrir aquí; si no, por qué.
  Future<String> canOpen(
      HandoffRef ref, String Function(String url) urlKey);

  /// Lo que se ve ahora, o null si no hay nada que contar.
  Future<HandoffReply?> nowPlaying(String Function(String url) urlKey);

  /// Cierra lo que se esté viendo y suelta su conexión. [to] es el aparato que
  /// lo sigue, para decirlo en pantalla.
  Future<void> release({String to = ''});

  /// Pausa y reanuda lo de aquí mientras se espera la respuesta del otro.
  void pauseLocal();
  void resumeLocal();
}
