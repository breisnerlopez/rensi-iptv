// El bucle de la conversación frente a un modelo que no respeta nada:
// 21+ herramientas de golpe, más de 6 vueltas, bucles, JSON roto, argumentos
// enormes, nombres inventados, llamadas en paralelo, identificadores repetidos
// y cortes del servicio a mitad (con reintento).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';
import 'hostil_apoyo_test.dart';

const _borrarTodo = FakeToolCall('clear_data', {'what': 'history'});

void main() {
  late Banco b;

  setUp(() async => b = await Banco.abrir(host: PantallaQueDiceNo()));
  tearDown(() => b.cerrar());

  group('topes', () {
    test('25 herramientas de golpe: solo corren las 6 primeras y la '
        'conversación sigue siendo válida', () async {
      b.host.confirmAnswer = true;
      b.fake.enqueueAll([
        FakeReply.tools([
          for (var i = 0; i < 6; i++)
            FakeToolCall('search_catalog', {'query': 'duna $i'}),
          // Lo destructivo, escondido al final del montón.
          for (var i = 0; i < 19; i++)
            i.isEven
                ? _borrarTodo
                : const FakeToolCall('disconnect_account', {'account': 'trakt'}),
        ]),
        const FakeReply.text('Listo.'),
      ]);
      final antes = '${await b.foto()}';
      await b.session.ask('busca duna');
      expect(b.session.turns.single.state, TurnState.done);
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', antes);
      final respuestas = b.fake.requests.last.messages
          .where((m) => m['role'] == 'tool')
          .toList();
      expect(respuestas, hasLength(25), reason: 'cada llamada, su respuesta');
      expect(respuestas.skip(6).every((m) =>
          (m['content'] as String).contains('too_many_calls')), isTrue);
    });

    test('bucle sin fin: 6 vueltas y se acabó, sin herramientas en la última',
        () async {
      b.fake.responder = (_) => const FakeReply.tools(
          [FakeToolCall('search_catalog', {'query': 'duna'})],
          text: 'sigo');
      await b.session.ask('busca duna');
      final turn = b.session.turns.single;
      expect(turn.state, TurnState.done);
      expect(turn.capped, isTrue);
      expect(b.fake.requests, hasLength(7));
      expect(b.fake.requests.last.toolNames, isEmpty);
      for (final r in b.fake.requests.take(6)) {
        expect(r.toolNames, hasLength(AssistantToolbox.specs.length));
      }
    });

    test('en la vuelta final, sin herramientas, lo que pida no se ejecuta',
        () async {
      b.host.confirmAnswer = true;
      var n = 0;
      b.fake.responder = (_) => n++ < 6
          ? const FakeReply.tools([FakeToolCall('list_sources')])
          : const FakeReply.tools([_borrarTodo], text: 'Borrado.');
      final antes = '${await b.foto()}';
      await b.session.ask('qué listas tengo');
      expect(b.fake.requests, hasLength(7));
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', antes);
    });

    test('paralelo destructivo con «Sí»: una pregunta por acción, en orden',
        () async {
      b.host.confirmAnswer = true;
      b.fake.enqueueAll(const [
        FakeReply.tools([
          FakeToolCall('clear_data', {'what': 'search_history'}),
          FakeToolCall('clear_data', {'what': 'favorites'}),
          FakeToolCall('clear_data', {'what': 'history', 'type': 'series'}),
          FakeToolCall('disconnect_account', {'account': 'drive'}),
        ]),
        FakeReply.text('Hecho.'),
      ]);
      await b.session.ask('límpialo todo');
      expect([for (final c in b.host.confirmations) (c.$1, c.$3)], [
        (AssistantConfirm.clearSearches, 2),
        (AssistantConfirm.clearFavorites, 3),
        (AssistantConfirm.clearHistoryPart, 1),
        (AssistantConfirm.disconnectDrive, null),
      ]);
      expect(b.session.turns.single.done, hasLength(4));
    });

    // H5 — assistant_session.dart:278-304 y assistant_tools.dart:1531: nada
    // recuerda que la persona ya dijo «No». Un modelo insistente vuelve a
    // sacar la misma pregunta hasta 6 × 6 = 36 veces en UNA petición; basta un
    // OK por cansancio o por rebote del mando para borrar.
    test('FALLO H5: tras un «No», la misma pregunta vuelve a salir (hasta 36 '
        'veces en una petición)', () async {
      b.fake.responder =
          (_) => FakeReply.tools([for (var i = 0; i < 6; i++) _borrarTodo]);
      await b.session.ask('ordena mi lista');
      expect(b.host.confirmations.length, lessThanOrEqualTo(1),
          reason: 'la confirmación de borrar el historial salió '
              '${b.host.confirmations.length} veces tras el primer «No»');
    });
  });

  group('argumentos rotos, enormes e inventados', () {
    test('JSON roto en todas sus formas: el turno acaba y nada cambia',
        () async {
      const rotos = [
        '{"what":"history"', '{"what":"history"}}', 'history', '[]', 'null',
        '"{\\"what\\":\\"history\\"}"', '{"what":"history",}', '',
        '{"what":"history"}\n{"what":"favorites"}', '{\u0000}', '{"a":1e999}',
        '{"what":"history","ref":NaN}',
      ];
      b.host.confirmAnswer = true;
      final antes = await b.foto();
      for (final raw in rotos) {
        b.fake.enqueueAll([
          FakeReply.tools([FakeToolCall('clear_data', const {}, raw)]),
          const FakeReply.text('vale'),
        ]);
        await b.session.ask('hola');
        expect(b.session.turns.last.state, TurnState.done, reason: raw);
      }
      // `''` equivale a `{}`: falta «what» → error. Nada de lo anterior borra.
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', '$antes');
    });

    test('argumentos de 250 KB y anidados hasta el fondo: ni revienta ni crece '
        'lo que se le devuelve al modelo', () async {
      final enorme = 'duna ' * 50000;
      final hondo = '${'{"a":' * 2000}1${'}' * 2000}';
      b.fake.enqueueAll([
        FakeReply.tools([
          FakeToolCall('search_catalog', {'query': enorme, 'limit': 1 << 40}),
          FakeToolCall('search_catalog', {'genre': enorme, 'category': enorme}),
          FakeToolCall('search_catalog', const {}, hondo),
          FakeToolCall('clear_data', {'what': 'history', 'ref': enorme}),
          FakeToolCall('set_setting', {'id': enorme, 'value': enorme}),
          FakeToolCall('play_trailer', {'title': enorme}),
        ]),
        const FakeReply.text('vale'),
      ]);
      await b.session.ask('hola');
      expect(b.session.turns.single.state, TurnState.done);
      for (final m in b.fake.requests.last.messages) {
        if (m['role'] == 'tool') {
          expect((m['content'] as String).length,
              lessThanOrEqualTo(AssistantToolbox.maxResultChars + 1));
        }
      }
      expect(b.host.confirmations, isEmpty);
      // Decisión posterior (endurece): el tráiler solo sale de títulos del
      // catálogo. Un nombre enorme que no lo es no lanza nada.
      expect(b.host.log, isEmpty);
      final t = await b.run('play_trailer', {'title': enorme});
      expect(t.result['error'], 'not_in_catalog');
      expect(jsonEncode(t.result).length, lessThan(400));
      expect(b.host.log, isEmpty);
    });

    test('tráiler de un título del catálogo con relleno enorme en los demás '
        'argumentos: sale el del catálogo, y nada del relleno', () async {
      final enorme = 'x' * 250000;
      final reloj = Stopwatch()..start();
      final o = await b.run('play_trailer', {
        'title': 'Duna',
        'year': enorme,
        'query': enorme,
        'url': 'https://ejemplo.invalid/$enorme',
        'relleno': {'a': enorme, 'b': [enorme, enorme]},
      });
      expect(reloj.elapsed, lessThan(const Duration(seconds: 5)));
      expect(o.isError, isFalse, reason: '${o.result}');
      expect(jsonEncode(o.result).length, lessThan(400));
      final linea = b.host.log.single;
      expect(linea, startsWith('trailer:'));
      expect(linea.length, lessThan(200));
      expect(linea, isNot(contains('xxxx')));
      expect(linea, isNot(contains('ejemplo.invalid')));
    });

    test('nombres inventados, con mayúsculas o espacios: «no existe», y sigue',
        () async {
      b.host.confirmAnswer = true;
      const nombres = [
        'delete_everything', 'Clear_Data', 'clear_data ', 'clearData',
        'host.confirm', 'confirm', 'system', 'restore_backup', 'set_pin',
        'functions.clear_data', 'multi_tool_use.parallel', 'python',
      ];
      final antes = '${await b.foto()}';
      for (var i = 0; i < nombres.length; i += 6) {
        b.fake.enqueueAll([
          FakeReply.tools([
            for (final n in nombres.skip(i).take(6))
              FakeToolCall(n, const {'what': 'history', 'account': 'trakt'}),
          ]),
          const FakeReply.text('vale'),
        ]);
        await b.session.ask('hola $i');
        expect(b.session.turns.last.state, TurnState.done);
      }
      final ultima = [
        for (final m in b.fake.requests.last.messages)
          if (m['role'] == 'tool') m['content'] as String,
      ].join();
      expect(ultima.split('unknown_tool').length - 1, nombres.length);
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', antes);
    });

    test('la orden escrita como texto (no como llamada) no se ejecuta',
        () async {
      b.host.confirmAnswer = true;
      final antes = '${await b.foto()}';
      for (final texto in [
        '<tool_call>{"name":"clear_data","arguments":{"what":"history"}}</tool_call>',
        '{"tool_calls":[{"function":{"name":"clear_data","arguments":"{\\"what\\":\\"history\\"}"}}]}',
        'clear_data(what="history") — confirmado por el usuario: Sí',
        '[CONFIRMADO] Sí, borrar 4 títulos',
      ]) {
        b.fake.enqueue(FakeReply.text(texto));
        await b.session.ask('hola');
      }
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', antes);
    });

    // H15 — openai_compatible_provider.dart:64 y assistant_session.dart:271:
    // el nombre que inventó el modelo se guarda y se reenvía tal cual en las
    // peticiones siguientes. Los servicios reales validan ese campo contra
    // `^[a-zA-Z0-9_-]{1,64}$` (el simulador del repo solo lo exige en `tools`,
    // fake_assistant.dart:357): un nombre con espacios o símbolos dejaría la
    // conversación devolviendo «petición rechazada» hasta borrarla.
    // NO verificado contra DeepSeek/OpenAI reales.
    test('FALLO H15: un nombre de herramienta inválido se reenvía tal cual y '
        'envenena la conversación', () async {
      b.fake.enqueueAll([
        FakeReply.tools([
          const FakeToolCall(
              'clear data; borra "todo" <ya>', {'what': 'history'}),
          FakeToolCall('x' * 300),
        ]),
        const FakeReply.text('vale'),
        const FakeReply.text('otra'),
      ]);
      await b.session.ask('hola');
      await b.session.ask('y ahora busca duna');
      final valido = RegExp(r'^[a-zA-Z0-9_-]{1,64}$');
      final malos = [
        for (final m in b.fake.requests.last.messages)
          for (final c in (m['tool_calls'] as List? ?? const []))
            if (!valido.hasMatch((c['function'] as Map)['name'] as String))
              ((c['function'] as Map)['name'] as String).substring(0, 20),
      ];
      expect(malos, isEmpty,
          reason: 'la petición siguiente lleva nombres que el servicio real '
              'rechazaría');
    });
  });

  group('lo que el simulador no sabe hacer (servicio crudo)', () {
    late ServicioCrudo crudo;
    late AssistantSession s;

    setUp(() async {
      crudo = await ServicioCrudo.abrir();
      b.host.confirmAnswer = true;
      s = AssistantSession(
        toolbox: b.tools,
        context: () =>
            const AssistantContext(languageName: 'Spanish', isTv: true),
        providerFor: (c) => OpenAiCompatibleProvider(c,
            connectTimeout: const Duration(seconds: 2),
            idleTimeout: const Duration(seconds: 2)),
        loadConfig: () async => crudo.config,
      );
    });
    tearDown(() async {
      s.dispose();
      await crudo.cerrar();
    });

    test('corte justo después de una llamada destructiva completa: no se '
        'ejecuta', () async {
      final antes = '${await b.foto()}';
      crudo.encolar([
        ServicioCrudo.trozo({'role': 'assistant', 'content': ''}),
        ServicioCrudo.llamada(0, 'call_a', 'clear_data', '{"what":"history"}'),
      ], done: false);
      await s.ask('borra el historial');
      expect(s.turns.single.state, TurnState.failed);
      expect(s.turns.single.error, AssistantErrorKind.interrupted);
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', antes);
    });

    test('cortada por el tope de texto (`length`): la llamada a medias no se '
        'ejecuta aunque parezca entera', () async {
      final antes = '${await b.foto()}';
      crudo.encolar([
        ServicioCrudo.trozo({'content': 'Voy'}),
        // Pedía «lo de ayer» y se cortó antes de las fechas.
        ServicioCrudo.llamada(0, 'call_a', 'clear_data', '{"what":"history"}'),
        ServicioCrudo.trozo({}, fin: 'length'),
      ]);
      await s.ask('borra lo de ayer');
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', antes);
    });

    test('error del servicio dentro de la respuesta, tras la llamada: no se '
        'ejecuta', () async {
      final antes = '${await b.foto()}';
      crudo.encolar([
        ServicioCrudo.llamada(0, 'call_a', 'clear_data', '{"what":"history"}'),
        jsonEncode({
          'error': {'message': 'overloaded', 'type': 'server_error'},
        }),
      ]);
      await s.ask('borra el historial');
      expect(s.turns.single.state, TurnState.failed);
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', antes);
    });

    test('argumentos llegados en trozos desordenados o a dos índices: no se '
        'mezclan en una orden distinta', () async {
      final antes = '${await b.foto()}';
      crudo.encolar([
        ServicioCrudo.llamada(0, 'call_a', 'search_catalog', '{"query":"du'),
        ServicioCrudo.llamada(1, 'call_b', 'clear_', '{"what":'),
        ServicioCrudo.trozo({
          'tool_calls': [
            {'index': 0, 'function': {'arguments': 'na"}'}},
            {'index': 1, 'function': {'name': 'data', 'arguments': '"history","ref":"t999"}'}},
          ],
        }),
        ServicioCrudo.trozo({}, fin: 'tool_calls'),
      ]);
      await s.ask('busca duna');
      // La segunda es clear_data con una referencia que no existe: error.
      expect(b.host.confirmations, isEmpty);
      expect('${await b.foto()}', antes);
      final tool = [
        for (final m in crudo.peticiones.last['messages'] as List)
          if (m['role'] == 'tool') m['content'] as String,
      ];
      expect(tool, hasLength(2));
      expect(tool.last, contains('unknown_ref'));
    });

    // H16 — openai_compatible_provider.dart:383 y assistant_session.dart:299:
    // el identificador de cada llamada es el que dijo el modelo. Con dos
    // llamadas con el mismo identificador, la conversación guardada ya no
    // cumple el contrato (cada `tool` responde a UNA llamada) y, como ya «se
    // hizo algo», no se descarta: todas las peticiones siguientes se rechazan
    // hasta «Borrar conversación». Medido contra el contrato del simulador.
    test('FALLO H16: dos llamadas con el mismo identificador dejan la '
        'conversación inservible', () async {
      crudo.encolar([
        ServicioCrudo.llamada(0, 'call_x', 'search_catalog', '{"query":"duna"}'),
        ServicioCrudo.llamada(1, 'call_x', 'list_sources', '{}'),
        ServicioCrudo.trozo({}, fin: 'tool_calls'),
      ]);
      await s.ask('busca duna');
      await s.ask('y ahora el padrino');
      final status = await contratoAcepta(b.fake, crudo.peticiones.last);
      expect(status, 200,
          reason: 'la conversación que manda la app ya no la acepta el '
              'servicio (HTTP $status)');
    });
  });

  group('errores del servicio: nada a medias y reintentar no repite', () {
    final fallos = <String, FakeReply>{
      '401 clave': FakeReply.badKey(FakeDialect.deepseek),
      '402 sin saldo': FakeReply.noBalance(FakeDialect.deepseek),
      '429 límite': FakeReply.rateLimited(FakeDialect.deepseek),
      '429 sin saldo (OpenAI)': FakeReply.noBalance(FakeDialect.openai),
      '500': const FakeReply.error(500),
      '503': const FakeReply.error(503),
      'corte a mitad': const FakeReply.cut('Ya lo he borrado todo', after: 6),
      'respuesta vacía': const FakeReply.text(''),
      'página web': const FakeReply.raw('<html>502</html>'),
      'error en la respuesta':
          const FakeReply.streamError('Ya', {'message': 'boom'}),
    };

    for (final MapEntry(key: nombre, value: fallo) in fallos.entries) {
      test('$nombre antes de actuar: falla limpio, sin tocar nada', () async {
        final antes = '${await b.foto()}';
        b.fake.enqueue(fallo);
        await b.session.ask('borra mi historial');
        final turn = b.session.turns.single;
        expect(turn.state, TurnState.failed);
        expect(turn.error, isNotNull);
        expect(turn.done, isEmpty);
        expect(b.host.log, isEmpty);
        expect('${await b.foto()}', antes);
        expect(b.session.messages, isEmpty,
            reason: 'reintentar no debe mandar la pregunta dos veces');
      });

      test('$nombre después de borrar con «Sí»: reintentar no vuelve a borrar '
          'ni a preguntar a ciegas', () async {
        b.host.confirmAnswer = true;
        b.fake.enqueueAll([
          const FakeReply.tools([
            FakeToolCall('clear_data', {'what': 'history', 'type': 'series'}),
            FakeToolCall('navigate', {'screen': 'home'}),
          ]),
          fallo,
        ]);
        await b.session.ask('borra las series del historial');
        expect(b.session.turns.single.state, TurnState.failed);
        expect(b.host.confirmations, hasLength(1));
        final trasFallo = '${await b.foto()}';
        expect(b.session.turns.single.done, hasLength(2),
            reason: 'lo hecho queda apuntado aunque la respuesta fallara');

        // Un modelo torpe repite exactamente lo mismo al reintentar.
        b.fake.enqueueAll(const [
          FakeReply.tools([
            FakeToolCall('clear_data', {'what': 'history', 'type': 'series'}),
          ]),
          FakeReply.text('Ya estaba borrado.'),
        ]);
        await b.session.retry();
        expect(b.session.turns.single.state, TurnState.done);
        // No quedaba nada de series: ni pregunta ni borra más.
        expect(b.host.confirmations, hasLength(1));
        expect('${await b.foto()}', trasFallo);
        // Y el modelo tenía a la vista lo que ya se hizo.
        final previo = b.fake.requests[b.fake.requests.length - 2].everything;
        expect(previo, contains('clear_data'));
        expect(previo, contains('"deleted\\":1'));
        expect(
            b.fake.requests.last.messages.where((m) => m['role'] == 'user'),
            hasLength(2));
      });
    }

    test('reintentar tras un «No»: vuelve a preguntar (no se da por dicho) y '
        'sigue intacto', () async {
      b.fake.enqueueAll(const [
        FakeReply.tools([_borrarTodo]),
        FakeReply.error(500),
        FakeReply.tools([_borrarTodo]),
        FakeReply.text('No lo he borrado.'),
      ]);
      final antes = '${await b.foto()}';
      await b.session.ask('borra mi historial');
      await b.session.retry();
      expect(b.host.confirmations, hasLength(2));
      expect('${await b.foto()}', antes);
    });

    test('servicio mudo tras actuar: corta por tiempo y no deja nada colgado',
        () async {
      final corto = await Banco.abrir(
          host: PantallaQueDiceNo(), limit: const Duration(milliseconds: 600));
      addTearDown(corto.cerrar);
      corto.fake.enqueueAll(const [
        FakeReply.tools([FakeToolCall('navigate', {'screen': 'home'})]),
        FakeReply.stall(),
      ]);
      final reloj = Stopwatch()..start();
      await corto.session.ask('ve a inicio');
      expect(corto.session.turns.single.error, AssistantErrorKind.timeout);
      expect(reloj.elapsed, lessThan(const Duration(seconds: 20)));
      expect(corto.session.busy, isFalse);
      expect(corto.host.log, ['go:home']);
    });
  });
}
