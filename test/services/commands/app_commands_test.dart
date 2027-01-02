// El registro de órdenes: quién puede qué, y que nada falle en silencio ni
// lance hacia la puerta por la que llegó.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/event_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_commands.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/services/local_hub/hub_events.dart';

class _Host implements HandoffHost {
  HandoffReply? playing;
  final opened = <(HandoffRef, int, String)>[];
  String? releasedTo;
  @override
  Future<String> canOpen(HandoffRef ref, String Function(String) urlKey) async =>
      HandoffCode.opened;
  @override
  Future<String> open(HandoffRef ref,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = ''}) async {
    opened.add((ref, posMs, from));
    return HandoffCode.opened;
  }

  @override
  Future<HandoffReply?> nowPlaying(String Function(String) urlKey) async =>
      playing;
  @override
  Future<void> release({String to = ''}) async => releasedTo = to;
  @override
  void pauseLocal() {}
  @override
  void resumeLocal() {}
}

final _source = castSourceKey(url: 'http://h', username: 'u');
Map<String, dynamic> _ref() =>
    HandoffRef(contentType: 'vod', id: '7', source: _source).toJson();

CommandContext _as(CommandRole role, {String name = 'Salón'}) =>
    CommandContext(role: role, deviceName: name);

void main() {
  promptTests();
  late AppCommands commands;
  late _Host host;
  var on = true;

  setUp(() {
    on = true;
    host = _Host();
    commands = AppCommands()
      ..registerAll(handoffCommands(host,
          enabled: () => on, unknownDevice: () => 'otro aparato'));
  });

  group('registro', () {
    test('una orden sin papeles no se puede apuntar', () {
      expect(
          () => commands.register(AppCommand(
              name: 'x.y',
              roles: const {},
              run: (_, __) => const CommandResult.ok())),
          throwsArgumentError);
    });

    test('ni con un nombre repetido o fuera de «área.verbo»', () {
      AppCommand named(String n) => AppCommand(
          name: n,
          roles: CommandRoles.devices,
          run: (_, __) => const CommandResult.ok());
      expect(() => commands.register(named(HandoffCommands.open)),
          throwsArgumentError);
      for (final bad in ['abrir', 'Item.Open', 'item..open', 'item.open!', '']) {
        expect(() => commands.register(named(bad)), throwsArgumentError,
            reason: bad);
      }
    });

    test('todas las órdenes de la app declaran quién puede usarlas, en su '
        'archivo de área', () {
      // Las órdenes viven en lib/services/commands/areas/: lo que se pueda
      // pedir desde fuera tiene que pasar por el registro.
      final areas = Directory('lib/services/commands/areas')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('_commands.dart'));
      expect(areas, isNotEmpty);
      for (final f in areas) {
        final src = f.readAsStringSync();
        final declared = 'AppCommand('.allMatches(src).length;
        final withRoles = RegExp(r'AppCommand\(\s*name: [^,]+,\s*roles: ')
            .allMatches(src)
            .length;
        expect(withRoles, declared,
            reason: '${f.path}: cada AppCommand lleva `roles:` tras `name:`');
      }
      for (final c in commands.all) {
        expect(c.roles, isNotEmpty, reason: c.name);
      }
    });

    test('a cada papel se le cuentan solo sus órdenes, y solo las encendidas',
        () {
      expect(commands.namesFor(CommandRole.device),
          unorderedEquals(HandoffCommands.names));
      expect(commands.namesFor(CommandRole.guest),
          [HandoffCommands.cancel, HandoffCommands.open]);
      on = false;
      expect(commands.namesFor(CommandRole.device), isEmpty);
    });
  });

  group('despacho', () {
    test('orden desconocida, papel sin permiso, apagada y argumentos malos son '
        'códigos, no excepciones', () async {
      expect((await commands.dispatch(_as(CommandRole.device), 'no.existe')).error,
          CommandError.unknown);
      expect(
          (await commands.dispatch(
                  _as(CommandRole.guest), HandoffCommands.release))
              .error,
          CommandError.forbidden);
      expect(host.releasedTo, isNull);
      for (final args in [
        <String, dynamic>{},
        {'ref': 'http://h/movie/u/p/7.mkv'},
        {'ref': _ref(), 'pos': 'mucho'},
        {'ref': {'ct': 'vod', 'id': 'http://h/7', 'src': _source}},
      ]) {
        expect(
            (await commands.dispatch(
                    _as(CommandRole.device), HandoffCommands.open, args))
                .error,
            CommandError.bad,
            reason: '$args');
      }
      expect(host.opened, isEmpty);
      on = false;
      expect(
          (await commands.dispatch(_as(CommandRole.device),
                  HandoffCommands.open, {'ref': _ref()}))
              .error,
          CommandError.off);
      expect(host.opened, isEmpty);
    });

    test('una orden que revienta contesta «falló»', () async {
      commands.register(AppCommand(
          name: 'prueba.rota',
          roles: CommandRoles.devices,
          run: (_, __) => throw StateError('x')));
      final r = await commands.dispatch(_as(CommandRole.device), 'prueba.rota');
      expect(r.error, CommandError.failed);
      expect(r.toJson(), {'ok': false, 'e': 'failed'});
    });

    test('item.open abre con quién lo pide; sin nombre, «otro aparato»',
        () async {
      final r = await commands.dispatch(_as(CommandRole.device),
          HandoffCommands.open, {'ref': _ref(), 'pos': 1500});
      expect(r.ok, isTrue);
      expect(r.data['code'], HandoffCode.opened);
      expect(host.opened.single.$1.id, '7');
      expect(host.opened.single.$2, 1500);
      expect(host.opened.single.$3, 'Salón');
      await commands.dispatch(_as(CommandRole.web, name: ''),
          HandoffCommands.open, {'ref': _ref()});
      expect(host.opened.last.$3, 'otro aparato');
    });

    test('player.now: nada, o la referencia y la posición; ida y vuelta por el '
        'cable', () async {
      var r = await commands.dispatch(_as(CommandRole.web), HandoffCommands.now);
      expect(r.error, HandoffCode.nothing);
      host.playing = HandoffReply(HandoffCode.playing,
          ref: HandoffRef.fromJson(_ref()), posMs: 42000);
      r = await commands.dispatch(_as(CommandRole.web), HandoffCommands.now);
      final back = HandoffReply.fromResult(
          CommandResult.fromJson(r.toJson()).toJson());
      expect(back.code, HandoffCode.playing);
      expect(back.ref!.id, '7');
      expect(back.posMs, 42000);
    });

    test('player.now dice si ya se ve o aún abre; quien no lo dice (versión '
        'anterior) cuenta como que ya se ve', () async {
      for (final (state, really) in [
        (HandoffReply.opening, false),
        (HandoffReply.nowPlaying, true),
        ('', true),
        ('inventado', true),
      ]) {
        final json = HandoffReply(HandoffCode.playing,
                ref: HandoffRef.fromJson(_ref()), state: state)
            .toJson();
        final back = HandoffReply.fromJson(json);
        expect(back.reallyPlaying, really, reason: state);
        if (state == 'inventado') expect(back.state, '');
      }
      expect(const HandoffReply(HandoffCode.nothing).reallyPlaying, isFalse);
    });

    test('un área se apunta entera y se puede volver a apuntar', () {
      final area = CommandArea(const ['zona.hola'], () => [
            AppCommand(
                name: 'zona.hola',
                roles: CommandRoles.devices,
                run: (_, __) => const CommandResult.ok())
          ]);
      commands..install(area)..install(area);
      expect(commands.namesFor(CommandRole.device), contains('zona.hola'));
    });

    test('un pase al que el dueño quitó un permiso no puede esa orden; las '
        'demás, sí', () async {
      CommandContext only(Set<String> can) => CommandContext(
          role: CommandRole.device, deviceName: 'Cocina', allowed: can);
      expect(
          (await commands.dispatch(
                  only({'bring'}), HandoffCommands.open, {'ref': _ref()}))
              .error,
          CommandError.forbidden);
      expect(host.opened, isEmpty);
      expect((await commands.dispatch(only({'send'}), HandoffCommands.release)).error,
          CommandError.forbidden);
      expect(host.releasedTo, isNull);
      expect(
          (await commands.dispatch(
                  only({'send'}), HandoffCommands.open, {'ref': _ref()}))
              .ok,
          isTrue);
      expect(
          (await commands.dispatch(only({}), HandoffCommands.now)).error,
          CommandError.forbidden);
    });

    test('player.release dice a quién pasa', () async {
      final r = await commands.dispatch(
          _as(CommandRole.device, name: 'Dormitorio'), HandoffCommands.release);
      expect(r.ok, isTrue);
      expect(host.releasedTo, 'Dormitorio');
    });
  });

  group('app cerrada con PIN', () {
    test('nadie de fuera pide nada: todas las órdenes contestan «locked»',
        () async {
      var locked = true;
      commands.locked = () async => locked;
      for (final name in HandoffCommands.names) {
        expect(
            (await commands.dispatch(
                    _as(CommandRole.device), name, {'ref': _ref(), 'id': 'x'}))
                .error,
            CommandError.locked,
            reason: name);
      }
      expect(host.opened, isEmpty);
      expect(host.releasedTo, isNull);
      locked = false;
      expect(
          (await commands.dispatch(_as(CommandRole.device),
                  HandoffCommands.open, {'ref': _ref()}))
              .ok,
          isTrue);
    });

    test('ni recibe avisos', () async {
      var locked = true;
      commands.locked = () async => locked;
      commands.events.define(HubTopic.player, (_) => true);
      final got = <Map<String, dynamic>>[];
      final c = CommandContext(role: CommandRole.device);
      commands.events.subscribe(
          1, c, (ev, d) async => got.add(d), [HubTopic.player]);
      await commands.events.publish(HubTopic.player, (_) => {'pos': 1});
      expect(got, isEmpty);
      locked = false;
      await commands.events.publish(HubTopic.player, (_) => {'pos': 1});
      expect(got, hasLength(1));
    });
  });

  group('avisos: permiso e interruptor de cada tema', () {
    late Set<String> allowed;
    late bool alive;
    CommandContext ctx() => CommandContext(
        role: CommandRole.web,
        allowed: allowed,
        connection: 1,
        send: (_, __) async {},
        refresh: () => alive ? ctx() : null);

    setUp(() {
      allowed = {'bring'};
      alive = true;
      commands
        ..registerAll(eventCommands(commands.events))
        ..events.define(HubTopic.player, (c) => on && c.can('bring'));
    });

    test('sin el permiso del tema no hay suscripción (lo que player.now '
        'niega, el aviso también)', () async {
      allowed = {};
      expect((await commands.dispatch(ctx(), HandoffCommands.now)).error,
          CommandError.forbidden);
      expect(
          (await commands.dispatch(ctx(), EventCommands.subscribe, {
            'topics': [HubTopic.player]
          }))
              .error,
          CommandError.forbidden);
      expect(commands.events.hasSubscribers(HubTopic.player), isFalse);
    });

    test('con el interruptor apagado tampoco; ni un tema que nadie declaró',
        () async {
      on = false;
      expect(
          (await commands.dispatch(ctx(), EventCommands.subscribe, {
            'topics': [HubTopic.player]
          }))
              .error,
          CommandError.forbidden);
      on = true;
      expect(
          (await commands.dispatch(ctx(), EventCommands.subscribe, {
            'topics': [HubTopic.text]
          }))
              .error,
          CommandError.forbidden);
    });

    test('quitar el permiso, apagar u olvidar DESPUÉS de suscribirse corta los '
        'avisos desde el siguiente', () async {
      final got = <Map<String, dynamic>>[];
      commands.events.subscribe(
          1, ctx(), (ev, d) async => got.add(d), [HubTopic.player]);
      var n = 0;
      Future<void> emit() =>
          commands.events.publish(HubTopic.player, (_) => {'pos': ++n});
      await emit();
      expect(got, hasLength(1));
      allowed = {'send'};
      await emit();
      expect(got, hasLength(1), reason: 'permiso retirado');
      allowed = {'bring'};
      on = false;
      await emit();
      expect(got, hasLength(1), reason: 'interruptor apagado');
      on = true;
      await emit();
      expect(got, hasLength(2));
      alive = false;
      await emit();
      expect(got, hasLength(2), reason: 'pase olvidado');
      expect(commands.events.hasSubscribers(HubTopic.player), isFalse);
    });
  });

  group('canario: nada del proveedor sale por una orden ni por un aviso', () {
    const user = 'usuario-canario', pass = 'clave-canario-9';
    const server = 'proveedor-canario.example';
    setUp(() => commands.secrets = () => [user, pass, server]);

    AppCommand leaking(String name, Map<String, dynamic> data) => AppCommand(
        name: name,
        roles: CommandRoles.everyone,
        run: (_, __) => CommandResult.ok(data));

    test('una orden que devolviera una dirección, el usuario, la clave o el '
        'servidor contesta «falló» en vez de enviarlo', () async {
      final cases = {
        'fuga.url': {'url': 'http://$server/movie/$user/$pass/7.mkv'},
        'fuga.usuario': {'a': {'b': ['x', user]}},
        'fuga.clave': {'nota': 'clave=$pass'},
        'fuga.mayus': {'host': 'PROVEEDOR-CANARIO.Example'},
        'fuga.sin_esquema': {'u': '$server:8080/live/$user/$pass/1.ts'},
        'fuga.doble_barra': {'u': '//$server/live/x/1.ts'},
        'fuga.codificada': {'u': 'http%3A%2F%2Fotro.example%2Flive%2F1.ts'},
        'fuga.dos_veces': {'u': '%252Flive%252F$user%252F1.ts'},
        'fuga.ruta': {'p': '/live/$user/$pass/1.ts'},
        'fuga.tmdb_falso': {'art': 'https://image.tmdb.org.malo.example/a.jpg'},
        'fuga.tmdb_http': {'art': 'http://image.tmdb.org/a.jpg'},
        'fuga.tmdb_usuario': {'art': 'https://$user:$pass@image.tmdb.org/a.jpg'},
        'fuga.servidor': {'host': server},
        'fuga.otra': {'u': 'rtsp://camara.example/stream'},
      };
      for (final MapEntry(key: name, value: data) in cases.entries) {
        commands.register(leaking(name, data));
        for (final role in [CommandRole.device, CommandRole.web]) {
          final r = await commands.dispatch(_as(role), name);
          expect(r.error, CommandError.failed, reason: '$name $role');
          expect('${r.toJson()}', isNot(contains('canario')));
        }
      }
    });

    test('una clave con comillas o barras no se cuela por el escapado del JSON',
        () async {
      const rara = r'cl"a\ve/9';
      commands
        ..secrets = (() => [rara])
        ..register(leaking('fuga.rara', {'x': rara}))
        ..register(leaking('fuga.rara_url', {'x': 'host.example/live/u/$rara'}));
      expect((await commands.dispatch(_as(CommandRole.web), 'fuga.rara')).error,
          CommandError.failed);
      expect(
          (await commands.dispatch(_as(CommandRole.web), 'fuga.rara_url')).error,
          CommandError.failed);
    });

    test('un usuario que se llama como una palabra corriente no rompe nada: '
        'un título, un tipo o una clave del mapa no son una fuga', () async {
      commands.secrets = () => ['john', 'live', 'series', 'wick', '2024'];
      commands
        ..register(leaking('bien.titulo', {
          'title': 'John Wick: Chapter 4',
          'ct': 'live',
          'john': 1,
          'year': 2024,
          'st': 'series',
          'plot': 'John vuelve. Y Wick también (2024).',
          'alt': 'John Wick / Extended',
          'otro': 'Fast 7 / 2024',
          'mail': 'Pregunta @ john = wick',
          'tipo': 'a/live',
        }));
      expect((await commands.dispatch(_as(CommandRole.web), 'bien.titulo')).ok,
          isTrue);
      host.playing = HandoffReply(HandoffCode.playing,
          ref: HandoffRef.fromJson({..._ref(), 'ct': 'live', 'title': 'John Wick'}),
          posMs: 5);
      expect(
          (await commands.dispatch(_as(CommandRole.device), HandoffCommands.now))
              .ok,
          isTrue);
      // Pero «john» dentro de una ruta sí lo es, con la barra que sea, como
      // valor de una consulta, o una clave larga usada como CLAVE de un mapa.
      commands.secrets = () => ['john', 'clave-larga-9'];
      final leaky = {
        'fuga.barra_invertida': {'p': r'C:\\series\\john\\7.mkv'},
        'fuga.consulta': {'q': 'ver username=john ahora'},
        'fuga.archivo': {'p': 'john/7.mkv'},
        'fuga.arroba': {'p': 'john@tele.example'},
        'fuga.en_clave': {'clave-larga-9': 1},
        'fuga.clave_ruta': {'live/john/1.ts': 1},
      };
      for (final MapEntry(key: name, value: data) in leaky.entries) {
        commands.register(leaking(name, data));
        expect((await commands.dispatch(_as(CommandRole.web), name)).error,
            CommandError.failed,
            reason: name);
      }
      commands.register(leaking('fuga.en_ruta', {'p': 'movie/john/x/7.mkv'}));
      expect(
          (await commands.dispatch(_as(CommandRole.web), 'fuga.en_ruta')).error,
          CommandError.failed);
    });

    test('lo normal sale: referencias, títulos y carátulas de TMDB', () async {
      commands.register(leaking('bien.dato', {
        'ref': _ref(),
        'title': 'Una película: 2ª parte',
        'art': 'https://image.tmdb.org/t/p/w500/abc.jpg',
      }));
      expect((await commands.dispatch(_as(CommandRole.web), 'bien.dato')).ok,
          isTrue);
    });

    test('las órdenes del relevo no devuelven ninguna dirección', () async {
      host.playing = HandoffReply(HandoffCode.playing,
          ref: HandoffRef.fromJson(_ref()), posMs: 5);
      for (final name in HandoffCommands.names) {
        if (name == HandoffCommands.cancel) continue; // no devuelve datos
        final r = await commands.dispatch(
            _as(CommandRole.device), name, {'ref': _ref()});
        expect(r.ok, isTrue, reason: name);
        expect('${r.toJson()}', isNot(contains('://')));
      }
    });

    test('un aviso con algo del proveedor no se envía', () async {
      commands.events.define(HubTopic.player, (_) => true);
      final got = <Map<String, dynamic>>[];
      commands.events.subscribe(1, _as(CommandRole.device),
          (ev, d) async => got.add(d), [HubTopic.player]);
      await commands.events.publish(
          HubTopic.player, (_) => {'url': 'http://$server/live/$user/$pass/1.ts'});
      expect(got, isEmpty);
      await commands.events.publish(HubTopic.player, (_) => {'pos': 1});
      expect(got, hasLength(1));
    });
  });

  test('item.open: de una en una y pocas por minuto, entre todos', () async {
    final slow = _SlowHost();
    final c = AppCommands()..registerAll(handoffCommands(slow));
    final first = c.dispatch(
        _as(CommandRole.device), HandoffCommands.open, {'ref': _ref()});
    await Future<void>.delayed(Duration.zero);
    expect(
        (await c.dispatch(
                _as(CommandRole.web), HandoffCommands.open, {'ref': _ref()}))
            .error,
        HandoffCode.busy);
    slow.go.complete();
    expect((await first).ok, isTrue);
    var rate = 0;
    for (var i = 0; i < 12; i++) {
      final r = await c.dispatch(
          _as(CommandRole.device), HandoffCommands.open, {'ref': _ref()});
      if (r.error == CommandError.rate) rate++;
    }
    expect(rate, 12 - (HandoffCommands.maxOpensPerMinute - 1));
  });
}

void promptTests() {
  group('preguntas que solo se contestan delante de la TV', () {
    setUp(TvOnlyPrompts.reset);
    tearDown(TvOnlyPrompts.reset);

    test('mientras hay una, las órdenes que manejan la pantalla contestan '
        '«busy»; las demás siguen', () async {
      var keys = 0;
      final c = AppCommands()
        ..register(AppCommand(
            name: 'nav.key',
            roles: CommandRoles.members,
            yieldsToPrompts: true,
            run: (_, __) {
              keys++;
              return const CommandResult.ok();
            }))
        ..register(AppCommand(
            name: 'player.now',
            roles: CommandRoles.members,
            run: (_, __) => const CommandResult.ok()));
      final who = CommandContext(role: CommandRole.device);
      expect((await c.dispatch(who, 'nav.key')).ok, isTrue);
      final prompt = TvOnlyPrompts.enter('codigo');
      expect((await c.dispatch(who, 'nav.key')).error, CommandError.busy);
      expect((await c.dispatch(who, 'player.now')).ok, isTrue);
      expect(keys, 1);
      TvOnlyPrompts.leave(prompt);
      expect((await c.dispatch(who, 'nav.key')).ok, isTrue);
      // Una comprobación que revienta cuenta como «hay pregunta».
      TvOnlyPrompts.checks.add(() => throw StateError('x'));
      expect((await c.dispatch(who, 'nav.key')).error, CommandError.busy);
    });
  });
}

class _SlowHost extends _Host {
  final go = Completer<void>();
  @override
  Future<String> open(HandoffRef ref,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = ''}) async {
    await go.future;
    return HandoffCode.opened;
  }
}
