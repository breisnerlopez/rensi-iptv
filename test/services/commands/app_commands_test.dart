// El registro de órdenes: quién puede qué, y que nada falle en silencio ni
// lance hacia la puerta por la que llegó.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_commands.dart';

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
      expect(commands.namesFor(CommandRole.device), HandoffCommands.names);
      expect(commands.namesFor(CommandRole.guest), [HandoffCommands.open]);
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
}
