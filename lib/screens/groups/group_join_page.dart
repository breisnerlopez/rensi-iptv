import 'dart:async';

/// Lo que alguien mandó desde su teléfono para meter a esta TV en un grupo.
class GroupJoinRequest {
  const GroupJoinRequest({required this.code, this.nick = '', this.share});

  /// Tal como se escribió o se pegó: puede ser un enlace entero.
  final String code;

  /// Vacío = el que ya propone la TV.
  final String nick;

  /// «Compartir lo que veo», si la página lo preguntó; null = lo que diga la
  /// TV.
  final bool? share;
}

/// Qué contestar al teléfono.
enum GroupJoinReply {
  /// La TV ya está en el grupo.
  joined,

  /// El código no vale: puede corregirlo y volver a mandarlo.
  badCode,
  codeExpired,

  /// No tiene arreglo desde el teléfono: el motivo está en la TV.
  failed,
}

/// Textos de la página, en el idioma de la TV.
class GroupJoinPageTexts {
  const GroupJoinPageTexts({
    required this.language,
    required this.rtl,
    required this.title,
    required this.intro,
    required this.codeLabel,
    required this.nickLabel,
    required this.nick,
    required this.shareLabel,
    required this.share,
    required this.privacy,
    required this.send,
    required this.working,
    required this.replies,
  });

  final String language;
  final bool rtl;
  final String title, intro, codeLabel, nickLabel;

  /// El nombre que propone la TV; la página lo enseña ya escrito.
  final String nick;

  /// «Compartir lo que veo»: la casilla de la página y cómo nace.
  final String shareLabel;
  final bool share;

  /// «Qué ven los demás de ti», para leerlo antes de mandar.
  final String privacy;
  final String send, working;

  /// Qué decir tras cada respuesta.
  final Map<GroupJoinReply, String> replies;
}

/// Una página publicada y viva.
abstract class GroupJoinPageSession {
  /// Lo que lleva el QR: dirección en la red de casa con una ruta al azar.
  Uri get address;

  /// Cuándo deja de valer.
  DateTime get expires;

  /// Se completa cuando la página deja de existir: usada, caducada, con los
  /// intentos agotados o cerrada. La pantalla publica otra si sigue abierta.
  Future<void> get closed;

  /// La retira. Sin efecto si ya se retiró.
  Future<void> close();
}

/// «El móvil mete a la TV»: mientras la TV enseña «Unirme con un código»,
/// publica en la red de casa una página donde pegar el código desde el
/// teléfono. La cámara del teléfono abre el QR en su navegador: no hace falta
/// la app ni un lector propio.
///
/// La app tiene UNA sola pieza que abre puertos (el servicio de control); esta
/// interfaz es lo que las pantallas del grupo le piden. Sin implementación
/// ([current] a null) no hay QR y queda el teclado.
///
/// Contrato de quien la implemente:
///  - ruta al azar e imposible de adivinar (≥ 96 bits), solo red local;
///  - caduca sola a los [life] y al llamar a `close()`;
///  - **un uso**: tras un [GroupJoinReply.joined] no acepta más envíos; los
///    fallos ([GroupJoinReply.badCode], [GroupJoinReply.codeExpired]) se pueden
///    corregir y repetir, con un tope de intentos;
///  - el código y el apodo no se escriben en ningún registro;
///  - llama a `onRequest` de uno en uno y contesta al teléfono con su respuesta.
///
/// Sobre el servicio de control (`LocalHub.publishOnce`, rama
/// `feat/enviar-tv-a-tv`) es este adaptador, que se añade al integrar las dos
/// ramas junto a `GroupJoinPage.current = HubGroupJoinPage();`:
///
/// ```dart
/// class HubGroupJoinPage implements GroupJoinPage {
///   @override
///   Future<GroupJoinPageSession?> publish({
///     required GroupJoinPageTexts texts,
///     required Future<GroupJoinReply> Function(GroupJoinRequest) onRequest,
///     Duration life = GroupJoinPage.life,
///   }) async {
///     final session = await LocalHub.current?.publishOnce(
///       page: OneTimePage(
///         html: groupJoinPageHtml(texts), // formulario: `code` y `nick`
///         fields: const {'code': 400, 'nick': 40, 'share': 2},
///       ),
///       life: life,
///       maxTries: 5,
///       onSubmit: (fields) async {
///         final reply = await onRequest(GroupJoinRequest(
///             code: fields['code'] ?? '',
///             nick: fields['nick'] ?? '',
///             // Casilla HTML: llega «1» marcada y no llega desmarcada.
///             share: fields['share'] == '1'));
///         return switch (reply) {
///           // Un uso: al unirse, o si el fallo no se arregla desde el
///           // teléfono, la página se retira (la TV publica otra si procede).
///           GroupJoinReply.joined || GroupJoinReply.failed =>
///             OneTimeReply.done(groupJoinDoneHtml(texts, reply)),
///           // Se puede corregir y repetir; gasta un intento de los 5. El
///           // segundo argumento (el formulario otra vez, con el aviso
///           // arriba) está PEDIDO a la base: hoy `retry` contesta JSON, que
///           // una página sin scripts enseñaría en crudo. Mientras no
///           // exista: `OneTimeReply.done(groupJoinDoneHtml(texts, reply))`,
///           // y quien se equivocó vuelve a apuntar al QR nuevo de la TV.
///           GroupJoinReply.badCode || GroupJoinReply.codeExpired =>
///             OneTimeReply.retry(reply.name, groupJoinPageHtml(texts, reply)),
///         };
///       },
///     );
///     return session == null ? null : _HubSession(session);
///   }
/// }
///
/// class _HubSession implements GroupJoinPageSession {
///   _HubSession(this._s);
///   final OneTimeSession _s;
///   @override Uri get address => _s.address;
///   @override DateTime get expires => _s.expires;
///   @override Future<void> get closed => _s.closed;
///   @override Future<void> close() => _s.close();
/// }
/// ```
///
/// `code` admite 400 caracteres porque se puede pegar el mensaje entero de la
/// invitación. La puerta no deja ejecutar scripts (`default-src 'none'`): la
/// página es un formulario HTML corriente (`method="post"`, campos `code`,
/// `nick` —con `value` = `texts.nick` y `maxlength="20"`— y la casilla
/// `share` con `value="1"`, marcada si `texts.share`), con
/// `texts.privacy` a la vista y `texts.replies[respuesta]` en la página de
/// después. Un segundo envío mientras la TV comprueba el primero lo corta la
/// propia puerta (403), así que `onRequest` nunca se solapa.
abstract class GroupJoinPage {
  /// La de la app. La pone quien integra el servicio de control.
  static GroupJoinPage? current;

  static const life = Duration(minutes: 10);

  /// Publica la página. Null si ahora no se puede (sin red local, servicio
  /// apagado): la pantalla sigue con el teclado, sin error.
  Future<GroupJoinPageSession?> publish({
    required GroupJoinPageTexts texts,
    required Future<GroupJoinReply> Function(GroupJoinRequest request) onRequest,
    Duration life = GroupJoinPage.life,
  });
}
