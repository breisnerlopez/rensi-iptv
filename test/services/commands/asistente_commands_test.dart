import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/asistente_commands.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';
import '../assistant/assistant_harness.dart';

/// Las órdenes del asistente, por el registro común.
void main() {
  late AppDatabase db;
  late FakeHost host;
  late AssistantToolbox tools;
  late AppCommands registry;

  setUp(() async {
    db = await seedAssistantCatalog();
    host = FakeHost();
    tools = AssistantToolbox(host: host, database: db);
    registry = AppCommands()..install(assistantArea(tools));
    TvOnlyPrompts.reset();
  });
  tearDown(() async {
    TvOnlyPrompts.reset();
    AppState.currentPlaylist = null;
    await db.close();
  });

  Future<ToolOutcome> run(String name, [Map<String, Object?> args = const {}]) {
    tools.beginRequest();
    return runAssistantOrder(tools, name, jsonEncode(args), registry: registry);
  }

  test('cada orden del asistente está en el registro, y solo para su papel',
      () {
    expect(registry.namesFor(CommandRole.assistant),
        [...AssistantCommands.names]..sort());
    expect(AssistantCommands.names, hasLength(AssistantToolbox.levels.length));
    for (final role in CommandRole.values) {
      if (role == CommandRole.assistant) continue;
      expect(registry.namesFor(role), isEmpty,
          reason: '${role.name} no puede pedir órdenes del asistente');
    }
    for (final c in registry.all) {
      final tool = c.name.substring(AssistantCommands.prefix.length);
      final reads = AssistantToolbox.levels[tool] == CommandLevel.read;
      expect(c.mutates, !reads, reason: c.name);
      expect(c.yieldsToPrompts, !reads, reason: c.name);
    }
  });

  test('otra TV, el móvil, la página o un invitado: prohibido, y no se hace '
      'nada', () async {
    for (final role in CommandRole.values) {
      if (role == CommandRole.assistant) continue;
      for (final name in AssistantCommands.names) {
        final r = await registry.dispatch(CommandContext(role: role), name,
            const {'what': 'history', 'ref': 't1', 'account': 'trakt'});
        expect(r.error, CommandError.forbidden, reason: '${role.name} $name');
      }
    }
    expect(host.log, isEmpty);
    expect(host.confirmations, isEmpty);
  });

  test('por el registro sale lo mismo que directamente: tarjetas y «lo hice»',
      () async {
    final found = await run('search_catalog', {'query': 'duna'});
    expect(found.cards.map((c) => c.title), contains('Duna'));
    final ref = (found.result['items'] as List).first['ref'] as String;
    final played = await run('play', {'ref': ref});
    expect(played.done!.kind, AssistantDoneKind.playing);
    expect(host.log, ['play:Duna']);
    // Errores de la orden, tal cual.
    expect((await run('play', {'ref': 'zz'})).isError, isTrue);
    expect((await run('orden_inventada')).result['error'], 'unknown_tool');
    expect(
        (await runAssistantOrder(tools, 'play', '{no es json',
                registry: registry))
            .result['error'],
        'invalid_arguments');
  });

  test('con una pregunta solo-TV en pantalla, el asistente no actúa por '
      'detrás: leer sí, abrir, cambiar o borrar no', () async {
    final ref = ((await run('search_catalog', {'query': 'duna'}))
        .result['items'] as List).first['ref'] as String;
    final prompt = TvOnlyPrompts.enter('¿Recibir la configuración?');
    for (final (order, args) in <(String, Map<String, Object?>)>[
      ('play', {'ref': ref}),
      ('open_title', {'ref': ref}),
      ('play_trailer', {'ref': ref}),
      ('navigate', {'screen': 'settings'}),
      ('navigate', {'screen': 'sources', 'source': 1}),
      ('protected_action', {'action': 'change_pin'}),
      ('set_favorite', {'ref': ref, 'favorite': true}),
      ('set_watched', {'ref': ref, 'watched': true}),
      ('set_setting', {'id': 'theme_mode', 'value': 'light'}),
      ('clear_data', {'what': 'history'}),
      ('disconnect_account', {'account': 'trakt'}),
    ]) {
      final o = await run(order, args);
      expect(o.result['error'], 'busy', reason: order);
      expect(o.done, isNull);
      expect(o.cards, isEmpty);
    }
    expect(host.log, isEmpty, reason: 'nada llegó a la pantalla');
    expect(host.confirmations, isEmpty,
        reason: 'ni una pregunta suya encima de la otra');
    expect(host.changeQuestions, isEmpty);
    // Leer no pulsa nada.
    expect((await run('search_catalog', {'query': 'duna'})).isError, isFalse);
    TvOnlyPrompts.leave(prompt);
    expect((await run('play', {'ref': ref})).isError, isFalse);
  });

  group('títulos del proveedor con una dirección de publicidad', () {
    const ad = 'http://anuncios.example/promo?id=7';
    const encoded = 'http%3A%2F%2Fanuncios.example%2Fpromo';

    Future<void> addMovie(String id, String name) => db.insertVodStreams([
          VodStream(
            streamId: id,
            name: name,
            streamIcon: '',
            categoryId: 'v0',
            rating: '7',
            rating5based: 0,
            containerExtension: 'mkv',
            playlistId: assistantPlaylist.id,
            createdAt: DateTime(2026, 1, 1),
          ),
        ]);

    setUp(() {
      // Como en la app: la barrera conoce los datos de acceso de las listas.
      registry.secrets = () => AssistantToolbox.secretsOf([assistantPlaylist]);
    });

    test('la barrera tacharía ese título tal cual (por eso se tapa antes)',
        () {
      expect(registry.leaks({'title': 'Tenet $ad'}), isTrue);
      expect(registry.leaks({'title': 'Tenet $encoded'}), isTrue);
      expect(registry.leaks({'title': 'Tenet […]'}), isFalse);
    });

    test('buscar funciona: el título sale limpio, con su tarjeta y su ref',
        () async {
      await addMovie('90', 'Tenet (2020) $ad');
      final found = await run('search_catalog', {'query': 'tenet'});
      expect(found.isError, isFalse, reason: '${found.result}');
      final item = (found.result['items'] as List).single as Map;
      expect(item['title'], contains('Tenet'));
      expect(jsonEncode(found.result), isNot(contains('anuncios.example')));
      expect(jsonEncode(found.result), isNot(contains('://')));
      expect(found.cards, hasLength(1));
      // Y con esa referencia se puede seguir.
      final details = await run('get_details', {'ref': item['ref']});
      expect(details.isError, isFalse, reason: '${details.result}');
      expect(jsonEncode(details.result), isNot(contains('anuncios.example')));
    });

    test('reproducir: se hace, no se cuenta como fallo y conserva su «lo '
        'hice»', () async {
      await addMovie('90', 'Tenet (2020) $ad');
      final found = await run('search_catalog', {'query': 'tenet'});
      final ref = ((found.result['items'] as List).single as Map)['ref'];
      final played = await run('play', {'ref': ref});
      expect(host.log, hasLength(1));
      expect(host.log.single, startsWith('play:Tenet'));
      expect(played.isError, isFalse, reason: '${played.result}');
      expect(played.result['ok'], isTrue);
      expect(played.done!.kind, AssistantDoneKind.playing);
      expect(jsonEncode(played.result), isNot(contains('anuncios.example')));
    });

    test('una dirección codificada, que el tapado no reconoce: lo hecho no '
        'es un fallo, la tarjeta sigue y la dirección no sale', () async {
      await addMovie('91', 'Dunkerque (2017) $encoded');
      final found = await run('search_catalog', {'query': 'dunkerque'});
      expect(found.isError, isFalse, reason: '${found.result}');
      expect(found.cards, hasLength(1), reason: 'la tarjeta no se pierde');
      expect(jsonEncode(found.result), isNot(contains('anuncios.example')));
      final ref = ((found.result['items'] as List).single as Map)['ref'];
      expect(ref, isA<String>(), reason: 'la referencia sigue sirviendo');

      final played = await run('play', {'ref': ref});
      expect(host.log.single, startsWith('play:Dunkerque'));
      expect(played.isError, isFalse,
          reason: 'ya suena: decirle «failed» al modelo lo haría repetir');
      expect(played.done!.kind, AssistantDoneKind.playing);
      expect(jsonEncode(played.result), isNot(contains('anuncios.example')));
      expect(registry.leaks(Map<String, dynamic>.from(played.result)), isFalse);
    });

    test('un error de la orden que llevara una dirección sigue sin salir',
        () async {
      final o = await run('play_trailer', {'title': 'x $encoded'});
      expect(jsonEncode(o.result), isNot(contains('anuncios.example')));
    });
  });

  test('lo que la app pregunte durante una orden del asistente es solo-TV, y '
      'solo mientras dura', () async {
    final probe = _OriginProbe();
    final box = AssistantToolbox(host: probe, database: db);
    final own = AppCommands()..install(assistantArea(box));
    box.beginRequest();
    final found = await runAssistantOrder(
        box, 'search_catalog', jsonEncode({'query': 'duna'}),
        registry: own);
    final ref = (found.result['items'] as List).first['ref'];
    expect(TvOnlyPrompts.originating, isFalse);
    await runAssistantOrder(box, 'play', jsonEncode({'ref': ref}),
        registry: own);
    expect(probe.during, [true],
        reason: 'el PIN de un título protegido, pedido aquí, es solo-TV');
    expect(TvOnlyPrompts.originating, isFalse, reason: 'al acabar, ya no');
  });

  test('con la app cerrada por PIN, el registro no deja pasar ninguna',
      () async {
    registry.locked = () async => true;
    for (final tool in AssistantToolbox.levels.keys) {
      final o = await run(tool, const {'query': 'duna'});
      expect(o.result['error'], 'parental_lock', reason: tool);
    }
    expect(host.log, isEmpty);
  });

  test('el asistente no tiene ninguna orden que escriba texto, ponga claves o '
      'toque listas y credenciales', () {
    for (final name in registry.namesFor(CommandRole.assistant)) {
      expect(
          name,
          isNot(matches(RegExp(
              r'text|type|input|key|secret|credential|password|playlist|'
              r'source_|add_|edit_|pin$|backup'))),
          reason: name);
    }
    for (final spec in AssistantToolbox.specs) {
      final properties =
          (spec.parameters['properties'] as Map? ?? const {}).keys;
      for (final p in properties) {
        expect('$p', isNot(matches(RegExp('url|password|username|api_key|pin'))),
            reason: '${spec.name}.$p');
      }
    }
  });

  test('una conversación entera por el registro: buscar y reproducir',
      () async {
    final fake = await FakeAssistant.start(dialect: FakeDialect.deepseek);
    addTearDown(fake.stop);
    final session = AssistantSession(
      toolbox: tools,
      context: () => const AssistantContext(languageName: 'Spanish', isTv: true),
      providerFor: OpenAiCompatibleProvider.new,
      loadConfig: () async => AssistantConfig(
          preset: AssistantPreset.deepseek,
          baseUrl: fake.baseUrl,
          model: AssistantPreset.deepseek.defaultModel,
          apiKey: fake.apiKey),
      runOrder: (name, args) =>
          runAssistantOrder(tools, name, args, registry: registry),
    );
    addTearDown(session.dispose);
    var step = 0;
    fake.responder = (r) {
      step++;
      if (step == 1) {
        return const FakeReply.tools(
            [FakeToolCall('search_catalog', {'query': 'duna'})]);
      }
      if (step == 2) {
        final ref = ((jsonDecode(r.last['content'] as String) as Map)['items']
                as List)
            .first['ref'] as String;
        return FakeReply.tools([
          FakeToolCall('play', {'ref': ref})
        ]);
      }
      return const FakeReply.text('Ya está.');
    };
    await session.ask('pon duna');
    expect(session.turns.single.text, 'Ya está.');
    expect(host.log, ['play:Duna']);
    expect(session.turns.single.cards, isNotEmpty);
  });
}

/// Apunta si, mientras el asistente reproduce, las preguntas son solo-TV.
class _OriginProbe extends FakeHost {
  final during = <bool>[];

  @override
  Future<HostResult> play(AssistantItem item, {int? season, int? episode}) {
    during.add(TvOnlyPrompts.originating);
    return super.play(item, season: season, episode: episode);
  }
}
