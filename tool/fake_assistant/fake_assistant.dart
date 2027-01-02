// Servicio de IA simulado: habla «chat completions» con herramientas y
// respuesta por trozos, con las manías de cada servicio real. Contesta lo que
// se le guioniza; nunca sale a internet.
//
// Lo usan los tests (`test/services/assistant/`) y, a mano, `serve.dart`.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Qué servicio se imita. Las diferencias son las documentadas por cada uno.
enum FakeDialect {
  /// `max_completion_tokens` (rechaza `max_tokens`), rechaza campos que no
  /// conoce en los mensajes, saldo agotado = 429 `insufficient_quota`, cierra
  /// con un trozo de consumo sin `choices`.
  openai,

  /// `max_tokens`, razonamiento encendido si no se apaga (y entonces exige que
  /// vuelva con las llamadas a herramientas), latidos `: keep-alive`, saldo
  /// agotado = 402.
  deepseek,

  /// Solo lo común.
  generic,
}

/// Una llamada a herramienta guionizada.
class FakeToolCall {
  const FakeToolCall(this.name, [this.arguments = const {}, this.rawArguments]);

  final String name;
  final Map<String, Object?> arguments;

  /// Para mandar argumentos mal formados.
  final String? rawArguments;

  String get json => rawArguments ?? jsonEncode(arguments);
}

/// Una respuesta guionizada.
class FakeReply {
  const FakeReply._({
    this.text = '',
    this.tools = const [],
    this.status = 200,
    this.error,
    this.headers = const {},
    this.cutAfter,
    this.raw,
    this.stall = false,
    this.finishReason,
    this.chunkDelay = Duration.zero,
    this.streamError,
  });

  /// Texto, partido en trozos.
  const FakeReply.text(String text,
      {String? finishReason, Duration chunkDelay = Duration.zero})
      : this._(text: text, finishReason: finishReason, chunkDelay: chunkDelay);

  /// Llamadas a herramientas (con texto previo opcional).
  const FakeReply.tools(List<FakeToolCall> tools, {String text = ''})
      : this._(tools: tools, text: text);

  /// Error HTTP con el cuerpo `{error: {...}}`.
  const FakeReply.error(int status,
      {Map<String, Object?>? error, Map<String, String> headers = const {}})
      : this._(status: status, error: error, headers: headers);

  /// Empieza a contestar y cuelga tras [after] caracteres, sin marca de final.
  const FakeReply.cut(String text, {int after = 8})
      : this._(text: text, cutAfter: after);

  /// Un cuerpo cualquiera con código 200.
  const FakeReply.raw(String body) : this._(raw: body);

  /// No contesta nunca.
  const FakeReply.stall() : this._(stall: true);

  /// Un error dentro de la respuesta por trozos.
  const FakeReply.streamError(String text, Map<String, Object?> error)
      : this._(text: text, streamError: error);

  final String text;
  final List<FakeToolCall> tools;
  final int status;
  final Map<String, Object?>? error;
  final Map<String, String> headers;
  final int? cutAfter;
  final String? raw;
  final bool stall;
  final String? finishReason;
  final Duration chunkDelay;
  final Map<String, Object?>? streamError;

  /// Errores con la forma exacta de cada servicio.
  static FakeReply badKey(FakeDialect d) => switch (d) {
        FakeDialect.deepseek => const FakeReply.error(401, error: {
            'message': 'Authentication Fails, Your api key: ****-key is invalid',
            'type': 'authentication_error',
            'code': 'invalid_request_error',
          }),
        _ => const FakeReply.error(401, error: {
            'message': 'Incorrect API key provided: sk-wrong***-key. You can '
                'find your API key at https://platform.openai.com/account/api-keys.',
            'type': 'invalid_request_error',
            'code': 'invalid_api_key',
          }),
      };

  static FakeReply noBalance(FakeDialect d) => switch (d) {
        FakeDialect.deepseek => const FakeReply.error(402, error: {
            'message': 'Insufficient Balance',
            'type': 'unknown_error',
            'code': 'invalid_request_error',
          }),
        _ => const FakeReply.error(429, error: {
            'message': 'You exceeded your current quota, please check your '
                'plan and billing details.',
            'type': 'insufficient_quota',
            'code': 'credit_balance_exhausted',
          }),
      };

  static FakeReply rateLimited(FakeDialect d) => FakeReply.error(429,
      error: switch (d) {
        FakeDialect.deepseek => const {
            'message': 'Rate Limit Reached',
            'type': 'rate_limit_error',
          },
        _ => const {
            'message': 'Rate limit reached for requests',
            'type': 'rate_limit_error',
            'code': 'slow_down',
          },
      },
      headers: const {'retry-after': '7'});
}

/// Lo que llegó en una petición.
class FakeRequest {
  FakeRequest(this.path, this.authorization, this.body);

  final String path;
  final String? authorization;
  final Map<String, dynamic> body;

  List<Map<String, dynamic>> get messages =>
      [for (final m in body['messages'] as List) m as Map<String, dynamic>];

  Map<String, dynamic> get last => messages.last;

  List<String> get toolNames => [
        for (final t in (body['tools'] as List? ?? const []))
          ((t as Map)['function'] as Map)['name'] as String,
      ];

  /// Todo lo que salió de la app, como texto: para buscar lo que no debe salir.
  String get everything => jsonEncode(body);
}

class FakeAssistant {
  FakeAssistant._(this._server, this.dialect, this.apiKey);

  final HttpServer _server;
  final FakeDialect dialect;

  /// La única clave que acepta.
  final String apiKey;

  /// Modelos que existen; otro da «no existe».
  Set<String> models = {
    'deepseek-flash', 'deepseek-v4-pro', 'gpt-6-luna', 'gpt-6.1-terra',
    'gpt-6.2-sol', 'modelo-de-prueba', //
  };

  final List<FakeRequest> requests = [];
  final List<FakeReply> _queue = [];

  /// Decide la respuesta cuando la cola está vacía.
  FakeReply Function(FakeRequest request)? responder;

  /// Veces que se pidió el listado de modelos (`GET /models`).
  int modelListings = 0;

  /// La clave se queda sin saldo: vale para entrar, no para preguntar.
  bool noBalance = false;

  final List<HttpResponse> _stalled = [];
  int _ids = 0;

  /// Dirección base que se escribe en la app.
  String get baseUrl =>
      'http://${_server.address.address}:${_server.port}'
      '${dialect == FakeDialect.openai ? '/v1' : ''}';

  static Future<FakeAssistant> start({
    FakeDialect dialect = FakeDialect.openai,
    String apiKey = 'sk-prueba-0123456789',
    InternetAddress? address,
    int port = 0,
  }) async {
    final server =
        await HttpServer.bind(address ?? InternetAddress.loopbackIPv4, port);
    final fake = FakeAssistant._(server, dialect, apiKey);
    server.listen((r) => unawaited(fake._handle(r)), onError: (Object _) {});
    return fake;
  }

  void enqueue(FakeReply reply) => _queue.add(reply);
  void enqueueAll(Iterable<FakeReply> replies) => _queue.addAll(replies);

  Future<void> stop() async {
    for (final r in _stalled) {
      unawaited(r.close().catchError((Object _) {}));
    }
    await _server.close(force: true);
  }

  Future<void> _json(HttpResponse res, int status, Object body,
      [Map<String, String> headers = const {}]) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    headers.forEach(res.headers.set);
    res.write(jsonEncode(body));
    await res.close();
  }

  Future<void> _reject(HttpResponse res, String message, {String? param}) =>
      _json(res, dialect == FakeDialect.deepseek ? 422 : 400, {
        'error': {
          'message': message,
          'type': 'invalid_request_error',
          'param': param,
          'code': dialect == FakeDialect.openai ? 'unsupported_parameter' : null,
        },
      });

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final prefix = dialect == FakeDialect.openai ? '/v1' : '';
      if (req.method == 'GET' && req.uri.path == '$prefix/models') {
        modelListings++;
        if (req.headers.value('authorization') != 'Bearer $apiKey') {
          final e = FakeReply.badKey(dialect);
          return _json(res, e.status, {'error': e.error});
        }
        return _json(res, 200, {
          'object': 'list',
          'data': [
            for (final m in models) {'id': m, 'object': 'model'},
          ],
        });
      }
      if (req.method != 'POST' ||
          req.uri.path != '$prefix/chat/completions') {
        // Como una web cualquiera: la dirección no es la de la API.
        res.statusCode = 404;
        res.headers.contentType = ContentType.html;
        res.write('<html><body>Not found</body></html>');
        await res.close();
        return;
      }
      final Map<String, dynamic> body;
      try {
        body = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;
      } catch (_) {
        return _reject(res, 'invalid JSON body');
      }
      final auth = req.headers.value('authorization');
      final request = FakeRequest(req.uri.path, auth, body);
      requests.add(request);

      if (auth != 'Bearer $apiKey') {
        final e = FakeReply.badKey(dialect);
        return _json(res, e.status, {'error': e.error});
      }
      if (noBalance) {
        final e = FakeReply.noBalance(dialect);
        return _json(res, e.status, {'error': e.error});
      }
      final problem = _contract(body);
      if (problem != null) return _reject(res, problem.$1, param: problem.$2);
      if (!models.contains(body['model'])) {
        return dialect == FakeDialect.deepseek
            ? _json(res, 400, {
                'error': {
                  // Tal como contesta el servicio de verdad.
                  'message': 'The supported API model names are '
                      '${models.join(', ')}, but you passed ${body['model']}. '
                      '(request_id: 00000000-0000-4000-8000-000000000000)',
                  'type': 'invalid_request_error',
                  'param': null,
                  'code': 'invalid_request_error',
                },
              })
            : _json(res, 404, {
                'error': {
                  'message': 'The model `${body['model']}` does not exist or '
                      'you do not have access to it.',
                  'type': 'invalid_request_error',
                  'code': 'model_not_found',
                },
              });
      }

      final reply = _queue.isNotEmpty
          ? _queue.removeAt(0)
          : responder?.call(request) ?? const FakeReply.text('ok');
      if (reply.stall) {
        _stalled.add(res);
        return;
      }
      if (reply.status != 200) {
        return _json(
            res, reply.status, {'error': reply.error ?? {}}, reply.headers);
      }
      if (reply.raw != null) {
        res.headers.contentType = ContentType.html;
        res.write(reply.raw);
        return res.close();
      }
      if (body['stream'] == true) return _stream(res, body, reply);
      return _json(res, 200, {
        'id': 'chatcmpl-${++_ids}',
        'object': 'chat.completion',
        'model': body['model'],
        'choices': [
          {
            'index': 0,
            'message': {'role': 'assistant', 'content': reply.text},
            'finish_reason': 'stop',
          },
        ],
        'usage': {'prompt_tokens': 1, 'completion_tokens': 1, 'total_tokens': 2},
      });
    } catch (_) {
      // El cliente se fue a mitad.
    }
  }

  bool _thinking(Map<String, dynamic> body) {
    if (dialect != FakeDialect.deepseek) return false;
    final t = body['thinking'];
    return !(t is Map && t['type'] == 'disabled') &&
        body['reasoning_effort'] != 'none';
  }

  /// Lo que cada servicio rechaza de verdad. Null: la petición vale.
  (String, String?)? _contract(Map<String, dynamic> body) {
    final messages = body['messages'];
    if (messages is! List || messages.isEmpty) {
      return ('messages is required', 'messages');
    }
    if (body['model'] is! String) return ('model is required', 'model');
    if (dialect == FakeDialect.openai) {
      if (body.containsKey('max_tokens')) {
        return (
          "Unsupported parameter: 'max_tokens' is not supported with this "
              "model. Use 'max_completion_tokens' instead.",
          'max_tokens'
        );
      }
      if (body.containsKey('thinking')) {
        return ("Unrecognized request argument supplied: thinking", 'thinking');
      }
    }
    final tools = body['tools'];
    if (tools != null) {
      if (tools is! List) return ('tools must be an array', 'tools');
      final names = <String>{};
      for (final t in tools) {
        final fn = t is Map && t['type'] == 'function' ? t['function'] : null;
        if (fn is! Map || fn['name'] is! String) {
          return ('invalid tool definition', 'tools');
        }
        if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(fn['name'] as String)) {
          return ('invalid tool name', 'tools');
        }
        if (!names.add(fn['name'] as String)) {
          return ('Tool names must be unique.', 'tools');
        }
        final p = fn['parameters'];
        if (p is! Map || p['type'] != 'object') {
          return ('tool parameters must be a JSON schema object', 'tools');
        }
      }
    }
    if (body['stream_options'] != null && body['stream'] != true) {
      return ('stream_options requires stream', 'stream_options');
    }
    // Cada llamada a herramienta tiene que tener su respuesta, y al revés.
    final open = <String>{};
    for (final (i, m) in messages.indexed) {
      if (m is! Map || m['role'] is! String) {
        return ('invalid message', 'messages[$i]');
      }
      final role = m['role'];
      if (role != 'tool' && open.isNotEmpty) {
        return (
          "An assistant message with 'tool_calls' must be followed by tool "
              'messages responding to each tool_call_id.',
          'messages[$i]'
        );
      }
      switch (role) {
        case 'system' || 'user':
          if (m['content'] is! String) {
            return ('content must be a string', 'messages[$i].content');
          }
        case 'assistant':
          final calls = m['tool_calls'];
          if (calls == null && m['content'] is! String) {
            return ('content is required', 'messages[$i].content');
          }
          if (dialect == FakeDialect.openai &&
              m.containsKey('reasoning_content')) {
            return (
              'Unrecognized request argument supplied: reasoning_content',
              'messages[$i].reasoning_content'
            );
          }
          if (calls != null) {
            if (calls is! List || calls.isEmpty) {
              return ('tool_calls must be a non-empty array', 'messages[$i]');
            }
            for (final c in calls) {
              final fn = c is Map ? c['function'] : null;
              if (c is! Map ||
                  c['id'] is! String ||
                  c['type'] != 'function' ||
                  fn is! Map ||
                  fn['name'] is! String ||
                  fn['arguments'] is! String) {
                return ('invalid tool_call', 'messages[$i].tool_calls');
              }
              try {
                jsonDecode(fn['arguments'] as String);
              } catch (_) {
                return ('tool_call arguments must be JSON', 'messages[$i]');
              }
              open.add(c['id'] as String);
            }
            if (_thinking(body) && m['reasoning_content'] is! String) {
              return (
                'Missing `reasoning_content` field in the assistant message '
                    'at message index $i.',
                'messages[$i].reasoning_content'
              );
            }
          }
        case 'tool':
          if (m['content'] is! String ||
              !open.remove(m['tool_call_id'])) {
            return (
              "Messages with role 'tool' must be a response to a preceding "
                  "message with 'tool_calls'.",
              'messages[$i]'
            );
          }
        default:
          return ('invalid role', 'messages[$i].role');
      }
    }
    if (open.isNotEmpty) {
      return ('tool_calls without tool messages', 'messages');
    }
    return null;
  }

  Future<void> _stream(
      HttpResponse res, Map<String, dynamic> body, FakeReply reply) async {
    res.statusCode = 200;
    res.headers
      ..set('Content-Type', 'text/event-stream; charset=utf-8')
      ..set('Cache-Control', 'no-cache');
    res.bufferOutput = false;
    final id = 'chatcmpl-${++_ids}';
    final usage = body['stream_options'] is Map &&
        (body['stream_options'] as Map)['include_usage'] == true;

    Future<void> send(Map<String, Object?> delta, {String? finish}) async {
      res.write('data: ${jsonEncode({
            'id': id,
            'object': 'chat.completion.chunk',
            'created': 1800000000,
            'model': body['model'],
            'choices': [
              {'index': 0, 'delta': delta, 'finish_reason': finish},
            ],
            if (dialect == FakeDialect.openai) 'obfuscation': 'aZ3',
            if (usage) 'usage': null,
          })}\n\n');
      await res.flush();
      if (reply.chunkDelay > Duration.zero) {
        await Future<void>.delayed(reply.chunkDelay);
      }
    }

    if (dialect == FakeDialect.deepseek) {
      res.write(': keep-alive\n\n');
    }
    await send({'role': 'assistant', 'content': ''});
    if (_thinking(body)) {
      await send({'reasoning_content': 'pensando '});
      await send({'reasoning_content': 'en ello'});
    }
    var sent = 0;
    final text = reply.text;
    // Por runas y de tres en tres: un trozo puede partir una palabra, nunca
    // una letra.
    final runes = text.runes.toList();
    for (var i = 0; i < runes.length; i += 3) {
      final piece = String.fromCharCodes(
          runes.sublist(i, i + 3 > runes.length ? runes.length : i + 3));
      if (reply.cutAfter != null && sent >= reply.cutAfter!) {
        // Cuelga sin más: ni motivo ni [DONE].
        await res.close();
        return;
      }
      await send({'content': piece});
      sent += piece.length;
    }
    if (reply.cutAfter != null) {
      await res.close();
      return;
    }
    if (reply.streamError != null) {
      res.write('data: ${jsonEncode({'error': reply.streamError})}\n\n');
      await res.close();
      return;
    }
    for (final (i, call) in reply.tools.indexed) {
      // Como los de verdad: primero id y nombre, luego los argumentos a trozos.
      await send({
        'tool_calls': [
          {
            'index': i,
            'id': 'call_${_ids}_$i',
            'type': 'function',
            'function': {'name': call.name, 'arguments': ''},
          },
        ],
      });
      final args = call.json;
      final half = args.length ~/ 2;
      for (final part in [args.substring(0, half), args.substring(half)]) {
        if (dialect == FakeDialect.deepseek) res.write(': keep-alive\n\n');
        await send({
          'tool_calls': [
            {
              'index': i,
              'function': {'arguments': part},
            },
          ],
        });
      }
    }
    await send(const {},
        finish: reply.finishReason ??
            (reply.tools.isEmpty ? 'stop' : 'tool_calls'));
    if (usage && dialect == FakeDialect.openai) {
      res.write('data: ${jsonEncode({
            'id': id,
            'object': 'chat.completion.chunk',
            'choices': <Object>[],
            'usage': {'prompt_tokens': 10, 'completion_tokens': 5},
          })}\n\n');
    }
    res.write('data: [DONE]\n\n');
    await res.close();
  }
}
