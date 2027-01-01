import 'dart:async';
// Las órdenes del compañero, una a una, contra una TV de mentira: quién puede
// usarlas, qué contestan y qué NO sale nunca.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';

import 'companion_fakes.dart';

const _device = CommandContext(
    role: CommandRole.device, face: CommandFace.app, deviceName: 'Pixel');
const _web = CommandContext(role: CommandRole.web, face: CommandFace.web);
const _guest = CommandContext(role: CommandRole.guest, face: CommandFace.web);
const _assistant =
    CommandContext(role: CommandRole.assistant, face: CommandFace.mcp);

void main() {
  late FakeTv tv;
  late AppCommands registry;

  setUp(() {
    tv = FakeTv();
    registry = AppCommands()..registerAll(tv.commands);
  });
  tearDown(() {
    RemoteTextTargets.reset();
    TvOnlyPrompts.reset();
    TvOnlyScreens.reset();
  });

  Future<CommandResult> call(String name,
          [Map<String, dynamic> args = const {},
          CommandContext context = _device]) =>
      registry.dispatch(context, name, args);

  group('registro', () {
    test('están todas, con nombre único, y ninguna sin dueño', () {
      expect(registry.all.map((c) => c.name).toSet(),
          CompanionCommands.names.toSet());
      expect(CompanionCommands.names.toSet().length,
          CompanionCommands.names.length);
      for (final c in registry.all) {
        expect(c.roles, isNotEmpty, reason: c.name);
        // El aparato emparejado (la app del móvil) puede con todas.
        expect(c.roles, contains(CommandRole.device), reason: c.name);
      }
    });

    test('no pisan las del relevo', () {
      expect(CompanionCommands.names,
          isNot(anyOf(contains('item.open'), contains('player.now'),
              contains('player.release'))));
    });

    test('una visita escribe, busca y pausa; no ve historial ni mueve la app',
        () {
      final guest = registry.namesFor(CommandRole.guest);
      expect(
          guest,
          containsAll([
            TextCommands.state, TextCommands.set, TextCommands.submit, //
            TextCommands.offer,
            SearchCommands.query, SearchCommands.episodes,
            SearchCommands.watch,
            PlaybackCommands.state, PlaybackCommands.toggle,
            PlaybackCommands.seek, PlaybackCommands.next,
          ]));
      for (final forbidden in [
        NavCommands.key,
        SearchCommands.detail,
        LibraryCommands.continueWatching,
        LibraryCommands.later,
        LibraryCommands.save,
        LibraryCommands.saved,
        PlaybackCommands.stop,
        PlaybackCommands.tracks,
        PlaybackCommands.audio,
        PlaybackCommands.subtitle,
        PlaybackCommands.speed,
      ]) {
        expect(guest, isNot(contains(forbidden)), reason: forbidden);
      }
    });

    test('a una visita se le contesta forbidden, no se ejecuta', () async {
      final r = await call(LibraryCommands.continueWatching, {}, _guest);
      expect(r.error, CommandError.forbidden);
      expect((await call(NavCommands.key, {'key': 'ok'}, _guest)).error,
          CommandError.forbidden);
      expect(tv.nav.pressed, isEmpty);
    });

    test('un pase al que solo se dejó enviar o traer no maneja nada',
        () async {
      for (final c in registry.all) {
        expect(c.permission, companionPermission, reason: c.name);
      }
      const limited = CommandContext(
          role: CommandRole.device,
          face: CommandFace.app,
          deviceName: 'Pixel',
          allowed: {'send', 'bring'});
      for (final name in CompanionCommands.names) {
        expect((await call(name, const {}, limited)).error,
            CommandError.forbidden,
            reason: name);
      }
      const full = CommandContext(
          role: CommandRole.device,
          face: CommandFace.app,
          allowed: {'control'});
      expect((await call(TextCommands.state, const {}, full)).ok, isTrue);
      expect((await call(NavCommands.key, {'key': 'ok'}, full)).ok, isTrue);
      expect(tv.nav.pressed, ['ok']);
    });

    test('la página y el asistente pueden con todo lo que no es de visita',
        () {
      expect(registry.namesFor(CommandRole.web).toSet(),
          CompanionCommands.names.toSet());
      expect(registry.namesFor(CommandRole.assistant).toSet(),
          CompanionCommands.names.toSet());
    });
  });

  group('interruptor y bloqueo', () {
    test('apagado en Ajustes: off, y no se anuncian', () async {
      tv.switchOn = false;
      for (final name in CompanionCommands.names) {
        expect((await call(name)).error, CommandError.off, reason: name);
      }
      expect(registry.namesFor(CommandRole.device), isEmpty);
    });

    test('con la app cerrada con PIN todas contestan locked y nada cambia',
        () async {
      tv.locked = true;
      tv.player.on = true;
      final args = <String, Map<String, dynamic>>{
        TextCommands.set: {'value': 'x'},
        TextCommands.offer: {'value': 'x'},
        NavCommands.key: {'key': 'ok'},
        SearchCommands.query: {'q': 'dune', 'type': 'vod'},
        SearchCommands.episodes: {
          'show': {'sid': '77', 'src': source}
        },
        SearchCommands.detail: {'ref': movieRef().toJson()},
        SearchCommands.watch: {'ref': movieRef().toJson()},
        LibraryCommands.save: {'ref': movieRef().toJson(), 'on': true},
        LibraryCommands.saved: {'ref': movieRef().toJson()},
        PlaybackCommands.seek: {'pos': 1},
        PlaybackCommands.audio: {'id': '2'},
        PlaybackCommands.subtitle: {'id': '3'},
        PlaybackCommands.speed: {'x': 150},
      };
      for (final name in CompanionCommands.names) {
        final r = await call(name, args[name] ?? const {});
        expect(r.error, CommandError.locked, reason: name);
      }
      expect(tv.field!.value, '');
      expect(tv.nav.pressed, isEmpty);
      expect(tv.catalog.queries, isEmpty);
      expect(tv.catalog.saved, isEmpty);
      expect(tv.player.log, isEmpty);
      expect(tv.player.audio, '1');
      expect(tv.catalog.watched, isEmpty);
      expect(tv.player.stopped, 0);
    });
  });

  group('texto', () {
    test('sin campo con foco', () async {
      tv.field = null;
      expect((await call(TextCommands.state)).data, {'field': false});
      expect((await call(TextCommands.set, {'value': 'a'})).error,
          CompanionCode.noField);
      expect((await call(TextCommands.submit)).error, CompanionCode.noField);
    });

    test('cuenta el campo y lo que tiene', () async {
      tv.field = FakeField(value: 'du', maxLength: 40);
      expect((await call(TextCommands.state)).data, {
        'field': true,
        'label': 'Buscar',
        'kind': 'search',
        'value': 'du',
        'max': 40,
        'submit': true,
      });
    });

    test('sustituye el texto entero y dice quién escribe', () async {
      final r = await call(TextCommands.set, {'value': 'dune'});
      expect(r.data, {'len': 4}, reason: 'lo escrito no vuelve');
      await call(TextCommands.set, {'value': 'dun'});
      expect(tv.field!.value, 'dun');
      expect(tv.field!.writers, ['Pixel', 'Pixel']);
    });

    test('repetir la misma orden no descuadra lo escrito', () async {
      for (var i = 0; i < 3; i++) {
        await call(TextCommands.set, {'value': 'dune'});
      }
      expect(tv.field!.value, 'dune');
    });

    test('quita saltos y caracteres de control, y respeta el máximo',
        () async {
      tv.field = FakeField(maxLength: 6);
      await call(TextCommands.set, {'value': 'a\nb\tc\u0000defgh'});
      expect(tv.field!.value, 'a b c ');
    });

    test('no parte un emoji por la mitad', () async {
      tv.field = FakeField(maxLength: 2);
      await call(TextCommands.set, {'value': 'a😀'});
      expect(tv.field!.value, 'a');
    });

    test('argumento que no es texto, o demasiado largo: bad', () async {
      expect((await call(TextCommands.set, {'value': 7})).error,
          CommandError.bad);
      expect((await call(TextCommands.set, {})).error, CommandError.bad);
      expect((await call(TextCommands.set, {'value': 'x' * 5000})).error,
          CommandError.bad);
      expect(tv.field!.value, '');
    });

    test('intro', () async {
      expect((await call(TextCommands.submit)).ok, isTrue);
      expect(tv.field!.submitted, 1);
      tv.field = FakeField(canSubmit: false);
      expect((await call(TextCommands.submit)).error, CompanionCode.noField);
    });

    test('una clave: no se devuelve nunca, ni al escribirla', () async {
      tv.field = FakeField(
          value: providerPass, label: 'Clave', secret: true, kind: RemoteTextKind.text);
      final state = await call(TextCommands.state);
      expect(state.data['secret'], isTrue);
      expect(state.data.containsKey('value'), isFalse);
      final set = await call(TextCommands.set, {'value': 'otra-clave'});
      expect(set.ok, isTrue);
      expect(set.data, {'len': 10});
      expect(tv.field!.value, 'otra-clave');
    });

    test('una clave solo se escribe por el canal cifrado', () async {
      tv.field = FakeField(secret: true);
      for (final c in [_web, _guest, _assistant]) {
        expect((await call(TextCommands.set, {'value': 'x'}, c)).error,
            CompanionCode.secret);
        expect((await call(TextCommands.submit, {}, c)).error,
            CompanionCode.secret);
      }
      expect(tv.field!.value, '');
      expect(tv.field!.submitted, 0);
    });

    group('a quién se le cuenta lo que hay escrito', () {
      const roles = {
        'device': _device,
        'web': _web,
        'guest': _guest,
        'assistant': _assistant,
      };

      test('lo que se busca lo ven todos', () async {
        tv.field = FakeField(value: 'dune', kind: RemoteTextKind.search);
        for (final e in roles.entries) {
          expect((await call(TextCommands.state, {}, e.value)).data['value'],
              'dune',
              reason: e.key);
        }
      });

      test('un campo corriente, solo un aparato emparejado', () async {
        tv.field = FakeField(
            value: 'Casa', label: 'Nombre', kind: RemoteTextKind.text);
        expect((await call(TextCommands.state)).data['value'], 'Casa');
        for (final c in [_web, _guest, _assistant]) {
          final data = (await call(TextCommands.state, {}, c)).data;
          expect(data.containsKey('value'), isFalse);
          expect(data['echo'], isFalse);
          expect(jsonEncode(data).contains('Casa'), isFalse);
        }
      });

      test('un campo sin eco (usuario, servidor o dirección de una lista): '
          'nadie, ni al escribirlo', () async {
        for (final kind in RemoteTextKind.values) {
          tv.field = FakeField(
              value: providerUser, label: 'Usuario', kind: kind, echo: false);
          for (final e in roles.entries) {
            final state = await call(TextCommands.state, {}, e.value);
            expect(jsonEncode(state.toJson()).contains(providerUser), isFalse,
                reason: '${kind.name} · ${e.key}');
            expect(state.data['echo'], isFalse);
            expect(state.data.containsKey('secret'), isFalse);
          }
        }
        final set = await call(TextCommands.set, {'value': 'otro-usuario'});
        expect(set.data, {'len': 12});
        expect(tv.field!.value, 'otro-usuario');
      });

      test('escribir contesta igual sea lo que sea lo escrito', () async {
        tv.field = FakeField(label: 'Nombre', kind: RemoteTextKind.text);
        final a = await call(TextCommands.set, {'value': providerPass}, _web);
        final b = await call(
            TextCommands.set, {'value': 'x' * providerPass.length}, _web);
        expect(jsonEncode(a.toJson()), jsonEncode(b.toJson()));
      });
    });

    group('lo que la TV pregunta al que está delante', () {
      test('mientras hay una pregunta nadie de fuera pulsa ni escribe',
          () async {
        final asking = TvOnlyPrompts.enter('prueba');
        for (final key in NavCommands.keys) {
          expect((await call(NavCommands.key, {'key': key})).error,
              HandoffCode.busy,
              reason: key);
        }
        expect((await call(TextCommands.set, {'value': 'x'})).error,
            HandoffCode.busy);
        expect((await call(TextCommands.submit)).error, HandoffCode.busy);
        RemoteTextTargets.confirmOffer = (_) async => true;
        expect((await call(TextCommands.offer, {'value': 'x'})).error,
            HandoffCode.busy);
        expect(tv.nav.pressed, isEmpty);
        expect(tv.field!.value, '');
        expect(tv.field!.submitted, 0);
        // Leer sí se puede: no contesta nada.
        expect((await call(TextCommands.state)).ok, isTrue);
        TvOnlyPrompts.leave(asking);
        expect((await call(NavCommands.key, {'key': 'ok'})).ok, isTrue);
      });

      test('pantalla solo de la TV: ninguna tecla salvo «atrás», ni texto',
          () async {
        final screen = TvOnlyScreens.enter('conectar-movil');
        for (final key in NavCommands.keys.difference({NavCommands.back})) {
          expect((await call(NavCommands.key, {'key': key})).error,
              HandoffCode.busy,
              reason: key);
        }
        expect((await call(TextCommands.set, {'value': 'x'})).error,
            HandoffCode.busy);
        expect((await call(TextCommands.submit)).error, HandoffCode.busy);
        RemoteTextTargets.confirmOffer = (_) async => true;
        expect((await call(TextCommands.offer, {'value': 'x'})).error,
            HandoffCode.busy);
        expect(
            (await call(SearchCommands.detail, {'ref': movieRef().toJson()}))
                .error,
            HandoffCode.busy);
        expect(tv.nav.pressed, isEmpty);
        expect(tv.field!.value, '');
        // Salir sí: «atrás» ni concede ni destruye.
        expect((await call(NavCommands.key, {'key': 'back'})).ok, isTrue);
        expect(tv.nav.pressed, [NavCommands.back]);
        // Con una pregunta encima de esa pantalla, ni «atrás».
        final asking = TvOnlyPrompts.enter('¿olvidar?');
        expect((await call(NavCommands.key, {'key': 'back'})).error,
            HandoffCode.busy);
        TvOnlyPrompts.leave(asking);
        TvOnlyScreens.leave(screen);
        expect((await call(NavCommands.key, {'key': 'ok'})).ok, isTrue);
      });

      test('una fila que no se pulsa desde fuera: OK no, cruceta y atrás sí',
          () async {
        final row = TvOnlyScreens.enter('ficha:descargar', action: true);
        for (final key in [NavCommands.ok, NavCommands.menu]) {
          expect((await call(NavCommands.key, {'key': key})).error,
              HandoffCode.busy,
              reason: key);
        }
        expect(tv.nav.pressed, isEmpty);
        for (final key in [...NavCommands.moves, NavCommands.back]) {
          expect((await call(NavCommands.key, {'key': key})).ok, isTrue,
              reason: key);
        }
        // Dentro de una pantalla solo de la TV, la fila no abre la cruceta.
        final screen = TvOnlyScreens.enter('copia');
        expect((await call(NavCommands.key, {'key': 'down'})).error,
            HandoffCode.busy);
        TvOnlyScreens.leave(screen);
        TvOnlyScreens.leave(row);
      });

      test('formulario de lista: se escribe en el campo enfocado, pero ni '
          'moverse ni enviarlo', () async {
        final form = TvOnlyScreens.enter('listas:alta', allowsText: true);
        expect((await call(TextCommands.set, {'value': 'mi lista'})).ok, isTrue);
        expect(tv.field!.value, 'mi lista');
        expect((await call(TextCommands.submit)).error, HandoffCode.busy);
        expect(tv.field!.submitted, 0);
        for (final key in NavCommands.keys.difference({NavCommands.back})) {
          expect((await call(NavCommands.key, {'key': key})).error,
              HandoffCode.busy,
              reason: key);
        }
        // Otra pantalla solo de la TV encima (sin texto) manda.
        final other = TvOnlyScreens.enter('parental');
        expect((await call(TextCommands.set, {'value': 'x'})).error,
            HandoffCode.busy);
        TvOnlyScreens.leave(other);
        // Y una comprobación de la app (un diálogo) también.
        TvOnlyPrompts.checks.add(() => true);
        expect((await call(TextCommands.set, {'value': 'x'})).error,
            HandoffCode.busy);
        TvOnlyScreens.leave(form);
      });

      test('una comprobación de la app vale igual, y si falla se niega',
          () async {
        var dialog = true;
        TvOnlyPrompts.checks.add(() => dialog);
        expect((await call(NavCommands.key, {'key': 'ok'})).error,
            HandoffCode.busy);
        dialog = false;
        expect((await call(NavCommands.key, {'key': 'ok'})).ok, isTrue);
        TvOnlyPrompts.checks.add(() => throw StateError('sin navegador'));
        expect((await call(NavCommands.key, {'key': 'ok'})).error,
            HandoffCode.busy);
      });

      test('la pregunta de «pegar» no se contesta con OK desde el móvil',
          () async {
        final answer = Completer<bool>();
        RemoteTextTargets.confirmOffer = (_) => answer.future;
        final offer = call(TextCommands.offer, {'value': 'clave'}, _web);
        await Future<void>.delayed(Duration.zero);
        expect(TvOnlyPrompts.active, isTrue);
        expect((await call(NavCommands.key, {'key': 'ok'})).error,
            HandoffCode.busy);
        expect(tv.nav.pressed, isEmpty);
        answer.complete(false);
        expect((await offer).error, HandoffCode.rejected);
        expect(TvOnlyPrompts.active, isFalse);
      });

      test('«Atrás» en la primera pantalla no saca de la app', () async {
        tv.nav.atRoot = true;
        expect((await call(NavCommands.key, {'key': 'back'})).error,
            CompanionCode.atRoot);
        expect(tv.nav.pressed, isEmpty);
        expect((await call(NavCommands.key, {'key': 'up'})).ok, isTrue);
      });
    });

    group('el paso al proveedor (ProviderGate)', () {
      late int asked;
      late DateTime clock;
      late Completer<bool>? hold;
      ProviderGate gate({int perMinute = 6, int perSession = 2}) =>
          ProviderGate((key) {
            asked++;
            return hold?.future ?? Future.value(key != 'falla');
          },
              perMinute: perMinute,
              perSessionPerMinute: perSession,
              now: () => clock);
      setUp(() {
        asked = 0;
        hold = null;
        clock = DateTime(2026);
      });

      test('30 peticiones de la misma serie: una consulta', () async {
        final g = gate();
        for (var i = 0; i < 30; i++) {
          expect(await g.tryAsk('serie', session: 'visita'), GateAnswer.yes);
        }
        expect(asked, 1);
        expect(g.fetched, 1);
      });

      test('10 a la vez: una consulta, y todas esperan esa', () async {
        hold = Completer<bool>();
        final g = gate();
        final all = [
          for (var i = 0; i < 10; i++) g.tryAsk('serie', session: 's$i')
        ];
        expect(asked, 1);
        hold!.complete(true);
        expect(await Future.wait(all), everyElement(GateAnswer.yes));
      });

      test('«no hay» y el fallo también se recuerdan 10 minutos', () async {
        final g = gate();
        expect(await g.tryAsk('falla', session: 'a'), GateAnswer.no);
        expect(await g.tryAsk('falla', session: 'b'), GateAnswer.no);
        expect(asked, 1);
        clock = clock.add(const Duration(minutes: 9, seconds: 59));
        expect(await g.tryAsk('falla', session: 'c'), GateAnswer.no);
        expect(asked, 1);
        clock = clock.add(const Duration(seconds: 2));
        await g.tryAsk('falla', session: 'c');
        expect(asked, 2);
      });

      test('si la consulta revienta, cuenta como «no» y no se repite',
          () async {
        final g = ProviderGate((_) async {
          asked++;
          throw StateError('sin red');
        }, now: () => clock);
        expect(await g.tryAsk('serie', session: 'a'), GateAnswer.no);
        expect(await g.tryAsk('serie', session: 'a'), GateAnswer.no);
        expect(asked, 1);
      });

      test('tope por quien pregunta: ids inventados no pasan de 2 por minuto',
          () async {
        final g = gate();
        final got = [
          for (var i = 0; i < 20; i++)
            await g.tryAsk('inventada-$i', session: 'visita')
        ];
        expect(asked, 2);
        expect(got.where((r) => r == GateAnswer.yes), hasLength(2));
        expect(got.where((r) => r == GateAnswer.limited), hasLength(18),
            reason: 'pasado el tope se dice, no se confunde con «no hay»');
        // Otro sí puede, hasta el tope de todos.
        expect(await g.tryAsk('otra', session: 'movil'), GateAnswer.yes);
        clock = clock.add(const Duration(seconds: 61));
        expect(await g.tryAsk('inventada-19', session: 'visita'), GateAnswer.yes);
        expect(asked, 4);
      });

      test('tope entre todos: 6 por minuto aunque pregunten muchos',
          () async {
        final g = gate();
        for (var i = 0; i < 40; i++) {
          await g.tryAsk('serie-$i', session: 'aparato-$i');
        }
        expect(asked, 6);
      });
    });

    test('con el tope alcanzado, los episodios contestan `rate`, no «ninguno»',
        () async {
      tv.catalog.limited = true;
      final r = await call(SearchCommands.episodes, {
        'show': {'sid': '77', 'src': source}
      });
      expect(r.error, CommandError.rate);
      tv.catalog.limited = false;
      expect(
          (await call(SearchCommands.episodes, {
            'show': {'sid': '77', 'src': source}
          }))
              .ok,
          isTrue);
    });

    test('abrir una ficha tampoco tapa una pregunta de la TV', () async {
      final asking = TvOnlyPrompts.enter('prueba');
      expect(
          (await call(SearchCommands.detail, {'ref': movieRef().toJson()}))
              .error,
          HandoffCode.busy);
      expect(tv.catalog.detailsOpened, isEmpty);
      TvOnlyPrompts.leave(asking);
      expect(
          (await call(SearchCommands.detail, {'ref': movieRef().toJson()})).ok,
          isTrue);
    });

    test('un campo apuntado nace sin eco: hay que declararlo inofensivo', () {
      final t = RemoteTextTarget(read: () => 'x', write: (v, {required from}) {});
      expect(t.echo, isFalse);
      for (final role in CommandRole.values) {
        expect(textStateOf(t, role).containsKey('value'), isFalse);
      }
    });

    group('pegar con OK en la TV (text.offer)', () {
      late List<RemoteTextOffer> asked;
      setUp(() {
        asked = [];
        tv.field = FakeField(label: 'Clave del asistente', secret: true);
      });

      void answer(Future<bool> Function() reply) =>
          RemoteTextTargets.confirmOffer = (offer) {
            asked.add(offer);
            return reply();
          };

      test('la página propone una clave y en la TV se acepta: se pega y no '
          'vuelve', () async {
        answer(() async => true);
        final r = await call(
            TextCommands.offer,
            {'value': 'sk-clave-nueva'},
            const CommandContext(
                role: CommandRole.web,
                face: CommandFace.web,
                deviceName: 'Portátil'));
        expect(r.ok, isTrue);
        expect(r.data, {'code': TextCommands.accepted});
        expect(tv.field!.value, 'sk-clave-nueva');
        expect(tv.field!.writers, ['Portátil']);
        // La pregunta dice quién y dónde; de una clave, ni una letra.
        expect(asked.single.from, 'Portátil');
        expect(asked.single.label, 'Clave del asistente');
        expect(asked.single.secret, isTrue);
        expect(asked.single.length, 14);
        expect(asked.single.preview, '');
        expect(tv.field!.submitted, 0, reason: 'pegar no es aceptar el campo');
      });

      test('en un campo corriente la pregunta enseña lo que se pegaría',
          () async {
        tv.field = FakeField(label: 'Dirección de la lista');
        answer(() async => true);
        final r =
            await call(TextCommands.offer, {'value': 'hola\nmundo'}, _web);
        expect(asked.single.preview, 'hola mundo');
        expect(r.data, {'code': TextCommands.accepted},
            reason: 'tampoco de un campo corriente vuelve lo pegado');
        expect(tv.field!.value, 'hola mundo');
      });

      test('se rechaza con el mando: no se escribe nada', () async {
        answer(() async => false);
        final r = await call(TextCommands.offer, {'value': 'x'}, _web);
        expect(r.error, HandoffCode.rejected);
        expect(tv.field!.value, '');
      });

      test('nadie contesta: vence, se retira la pregunta y no se escribe',
          () async {
        RemoteTextTargets.offerTimeout = const Duration(milliseconds: 50);
        var withdrawn = 0;
        final sub =
            RemoteTextTargets.offerWithdrawn.listen((_) => withdrawn++);
        final never = Completer<bool>();
        answer(() => never.future);
        final r = await call(TextCommands.offer, {'value': 'x'}, _web);
        expect(r.error, HandoffCode.timeout);
        expect(tv.field!.value, '');
        await Future<void>.delayed(Duration.zero);
        expect(withdrawn, 1);
        // Un OK tardío ya no pega nada.
        never.complete(true);
        await Future<void>.delayed(Duration.zero);
        expect(tv.field!.value, '');
        await sub.cancel();
      });

      test('el foco cambió mientras se preguntaba: no se pega en otro campo',
          () async {
        final other = FakeField(label: 'Buscar');
        answer(() async {
          tv.field = other;
          return true;
        });
        final r = await call(TextCommands.offer, {'value': 'sk-x'}, _web);
        expect(r.error, CompanionCode.noField);
        expect(other.value, '');
      });

      test('una pregunta a la vez', () async {
        final first = Completer<bool>();
        answer(() => first.future);
        final pending = call(TextCommands.offer, {'value': 'a'}, _web);
        await Future<void>.delayed(Duration.zero);
        expect((await call(TextCommands.offer, {'value': 'b'}, _guest)).error,
            HandoffCode.busy);
        first.complete(true);
        expect((await pending).ok, isTrue);
        expect(tv.field!.value, 'a');
        // Y después vuelve a poderse.
        answer(() async => true);
        expect((await call(TextCommands.offer, {'value': 'c'}, _web)).ok,
            isTrue);
      });

      test('sin campo, vacío, o una TV que no sabe preguntar', () async {
        expect((await call(TextCommands.offer, {'value': 'x'}, _web)).error,
            HandoffCode.unsupported);
        answer(() async => true);
        expect((await call(TextCommands.offer, {'value': '  '}, _web)).error,
            CommandError.bad);
        expect((await call(TextCommands.offer, {}, _web)).error,
            CommandError.bad);
        tv.field = null;
        expect((await call(TextCommands.offer, {'value': 'x'}, _web)).error,
            CompanionCode.noField);
        expect(asked, isEmpty);
      });

      test('si la pregunta falla, cuenta como rechazada', () async {
        answer(() async => throw StateError('sin pantalla'));
        expect((await call(TextCommands.offer, {'value': 'x'}, _web)).error,
            HandoffCode.rejected);
        expect(tv.field!.value, '');
      });

      test('con la función apagada o la TV bloqueada ni se pregunta',
          () async {
        answer(() async => true);
        tv.switchOn = false;
        expect((await call(TextCommands.offer, {'value': 'x'}, _web)).error,
            CommandError.off);
        tv.switchOn = true;
        tv.locked = true;
        expect((await call(TextCommands.offer, {'value': 'x'}, _web)).error,
            CommandError.locked);
        expect(asked, isEmpty);
      });
    });

    test('un rótulo que parece una dirección no viaja', () async {
      tv.field = FakeField(label: '$providerUrl/get.php?username=$providerUser');
      expect((await call(TextCommands.state)).data.containsKey('label'),
          isFalse);
    });

    test('RemoteTextTargets: manda el último apuntado y avisa', () async {
      RemoteTextTargets.reset();
      addTearDown(RemoteTextTargets.reset);
      final changes = <void>[];
      final sub = RemoteTextTargets.changes.listen(changes.add);
      expect(RemoteTextTargets.current, isNull);
      final focused = FakeField(label: 'Foco');
      RemoteTextTargets.fallback = () => focused.target;
      expect(RemoteTextTargets.current!.label, 'Foco');
      final a = RemoteTextTargets.push(FakeField(label: 'A').target);
      final b = RemoteTextTargets.push(FakeField(label: 'B').target);
      expect(RemoteTextTargets.current!.label, 'B');
      RemoteTextTargets.remove(b);
      expect(RemoteTextTargets.current!.label, 'A');
      RemoteTextTargets.remove(b); // ya no está: sin efecto
      RemoteTextTargets.remove(a);
      expect(RemoteTextTargets.current!.label, 'Foco');
      await Future<void>.delayed(Duration.zero);
      expect(changes.length, 4);
      await sub.cancel();
    });
  });

  group('teclas', () {
    test('cruceta, OK, Atrás y Menú', () async {
      for (final k in NavCommands.keys) {
        expect((await call(NavCommands.key, {'key': k})).ok, isTrue, reason: k);
      }
      expect(tv.nav.pressed.toSet(), NavCommands.keys);
    });

    test('una tecla que no existe: bad', () async {
      expect((await call(NavCommands.key, {'key': 'power'})).error,
          CommandError.bad);
      expect((await call(NavCommands.key, {})).error, CommandError.bad);
      expect(tv.nav.pressed, isEmpty);
    });

    test('Atrás no saca del vídeo: in_player y no se pulsa', () async {
      tv.nav.playerInFront = true;
      expect((await call(NavCommands.key, {'key': 'back'})).error,
          CompanionCode.inPlayer);
      expect(tv.nav.pressed, isEmpty);
      // Lo demás sí: la cruceta mueve los controles del reproductor.
      expect((await call(NavCommands.key, {'key': 'ok'})).ok, isTrue);
    });

    test('si la app no pudo aplicarla, lo dice', () async {
      tv.nav.works = false;
      expect((await call(NavCommands.key, {'key': 'up'})).error,
          CommandError.failed);
    });
  });

  group('buscar', () {
    test('resultados con referencia para «Ver en la TV»', () async {
      final r = await call(SearchCommands.query, {'q': 'dune', 'type': 'vod'});
      final items = (r.data['items'] as List).cast<Map<String, dynamic>>();
      expect(items.map((i) => i['title']), ['Dune', 'Dune: Parte Dos']);
      expect(HandoffRef.fromJson(items.first['ref'] as Map<String, dynamic>)!.id,
          '4711');
      expect(items.first['kind'], 'vod');
    });

    test('la carátula solo viaja si es de un catálogo público', () async {
      final r = await call(SearchCommands.query, {'q': 'dune', 'type': 'vod'});
      final items = (r.data['items'] as List).cast<Map<String, dynamic>>();
      expect(items[0].containsKey('img'), isFalse);
      expect(items[1]['img'], publicImage);
    });

    test('sin resultados no es un error', () async {
      final r = await call(SearchCommands.query, {'q': 'zzz', 'type': 'vod'});
      expect(r.ok, isTrue);
      expect(r.data['items'], isEmpty);
    });

    test('texto vacío: nada, sin molestar al catálogo', () async {
      final r = await call(SearchCommands.query, {'q': '   ', 'type': 'vod'});
      expect(r.data['items'], isEmpty);
      expect(tv.catalog.queries, isEmpty);
    });

    test('página y límite acotados', () async {
      await call(SearchCommands.query,
          {'q': 'a', 'type': 'vod', 'limit': 9999, 'offset': -5});
      expect(tv.catalog.queries.single, ('a', 'vod', 0, SearchCommands.maxLimit));
      final r = await call(
          SearchCommands.query, {'q': '*', 'type': 'vod', 'limit': 1});
      expect(r.data['more'], isTrue);
    });

    test('tipo desconocido o texto enorme: bad', () async {
      expect((await call(SearchCommands.query, {'q': 'a', 'type': 'x'})).error,
          CommandError.bad);
      expect(
          (await call(SearchCommands.query, {'q': 'a' * 200, 'type': 'vod'}))
              .error,
          CommandError.bad);
    });

    test('la TV sin lista: no_source', () async {
      tv.catalog.hasSource = false;
      expect(
          (await call(SearchCommands.query, {'q': 'a', 'type': 'vod'})).error,
          CompanionCode.noSource);
    });

    test('una serie lleva su clave, y con ella se piden los episodios',
        () async {
      final r = await call(
          SearchCommands.query, {'q': 'sever', 'type': 'show'});
      final show = (r.data['items'] as List).single as Map<String, dynamic>;
      expect(show['kind'], 'show');
      expect(show['show'], {'sid': '77', 'src': source});
      final eps = await call(SearchCommands.episodes, {'show': show['show']});
      final items = (eps.data['items'] as List).cast<Map<String, dynamic>>();
      expect(items.length, 3);
      expect(items.first['st'], 'Severance');
      expect((items.first['ref'] as Map)['e'], 1);
    });

    test('episodios de una serie que no está, o clave mal formada', () async {
      expect(
          (await call(SearchCommands.episodes, {
            'show': {'sid': '1', 'src': source}
          }))
              .error,
          CompanionCode.notFound);
      expect(
          (await call(SearchCommands.episodes, {
            'show': {'sid': '../x', 'src': source}
          }))
              .error,
          CommandError.bad);
      expect((await call(SearchCommands.episodes, {})).error, CommandError.bad);
    });

    test('«Ver en la TV»: abre por referencia, en su posición, y dice quién',
        () async {
      final r = await call(
          SearchCommands.watch, {'ref': movieRef().toJson(), 'pos': 90000});
      expect(r.data, {'code': 'opened'});
      final got = tv.catalog.watched.single;
      expect(got.ref.id, '4711');
      expect(got.posMs, 90000);
      expect(got.from, 'Pixel');
      expect((await call(PlaybackCommands.state)).data['title'], 'Dune');
    });

    test('«Ver en la TV»: protegido, no está, otra lista, mal formado',
        () async {
      tv.catalog.watchCode = CompanionCode.parental;
      expect(
          (await call(SearchCommands.watch, {'ref': movieRef().toJson()}))
              .error,
          CompanionCode.parental);
      tv.catalog.watchCode = SearchCommands.opened;
      expect(
          (await call(SearchCommands.watch, {'ref': movieRef('0').toJson()}))
              .error,
          CompanionCode.notFound);
      final other = HandoffRef(
          contentType: 'vod', id: '4711', source: '0' * 32);
      expect((await call(SearchCommands.watch, {'ref': other.toJson()})).error,
          CompanionCode.noSource);
      expect((await call(SearchCommands.watch, {})).error, CommandError.bad);
      expect(
          (await call(SearchCommands.watch, {
            'ref': {'ct': 'vod', 'id': 'a b', 'src': source}
          }))
              .error,
          CommandError.bad);
      expect(tv.catalog.watched, isEmpty);
    });

    test('dos «Ver en la TV» a la vez: el segundo contesta busy', () async {
      tv.catalog.watchDelay = const Duration(milliseconds: 80);
      final first = call(SearchCommands.watch, {'ref': movieRef().toJson()});
      final second =
          call(SearchCommands.watch, {'ref': movieRef('9').toJson()}, _web);
      expect((await second).error, HandoffCode.busy);
      expect((await first).ok, isTrue);
      expect(tv.catalog.watched.single.ref.id, '4711');
      // Y después vuelve a poderse.
      expect(
          (await call(SearchCommands.watch, {'ref': movieRef('9').toJson()}))
              .ok,
          isTrue);
    });

    test('abrir ficha', () async {
      expect(
          (await call(SearchCommands.detail, {'ref': movieRef().toJson()}))
              .data,
          {'code': 'opened'});
      expect(
          (await call(SearchCommands.detail, {
            'show': {'sid': '77', 'src': source}
          }))
              .ok,
          isTrue);
      expect(tv.catalog.detailsOpened, ['ref:4711', 'show:77']);
    });

    test('abrir ficha: no está, pide PIN, hay vídeo, sin nada que nombrar',
        () async {
      expect(
          (await call(SearchCommands.detail, {'ref': movieRef('0').toJson()}))
              .error,
          CompanionCode.notFound);
      for (final code in [CompanionCode.parental, CompanionCode.inPlayer]) {
        tv.catalog.detailCode = code;
        expect(
            (await call(SearchCommands.detail, {'ref': movieRef().toJson()}))
                .error,
            code);
      }
      expect((await call(SearchCommands.detail, {})).error, CommandError.bad);
      expect(
          (await call(SearchCommands.detail, {
            'ref': {'ct': 'vod', 'id': 'x', 'src': 'no-es-huella'}
          }))
              .error,
          CommandError.bad);
    });
  });

  group('biblioteca', () {
    test('seguir viendo lleva posición y duración', () async {
      final r = await call(LibraryCommands.continueWatching);
      final items = (r.data['items'] as List).cast<Map<String, dynamic>>();
      expect(items.first['pos'], 600000);
      expect(items.first['dur'], 9000000);
      expect(items[1]['kind'], 'episode');
      final one = await call(LibraryCommands.continueWatching, {'limit': 1});
      expect(one.data['items'], hasLength(1));
    });

    test('ver después: guardar, listar y quitar', () async {
      expect((await call(LibraryCommands.later)).data['items'], isEmpty);
      expect(
          (await call(LibraryCommands.save,
                  {'ref': movieRef('9').toJson(), 'on': true}))
              .data,
          {'saved': true});
      await call(LibraryCommands.save, {
        'show': {'sid': '77', 'src': source},
        'on': true
      });
      final later = await call(LibraryCommands.later);
      final items = (later.data['items'] as List).cast<Map<String, dynamic>>();
      expect(items.map((i) => i['kind']), ['vod', 'show']);
      expect(items.every((i) => i['saved'] == true), isTrue);
      expect(
          (await call(LibraryCommands.saved, {'ref': movieRef('9').toJson()}))
              .data,
          {'saved': true});
      expect(
          (await call(LibraryCommands.save,
                  {'ref': movieRef('9').toJson(), 'on': false}))
              .data,
          {'saved': false});
      expect(
          (await call(LibraryCommands.saved, {'ref': movieRef('9').toJson()}))
              .data,
          {'saved': false});
    });

    test('guardar lo que no está, o sin decir si poner o quitar', () async {
      expect(
          (await call(LibraryCommands.save,
                  {'ref': movieRef('0').toJson(), 'on': true}))
              .error,
          CompanionCode.notFound);
      expect(
          (await call(LibraryCommands.save, {'ref': movieRef().toJson()}))
              .error,
          CommandError.bad);
      expect((await call(LibraryCommands.save, {'on': true})).error,
          CommandError.bad);
      expect(
          (await call(LibraryCommands.saved, {'ref': movieRef('0').toJson()}))
              .error,
          CompanionCode.notFound);
    });

    test('la TV sin lista: no_source', () async {
      tv.catalog.hasSource = false;
      expect((await call(LibraryCommands.continueWatching)).error,
          CompanionCode.noSource);
      expect(
          (await call(LibraryCommands.later)).error, CompanionCode.noSource);
    });
  });

  group('reproductor', () {
    test('sin nada reproduciéndose todas contestan nothing', () async {
      final args = <String, Map<String, dynamic>>{
        PlaybackCommands.seek: {'pos': 1},
        PlaybackCommands.audio: {'id': '2'},
        PlaybackCommands.subtitle: {'id': ''},
        PlaybackCommands.speed: {'x': 100},
      };
      for (final name in PlaybackCommands.names) {
        expect((await call(name, args[name] ?? const {})).error,
            CompanionCode.nothing,
            reason: name);
      }
      expect(tv.player.log, isEmpty);
    });

    test('estado', () async {
      tv.player.on = true;
      final r = await call(PlaybackCommands.state);
      expect(r.data['code'], 'playing');
      expect(r.data['pos'], 60000);
      expect(r.data['dur'], 3000000);
      expect(r.data['title'], 'Episodio 1');
      expect(r.data['st'], 'Severance');
      expect(r.data['s'], 1);
      expect(r.data['e'], 1);
      expect(r.data['next'], isTrue);
      expect(r.data['saved'], isFalse);
      expect(HandoffRef.fromJson(r.data['ref'] as Map<String, dynamic>),
          isNotNull);
    });

    test('lo que no deja rastro se puede pausar, no se cuenta qué es',
        () async {
      tv.player
        ..on = true
        ..private = true;
      final r = await call(PlaybackCommands.state);
      expect(r.ok, isTrue);
      for (final k in ['title', 'st', 'ref', 'saved', 's', 'e']) {
        expect(r.data.containsKey(k), isFalse, reason: k);
      }
      expect((await call(PlaybackCommands.toggle)).ok, isTrue);
    });

    test('pausa y reanuda; con play explícito no alterna dos veces',
        () async {
      tv.player.on = true;
      await call(PlaybackCommands.toggle);
      expect(tv.player.playing, isFalse);
      await call(PlaybackCommands.toggle, {'play': false});
      expect(tv.player.playing, isFalse);
      await call(PlaybackCommands.toggle, {'play': true});
      expect(tv.player.playing, isTrue);
      expect((await call(PlaybackCommands.state)).data['code'], 'playing');
    });

    test('salto absoluto y relativo, sin bajar de cero', () async {
      tv.player.on = true;
      expect((await call(PlaybackCommands.seek, {'pos': 120000})).data,
          {'pos': 120000});
      expect((await call(PlaybackCommands.seek, {'by': -10000})).data,
          {'pos': 110000});
      expect((await call(PlaybackCommands.seek, {'by': -999999999})).data,
          {'pos': 0});
      expect(tv.player.posMs, 0);
    });

    test('salto sin destino, o con dos: bad', () async {
      tv.player.on = true;
      expect((await call(PlaybackCommands.seek)).error, CommandError.bad);
      expect((await call(PlaybackCommands.seek, {'pos': 1, 'by': 1})).error,
          CommandError.bad);
      expect((await call(PlaybackCommands.seek, {'pos': 'x'})).error,
          CommandError.bad);
    });

    test('en directo no se salta ni se cambia la velocidad', () async {
      tv.player
        ..on = true
        ..live = true;
      expect((await call(PlaybackCommands.seek, {'by': 10000})).error,
          CompanionCode.live);
      expect((await call(PlaybackCommands.speed, {'x': 150})).error,
          CompanionCode.live);
      final s = await call(PlaybackCommands.state);
      expect(s.data['live'], isTrue);
      expect(s.data.containsKey('dur'), isFalse);
    });

    test('siguiente episodio, y el último lo dice', () async {
      tv.player.on = true;
      expect((await call(PlaybackCommands.next)).ok, isTrue);
      expect((await call(PlaybackCommands.next)).ok, isTrue);
      expect((await call(PlaybackCommands.next)).error, CompanionCode.last);
      expect(tv.player.index, 2);
      expect((await call(PlaybackCommands.state)).data.containsKey('next'),
          isFalse);
    });

    test('detener cierra lo que se ve y dice quién lo pidió', () async {
      tv.player.on = true;
      expect((await call(PlaybackCommands.stop)).ok, isTrue);
      expect(tv.player.stopped, 1);
      expect(tv.player.stoppedBy, 'Pixel');
      expect((await call(PlaybackCommands.state)).error, CompanionCode.nothing);
      expect((await call(PlaybackCommands.stop)).error, CompanionCode.nothing);
    });

    test('pistas como datos, sin frases', () async {
      tv.player.on = true;
      final r = await call(PlaybackCommands.tracks);
      final audio = (r.data['audio'] as List).cast<Map<String, dynamic>>();
      expect(audio[0],
          {'id': '1', 'lang': 'spa', 'ch': 6, 'codec': 'eac3', 'sel': true});
      expect(audio[1], {
        'id': '2',
        'lang': 'eng',
        'title': 'Original',
        'ch': 2,
        'codec': 'aac'
      });
      expect((r.data['subs'] as List).single,
          {'id': '3', 'lang': 'spa', 'title': 'Forzados', 'codec': 'subrip'});
    });

    test('elegir audio y subtítulos; vacío los apaga', () async {
      tv.player.on = true;
      expect((await call(PlaybackCommands.audio, {'id': '2'})).ok, isTrue);
      expect(tv.player.audio, '2');
      expect((await call(PlaybackCommands.audio, {'id': '9'})).error,
          CompanionCode.notFound);
      expect((await call(PlaybackCommands.subtitle, {'id': '3'})).ok, isTrue);
      expect(tv.player.subtitle, '3');
      expect((await call(PlaybackCommands.subtitle, {'id': ''})).ok, isTrue);
      expect(tv.player.subtitle, '');
      expect((await call(PlaybackCommands.subtitle, {'id': '9'})).error,
          CompanionCode.notFound);
    });

    test('velocidad: solo las de la lista', () async {
      tv.player.on = true;
      for (final x in PlaybackCommands.speeds) {
        expect((await call(PlaybackCommands.speed, {'x': x})).ok, isTrue);
        expect(tv.player.rate, x / 100);
      }
      expect((await call(PlaybackCommands.speed, {'x': 1600})).error,
          CommandError.bad);
      expect((await call(PlaybackCommands.speed, {'x': 0})).error,
          CommandError.bad);
    });
  });

  group('canario: nada del proveedor sale por ninguna orden', () {
    /// Todo lo que se puede pedir, con argumentos que llegan a cada rama.
    Future<List<(String, CommandResult)>> everything(
        CommandContext context) async {
      final show = {'sid': '77', 'src': source};
      final out = <(String, CommandResult)>[];
      Future<void> run(String name,
          [Map<String, dynamic> args = const {}]) async {
        out.add((name, await registry.dispatch(context, name, args)));
      }

      tv.field = FakeField(
          value: '$providerUrl/get.php?username=$providerUser'
              '&password=$providerPass',
          label: 'Dirección de la lista',
          kind: RemoteTextKind.url,
          secret: true);
      await run(TextCommands.state);
      await run(TextCommands.set, {'value': 'otra'});
      await run(TextCommands.submit);
      // Pegar con OK en la TV: lo aceptado tampoco vuelve.
      RemoteTextTargets.confirmOffer = (offer) async => true;
      tv.field = FakeField(label: 'Clave', secret: true);
      await run(TextCommands.offer, {'value': providerPass});
      RemoteTextTargets.confirmOffer = (offer) async => false;
      await run(TextCommands.offer, {'value': providerPass});
      tv.field = FakeField(value: parentalPin, label: 'PIN', secret: true);
      await run(TextCommands.state);
      for (final k in NavCommands.keys) {
        await run(NavCommands.key, {'key': k});
      }
      for (final type in SearchCommands.types) {
        await run(SearchCommands.query, {'q': '*', 'type': type, 'limit': 40});
      }
      await run(SearchCommands.episodes, {'show': show});
      await run(SearchCommands.detail, {'ref': movieRef().toJson()});
      await run(SearchCommands.detail, {'show': show});
      for (final m in tv.catalog.movies) {
        await run(SearchCommands.watch, {'ref': m.ref!.toJson()});
        await run(PlaybackCommands.state);
      }
      for (final m in tv.catalog.movies) {
        await run(LibraryCommands.save, {'ref': m.ref!.toJson(), 'on': true});
        await run(LibraryCommands.saved, {'ref': m.ref!.toJson()});
      }
      await run(LibraryCommands.save, {'show': show, 'on': true});
      await run(LibraryCommands.continueWatching, {'limit': 60});
      await run(LibraryCommands.later, {'limit': 60});
      tv.player
        ..on = true
        ..nowRef = null;
      await run(PlaybackCommands.state);
      await run(PlaybackCommands.toggle);
      await run(PlaybackCommands.seek, {'by': 10000});
      await run(PlaybackCommands.next);
      await run(PlaybackCommands.tracks);
      await run(PlaybackCommands.audio, {'id': '2'});
      await run(PlaybackCommands.subtitle, {'id': '3'});
      await run(PlaybackCommands.speed, {'x': 125});
      await run(PlaybackCommands.stop);
      // Y los errores: tampoco cuentan nada.
      tv.player.on = false;
      await run(PlaybackCommands.state);
      tv.catalog.hasSource = false;
      await run(SearchCommands.query, {'q': '*', 'type': 'vod'});
      await run(LibraryCommands.later);
      return out;
    }

    for (final context in [_device, _web, _guest, _assistant]) {
      test('como ${context.role.name}', () async {
        final results = await everything(context);
        final asked = results.map((r) => r.$1).toSet();
        expect(asked, CompanionCommands.names.toSet(),
            reason: 'el canario debe pedir TODAS las órdenes');
        for (final (name, result) in results) {
          final wire = jsonEncode(result.toJson());
          for (final s in secrets) {
            expect(wire.contains(s), isFalse,
                reason: '«$name» devuelve «$s»: $wire');
          }
          expect(wire.contains('://') && !wire.contains('https://image.tmdb.org/'),
              isFalse,
              reason: '«$name» devuelve una dirección: $wire');
        }
      });
    }

    test('safeArtwork solo deja pasar catálogos públicos por https', () {
      expect(safeArtwork(publicImage), publicImage);
      for (final bad in [
        providerImage,
        'http://image.tmdb.org/t/p/w342/a.jpg',
        'https://user:pass@image.tmdb.org/a.jpg',
        'https://image.tmdb.org.evil.example/a.jpg',
        'https://image.tmdb.org/a.jpg?u=$providerUser',
        'https://image.tmdb.org/a.jpg#$providerPass',
        'https://proveedor.example/image.tmdb.org/a.jpg',
        'file:///data/a.jpg',
        '',
        null,
      ]) {
        expect(safeArtwork(bad), '', reason: '$bad');
      }
    });

    test('safeLabel nunca deja pasar una dirección', () {
      expect(safeLabel('  Dune  '), 'Dune');
      expect(safeLabel('$providerUrl/x'), '');
      expect(safeLabel('ver en www.proveedor.example'), '');
      expect(safeLabel('a' * 400).length, 300);
      expect(safeLabel(null), '');
    });
  });
}
