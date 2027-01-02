// «Enviar a…» y «Traer aquí» entre dos aparatos de verdad en 127.0.0.1, con un
// proveedor de mentira que cuenta flujos: el origen solo suelta cuando el
// destino YA reproduce, y la cuenta nunca pasa de sus 3 conexiones.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/handoff_controller.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_commands.dart';

import 'handoff_pair.dart';

void main() {
  late FakeProvider provider;
  late PairDevice salon, dormitorio;

  setUp(() async {
    HttpOverrides.global = null;
    provider = FakeProvider();
    salon = PairDevice('Salón', 'tv-salon', provider, pin: '111111');
    dormitorio =
        PairDevice('Dormitorio', 'tv-dormitorio', provider, pin: '222222');
    await salon.start();
    await dormitorio.start();
    // Ya se conocen: el código solo se pide la primera vez.
    await salon.pairWith(dormitorio);
    await dormitorio.pairWith(salon);
  });
  tearDown(() async {
    await salon.stop();
    await dormitorio.stop();
  });

  /// Envía desde el salón lo que se ve allí.
  Future<HandoffController> send(HandoffRef ref,
      {int at = 90000, String preferId = ''}) async {
    salon.host.watch(ref, at: at);
    final c = salon.controller([salon, dormitorio],
        draft: HandoffDraft(ref), preferId: preferId);
    await c.start();
    if (c.phase == HandoffPhase.devices) await c.choose(c.devices.single);
    return c;
  }

  group('enviar', () {
    test('película: el salón solo suelta cuando el dormitorio ya reproduce; '
        'dos flujos como mucho durante el paso y uno al acabar', () async {
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.opened);
      expect(c.outcome!.stoppedHere, isTrue);
      expect(c.outcome!.device, 'Dormitorio');
      expect(c.outcome!.peer, isNotNull);
      expect(dormitorio.host.opened.single.posMs, 90000);
      expect(dormitorio.host.opened.single.from, 'Salón');
      expect(provider.log, ['abre Salón', 'abre Dormitorio', 'cierra Salón']);
      expect(provider.max, 2);
      expect(provider.open, 1);
      expect(salon.host.pauses, 1, reason: 'en pausa mientras el otro arranca');
      expect(salon.host.resumes, 0);
      expect(salon.host.stops, 1);
      expect(dormitorio.host.streaming, isTrue);
      expect(dormitorio.requests, contains(HandoffCommands.now),
          reason: 'se le pregunta si ya reproduce');
      c.dispose();
    });

    test('el destino reproduce pero no cuenta qué (oculto allí por '
        'privacidad): se da por bueno, el salón suelta y NO se le manda '
        'soltar', () async {
      dormitorio.host.untold = true;
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.opened);
      expect(c.outcome!.stoppedHere, isTrue);
      expect(dormitorio.host.released, 0);
      expect(salon.host.stops, 1);
      expect(salon.host.resumes, 0);
      expect(provider.log, ['abre Salón', 'abre Dormitorio', 'cierra Salón']);
      expect(provider.max, 2);
      c.dispose();
    });

    test('reproduce sin contar qué pero aún «abriendo»: el salón no suelta',
        () async {
      dormitorio.host
        ..untold = true
        ..untoldState = HandoffReply.opening;
      final c = await send(movie());
      expect(c.outcome!.code, HandoffLocal.noPlayback);
      expect(salon.host.stops, 0);
      expect(salon.host.resumes, 1);
      expect(dormitorio.host.released, 1);
      c.dispose();
    });

    test('pasa por «esperando a que empiece» antes de darlo por hecho',
        () async {
      salon.host.watch(movie());
      final c = salon.controller([dormitorio], draft: HandoffDraft(movie()));
      final phases = <HandoffPhase>[];
      c.addListener(() => phases.add(c.phase));
      await c.start();
      await c.choose(c.devices.single);
      expect(
          phases,
          containsAllInOrder([
            HandoffPhase.searching,
            HandoffPhase.devices,
            HandoffPhase.connecting,
            HandoffPhase.working,
            HandoffPhase.confirming,
            HandoffPhase.done,
          ]));
      c.dispose();
    });

    test('el salón suelta en menos de 3 s desde que el dormitorio reproduce',
        () async {
      final clock = Stopwatch();
      final there = dormitorio.host;
      // El reloj arranca cuando el dormitorio ya tiene su flujo abierto.
      dormitorio.onCall = (name) async {
        if (name == HandoffCommands.now && there.streaming) {
          if (!clock.isRunning) clock.start();
        }
        return null;
      };
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.opened);
      expect(clock.isRunning, isTrue);
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      c.dispose();
    });

    test('canal en directo: viaja el canal, empieza desde ahora y el salón '
        'suelta cuando el dormitorio lo tiene en marcha', () async {
      final c = await send(channel(), at: 55555);
      expect(c.outcome!.code, HandoffCode.opened);
      expect(c.outcome!.live, isTrue);
      final got = dormitorio.host.opened.single;
      expect(got.ref.contentType, 'live');
      expect(got.posMs, 0, reason: 'en directo no hay minuto que enviar');
      expect(provider.log, ['abre Salón', 'abre Dormitorio', 'cierra Salón']);
      expect(provider.max, 2);
      expect(provider.open, 1);
      c.dispose();
    });

    test('con el teléfono viendo otra cosa son 3 durante el paso y 2 al '
        'acabar: nunca 4', () async {
      provider.tryOpen('Teléfono');
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.opened);
      expect(provider.max, 3);
      expect(provider.open, 2);
      expect(provider.refused, 0);
      c.dispose();
    });

    test('con las 3 conexiones ya ocupadas el dormitorio no arranca: se le '
        'pide que cierre, el salón sigue y se dice', () async {
      provider
        ..tryOpen('Teléfono')
        ..tryOpen('Tableta');
      final c = await send(movie());
      expect(c.outcome!.code, HandoffLocal.noPlayback);
      expect(c.outcome!.ok, isFalse);
      expect(c.outcome!.stoppedHere, isFalse);
      expect(provider.max, 3, reason: 'nunca 4');
      expect(provider.refused, 1);
      expect(provider.open, 3);
      expect(salon.host.stops, 0);
      expect(salon.host.resumes, 1, reason: 'el salón se reanuda solo');
      expect(salon.host.streaming, isTrue);
      expect(dormitorio.host.released, 1,
          reason: 'no se queda con la pantalla abierta');
      expect(dormitorio.host.ref, isNull);
      c.dispose();
    });

    test('si el destino dice «abriendo» no se suelta; con «reproduciendo» sí',
        () async {
      var asked = 0;
      dormitorio.onCall = (name) async {
        if (name != HandoffCommands.now) return null;
        asked++;
        return {
          'ok': true,
          'r': {
            'code': HandoffCode.playing,
            'ref': movie().toJson(),
            // El minuto avanza, pero él dice que aún abre: manda lo que dice.
            'pos': 90000 + asked * 1000,
            'st': asked < 4 ? 'opening' : 'playing',
          },
        };
      };
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.opened);
      expect(asked, 4);
      expect(salon.host.stops, 1);
      c.dispose();
    });

    test('si el destino acaba con otra cosa en pantalla no cuenta como hecho',
        () async {
      var pos = 0;
      dormitorio.onCall = (name) async => name != HandoffCommands.now
          ? null
          : {
              'ok': true,
              'r': {
                'code': HandoffCode.playing,
                'ref': movie('9').toJson(),
                'pos': pos += 1000,
                'st': 'playing',
              },
            };
      final c = await send(movie());
      expect(c.outcome!.code, HandoffLocal.noPlayback);
      expect(salon.host.stops, 0);
      expect(salon.host.resumes, 1);
      c.dispose();
    });

    test('Atrás mientras se espera: no se envía; el dormitorio cierra lo que '
        'abrió y el salón sigue', () async {
      // El dormitorio abre pero su flujo no llega a moverse.
      provider
        ..tryOpen('Teléfono')
        ..tryOpen('Tableta');
      salon.host.watch(movie());
      final c = salon.controller([dormitorio],
          draft: HandoffDraft(movie()),
          confirmFor: const Duration(seconds: 20));
      await c.start();
      unawaited(c.choose(c.devices.single));
      while (c.phase != HandoffPhase.confirming) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      c.dispose(); // Atrás cierra el panel
      for (var i = 0; i < 200 && dormitorio.host.released == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(dormitorio.host.released, 1);
      expect(salon.host.stops, 0);
      expect(salon.host.resumes, 1);
      expect(provider.open, 3);
    });

    test('desde la ficha (nada sonando aquí): se confirma igual y no hay nada '
        'que parar', () async {
      final c = salon.controller([dormitorio],
          draft: HandoffDraft(movie()), fromPlayer: false);
      expect(c.stopsHere, isFalse);
      await c.start();
      await c.choose(c.devices.single);
      expect(c.outcome!.code, HandoffCode.opened);
      expect(c.outcome!.stoppedHere, isFalse);
      expect(salon.host.pauses, 0);
      expect(provider.log, ['abre Dormitorio']);
      c.dispose();
    });

    test('el otro pide su PIN parental: aquí sigue y no se suelta', () async {
      dormitorio.host.parental = true;
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.parental);
      expect(salon.host.stops, 0);
      expect(salon.host.resumes, 1);
      expect(provider.open, 1);
      c.dispose();
    });

    for (final (why, spoil, code)
        in <(String, void Function(PairDevice), String)>[
      ('no tiene esa lista', (d) => d.host.sources = {}, HandoffCode.noSource),
      ('no tiene ese título', (d) => d.host.ids = {}, HandoffCode.notFound),
    ]) {
      test('el otro $why: se dice y aquí sigue', () async {
        spoil(dormitorio);
        final c = await send(movie());
        expect(c.outcome!.code, code);
        expect(salon.host.stops, 0);
        expect(salon.host.resumes, 1);
        expect(provider.max, 1);
        c.dispose();
      });
    }

    test('directo a un aparato ya conocido: no pasa por la lista', () async {
      salon.host.watch(movie());
      final c = salon.controller([salon, dormitorio],
          draft: HandoffDraft(movie()),
          preferId: 'tv-dormitorio',
          preferName: 'Dormitorio');
      final phases = <HandoffPhase>[];
      c.addListener(() => phases.add(c.phase));
      await c.start();
      expect(phases, isNot(contains(HandoffPhase.devices)));
      expect(c.outcome!.code, HandoffCode.opened);
      c.dispose();
    });

    test('directo a un aparato que no está en la red: se dice su nombre y '
        '«Otro aparato…» enseña la lista', () async {
      salon.host.watch(movie());
      final c = salon.controller([salon],
          draft: HandoffDraft(movie()),
          preferId: 'tv-dormitorio',
          preferName: 'Dormitorio');
      await c.start();
      expect(c.outcome!.code, HandoffLocal.absent);
      expect(c.outcome!.device, 'Dormitorio');
      expect(c.outcome!.peer, isNull);
      expect(salon.host.pauses, 0, reason: 'aquí no se ha tocado nada');
      await c.chooseOther();
      expect(c.phase, HandoffPhase.devices);
      expect(c.devices, isEmpty);
      c.dispose();
    });

    test('dormido o en otra red: «no responde» en menos de 12 s y aquí sigue',
        () async {
      salon.host.watch(movie());
      final dead = await ServerSocket.bind('127.0.0.1', 0);
      final port = dead.port;
      await dead.close();
      final c = HandoffController(
        mode: HandoffMode.send,
        draft: HandoffDraft(movie()),
        discover: () async => [
          CastDevice(
              name: 'Terraza',
              host: '127.0.0.1',
              port: port,
              secure: false,
              tvId: 'tv-x')
        ],
        newClient: salon.client,
        host: salon.host,
        stopLocal: salon.host.stop,
      );
      final clock = Stopwatch()..start();
      await c.start();
      await c.choose(c.devices.single);
      expect(c.outcome!.code, HandoffCode.unreachable);
      expect(c.outcome!.device, 'Terraza');
      expect(clock.elapsed, lessThan(const Duration(seconds: 12)));
      expect(salon.host.stops, 0);
      expect(salon.host.streaming, isTrue);
      c.dispose();
    });
  });

  group('traer aquí', () {
    test('se abre aquí primero y el otro solo suelta cuando aquí ya se ve',
        () async {
      salon.host.watch(movie('9'), at: 1234567);
      final c = dormitorio.controller([salon, dormitorio]);
      await c.start(); // un solo aparato conocido: va directo
      expect(c.outcome!.code, HandoffCode.opened);
      expect(c.outcome!.title, 'Dune');
      final here = dormitorio.host.opened.single;
      expect(here.ref.id, '9');
      expect(here.posMs, 1234567);
      expect(here.from, '', reason: 'lo pidió este aparato: sin aviso');
      expect(provider.log, ['abre Salón', 'abre Dormitorio', 'cierra Salón']);
      expect(provider.max, 2);
      expect(provider.open, 1);
      expect(salon.host.released, 1);
      expect(salon.host.releasedTo, 'Dormitorio');
      c.dispose();
    });

    test('canal en directo: desde ahora', () async {
      salon.host.watch(channel());
      final c = dormitorio.controller([salon]);
      await c.start();
      expect(c.outcome!.code, HandoffCode.opened);
      expect(c.outcome!.live, isTrue);
      expect(dormitorio.host.opened.single.posMs, 0);
      expect(provider.open, 1);
      c.dispose();
    });

    test('con las 3 conexiones ocupadas aquí no arranca: se cierra lo de aquí '
        'y el otro sigue como estaba', () async {
      salon.host.watch(movie());
      provider
        ..tryOpen('Teléfono')
        ..tryOpen('Tableta');
      final c = dormitorio.controller([salon]);
      await c.start();
      expect(c.outcome!.code, HandoffLocal.noPlayback);
      expect(provider.max, 3, reason: 'nunca 4');
      expect(salon.host.released, 0);
      expect(salon.host.streaming, isTrue);
      expect(dormitorio.host.ref, isNull);
      c.dispose();
    });

    test('«ya se ve aquí» lo decide el reproductor cuando lo hay', () async {
      salon.host.watch(movie());
      var asked = 0;
      final c = dormitorio.controller([salon],
          playingHere: () async => ++asked >= 3);
      await c.start();
      expect(c.outcome!.code, HandoffCode.opened);
      expect(asked, 3);
      expect(salon.host.released, 1);
      c.dispose();
    });

    test('si aquí no está esa lista, el otro sigue y aquí no se abre nada',
        () async {
      salon.host.watch(movie());
      dormitorio.host.sources = {};
      final c = dormitorio.controller([salon]);
      await c.start();
      expect(c.outcome!.code, HandoffCode.noSource);
      expect(salon.host.released, 0);
      expect(dormitorio.host.opened, isEmpty);
      c.dispose();
    });

    test('nada sonando en el otro', () async {
      final c = dormitorio.controller([salon]);
      await c.start();
      expect(c.outcome!.code, HandoffCode.nothing);
      expect(salon.host.released, 0);
      c.dispose();
    });

    test('PIN parental aquí: el otro sigue hasta que aquí se escribe y ya se '
        've; entonces suelta', () async {
      salon.host.watch(movie());
      dormitorio.host.parental = true;
      final c = dormitorio.controller([salon]);
      await c.start();
      expect(c.outcome!.code, HandoffCode.parental);
      expect(salon.host.released, 0, reason: 'aún no se ve aquí');
      expect(provider.open, 1);
      c.dispose(); // el panel se quita para dejar ver el PIN
      dormitorio.host.pendingPin!(); // escriben el PIN
      await c.settled;
      expect(salon.host.released, 1);
      expect(provider.log, ['abre Salón', 'abre Dormitorio', 'cierra Salón']);
      expect(provider.max, 2);
    });

    test('PIN parental aquí que nadie escribe: el otro no suelta', () async {
      salon.host.watch(movie());
      dormitorio.host.parental = true;
      final c = dormitorio.controller([salon]);
      await c.start();
      c.dispose();
      await c.settled;
      expect(salon.host.released, 0);
      expect(salon.host.streaming, isTrue);
    });

    test('con varios aparatos se elige; «Otro aparato…» vuelve a la lista',
        () async {
      final cocina = PairDevice('Cocina', 'tv-cocina', provider, pin: '333333');
      await cocina.start();
      addTearDown(cocina.stop);
      final c = dormitorio.controller([salon, cocina, dormitorio]);
      await c.start();
      expect(c.phase, HandoffPhase.devices);
      expect([for (final d in c.devices) d.name], ['Salón', 'Cocina'],
          reason: 'primero los ya conectados; nunca él mismo');
      expect(c.isTrusted(c.devices.first), isTrue);
      expect(c.isTrusted(c.devices.last), isFalse);
      await c.choose(c.devices.last);
      expect(c.phase, HandoffPhase.pin);
      await c.chooseOther();
      expect(c.phase, HandoffPhase.devices);
      c.dispose();
    });
  });

  group('nunca dos flujos sin que se sepa', () {
    Future<void> until(bool Function() ok, String why) async {
      for (var i = 0; i < 600 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ok(), isTrue, reason: why);
    }

    test('la respuesta a «abre esto» se pierde y el destino SÍ abre: aquí se '
        'sigue viendo y al destino se le hace soltar', () async {
      dormitorio.onCall = (name) async {
        if (name != HandoffCommands.open) return null;
        // Abre de verdad, pero su respuesta no llega.
        await dormitorio.host
            .open(movie(), posMs: 90000, urlKey: (_) => '', from: 'Salón');
        return {'ok': false, 'e': HandoffCode.unreachable};
      };
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.unreachable);
      expect(salon.host.stops, 0);
      expect(salon.host.streaming, isTrue);
      await c.settled;
      expect(dormitorio.host.released, greaterThanOrEqualTo(1));
      expect(dormitorio.host.streaming, isFalse);
      expect(provider.open, 1, reason: 'solo el salón');
      expect(salon.stillThere, isEmpty);
      c.dispose();
    });

    test('la respuesta se pierde y el destino arranca TARDE (después del '
        'primer «suéltalo»): se le sigue pidiendo y acaba soltando', () async {
      dormitorio.onCall = (name) async {
        if (name != HandoffCommands.open) return null;
        Timer(const Duration(milliseconds: 400),
            () => dormitorio.host.watch(movie(), at: 90000));
        return {'ok': false, 'e': HandoffCode.timeout};
      };
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.timeout);
      expect(salon.host.streaming, isTrue);
      await c.settled;
      expect(dormitorio.host.streaming, isFalse);
      expect(provider.open, 1);
      expect(provider.max, 2, reason: 'llegó a abrir, y se cerró');
      expect(salon.stillThere, isEmpty);
      c.dispose();
    });

    test('abrió, no llegó a verse y al pedirle soltar no contesta: se '
        'reconecta y se reintenta hasta que suelta', () async {
      dormitorio.host
        ..untold = true
        ..untoldState = HandoffReply.opening;
      var drops = 2;
      dormitorio.onCall = (name) async {
        if (name != HandoffCommands.release || drops == 0) return null;
        drops--;
        return {'ok': false, 'e': HandoffCode.unreachable};
      };
      final c = await send(movie());
      expect(c.outcome!.code, HandoffLocal.noPlayback);
      expect(salon.host.resumes, 1);
      await c.settled;
      expect(dormitorio.host.released, 1);
      expect(dormitorio.host.streaming, isFalse);
      expect(provider.open, 1);
      expect(salon.stillThere, isEmpty);
      c.dispose();
    });

    test('ni reintentando contesta: se dice aquí «puede que siga viéndose '
        'en Dormitorio»', () async {
      dormitorio.host
        ..untold = true
        ..untoldState = HandoffReply.opening;
      dormitorio.onCall = (name) async => name == HandoffCommands.release
          ? {'ok': false, 'e': HandoffCode.unreachable}
          : null;
      final c = await send(movie());
      expect(c.outcome!.code, HandoffLocal.noPlayback);
      expect(salon.host.streaming, isTrue);
      await c.settled;
      expect(salon.stillThere, ['Dormitorio']);
      c.dispose();
    });

    test('PIN parental en el destino puesto TARDE (pasada la primera '
        'espera): aun así aquí se suelta', () async {
      dormitorio.host.parental = true;
      final told = <bool>[];
      salon.host.watch(movie(), at: 90000);
      final c = salon.controller([salon, dormitorio],
          draft: HandoffDraft(movie()),
          onLateParental: told.add,
          pinFor: const Duration(milliseconds: 500),
          lateFor: const Duration(seconds: 5));
      await c.start();
      if (c.phase == HandoffPhase.devices) await c.choose(c.devices.single);
      expect(c.outcome!.code, HandoffCode.parental);
      c.dispose(); // el panel se cierra
      await until(() => told.isNotEmpty, 'avisa de que venció');
      expect(told, [false]);
      expect(salon.host.stops, 0);
      dormitorio.host.pendingPin!(); // lo ponen ahora
      await c.settled;
      expect(told, [false, true]);
      expect(salon.host.stops, 1);
      expect(provider.open, 1, reason: 'un solo flujo al acabar');
      expect(provider.max, 2);
    });

    test('con el PIN pendiente aquí se pone OTRA cosa: cuando allí empieza '
        'lo enviado, lo nuevo de aquí no se cierra', () async {
      dormitorio.host.parental = true;
      final told = <bool>[];
      salon.host.watch(movie(), at: 90000);
      final c = salon.controller([salon, dormitorio],
          draft: HandoffDraft(movie()), onLateParental: told.add);
      await c.start();
      if (c.phase == HandoffPhase.devices) await c.choose(c.devices.single);
      expect(c.outcome!.code, HandoffCode.parental);
      salon.host.watch(channel());
      dormitorio.host.pendingPin!();
      await c.settled;
      expect(told, isEmpty, reason: 'aquí no se paró nada: no se anuncia');
      expect(salon.host.stops, 0, reason: 'el canal de ahora no se toca');
      expect(salon.host.streaming, isTrue);
      c.dispose();
    });

    for (final (why, hide) in [
      ('en incógnito o sin huella (a otros no se les dice ni que reproduce)',
          (PairHost h) => h.hidden = true),
      ('con el título oculto por privacidad (reproduce, sin decir qué)',
          (PairHost h) => h.untold = true),
    ]) {
      test('PIN tardío con lo de aquí $why: aquí se para igual', () async {
        dormitorio.host.parental = true;
        final told = <bool>[];
        salon.host.watch(movie(), at: 90000);
        hide(salon.host);
        final c = salon.controller([salon, dormitorio],
            draft: HandoffDraft(movie()), onLateParental: told.add);
        await c.start();
        if (c.phase == HandoffPhase.devices) await c.choose(c.devices.single);
        expect(c.outcome!.code, HandoffCode.parental);
        dormitorio.host.pendingPin!();
        await c.settled;
        expect(told, [true]);
        expect(salon.host.stops, 1);
        expect(provider.open, 1, reason: 'un solo flujo');
        c.dispose();
      });
    }

    test('la respuesta se pierde, el destino NO abrió lo enviado y está '
        'viendo lo suyo: no se le cierra', () async {
      dormitorio.host.watch(channel());
      dormitorio.onCall = (name) async => name == HandoffCommands.open
          ? {'ok': false, 'e': HandoffCode.unreachable}
          : null;
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.unreachable);
      await c.settled;
      expect(dormitorio.host.released, 0);
      expect(dormitorio.host.streaming, isTrue);
      expect(salon.host.streaming, isTrue);
      expect(salon.stillThere, isEmpty);
      c.dispose();
    });

    test('la respuesta se pierde y el destino reproduce algo sin decir qué '
        '(títulos ocultos): no se le cierra, pero aquí se avisa de que puede '
        'seguir viéndose allí', () async {
      dormitorio.host
        ..watch(movie('9'))
        ..untold = true;
      dormitorio.onCall = (name) async => name == HandoffCommands.open
          ? {'ok': false, 'e': HandoffCode.timeout}
          : null;
      final c = await send(movie());
      expect(c.outcome!.code, HandoffCode.timeout);
      await c.settled;
      expect(dormitorio.host.released, 0, reason: 'puede ser lo suyo');
      expect(salon.host.streaming, isTrue);
      expect(salon.stillThere, ['Dormitorio']);
      c.dispose();
    });

    test('traer con PIN parental AQUÍ puesto tarde: al empezar aquí, el otro '
        'suelta', () async {
      dormitorio.host.watch(movie(), at: 90000);
      salon.host.parental = true;
      final c = salon.controller([salon, dormitorio],
          pinFor: const Duration(milliseconds: 400),
          lateFor: const Duration(seconds: 5));
      await c.start();
      if (c.phase == HandoffPhase.devices) await c.choose(c.devices.single);
      expect(c.outcome!.code, HandoffCode.parental);
      c.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(dormitorio.host.released, 0, reason: 'aún nadie ve nada aquí');
      expect(dormitorio.host.streaming, isTrue);
      salon.host.pendingPin!();
      await c.settled;
      expect(dormitorio.host.released, 1);
      expect(salon.host.streaming, isTrue);
      expect(provider.open, 1);
      expect(provider.max, 2);
    });
  });

  test('sameHandoffRef: mismo tipo e id; en M3U, misma huella', () {
    expect(sameHandoffRef(movie(), movie()), isTrue);
    expect(sameHandoffRef(movie(), movie('9')), isFalse);
    expect(sameHandoffRef(movie('9'), channel('9')), isFalse);
    expect(sameHandoffRef(movie(), null), isFalse);
  });
}
