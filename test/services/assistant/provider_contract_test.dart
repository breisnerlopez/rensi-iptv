import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';

/// Contrato con cada servicio, contra el simulado, que rechaza lo mismo que el
/// de verdad según su documentación. Ninguna llamada sale a internet.
void main() {
  const presets = {
    FakeDialect.deepseek: AssistantPreset.deepseek,
    FakeDialect.openai: AssistantPreset.openai,
  };

  for (final dialect in presets.keys) {
    group('${dialect.name}:', () {
      late FakeAssistant fake;
      final preset = presets[dialect]!;

      OpenAiCompatibleProvider provider({
        String? key,
        String? model,
        Duration idle = const Duration(seconds: 5),
      }) =>
          OpenAiCompatibleProvider(
            AssistantConfig(
              preset: preset,
              baseUrl: fake.baseUrl,
              model: model ?? preset.defaultModel,
              apiKey: key ?? fake.apiKey,
            ),
            connectTimeout: const Duration(seconds: 2),
            idleTimeout: idle,
          );

      setUp(() async => fake = await FakeAssistant.start(dialect: dialect));
      tearDown(() => fake.stop());

      test('el modelo de fábrica existe en el servicio', () {
        expect(fake.models, contains(preset.defaultModel));
        expect(preset.models, contains(preset.defaultModel));
      });

      test('texto por trozos, con tildes y sin perder nada', () async {
        fake.enqueue(const FakeReply.text('¡Hola! ¿Qué te apetece ver hoy? 日本'));
        final pieces = <String>[];
        final turn = await provider()
            .chat(const [ChatMessage.user('hola')], onText: pieces.add);
        expect(turn.text, '¡Hola! ¿Qué te apetece ver hoy? 日本');
        expect(pieces.join(), turn.text);
        expect(pieces.length, greaterThan(3));
        expect(turn.toolCalls, isEmpty);
      });

      test('la petición lleva lo que este servicio pide y nada que rechace',
          () async {
        await provider().chat(
          const [ChatMessage.system('s'), ChatMessage.user('hola')],
          tools: AssistantToolbox.specs,
        );
        final body = fake.requests.single.body;
        expect(fake.requests.single.authorization, 'Bearer ${fake.apiKey}');
        expect(body['stream'], true);
        expect(body['tool_choice'], 'auto');
        expect(fake.requests.single.toolNames,
            [for (final s in AssistantToolbox.specs) s.name]);
        switch (dialect) {
          case FakeDialect.openai:
            expect(body['max_completion_tokens'], isA<int>());
            expect(body.containsKey('max_tokens'), isFalse);
            expect(body.containsKey('thinking'), isFalse);
          case FakeDialect.deepseek:
            expect(body['max_tokens'], isA<int>());
            // Encendido de fábrica en el servicio: se apaga.
            expect(body['thinking'], {'type': 'disabled'});
          case FakeDialect.generic:
            fail('no se ofrece');
        }
      });

      test('llamadas a herramientas: varias a la vez, argumentos a trozos',
          () async {
        fake.enqueue(const FakeReply.tools([
          FakeToolCall('search_catalog', {'query': 'día de furia', 'limit': 3}),
          FakeToolCall('get_library', {'list': 'history'}),
        ], text: 'Voy a mirar.'));
        final turn = await provider().chat(const [ChatMessage.user('x')],
            tools: AssistantToolbox.specs);
        expect(turn.text, 'Voy a mirar.');
        expect(turn.toolCalls.map((c) => c.name),
            ['search_catalog', 'get_library']);
        expect(turn.toolCalls.first.arguments,
            '{"query":"día de furia","limit":3}');
        expect(turn.toolCalls.map((c) => c.id).toSet(), hasLength(2));
      });

      test('la vuelta con resultados de herramientas se acepta', () async {
        fake.enqueueAll(const [
          FakeReply.tools([FakeToolCall('list_sources')]),
          FakeReply.text('Tienes una lista.'),
        ]);
        final p = provider();
        final first = await p
            .chat(const [ChatMessage.user('x')], tools: AssistantToolbox.specs);
        final second = await p.chat([
          const ChatMessage.user('x'),
          ChatMessage.assistant(first.text,
              toolCalls: first.toolCalls, reasoning: first.reasoning),
          ChatMessage.tool(first.toolCalls.single.id, '{"sources":[]}'),
        ], tools: AssistantToolbox.specs);
        expect(second.text, 'Tienes una lista.');
        final sent = fake.requests.last.messages;
        expect(sent[1]['content'], isNull);
        expect(sent[1]['tool_calls'], hasLength(1));
        expect(sent[2]['role'], 'tool');
      });

      test('argumentos rotos del modelo no rompen la vuelta siguiente',
          () async {
        fake.enqueueAll(const [
          FakeReply.tools([FakeToolCall('play', {}, '{"ref": "t1"')]),
          FakeReply.text('vale'),
        ]);
        final p = provider();
        final first = await p
            .chat(const [ChatMessage.user('x')], tools: AssistantToolbox.specs);
        expect(first.toolCalls.single.arguments, '{"ref": "t1"');
        final second = await p.chat([
          const ChatMessage.user('x'),
          ChatMessage.assistant('', toolCalls: first.toolCalls),
          ChatMessage.tool(first.toolCalls.single.id, '{"error":"x"}'),
        ]);
        expect(second.text, 'vale');
      });

      test('clave mala: «no vale», y el detalle no lleva trozos de clave',
          () async {
        final e = await _failure(
            provider(key: 'sk-wrong-000-key').chat(const [ChatMessage.user('x')]));
        expect(e.kind, AssistantErrorKind.unauthorized);
        expect(e.status, 401);
        expect('${e.detail}', isNot(contains('sk-')));
        expect('$e', isNot(contains('wrong')));
      });

      test('sin saldo no es lo mismo que ir demasiado deprisa', () async {
        fake.noBalance = true;
        final broke =
            await _failure(provider().chat(const [ChatMessage.user('x')]));
        expect(broke.kind, AssistantErrorKind.quota);
        expect(broke.status, dialect == FakeDialect.deepseek ? 402 : 429);

        fake.noBalance = false;
        fake.enqueue(FakeReply.rateLimited(dialect));
        final fast =
            await _failure(provider().chat(const [ChatMessage.user('x')]));
        expect(fast.kind, AssistantErrorKind.rateLimit);
        expect(fast.retryAfter, const Duration(seconds: 7));
      });

      test('modelo que no existe', () async {
        final e = await _failure(
            provider(model: 'no-existe').chat(const [ChatMessage.user('x')]));
        expect(e.kind, AssistantErrorKind.model);
      });

      test('servicio caído y saturado', () async {
        fake.enqueueAll(const [FakeReply.error(500), FakeReply.error(503)]);
        expect(
            (await _failure(provider().chat(const [ChatMessage.user('x')]))).kind,
            AssistantErrorKind.server);
        expect(
            (await _failure(provider().chat(const [ChatMessage.user('x')]))).kind,
            AssistantErrorKind.overloaded);
      });

      test('respuesta cortada a medias: error con lo recibido', () async {
        fake.enqueue(const FakeReply.cut('Esto se queda a medias', after: 9));
        final e =
            await _failure(provider().chat(const [ChatMessage.user('x')]));
        expect(e.kind, AssistantErrorKind.interrupted);
        expect(e.partial, 'Esto se q');
      });

      test('error dentro de la respuesta por trozos', () async {
        fake.enqueue(const FakeReply.streamError('Empie', {
          'message': 'upstream error',
          'type': 'server_error',
        }));
        final e =
            await _failure(provider().chat(const [ChatMessage.user('x')]));
        expect(e.kind, AssistantErrorKind.server);
        expect(e.partial, 'Empie');
      });

      test('una web en vez de la API: respuesta que no se entiende', () async {
        fake.enqueue(const FakeReply.raw('<html>hola</html>'));
        final e =
            await _failure(provider().chat(const [ChatMessage.user('x')]));
        expect(e.kind, AssistantErrorKind.invalidResponse);
      });

      test('tope de texto: lo recibido vale y las llamadas a medias no',
          () async {
        fake.enqueue(const FakeReply.text('Una frase lar', finishReason: 'length'));
        final turn = await provider().chat(const [ChatMessage.user('x')]);
        expect(turn.truncated, isTrue);
        expect(turn.text, 'Una frase lar');
      });

      test('servicio que no contesta: tiempo máximo', () async {
        fake.enqueue(const FakeReply.stall());
        final e =
            await _failure(provider().chat(const [ChatMessage.user('x')]));
        expect(e.kind, AssistantErrorKind.timeout);
      });

      test('silencio a mitad de respuesta: tiempo máximo con lo recibido',
          () async {
        fake.enqueue(const FakeReply.text('Despacio',
            chunkDelay: Duration(milliseconds: 400)));
        final e = await _failure(
            provider(idle: const Duration(milliseconds: 150))
                .chat(const [ChatMessage.user('x')]));
        expect(e.kind, AssistantErrorKind.timeout);
      });

      test('cancelar corta la lectura', () async {
        fake.enqueue(const FakeReply.text('Una respuesta muy larga que no acaba',
            chunkDelay: Duration(milliseconds: 80)));
        final cancel = AssistantCancel();
        final pending = _failure(provider().chat(
          const [ChatMessage.user('x')],
          cancel: cancel,
          onText: (_) => cancel.cancel(),
        ));
        expect((await pending).kind, AssistantErrorKind.cancelled);
      });

      test('prueba de conexión: vale, clave mala, sin saldo, dirección mala',
          () async {
        await provider().test();
        expect(fake.requests.last.body['stream'], isNull);

        expect((await _failure(provider(key: 'sk-wrong-000-key').test())).kind,
            AssistantErrorKind.unauthorized);
        fake.noBalance = true;
        expect((await _failure(provider().test())).kind,
            AssistantErrorKind.quota);

        final elsewhere = OpenAiCompatibleProvider(AssistantConfig(
          preset: preset,
          baseUrl: '${fake.baseUrl}/no-es-aqui',
          model: 'modelo-de-prueba',
          apiKey: fake.apiKey,
        ));
        expect((await _failure(elsewhere.test())).kind,
            AssistantErrorKind.model);
      });

      test('sin red: error de conexión', () async {
        final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = socket.port;
        await socket.close();
        final p = OpenAiCompatibleProvider(
          AssistantConfig(
            preset: preset,
            baseUrl: 'http://127.0.0.1:$port',
            model: 'm',
            apiKey: 'k',
          ),
          connectTimeout: const Duration(seconds: 2),
        );
        expect((await _failure(p.chat(const [ChatMessage.user('x')]))).kind,
            AssistantErrorKind.network);
      });

      test('sin clave no se llama a nadie', () async {
        final e = await _failure(
            provider(key: '').chat(const [ChatMessage.user('x')]));
        expect(e.kind, AssistantErrorKind.noKey);
        expect(fake.requests, isEmpty);
      });
    });
  }

  group('de un servicio a otro a mitad de conversación', () {
    test('lo que DeepSeek pensó no se le manda a OpenAI, y al revés vale',
        () async {
      final deepseek = await FakeAssistant.start(dialect: FakeDialect.deepseek);
      final openai = await FakeAssistant.start(dialect: FakeDialect.openai);
      addTearDown(deepseek.stop);
      addTearDown(openai.stop);
      OpenAiCompatibleProvider on(FakeAssistant f, AssistantPreset p) =>
          OpenAiCompatibleProvider(AssistantConfig(
              preset: p,
              baseUrl: f.baseUrl,
              model: p.defaultModel,
              apiKey: f.apiKey));

      deepseek.enqueue(const FakeReply.tools([FakeToolCall('list_sources')]));
      final first = await on(deepseek, AssistantPreset.deepseek)
          .chat(const [ChatMessage.user('x')], tools: AssistantToolbox.specs);
      final history = [
        const ChatMessage.user('x'),
        // Como si el modelo hubiera razonado.
        ChatMessage.assistant('',
            toolCalls: first.toolCalls, reasoning: 'pensado en DeepSeek'),
        ChatMessage.tool(first.toolCalls.single.id, '{}'),
        const ChatMessage.assistant('hecho'),
        const ChatMessage.user('y ahora'),
      ];
      final there = await on(openai, AssistantPreset.openai)
          .chat(history, tools: AssistantToolbox.specs);
      expect(there.text, 'ok');
      expect(openai.requests.single.everything,
          isNot(contains('reasoning_content')));

      final back = await on(deepseek, AssistantPreset.deepseek)
          .chat(history, tools: AssistantToolbox.specs);
      expect(back.text, 'ok');
      expect(deepseek.requests.last.messages[1]['reasoning_content'],
          'pensado en DeepSeek');
    });
  });

  test('la clave solo viaja cifrada en la versión que se publica', () {
    final http = Uri.parse('http://localhost:8787/chat/completions');
    final https = Uri.parse('https://api.deepseek.com/chat/completions');
    bool ok(Uri u, {required bool release, required bool qa}) =>
        OpenAiCompatibleProvider.secureEnough(u, release: release, qa: qa);
    expect(ok(https, release: true, qa: false), isTrue);
    expect(ok(http, release: true, qa: false), isFalse);
    expect(ok(http, release: true, qa: true), isTrue); // compilación de QA
    expect(ok(http, release: false, qa: false), isTrue); // pruebas
    for (final p in AssistantPreset.all) {
      expect(Uri.parse(p.baseUrl).scheme, 'https', reason: p.id);
    }
  });
}

Future<AssistantException> _failure(Future<Object?> call) async {
  try {
    await call;
  } on AssistantException catch (e) {
    return e;
  }
  fail('no falló');
}
