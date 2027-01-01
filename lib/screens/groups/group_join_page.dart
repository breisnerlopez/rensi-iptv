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
/// `feat/enviar-tv-a-tv`, con `OneTimeReply.retry(code, [html])` desde
/// f6a14783) es este adaptador. Esta rama no lleva esa base, así que aquí no
/// compilaría: se añade al integrar las dos, junto a
/// `GroupJoinPage.current = HubGroupJoinPage();`. Todo lo demás (el HTML, la
/// lectura de los campos, qué se contesta) ya está escrito y probado en
/// `GroupJoinForm` (`group_join_form.dart`):
///
/// ```dart
/// class HubGroupJoinPage implements GroupJoinPage {
///   @override
///   Future<GroupJoinPageSession?> publish({
///     required GroupJoinPageTexts texts,
///     required Future<GroupJoinReply> Function(GroupJoinRequest) onRequest,
///     Duration life = GroupJoinPage.life,
///   }) async {
///     // null: sin red local o con cuatro páginas ya publicadas.
///     final session = LocalHub.current?.publishOnce(
///       page: OneTimePage(
///         html: GroupJoinForm.page(texts),
///         fields: GroupJoinForm.fields,
///         maxBytes: GroupJoinForm.maxBytes,
///       ),
///       life: life,
///       maxTries: GroupJoinForm.maxTries,
///       onSubmit: (sent) async {
///         final answer = GroupJoinForm.answer(
///             texts, await onRequest(GroupJoinForm.request(sent)));
///         // `retry` gasta un intento y deja la página donde está, con el
///         // formulario y el aviso; `done` la retira.
///         return answer.retry
///             ? OneTimeReply.retry(answer.code, answer.html)
///             : OneTimeReply.done(answer.html);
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
/// Lo que hace la base y conviene saber: un campo más largo que su tope se
/// descarta ENTERO (aquí: sin `code` contesta «código incorrecto»; sin `nick`
/// vale el que propone la TV), y un segundo envío mientras se atiende otro
/// recibe 403 sin llegar a la pantalla ni gastar intento.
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
