// Paridad de la cara web: las órdenes que la página llama contestan lo mismo
// por la puerta HTTP (navegador, 127.0.0.1) que pedidas directamente al
// registro, que es lo que hacen la app del móvil y la otra TV por la puerta
// cifrada. Dos instancias: la «TV» (puerta + órdenes) y el navegador.
//
// La segunda mitad lanza la página de verdad (`assets/companion/enlace.js`)
// con Node contra esa misma puerta; se salta si no hay Node.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_send_commands.dart';

import '../commands/areas/companion_fakes.dart';
import 'pagina_soporte.dart';

/// La batería: todo lo que la página pide, en un orden que tiene sentido.
List<(String, Map<String, dynamic>)> battery() {
  final movie = movieRef().toJson();
  final show = {'sid': '77', 'src': source};
  return [
    ('text.state', {}),
    ('text.set', {'value': 'dune'}),
    ('text.state', {}),
    ('text.submit', {}),
    ('search.query', {'q': 'dune', 'type': 'vod', 'limit': 12}),
    ('search.query', {'q': 'sever', 'type': 'show', 'limit': 12}),
    ('search.query', {'q': 'zzz', 'type': 'live', 'limit': 12}),
    ('search.query', {'q': 'dune', 'type': 'nada'}),
    ('search.episodes', {'show': show}),
    ('search.episodes', {'show': {'sid': 'no-existe', 'src': source}}),
    ('library.continue', {'limit': 20}),
    ('library.later', {'limit': 40}),
    ('library.saved', {'ref': movie}),
    ('library.save', {'ref': movie, 'on': true}),
    ('library.later', {'limit': 40}),
    ('item.detail', {'ref': movie}),
    ('item.detail', {'show': show}),
    ('player.state', {}),
    ('player.toggle', {'play': false}),
    ('item.watch', {'ref': movie, 'pos': 60000}),
    ('player.state', {}),
    ('player.toggle', {'play': false}),
    ('player.toggle', {'play': true}),
    ('player.seek', {'by': 10000}),
    ('player.seek', {'pos': 120000}),
    ('player.seek', {}),
    ('player.tracks', {}),
    ('player.audio', {'id': 'no-existe'}),
    ('player.subtitle', {'id': ''}),
    ('player.speed', {'x': 150}),
    ('player.speed', {'x': 151}),
    ('player.next', {}),
    ('nav.key', {'key': 'up'}),
    ('nav.key', {'key': 'ok'}),
    ('nav.key', {'key': 'nada'}),
    ('item.detail', {'ref': movie}),
    ('handoff.targets', {}),
    ('handoff.send', {'id': OtherTvs.bedroom}),
    ('handoff.send', {'id': 'ffffffffffffffff'}),
    ('handoff.send', {'id': '192.0.2.7'}),
    ('handoff.send', {}),
    ('player.stop', {}),
    ('player.state', {}),
    ('no.existe', {}),
  ];
}

Map<String, dynamic> plain(Map<String, dynamic> j) =>
    jsonDecode(jsonEncode(j)) as Map<String, dynamic>;

void main() {
  late PageTv tv;
  late PageBrowser browser;

  setUp(() async {
    tv = await PageTv.start();
    browser = PageBrowser(tv);
  });

  tearDown(() async {
    await browser.close();
    await tv.stop();
  });

  /// La misma batería pedida al registro sin puerta, en una TV gemela.
  Future<List<Map<String, dynamic>>> direct(CommandRole role) async {
    final twin = FakeTv();
    final commands = AppCommands()..registerAll(twin.commands);
    commands.registerAll(handoffSendCommands(OtherTvs()));
    final out = <Map<String, dynamic>>[];
    for (final (name, args) in battery()) {
      final r = await commands.dispatch(
          CommandContext(role: role, face: CommandFace.web, deviceName: 'Portátil'),
          name,
          args);
      out.add(plain(r.toJson()));
    }
    return out;
  }

  test('al emparejar, la TV dice el papel y las órdenes que la página usa',
      () async {
    final json = await browser.pair();
    final r = json['r'] as Map;
    expect(r['role'], 'web');
    final names = (r['commands'] as List).cast<String>().toSet();
    final used = battery().map((b) => b.$1).toSet()..remove('no.existe');
    expect(names.containsAll(used), isTrue,
        reason: 'faltan: ${used.difference(names)}');
    expect(names, containsAll(['text.offer', 'events.subscribe']));
    expect(names, containsAll(['handoff.targets', 'handoff.send']));
  });

  test('«Pasar a la otra TV»: lo que la página espera es lo que la TV contesta',
      () async {
    await browser.pair();
    await browser.open();
    final targets = await browser.call('handoff.targets', {});
    expect(targets['ok'], true, reason: '$targets');
    expect((targets['r'] as Map)['items'], [
      {'id': OtherTvs.bedroom, 'name': 'Dormitorio'}
    ]);
    final moved = await browser.call('handoff.send', {'id': OtherTvs.bedroom});
    expect(moved['ok'], true, reason: '$moved');
    expect((moved['r'] as Map)['code'], 'moved');
    expect((await browser.call('handoff.send', {'id': 'ffffffffffffffff'}))['e'],
        'unreachable');
    expect((await browser.call('handoff.send', {'id': '192.0.2.7'}))['e'],
        CommandError.bad);
  });

  test('papel web: la misma batería contesta igual por la puerta HTTP',
      () async {
    await browser.pair();
    await browser.open();
    final expected = await direct(CommandRole.web);
    final b = battery();
    var oks = 0;
    for (var i = 0; i < b.length; i++) {
      final got = await browser.call(b[i].$1, b[i].$2);
      expect(got, expected[i], reason: '#$i ${b[i].$1} ${b[i].$2}');
      if (got['ok'] == true) oks++;
    }
    // No es paridad de errores: la mayoría de la batería funciona de verdad.
    expect(oks, greaterThan(b.length ~/ 2));
    // Y la TV hizo lo pedido.
    expect(tv.tv.field!.value, 'dune');
    expect(tv.tv.field!.submitted, 1);
    expect(tv.tv.field!.writers, contains('Portátil'));
    expect(tv.tv.catalog.watched.single.posMs, 60000);
    expect(tv.tv.nav.pressed, ['up', 'ok']);
    expect(tv.tv.player.stopped, 1);
  });

  test('papel visita: igual por las dos puertas, y sin historial ni cruceta',
      () async {
    await browser.pair(role: CommandRole.guest);
    await browser.open();
    final expected = await direct(CommandRole.guest);
    final b = battery();
    final forbidden = <String>{};
    for (var i = 0; i < b.length; i++) {
      final got = await browser.call(b[i].$1, b[i].$2);
      expect(got, expected[i], reason: '#$i ${b[i].$1}');
      if (got['e'] == CommandError.forbidden) forbidden.add(b[i].$1);
    }
    expect(forbidden, containsAll([
      'nav.key', 'item.detail', 'library.continue', 'library.later',
      'library.save', 'library.saved', 'player.stop', 'player.tracks',
      'player.audio', 'player.subtitle', 'player.speed',
      'handoff.targets', 'handoff.send',
    ]));
    // Lo que la página enseña a una visita, sí puede.
    for (final name in [
      'text.state', 'text.set', 'search.query', 'search.episodes',
      'item.watch', 'player.state', 'player.toggle', 'player.seek', 'player.next',
    ]) {
      expect(forbidden, isNot(contains(name)), reason: name);
    }
  });

  test('canario: nada de lo que llega al navegador lleva datos del proveedor',
      () async {
    await browser.pair();
    await browser.open();
    for (final (name, args) in battery()) {
      await browser.call(name, args);
    }
    for (final type in ['vod', 'show', 'live']) {
      await browser.call('search.query', {'q': 'e', 'type': type, 'limit': 40});
    }
    expect(browser.received, isNotEmpty);
    for (final frame in browser.received) {
      for (final secret in secrets) {
        expect(frame, isNot(contains(secret)));
      }
      // Ninguna dirección que no sea una carátula pública.
      for (final m in RegExp(r'https?://[^"\\]+').allMatches(frame)) {
        expect(m.group(0), startsWith('https://image.tmdb.org/'));
      }
    }
  });

  test('clave: la página no puede escribirla; solo ofrecerla, con OK en la TV',
      () async {
    tv.tv.field = FakeField(label: 'Clave', secret: true, value: 'de-antes');
    await browser.pair();
    await browser.open();
    final state = await browser.call('text.state');
    expect((state['r'] as Map)['secret'], true);
    expect((state['r'] as Map).containsKey('value'), isFalse);
    expect((await browser.call('text.set', {'value': 'x'}))['e'], 'secret');
    expect(tv.tv.field!.value, 'de-antes');
    // Sin nadie que pregunte en la TV, la oferta no entra.
    final offer = await browser.call('text.offer', {'value': 'nueva'});
    expect(offer['ok'], false);
    expect(tv.tv.field!.value, 'de-antes');
    for (final frame in browser.received) {
      expect(frame, isNot(contains('de-antes')));
    }
  });

  test('la página de verdad (Node) contra la puerta de verdad', () async {
    final node = await Process.run('node', ['--version']).then((r) => r.exitCode == 0,
        onError: (_) => false);
    if (!node) {
      markTestSkipped('sin Node en esta máquina');
      return;
    }
    final invite = tv.gate.invite();
    final b = battery();
    final process = await Process.start('node', [
      'test/companion_page/contra_puerta.mjs',
      tv.origin,
      invite.secret,
    ]);
    process.stdin.write(jsonEncode([
      for (final (name, args) in b) {'m': name, 'a': args}
    ]));
    await process.stdin.close();
    final out = await utf8.decodeStream(process.stdout);
    final err = await utf8.decodeStream(process.stderr);
    expect(await process.exitCode, 0, reason: err);
    final report = jsonDecode(out) as Map<String, dynamic>;
    expect(report['fase'], 'lista');
    expect(report['papel'], 'web');
    expect(report['tv'], 'Salón');
    final expected = await direct(CommandRole.web);
    final got = (report['respuestas'] as List).cast<Map<String, dynamic>>();
    expect(got, hasLength(b.length));
    for (var i = 0; i < b.length; i++) {
      final want = expected[i];
      // La página normaliza: siempre `r` (vacío si no hay) y `e` nulo si fue bien.
      expect(got[i]['ok'], want['ok'], reason: '#$i ${b[i].$1}');
      expect(got[i]['e'], want['e'], reason: '#$i ${b[i].$1}');
      expect(got[i]['r'], want['r'] ?? const {}, reason: '#$i ${b[i].$1}');
    }
    // Y al salir, la TV ya no recuerda a ese navegador.
    expect(report['trasSalir'], 'fuera');
    expect(tv.sessions.all, isEmpty);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
