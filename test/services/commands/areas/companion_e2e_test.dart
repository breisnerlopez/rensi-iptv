// El móvil y la TV de verdad en 127.0.0.1: el mismo canal cifrado del envío
// teléfono → TV, con las órdenes del compañero encima. Lo que se comprueba
// aquí es lo que ve el teléfono por el cable.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart'
    show CommandError;
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_client.dart';

import 'companion_fakes.dart';
import 'companion_tv_harness.dart';

void main() {
  late TvDevice tv;
  late MemoryTrust trust;
  final open = <HubClient>[];

  setUp(() async {
    HttpOverrides.global = null;
    tv = TvDevice('Salón', 'tv-salon', pin: '111111');
    trust = MemoryTrust();
    await tv.start();
  });
  tearDown(() async {
    for (final c in open) {
      await c.close();
    }
    open.clear();
    await tv.stop();
  });

  Future<HubClient> paired() async {
    final c = tv.client(trust);
    open.add(c);
    final link = await c.connect(tv.asDevice);
    if (link == HubLink.needsPin) {
      expect(await c.pair('111111'), HubLink.ready);
    } else {
      expect(link, HubLink.ready);
    }
    return c;
  }

  test('sin emparejar no se atiende ninguna orden', () async {
    final c = tv.client(trust);
    open.add(c);
    expect(await c.connect(tv.asDevice), HubLink.needsPin);
    final r = await c.call(TextCommands.set, {'value': 'x'});
    expect(r['ok'], isFalse);
    expect(tv.requests, isEmpty);
    expect(tv.app.field!.value, '');
  });

  test('con código equivocado no entra; con el bueno, sí, y se recuerda',
      () async {
    final c = tv.client(trust);
    open.add(c);
    await c.connect(tv.asDevice);
    expect(await c.pair('000000'), isNull);
    expect(await c.pair('111111'), HubLink.ready);
    expect(trust.tokens.keys, ['tv-salon']);
    expect(trust.names['tv-salon'], 'Salón');
    await c.close();

    // La segunda noche: sin código.
    final again = tv.client(trust);
    open.add(again);
    expect(await again.connect(tv.asDevice), HubLink.ready);
    expect(tv.issued, hasLength(1));
  });

  test('escribir letra a letra llega en orden y la TV sabe quién escribe',
      () async {
    final c = await paired();
    for (final v in ['d', 'du', 'dun', 'dune']) {
      final r = await c.call(TextCommands.set, {'value': v});
      expect(r['ok'], isTrue);
      expect(r['r'], {'len': v.length}, reason: 'lo escrito no vuelve');
    }
    expect(tv.app.field!.value, 'dune');
    expect(tv.app.field!.writers.toSet(), {'Pixel de prueba'});
    expect((await c.call(TextCommands.submit))['ok'], isTrue);
    expect(tv.app.field!.submitted, 1);
  });

  test('una ráfaga de teclado no se desordena', () async {
    final c = await paired();
    final text = 'la casa de papel';
    final sent = [
      for (var i = 1; i <= text.length; i++)
        c.call(TextCommands.set, {'value': text.substring(0, i)})
    ];
    final results = await Future.wait(sent);
    expect(results.every((r) => r['ok'] == true), isTrue);
    expect(tv.app.field!.value, text);
  });

  test('buscar y «Ver en la TV» con la referencia que devuelve la TV',
      () async {
    final c = await paired();
    final found =
        await c.call(SearchCommands.query, {'q': 'dune', 'type': 'vod'});
    final first = ((found['r'] as Map)['items'] as List).first as Map;
    final opened =
        await c.call(SearchCommands.watch, {'ref': first['ref'], 'pos': 5000});
    expect(opened['ok'], isTrue);
    expect(tv.app.catalog.watched.single.ref.id, '4711');
    expect(tv.app.catalog.watched.single.from, 'Pixel de prueba');
    final now = await c.call(PlaybackCommands.state);
    expect((now['r'] as Map)['title'], 'Dune');
    expect((await c.call(PlaybackCommands.stop))['ok'], isTrue);
    expect(tv.app.player.stoppedBy, 'Pixel de prueba');
  });

  test('reproducción: estado, pausa, salto y siguiente', () async {
    final c = await paired();
    expect((await c.call(PlaybackCommands.state))['e'], CompanionCode.nothing);
    tv.app.player.on = true;
    expect(((await c.call(PlaybackCommands.state))['r'] as Map)['code'],
        'playing');
    await c.call(PlaybackCommands.toggle);
    expect(tv.app.player.playing, isFalse);
    await c.call(PlaybackCommands.seek, {'by': 10000});
    expect(tv.app.player.posMs, 70000);
    await c.call(PlaybackCommands.next);
    expect(tv.app.player.index, 1);
  });

  test('canario por el cable: ninguna respuesta lleva nada del proveedor',
      () async {
    final c = await paired();
    tv.app.player.on = true;
    tv.app.catalog.saved.addAll(['ref:4711', 'ref:10', 'show:77']);
    final show = {'sid': '77', 'src': source};
    final calls = <String, Map<String, dynamic>>{
      TextCommands.state: {},
      TextCommands.set: {'value': 'dune'},
      TextCommands.submit: {},
      TextCommands.offer: {'value': 'hola'},
      NavCommands.key: {'key': 'ok'},
      SearchCommands.query: {'q': '*', 'type': 'vod', 'limit': 40},
      SearchCommands.episodes: {'show': show},
      SearchCommands.detail: {'show': show},
      SearchCommands.watch: {'ref': movieRef('10', '').toJson()},
      LibraryCommands.continueWatching: {},
      LibraryCommands.later: {},
      LibraryCommands.save: {'ref': movieRef().toJson(), 'on': true},
      LibraryCommands.saved: {'ref': movieRef().toJson()},
      PlaybackCommands.state: {},
      PlaybackCommands.toggle: {},
      PlaybackCommands.seek: {'pos': 1000},
      PlaybackCommands.next: {},
      PlaybackCommands.tracks: {},
      PlaybackCommands.audio: {'id': '2'},
      PlaybackCommands.subtitle: {'id': '3'},
      PlaybackCommands.speed: {'x': 125},
      PlaybackCommands.stop: {},
    };
    RemoteTextTargets.confirmOffer = (offer) async => true;
    addTearDown(RemoteTextTargets.reset);
    expect(calls.keys.toSet(), CompanionCommands.names.toSet());
    for (final e in calls.entries) {
      // Sin prisa: la TV frena a quien pide más de 20 órdenes por segundo.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final r = await c.call(e.key, e.value);
      expect(r['ok'], isTrue, reason: '${e.key}: $r');
      final wire = jsonEncode(r);
      for (final s in secrets) {
        expect(wire.contains(s), isFalse, reason: '«${e.key}» → $wire');
      }
    }
  });

  test('la TV avisa y el móvil lo recibe', () async {
    final c = await paired();
    final got = c.events.first;
    await tv.emit('player', {'code': 'paused', 'pos': 5});
    final e = await got.timeout(const Duration(seconds: 2));
    expect(e['ev'], 'player');
    expect((e['d'] as Map)['code'], 'paused');
  });

  test('«Olvidar este móvil» corta el canal y el pase deja de valer',
      () async {
    final c = await paired();
    tv.forgetAll();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final r = await c.call(PlaybackCommands.state);
    expect(r['ok'], isFalse);
    // Según pille el corte: canal ya cerrado, o la orden sin respuesta.
    expect(r['e'], anyOf(HandoffCode.unreachable, HandoffCode.timeout));
    final again = tv.client(trust);
    open.add(again);
    expect(await again.connect(tv.asDevice), HubLink.needsPin,
        reason: 'el pase guardado ya no vale: vuelve a pedir el código');
  });

  test('TV dormida: la orden contesta unreachable, no se queda colgada',
      () async {
    final c = await paired();
    await tv.stop();
    final watch = Stopwatch()..start();
    final r = await c.call(PlaybackCommands.toggle);
    expect(r['e'], HandoffCode.unreachable);
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    final again = tv.client(trust);
    open.add(again);
    expect(await again.connect(tv.asDevice), HubLink.unreachable);
  });

  test('una TV que tarda: el móvil deja de esperar y lo dice', () async {
    final c = tv.client(trust, replyTimeout: const Duration(milliseconds: 300));
    open.add(c);
    await c.connect(tv.asDevice);
    await c.pair('111111');
    tv.delay = const Duration(seconds: 1);
    final r = await c.call(PlaybackCommands.state);
    expect(r['ok'], isFalse);
  });

  test('una TV con la app antigua no anuncia órdenes', () async {
    await tv.stop();
    tv.commandsCap = false;
    await tv.start();
    final c = tv.client(trust);
    open.add(c);
    await c.connect(tv.asDevice);
    expect(await c.pair('111111'), HubLink.unsupported);
  });

  test('una orden que esta TV aún no tiene contesta unknown', () async {
    final c = await paired();
    expect((await c.call('player.futura'))['e'], CommandError.unknown);
  });

  test('la función apagada en la TV contesta off', () async {
    final c = await paired();
    tv.app.switchOn = false;
    expect((await c.call(TextCommands.state))['e'], CommandError.off);
  });

  test('con la TV cerrada con PIN contesta locked', () async {
    final c = await paired();
    tv.app.locked = true;
    expect((await c.call(NavCommands.key, {'key': 'ok'}))['e'],
        CommandError.locked);
    expect(tv.app.nav.pressed, isEmpty);
  });

  test('freno: demasiadas órdenes seguidas contestan rate', () async {
    await tv.stop();
    tv = TvDevice('Salón', 'tv-salon', pin: '111111', maxCallsPerSecond: 5);
    await tv.start();
    final c = await paired();
    final results = await Future.wait(
        [for (var i = 0; i < 12; i++) c.call(NavCommands.key, {'key': 'up'})]);
    expect(results.where((r) => r['e'] == CommandError.rate), isNotEmpty);
    expect(tv.app.nav.pressed.length, lessThan(12));
  });

  test('dos móviles a la vez: ninguna orden se pierde ni se duplica',
      () async {
    final a = await paired();
    final otherTrust = MemoryTrust();
    final b = tv.client(otherTrust, phone: 'Otro móvil');
    open.add(b);
    await b.connect(tv.asDevice);
    expect(await b.pair('111111'), HubLink.ready);
    final sent = <Future<Map<String, dynamic>>>[];
    for (var i = 0; i < 8; i++) {
      sent.add(a.call(NavCommands.key, {'key': 'up'}));
      sent.add(b.call(NavCommands.key, {'key': 'down'}));
    }
    final results = await Future.wait(sent);
    expect(results.every((r) => r['ok'] == true), isTrue);
    expect(tv.app.nav.pressed.where((k) => k == 'up').length, 8);
    expect(tv.app.nav.pressed.where((k) => k == 'down').length, 8);
  });
}
