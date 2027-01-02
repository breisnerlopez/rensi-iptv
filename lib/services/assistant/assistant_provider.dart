import 'dart:async';

import 'package:flutter/foundation.dart';

/// Por qué no hay respuesta. Cada uno tiene su frase en pantalla.
/// Un servicio que sabe decir qué modelos ofrece hoy. Aparte de
/// [AssistantProvider]: no todos lo tienen.
abstract interface class AssistantModelLister {
  Future<List<String>> models();
}

enum AssistantErrorKind {
  /// No hay clave, dirección o modelo.
  noKey,

  /// Sin red o el servicio no contesta.
  network,

  /// Pasó el tiempo máximo.
  timeout,

  /// La clave no vale.
  unauthorized,

  /// El servicio no atiende a esta cuenta o región.
  forbidden,

  /// Sin saldo o tope de gasto alcanzado: repetir no sirve.
  quota,

  /// Demasiadas peticiones seguidas: repetir más tarde sí sirve.
  rateLimit,

  /// El modelo escrito no existe en ese servicio.
  model,

  /// El servicio rechazó la petición.
  badRequest,

  /// Fallo del servicio.
  server,

  /// Servicio saturado.
  overloaded,

  /// Contestó algo que no se entiende.
  invalidResponse,

  /// La respuesta se cortó a medias.
  interrupted,

  /// La cerró la persona.
  cancelled,
}

class AssistantException implements Exception {
  const AssistantException(
    this.kind, {
    this.detail,
    this.status,
    this.retryAfter,
    this.partial = '',
  });

  final AssistantErrorKind kind;

  /// Lo que dijo el servicio, ya sin claves. Para el registro, no para pintar.
  final String? detail;
  final int? status;
  final Duration? retryAfter;

  /// Texto recibido antes del corte.
  final String partial;

  @override
  String toString() => 'AssistantException(${kind.name}'
      '${status == null ? '' : ', $status'}'
      '${detail == null ? '' : ', $detail'})';
}

enum ChatRole { system, user, assistant, tool }

/// Una herramienta que el modelo pide ejecutar.
@immutable
class ToolCall {
  const ToolCall({required this.id, required this.name, required this.arguments});

  final String id;
  final String name;

  /// JSON tal como lo escribió el modelo; puede venir mal formado.
  final String arguments;
}

/// Un mensaje de la conversación, en forma neutra: cada servicio lo escribe a
/// su manera, y por eso se puede cambiar de servicio a mitad.
@immutable
class ChatMessage {
  const ChatMessage.system(this.content)
      : role = ChatRole.system,
        toolCalls = const [],
        toolCallId = null,
        reasoning = null;

  const ChatMessage.user(this.content)
      : role = ChatRole.user,
        toolCalls = const [],
        toolCallId = null,
        reasoning = null;

  const ChatMessage.assistant(
    this.content, {
    this.toolCalls = const [],
    this.reasoning,
  })  : role = ChatRole.assistant,
        toolCallId = null;

  const ChatMessage.tool(String this.toolCallId, this.content)
      : role = ChatRole.tool,
        toolCalls = const [],
        reasoning = null;

  final ChatRole role;
  final String content;
  final List<ToolCall> toolCalls;
  final String? toolCallId;

  /// Razonamiento que algunos modelos exigen recibir de vuelta junto a sus
  /// llamadas a herramientas.
  final String? reasoning;
}

/// Una herramienta tal como se le describe al modelo.
@immutable
class ToolSpec {
  const ToolSpec(this.name, this.description, this.parameters);

  final String name;
  final String description;

  /// Esquema JSON de los argumentos.
  final Map<String, Object?> parameters;
}

/// Lo que contestó el modelo en una vuelta.
@immutable
class ChatTurn {
  const ChatTurn({
    required this.text,
    this.toolCalls = const [],
    this.reasoning,
    this.truncated = false,
  });

  final String text;
  final List<ToolCall> toolCalls;
  final String? reasoning;

  /// Se acabó el tope de texto: puede faltar el final.
  final bool truncated;
}

/// Se cumple al cancelar; quien lee la respuesta deja de leer.
class AssistantCancel {
  final Completer<void> _done = Completer<void>();

  bool get isCancelled => _done.isCompleted;
  Future<void> get whenCancelled => _done.future;

  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// Un servicio de IA. Hoy solo hay uno ([OpenAiCompatibleProvider], que sirve
/// para DeepSeek, OpenAI y compatibles); otro formato se añade implementando
/// esto, sin tocar la conversación ni las herramientas.
abstract interface class AssistantProvider {
  /// Pide la siguiente vuelta. [onText] recibe el texto según llega. Lanza
  /// [AssistantException].
  Future<ChatTurn> chat(
    List<ChatMessage> messages, {
    List<ToolSpec> tools = const [],
    void Function(String delta)? onText,
    AssistantCancel? cancel,
  });

  /// Comprueba clave, dirección y modelo con una petición mínima.
  Future<void> test();

  void close();
}
