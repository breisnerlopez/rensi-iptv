import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:http/http.dart' as http;

import 'assistant_presets.dart';
import 'assistant_provider.dart';

/// Cliente del formato «chat completions» con herramientas y respuesta por
/// trozos. Lo hablan OpenAI, DeepSeek y muchos otros; lo que cambia de uno a
/// otro está en [AssistantDialect].
class OpenAiCompatibleProvider
    implements AssistantProvider, AssistantModelLister {
  OpenAiCompatibleProvider(
    this.config, {
    http.Client? client,
    this.connectTimeout = const Duration(seconds: 20),
    this.idleTimeout = const Duration(seconds: 30),
    this.maxOutputTokens = 1500,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final AssistantConfig config;
  final http.Client _client;
  final bool _ownsClient;

  /// Lo que se espera a que el servicio empiece a contestar.
  final Duration connectTimeout;

  /// Lo que se espera entre un trozo y el siguiente.
  final Duration idleTimeout;
  final int maxOutputTokens;

  AssistantDialect get _dialect => config.preset.dialect;

  @override
  void close() {
    if (_ownsClient) _client.close();
  }

  // --- Petición ---------------------------------------------------------------

  Map<String, Object?> _wire(ChatMessage m) => switch (m.role) {
        ChatRole.system => {'role': 'system', 'content': m.content},
        ChatRole.user => {'role': 'user', 'content': m.content},
        ChatRole.tool => {
            'role': 'tool',
            'tool_call_id': m.toolCallId,
            'content': m.content,
          },
        ChatRole.assistant => {
            'role': 'assistant',
            // Con llamadas y sin texto, OpenAI quiere null y DeepSeek admite
            // los dos.
            'content':
                m.content.isEmpty && m.toolCalls.isNotEmpty ? null : m.content,
            if (m.toolCalls.isNotEmpty)
              'tool_calls': [
                for (final c in m.toolCalls)
                  {
                    'id': c.id,
                    'type': 'function',
                    'function': {
                      'name': c.name,
                      // Un JSON roto volvería como 400 en la vuelta siguiente.
                      'arguments': _validJson(c.arguments) ? c.arguments : '{}',
                    },
                  },
              ],
            // Solo DeepSeek lo entiende; a otro servicio le sobraría.
            if (_dialect == AssistantDialect.deepseek &&
                m.toolCalls.isNotEmpty &&
                (m.reasoning ?? '').isNotEmpty)
              'reasoning_content': m.reasoning,
          },
      };

  static bool _validJson(String s) {
    try {
      return jsonDecode(s) is Map;
    } catch (_) {
      return false;
    }
  }

  /// El cuerpo de la petición. A la vista para el test de contrato.
  Map<String, Object?> requestBody(
    List<ChatMessage> messages, {
    List<ToolSpec> tools = const [],
    bool stream = true,
    int? maxTokens,
  }) {
    final limit = maxTokens ?? maxOutputTokens;
    return {
      'model': config.model,
      'messages': [for (final m in messages) _wire(m)],
      if (stream) 'stream': true,
      if (tools.isNotEmpty) ...{
        'tools': [
          for (final t in tools)
            {
              'type': 'function',
              'function': {
                'name': t.name,
                'description': t.description,
                'parameters': t.parameters,
              },
            },
        ],
        'tool_choice': 'auto',
      },
      ...switch (_dialect) {
        AssistantDialect.openai => {'max_completion_tokens': limit},
        AssistantDialect.deepseek => {
            'max_tokens': limit,
            'thinking': {'type': 'disabled'},
          },
      },
    };
  }

  /// La clave solo viaja cifrada. La dirección sin cifrar del servicio
  /// simulado vale en pruebas y en la compilación de QA, nunca en la que se
  /// publica.
  static bool secureEnough(Uri uri,
          {required bool release, required bool qa}) =>
      uri.scheme == 'https' || !release || qa;

  http.Request _request(Map<String, Object?> body) {
    if (!config.isComplete) {
      throw const AssistantException(AssistantErrorKind.noKey);
    }
    final Uri uri;
    try {
      uri = config.endpoint('/chat/completions');
    } catch (_) {
      throw const AssistantException(AssistantErrorKind.noKey);
    }
    if (!secureEnough(uri,
        release: kReleaseMode, qa: const bool.fromEnvironment('RENSI_QA'))) {
      throw const AssistantException(AssistantErrorKind.noKey);
    }
    return http.Request('POST', uri)
      // La clave y la conversación no van a donde diga una respuesta 30x.
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer ${config.apiKey}'
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] =
          body['stream'] == true ? 'text/event-stream' : 'application/json'
      ..bodyBytes = utf8.encode(jsonEncode(body));
  }

  Future<http.StreamedResponse> _send(
      http.Request request, AssistantCancel? cancel) async {
    try {
      final sending = _client.send(request).timeout(connectTimeout);
      if (cancel == null) return await sending;
      final first = await Future.any<Object?>([
        sending,
        cancel.whenCancelled.then((_) => null),
      ]);
      if (first is http.StreamedResponse) return first;
      // Llegará tarde y nadie la leerá: se suelta.
      unawaited(sending.then<void>(
          (r) => r.stream.listen((_) {}).cancel(),
          onError: (Object _) {}));
      throw const AssistantException(AssistantErrorKind.cancelled);
    } on AssistantException {
      rethrow;
    } on TimeoutException {
      throw const AssistantException(AssistantErrorKind.timeout);
    } on SocketException catch (e) {
      throw AssistantException(AssistantErrorKind.network, detail: e.message);
    } on http.ClientException catch (e) {
      throw AssistantException(AssistantErrorKind.network,
          detail: _clean(e.message));
    } on HandshakeException {
      throw const AssistantException(AssistantErrorKind.network);
    } catch (e) {
      throw AssistantException(AssistantErrorKind.network,
          detail: _clean('${e.runtimeType}'));
    }
  }

  // --- Errores ----------------------------------------------------------------

  /// Sin la clave: hay servicios que la repiten en el mensaje de error.
  String _clean(String text) {
    var out = text;
    if (config.apiKey.isNotEmpty) out = out.replaceAll(config.apiKey, '***');
    out = out.replaceAll(RegExp(r'\b(?:sk|key|pk)-[\w\-*.]{4,}'), '***');
    return out.length > 300 ? '${out.substring(0, 300)}…' : out;
  }

  static final _quotaWords =
      RegExp(r'quota|exhausted|spend_limit|usage_limit|balance|billing');

  /// Cómo dice cada servicio que el modelo pedido no existe. DeepSeek lo
  /// manda como un 400 corriente: «The supported API model names are …, but
  /// you passed …» (visto contra el servicio real) o «Model Not Exist».
  static final _noModel = RegExp(
      r'model not exist|supported api model names|model .{0,80}(does not exist|not found)',
      caseSensitive: false);

  AssistantException _httpError(int status, String body,
      [Map<String, String> headers = const {}]) {
    String? type, code, message;
    try {
      final json = jsonDecode(body);
      final error = json is Map ? json['error'] : null;
      if (error is Map) {
        type = error['type']?.toString();
        code = error['code']?.toString();
        message = error['message']?.toString();
      } else if (error is String) {
        message = error;
      }
    } catch (_) {
      // Una página de error de un intermediario: basta el código.
    }
    final tag = '${type ?? ''} ${code ?? ''}'.toLowerCase();
    final kind = switch (status) {
      401 => AssistantErrorKind.unauthorized,
      402 => AssistantErrorKind.quota,
      403 => AssistantErrorKind.forbidden,
      404 => AssistantErrorKind.model,
      408 || 504 => AssistantErrorKind.timeout,
      429 => _quotaWords.hasMatch(tag)
          ? AssistantErrorKind.quota
          : AssistantErrorKind.rateLimit,
      503 || 529 => AssistantErrorKind.overloaded,
      >= 500 => AssistantErrorKind.server,
      _ => tag.contains('model_not_found') || _noModel.hasMatch(message ?? '')
          ? AssistantErrorKind.model
          : AssistantErrorKind.badRequest,
    };
    Duration? retry;
    final ms = int.tryParse(headers['retry-after-ms'] ?? '');
    final s = int.tryParse(headers['retry-after'] ?? '');
    if (ms != null) {
      retry = Duration(milliseconds: ms);
    } else if (s != null) {
      retry = Duration(seconds: s);
    }
    return AssistantException(
      kind,
      status: status,
      retryAfter: retry,
      // El de «clave incorrecta» suele traer un trozo de la clave: no se guarda.
      detail: kind == AssistantErrorKind.unauthorized || message == null
          ? (code ?? type) == null
              ? null
              : _clean(code ?? type!)
          : _clean(message),
    );
  }

  Future<String> _readAll(http.StreamedResponse res) async {
    try {
      final bytes = await res.stream
          .timeout(idleTimeout)
          .fold<List<int>>(<int>[], (all, chunk) {
        if (all.length < 64 * 1024) all.addAll(chunk);
        return all;
      });
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  // --- Conversación -----------------------------------------------------------

  @override
  Future<ChatTurn> chat(
    List<ChatMessage> messages, {
    List<ToolSpec> tools = const [],
    void Function(String delta)? onText,
    AssistantCancel? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) {
      throw const AssistantException(AssistantErrorKind.cancelled);
    }
    final res =
        await _send(_request(requestBody(messages, tools: tools)), cancel);
    if (res.statusCode != 200) {
      throw _httpError(res.statusCode, await _readAll(res), res.headers);
    }

    final text = StringBuffer(), reasoning = StringBuffer();
    final calls = <int, _Call>{};
    String? finish;
    var done = false, any = false;

    AssistantException cut(AssistantErrorKind kind, [String? detail]) =>
        AssistantException(kind, partial: text.toString(), detail: detail);

    // Una línea o una respuesta sin fin no se acumulan en memoria.
    var sinceBreak = 0, total = 0;
    final lines = res.stream
        .timeout(idleTimeout)
        .map((chunk) {
          total += chunk.length;
          final at = chunk.lastIndexOf(10);
          sinceBreak = at < 0 ? sinceBreak + chunk.length : chunk.length - at - 1;
          if (sinceBreak > maxLineBytes ||
              total > maxReplyBytes ||
              (at >= 0 && chunk.length > maxLineBytes * 2)) {
            throw cut(AssistantErrorKind.invalidResponse);
          }
          return chunk;
        })
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    final iterator = StreamIterator(lines);
    try {
      while (true) {
        final bool has;
        if (cancel == null) {
          has = await iterator.moveNext();
        } else {
          final next = iterator.moveNext();
          final first = await Future.any<bool?>([
            next,
            cancel.whenCancelled.then((_) => null),
          ]);
          if (first == null) {
            unawaited(next.then<void>((_) {}, onError: (Object _) {}));
            throw cut(AssistantErrorKind.cancelled);
          }
          has = first;
        }
        if (!has) break;
        final line = iterator.current;
        // Vacías separan eventos; las que empiezan por «:» son latidos.
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') {
          done = true;
          break;
        }
        final Object? json;
        try {
          json = jsonDecode(data);
        } catch (_) {
          throw cut(AssistantErrorKind.invalidResponse);
        }
        if (json is! Map) throw cut(AssistantErrorKind.invalidResponse);
        if (json['error'] != null) {
          final e = _httpError(500, jsonEncode({'error': json['error']}));
          throw AssistantException(e.kind,
              detail: e.detail, partial: text.toString());
        }
        final choices = json['choices'];
        // OpenAI cierra con un trozo de consumo sin «choices».
        if (choices is! List || choices.isEmpty) continue;
        final choice = choices.first;
        if (choice is! Map) throw cut(AssistantErrorKind.invalidResponse);
        any = true;
        final delta = choice['delta'];
        if (delta is Map) {
          final content = delta['content'];
          if (content is String && content.isNotEmpty) {
            text.write(content);
            onText?.call(content);
          }
          final thought = delta['reasoning_content'];
          if (thought is String) reasoning.write(thought);
          final parts = delta['tool_calls'];
          if (parts is List) {
            for (final p in parts) {
              if (p is! Map) continue;
              final index = p['index'] is int ? p['index'] as int : calls.length;
              final call = calls[index] ??= _Call();
              if (p['id'] is String) call.id = p['id'] as String;
              final fn = p['function'];
              if (fn is Map) {
                if (fn['name'] is String) call.name += fn['name'] as String;
                if (fn['arguments'] is String) {
                  call.arguments.write(fn['arguments']);
                }
              }
            }
          }
        }
        final reason = choice['finish_reason'];
        if (reason is String) finish = reason;
      }
    } on AssistantException {
      rethrow;
    } on TimeoutException {
      throw cut(AssistantErrorKind.timeout);
    } catch (e) {
      // Conexión cerrada a mitad.
      throw cut(AssistantErrorKind.interrupted, _clean('${e.runtimeType}'));
    } finally {
      unawaited(iterator.cancel().catchError((Object _) {}));
    }

    if (!any) throw cut(AssistantErrorKind.invalidResponse);
    // Ni marca de final ni motivo: el servicio colgó a medias.
    if (!done && finish == null) throw cut(AssistantErrorKind.interrupted);
    switch (finish) {
      case 'insufficient_system_resource':
        throw cut(AssistantErrorKind.overloaded);
      case 'aborted':
        throw cut(AssistantErrorKind.interrupted);
      case 'content_filter':
        throw cut(AssistantErrorKind.badRequest, 'content_filter');
    }
    final truncated = finish == 'length';
    final toolCalls = <ToolCall>[
      for (final e in (calls.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key))))
        if (e.value.name.isNotEmpty)
          ToolCall(
            id: e.value.id.isEmpty ? 'call_${e.key}' : e.value.id,
            name: e.value.name,
            arguments: e.value.arguments.isEmpty
                ? '{}'
                : e.value.arguments.toString(),
          ),
    ];
    if (text.isEmpty && toolCalls.isEmpty) {
      throw cut(truncated
          ? AssistantErrorKind.interrupted
          : AssistantErrorKind.invalidResponse);
    }
    return ChatTurn(
      text: text.toString(),
      // Cortadas por el tope, sus argumentos están a medias.
      toolCalls: truncated ? const [] : toolCalls,
      reasoning: reasoning.isEmpty ? null : reasoning.toString(),
      truncated: truncated,
    );
  }

  /// Tope de una línea del flujo y de la respuesta entera.
  static const maxLineBytes = 256 * 1024;
  static const maxReplyBytes = 2 * 1024 * 1024;

  /// Los modelos que el servicio ofrece hoy a esta clave (`GET /models`).
  @override
  Future<List<String>> models() async {
    // Comprueba clave y dirección igual que una petición normal.
    final probe = _request(const {});
    final request = http.Request('GET', config.endpoint('/models'))
      ..followRedirects = false
      ..headers['Authorization'] = probe.headers['Authorization']!
      ..headers['Accept'] = 'application/json';
    final res = await _send(request, null);
    final raw = await _readAll(res);
    if (res.statusCode != 200) {
      throw _httpError(res.statusCode, raw, res.headers);
    }
    try {
      final json = jsonDecode(raw);
      final data = json is Map ? json['data'] : null;
      if (data is List) {
        return [
          for (final m in data.take(500))
            if (m is Map && m['id'] is String && (m['id'] as String).length <= 120)
              m['id'] as String,
        ];
      }
    } catch (_) {
      // Una página web en vez de la API.
    }
    throw const AssistantException(AssistantErrorKind.invalidResponse);
  }

  @override
  Future<void> test() async {
    final body = requestBody(
      const [ChatMessage.user('ping')],
      stream: false,
      maxTokens: 16,
    );
    final res = await _send(_request(body), null);
    final raw = await _readAll(res);
    if (res.statusCode != 200) {
      throw _httpError(res.statusCode, raw, res.headers);
    }
    try {
      final json = jsonDecode(raw);
      final choices = json is Map ? json['choices'] : null;
      if (choices is List && choices.isNotEmpty && choices.first is Map) return;
    } catch (_) {
      // Una página web en vez de la API: la dirección no es la del servicio.
    }
    throw const AssistantException(AssistantErrorKind.invalidResponse);
  }
}

class _Call {
  String id = '';
  String name = '';
  final StringBuffer arguments = StringBuffer();
}
