import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_check.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';
import 'assistant_harness.dart';

/// El bucle entero —preguntar, herramientas encadenadas, respuesta— contra el
/// servicio simulado y el catálogo de prueba.
void main() {
  late AppDatabase db;
  late FakeHost host;
  late FakeAssistant fake;
  late AssistantSession session;
  late AssistantPreset preset;

  AssistantConfig config() => AssistantConfig(
        preset: preset,
        baseUrl: fake.baseUrl,
        model: preset.defaultModel,
        apiKey: fake.apiKey,
      );

  AssistantSession start({
    int maxRounds = 6,
    Duration limit = const Duration(seconds: 10),
    Future<AssistantConfig> Function()? load,
    int maxRequestChars = 24000,
    Future<AssistantConfig?> Function(AssistantConfig, AssistantProvider)?
        onModelGone,
  }) =>
      session = AssistantSession(
        toolbox: AssistantToolbox(host: host, database: db),
        context: () => AssistantContext(
            languageName: 'Spanish', isTv: true, now: DateTime(2027, 1, 1)),
        providerFor: (c) => OpenAiCompatibleProvider(c,
            connectTimeout: const Duration(seconds: 2),
            idleTimeout: const Duration(seconds: 3)),
        loadConfig: load ?? () async => config(),
        maxRounds: maxRounds,
        timeLimit: limit,
        maxRequestChars: maxRequestChars,
        onModelGone: onModelGone,
      );

  setUp(() async {
    db = await seedAssistantCatalog();
    host = FakeHost();
    preset = AssistantPreset.deepseek;
    fake = await FakeAssistant.start(dialect: FakeDialect.deepseek);
    start();
  });
  tearDown(() async {
    session.dispose();
    await fake.stop();
    AppState.currentPlaylist = null;
    await db.close();
  });

  /// La referencia del primer resultado de la última respuesta de herramienta.
  String firstRef(FakeRequest r) =>
      ((jsonDecode(r.last['content'] as String) as Map)['items'] as List)
          .first['ref'] as String;

  test('preguntar → buscar → reproducir, de punta a punta', () async {
    fake.responder = (r) {
      if (r.last['role'] == 'user') {
        return const FakeReply.tools(
            [FakeToolCall('search_catalog', {'query': 'el padrino'})],
            text: 'Voy a buscarla.');
      }
      final before = r.messages[r.messages.length - 2];
      final called =
          ((before['tool_calls'] as List).first['function'] as Map)['name'];
      if (called == 'search_catalog') {
        return FakeReply.tools([
          FakeToolCall('play', {'ref': firstRef(r)}),
        ]);
      }
      return const FakeReply.text('Te pongo El Padrino.');
    };
    final states = <TurnState>{};
    session.addListener(() => states.add(session.turns.last.state));

    await session.ask('ponme el padrino');

    final turn = session.turns.single;
    expect(turn.state, TurnState.done);
    expect(turn.text, 'Te pongo El Padrino.');
    expect(host.log, ['play:El Padrino']);
    expect(turn.cards.map((c) => c.title), ['El Padrino']);
    expect(turn.done.single.kind, AssistantDoneKind.playing);
    expect(states,
        containsAll([TurnState.thinking, TurnState.working, TurnState.writing]));
    expect(fake.requests, hasLength(3));
    // Las instrucciones van en el idioma pedido y con la fecha.
    final system = fake.requests.first.messages.first['content'] as String;
    expect(system, contains('Spanish'));
    expect(system, contains('2027-01-01'));
    expect(session.busy, isFalse);
  });

  test('varias herramientas encadenadas en una y en varias vueltas', () async {
    await saveHistory(db, '3', ContentType.vod, title: 'El Padrino');
    fake.enqueueAll(const [
      FakeReply.tools([
        FakeToolCall('get_library', {'list': 'history'}),
        FakeToolCall('list_filters', {'type': 'movie'}),
      ]),
      FakeReply.tools([
        FakeToolCall('search_catalog', {'genre': 'Drama', 'type': 'series'}),
      ]),
      FakeReply.text('Como viste El Padrino, prueba con Breaking Bad.'),
    ]);
    await session.ask('algo como lo último que vi');
    final turn = session.turns.single;
    expect(turn.state, TurnState.done);
    expect(turn.cards.map((c) => c.title),
        ['El Padrino', 'Breaking Bad']);
    final sent = fake.requests.last.messages;
    expect(sent.where((m) => m['role'] == 'tool'), hasLength(3));
  });

  test('la conversación sigue: la segunda petición lleva la primera', () async {
    fake.enqueueAll(const [
      FakeReply.tools([FakeToolCall('search_catalog', {'query': 'duna'})]),
      FakeReply.text('Tienes dos.'),
      FakeReply.text('La segunda es más larga.'),
    ]);
    await session.ask('busca duna');
    await session.ask('¿cuál es más larga?');
    expect(session.turns, hasLength(2));
    final roles = [
      for (final m in fake.requests.last.messages) m['role'],
    ];
    expect(roles,
        ['system', 'user', 'assistant', 'tool', 'assistant', 'user']);
    session.clear();
    expect(session.turns, isEmpty);
    expect(session.messages, isEmpty);
  });

  test('tope de turnos: a la novena petición, la primera ya no viaja',
      () async {
    fake.responder = (r) => FakeReply.text('vale ${r.messages.length}');
    for (var i = 1; i <= 10; i++) {
      await session.ask('petición número $i');
    }
    expect(session.turns, hasLength(8));
    expect(session.turns.first.question, 'petición número 3');
    final asked = [
      for (final m in fake.requests.last.messages)
        if (m['role'] == 'user') m['content'],
    ];
    expect(asked, hasLength(8));
    expect(asked.first, 'petición número 3');
    expect(asked.last, 'petición número 10');
  });

  test('el servicio retira el modelo a media conversación: pasa a otro que '
      'ofrezca y contesta', () async {
    fake.models
      ..clear()
      ..add('deepseek-flash-2');
    start(onModelGone: repairAssistantModel);
    fake.responder = (_) => const FakeReply.text('Hola.');
    await session.ask('hola');
    expect(session.turns.last.error, isNull);
    expect(session.turns.last.text, 'Hola.');
    expect(fake.modelListings, 1);
    expect(fake.requests.last.body['model'], 'deepseek-flash-2');
    expect(await AssistantSettings.instance.modelOf(AssistantPreset.deepseek),
        'deepseek-flash-2');
  });

  test('el peor caso de UNA petición son worstCaseCalls llamadas, y se '
      'cuentan todas: vueltas, respuesta, listado de modelos y repetición',
      () async {
    fake.models
      ..clear()
      ..add('deepseek-flash-2');
    var counted = 0;
    final settings = AssistantSettings.instance;
    settings.onServiceCall = () => counted++;
    addTearDown(() => settings.onServiceCall = null);
    session.dispose();
    session = AssistantSession(
      toolbox: AssistantToolbox(host: host, database: db),
      context: () => AssistantContext(
          languageName: 'Spanish', isTv: true, now: DateTime(2027, 1, 1)),
      providerFor: (c) => OpenAiCompatibleProvider(c,
          connectTimeout: const Duration(seconds: 2),
          idleTimeout: const Duration(seconds: 3)),
      loadConfig: () async => config(),
      onModelGone: repairAssistantModel,
      onServiceCall: () => counted++,
    );
    // El modelo no deja de pedir órdenes: agota todas las vueltas.
    fake.responder = (r) => r.toolNames.isEmpty
        ? const FakeReply.text('Hasta aquí.')
        : const FakeReply.tools(
            [FakeToolCall('search_catalog', {'query': 'duna'})]);
    await session.ask('busca sin parar');
    expect(session.turns.last.error, isNull);
    final real = fake.requests.length + fake.modelListings;
    expect(fake.modelListings, 1);
    expect(counted, real, reason: 'cada llamada que recibió el servicio');
    expect(counted, AssistantSession.worstCaseCalls);
    expect(AssistantSession.worstCaseCalls, 9);
  });

  test('modelo retirado y ninguno que sirva: lo dice como tal, no como clave '
      'inválida', () async {
    fake.models
      ..clear()
      ..add('de-otra-casa');
    start(onModelGone: repairAssistantModel);
    await session.ask('hola');
    expect(session.turns.last.error, AssistantErrorKind.model);
  });

  test('tope de tamaño por petición: lo que no cabe no viaja', () async {
    start(maxRequestChars: 700);
    var round = 0;
    fake.responder = (r) {
      round++;
      if (round > 3) return const FakeReply.text('Con eso basta.');
      return FakeReply.tools([
        FakeToolCall('search_catalog', {'type': 'movie', 'sort': 'rating'}),
        FakeToolCall('search_catalog', {'type': 'series'}),
      ]);
    };
    await session.ask('enséñamelo todo');
    final results = [
      for (final m in session.messages)
        if (m.role == ChatRole.tool) m.content,
    ];
    expect(results.length, greaterThan(2));
    expect(results.where((r) => r.contains('result_budget_exhausted')),
        isNotEmpty);
    final big = results.where((r) => r.length > 300);
    expect(big.fold<int>(0, (n, r) => n + r.length), lessThanOrEqualTo(700));
    expect(session.turns.last.text, 'Con eso basta.');
  });

  test('tope de vueltas: un modelo en bucle se corta y aun así contesta',
      () async {
    start(maxRounds: 3);
    var calls = 0;
    fake.responder = (r) {
      calls++;
      // En la última vuelta ya no se le ofrecen herramientas.
      if (r.toolNames.isEmpty) return const FakeReply.text('Esto es lo que hay.');
      return FakeReply.tools([
        FakeToolCall('search_catalog', {'query': 'duna $calls'}),
      ]);
    };
    await session.ask('busca sin parar');
    expect(calls, 4);
    final turn = session.turns.single;
    expect(turn.state, TurnState.done);
    expect(turn.capped, isTrue);
    expect(turn.text, 'Esto es lo que hay.');
  });

  test('herramienta que no existe y argumentos rotos: el modelo rectifica',
      () async {
    fake.enqueueAll(const [
      FakeReply.tools([
        FakeToolCall('borrar_todo'),
        FakeToolCall('play', {}, '{"ref": "t1"'),
      ]),
      FakeReply.text('No he podido.'),
    ]);
    await session.ask('haz algo raro');
    expect(session.turns.single.state, TurnState.done);
    expect(host.log, isEmpty);
    final results = [
      for (final m in fake.requests.last.messages)
        if (m['role'] == 'tool') m['content'] as String,
    ];
    expect(results[0], contains('unknown_tool'));
    expect(results[1], contains('invalid_arguments'));
  });

  group('borrado con confirmación', () {
    setUp(() async {
      await saveHistory(db, '1', ContentType.vod, title: 'Duna');
      fake.enqueueAll(const [
        FakeReply.tools([FakeToolCall('clear_data', {'what': 'history'})]),
        FakeReply.text('Hecho.'),
      ]);
    });

    test('aceptada: borra y queda dicho', () async {
      await session.ask('borra mi historial');
      expect(host.confirmations.single.$1, AssistantConfirm.clearHistory);
      expect(await WatchHistoryService().getAllWatchHistory(), isEmpty);
      expect(session.turns.single.done.single.kind,
          AssistantDoneKind.historyCleared);
    });

    test('rechazada: no borra, y el modelo se entera de que fue un «no»',
        () async {
      host.confirmAnswer = false;
      await session.ask('borra mi historial');
      expect(await WatchHistoryService().getAllWatchHistory(), hasLength(1));
      expect(session.turns.single.done.single.kind, AssistantDoneKind.declined);
      expect(fake.requests.last.last['content'], contains('declined'));
    });

    test('el rato de la confirmación no cuenta para el tiempo máximo',
        () async {
      start(limit: const Duration(milliseconds: 600));
      final slow = _SlowConfirm(const Duration(milliseconds: 1200));
      session = AssistantSession(
        toolbox: AssistantToolbox(host: slow, database: db),
        context: () =>
            const AssistantContext(languageName: 'Spanish', isTv: true),
        providerFor: OpenAiCompatibleProvider.new,
        loadConfig: () async => config(),
        timeLimit: const Duration(milliseconds: 600),
      );
      await session.ask('borra mi historial');
      expect(session.turns.single.state, TurnState.done);
    });
  });

  test('deshacer desde la conversación', () async {
    fake.responder = (r) => r.last['role'] == 'user'
        ? const FakeReply.tools(
            [FakeToolCall('search_catalog', {'query': 'scream'})])
        : (jsonDecode(r.last['content'] as String) as Map)['items'] != null
            ? FakeReply.tools([
                FakeToolCall(
                    'set_favorite', {'ref': firstRef(r), 'favorite': true}),
              ])
            : const FakeReply.text('Añadida.');
    await session.ask('añade scream a mi lista');
    final turn = session.turns.single;
    final done = turn.done.single;
    expect(done.kind, AssistantDoneKind.favoriteAdded);
    expect(turn.cards.single.favorite, isTrue);
    await session.undo(turn, done);
    expect(turn.undone, contains(done));
    expect(turn.cards.single.favorite, isFalse);
    // Dos veces no deshace dos veces.
    await session.undo(turn, done);
  });

  group('errores', () {
    test('sin clave: ni una llamada', () async {
      start(
          load: () async => const AssistantConfig(
              preset: AssistantPreset.deepseek,
              baseUrl: 'https://api.deepseek.com',
              model: 'deepseek-flash',
              apiKey: ''));
      await session.ask('hola');
      expect(session.turns.single.error, AssistantErrorKind.noKey);
      expect(fake.requests, isEmpty);
    });

    test('clave mala, sin saldo, límite y caída: cada uno el suyo', () async {
      for (final (reply, kind) in [
        (FakeReply.badKey(FakeDialect.deepseek), AssistantErrorKind.unauthorized),
        (FakeReply.noBalance(FakeDialect.deepseek), AssistantErrorKind.quota),
        (FakeReply.rateLimited(FakeDialect.deepseek), AssistantErrorKind.rateLimit),
        (const FakeReply.error(503), AssistantErrorKind.overloaded),
        (const FakeReply.raw('<html>'), AssistantErrorKind.invalidResponse),
      ]) {
        fake.enqueue(reply);
        await session.ask('hola');
        expect(session.turns.last.state, TurnState.failed);
        expect(session.turns.last.error, kind);
      }
      // Un fallo sin haber hecho nada no ensucia la conversación.
      expect(session.messages, isEmpty);
    });

    test('respuesta cortada: queda lo recibido y se puede reintentar',
        () async {
      fake.enqueueAll(const [
        FakeReply.cut('Te recomiendo ver algo', after: 12),
        FakeReply.text('Te recomiendo Duna.'),
      ]);
      await session.ask('qué veo');
      expect(session.turns.single.error, AssistantErrorKind.interrupted);
      expect(session.turns.single.text, 'Te recomiend');
      await session.retry();
      expect(session.turns.single.state, TurnState.done);
      expect(session.turns.single.text, 'Te recomiendo Duna.');
      expect(fake.requests.last.messages.where((m) => m['role'] == 'user'),
          hasLength(1));
    });

    test('corte después de actuar: no se repite lo hecho al reintentar',
        () async {
      fake.enqueueAll(const [
        FakeReply.tools([FakeToolCall('navigate', {'screen': 'movies'})]),
        FakeReply.error(500),
        FakeReply.text('Ya estabas en Películas.'),
      ]);
      await session.ask('llévame a películas');
      expect(session.turns.single.state, TurnState.failed);
      expect(host.log, ['go:movies']);
      await session.retry();
      expect(host.log, ['go:movies']);
      // El modelo ve lo que ya hizo.
      expect(fake.requests.last.everything, contains('navigate'));
    });

    test('servicio mudo: tiempo máximo', () async {
      start(limit: const Duration(milliseconds: 500));
      fake.enqueue(const FakeReply.stall());
      final watch = Stopwatch()..start();
      await session.ask('hola');
      expect(session.turns.single.error, AssistantErrorKind.timeout);
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('cancelar a mitad: corta y no deja nada a medias', () async {
      fake.enqueue(const FakeReply.text('Una respuesta muy larga que no acaba',
          chunkDelay: Duration(milliseconds: 60)));
      final asking = session.ask('cuéntame');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(session.busy, isTrue);
      session.cancel();
      await asking;
      expect(session.turns.single.state, TurnState.cancelled);
      expect(session.turns.single.error, isNull);
      expect(session.busy, isFalse);
    });

    test('cancelar con herramientas pendientes: las que faltan no se hacen',
        () async {
      final slow = _SlowConfirm(const Duration(milliseconds: 300));
      await saveHistory(db, '1', ContentType.vod, title: 'Duna');
      session = AssistantSession(
        toolbox: AssistantToolbox(host: slow, database: db),
        context: () =>
            const AssistantContext(languageName: 'Spanish', isTv: true),
        providerFor: OpenAiCompatibleProvider.new,
        loadConfig: () async => config(),
      );
      slow.onConfirm = session.cancel;
      slow.answer = false;
      fake.enqueue(const FakeReply.tools([
        FakeToolCall('clear_data', {'what': 'history'}),
        FakeToolCall('navigate', {'screen': 'home'}),
      ]));
      await session.ask('borra y vete a inicio');
      expect(session.turns.single.state, TurnState.cancelled);
      expect(slow.log.where((l) => l.startsWith('go:')), isEmpty);
      expect(await WatchHistoryService().getAllWatchHistory(), hasLength(1));
    });

    test('dos peticiones a la vez: la segunda espera fuera', () async {
      fake.enqueue(const FakeReply.text('una'));
      final first = session.ask('a');
      await session.ask('b');
      await first;
      expect(session.turns, hasLength(1));
    });
  });

  test('cambiar de servicio a mitad de conversación', () async {
    final openai = await FakeAssistant.start(dialect: FakeDialect.openai);
    addTearDown(openai.stop);
    fake.enqueueAll(const [
      FakeReply.tools([FakeToolCall('search_catalog', {'query': 'duna'})]),
      FakeReply.text('Tienes dos.'),
    ]);
    await session.ask('busca duna');

    // El usuario elige ChatGPT en Ajustes: la siguiente petición va allí.
    final deepseek = fake;
    fake = openai;
    preset = AssistantPreset.openai;
    openai.responder = (r) => r.last['role'] == 'user'
        ? const FakeReply.tools([FakeToolCall('play', {'ref': 't1'})])
        : const FakeReply.text('Te pongo Duna.');
    await session.ask('pon la primera');
    fake = deepseek;

    expect(session.turns.last.state, TurnState.done);
    expect(host.log, ['play:Duna']);
    expect(openai.requests.first.body['model'], 'gpt-6-luna');
    expect(openai.requests.first.messages.where((m) => m['role'] == 'tool'),
        hasLength(1));
    await openai.stop();
  });

  test('canario: en 30 turnos no sale ni usuario, ni clave, ni servidor',
      () async {
    const scripts = [
      FakeToolCall('search_catalog', {'query': 'duna'}),
      FakeToolCall('search_catalog', {'type': 'series'}),
      FakeToolCall('get_details', {'ref': 't1'}),
      FakeToolCall('get_library', {'list': 'history'}),
      FakeToolCall('recommend'),
      FakeToolCall('list_sources'),
      FakeToolCall('list_settings'),
      FakeToolCall('list_filters', {'type': 'live'}),
      FakeToolCall('play', {'ref': 't1'}),
      FakeToolCall('get_details', {'ref': 't3'}),
    ];
    await saveHistory(db, '1', ContentType.vod, title: 'Duna');
    var n = 0;
    fake.responder = (r) => r.last['role'] == 'user'
        ? FakeReply.tools([scripts[n++ % scripts.length]])
        : const FakeReply.text('vale');
    start();
    for (var i = 0; i < 30; i++) {
      await session.ask('petición $i: busca breaking bad y dime de qué va');
      expect(session.turns.last.state, TurnState.done, reason: '$i');
    }
    expect(fake.requests.length, 60);
    for (final r in fake.requests) {
      final sent = r.everything;
      expect(sent, isNot(contains(canaryUser)));
      expect(sent, isNot(contains(canaryPassword)));
      expect(sent, isNot(contains(canaryHost)));
      expect(sent, isNot(contains('player_api')));
      expect(sent, isNot(contains('.jpg')));
      expect(sent, isNot(contains(assistantPlaylist.id)));
    }
    // Y la conversación se acota sola.
    expect(fake.requests.last.messages.length, lessThanOrEqualTo(42));
  });
}

class _SlowConfirm extends FakeHost {
  _SlowConfirm(this.delay);
  final Duration delay;
  bool answer = true;
  void Function()? onConfirm;

  @override
  Future<bool> confirm(AssistantConfirm what,
      {String? subject, int? count}) async {
    onConfirm?.call();
    await Future<void>.delayed(delay);
    return answer;
  }
}
