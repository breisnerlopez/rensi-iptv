// La puerta HTTP, de verdad, en 127.0.0.1: emparejar desde un navegador,
// pedir órdenes por el socket y lo que un intruso NO puede hacer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/event_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_events.dart';
import 'package:rensi_iptv/services/local_hub/hub_gate.dart';
import 'package:rensi_iptv/services/local_hub/hub_pages.dart';
import 'package:rensi_iptv/services/local_hub/hub_sessions.dart';
import 'package:rensi_iptv/services/local_hub/lan_listener.dart';
import 'package:rensi_iptv/services/local_hub/local_hub.dart';

void main() {
  late LanListener lan;
  late HubGate gate;
  late HubSessions sessions;
  late AppCommands commands;
  late HttpClient http;
  late Uri base;
  late DateTime now;
  var on = true;
  final calls = <(String, CommandContext)>[];

  setUp(() async {
    on = true;
    calls.clear();
    now = DateTime(2027, 1, 1, 12);
    commands = AppCommands()
      ..register(AppCommand(
          name: 'player.pause',
          roles: CommandRoles.members,
          permission: HubPermission.control,
          run: (c, _) {
            calls.add(('player.pause', c));
            return const CommandResult.ok({'paused': true});
          }))
      ..register(AppCommand(
          name: 'item.open',
          roles: CommandRoles.everyone,
          run: (c, a) {
            calls.add(('item.open', c));
            return CommandResult.ok({'url': c.urlKey == null});
          }))
      ..register(AppCommand(
          name: 'backup.read',
          roles: CommandRoles.devices,
          run: (_, __) => const CommandResult.ok({'secreto': 1})));
    commands.registerAll(eventCommands(commands.events));
    commands.events
        .define(HubTopic.player, (c) => c.can(HubPermission.control));
    late final HubGate g;
    sessions = HubSessions(now: () => now, onRevoked: (t) => g.dropToken(t));
    gate = g = HubGate(
        commands: commands,
        sessions: sessions,
        enabled: () => on,
        now: () => now);
    lan = (await LanListener.open(addresses: [InternetAddress.loopbackIPv4]))!;
    lan.requests.listen(gate.handle);
    base = lan.bases().single;
    http = HttpClient();
  });

  tearDown(() async {
    http.close(force: true);
    await gate.close();
    await lan.close();
    commands.events.dispose();
  });

  String origin() => 'http://${base.host}:${base.port}';

  Future<(int, Map<String, dynamic>, String?)> post(String path, Object? body,
      {String? from, String? cookie, String type = 'application/json'}) async {
    final req = await http.postUrl(base.replace(path: path));
    req.headers.set('origin', from ?? origin());
    req.headers.set('content-type', type);
    if (cookie != null) req.headers.set('cookie', cookie);
    req.add(utf8.encode(body is String ? body : jsonEncode(body)));
    final res = await req.close();
    final text = await utf8.decodeStream(res);
    final set = res.headers[HttpHeaders.setCookieHeader]?.first;
    Map<String, dynamic> json = const {};
    try {
      json = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {}
    return (res.statusCode, json, set);
  }

  Future<String> pair({CommandRole role = CommandRole.web}) async {
    final invite = gate.invite(role: role);
    final (status, _, set) =
        await post('/api/v1/pair', {'s': invite.secret, 'name': 'Portátil'});
    expect(status, 200);
    return set!.split(';').first;
  }

  Future<WebSocket> socket(String cookie, {String? from}) => WebSocket.connect(
      'ws://${base.host}:${base.port}/api/v1/ws',
      headers: {'cookie': cookie, 'origin': from ?? origin()});

  Future<Map<String, dynamic>> ask(
      StreamIterator<dynamic> it, WebSocket ws, Map<String, dynamic> m) async {
    ws.add(jsonEncode(m));
    while (await it.moveNext()) {
      final j = jsonDecode(it.current as String) as Map<String, dynamic>;
      if (j['i'] == m['i']) return j;
    }
    throw StateError('cerrado');
  }

  group('emparejar', () {
    test('con el secreto del QR: cookie HttpOnly y Strict, papel web, un uso',
        () async {
      final invite = gate.invite();
      expect(invite.secret.length, greaterThanOrEqualTo(22)); // 128 bits
      expect(invite.uri(base).fragment, 's=${invite.secret}');
      expect(invite.uri(base).query, isEmpty, reason: 'no viaja al servidor');
      final (status, json, set) = await post(
          '/api/v1/pair', {'s': invite.secret, 'name': 'Por\u0000tátil\n\u202e  x'});
      expect(status, 200);
      expect((json['r'] as Map)['role'], 'web');
      expect((json['r'] as Map)['commands'], isNot(contains('backup.read')));
      expect(set, contains('HttpOnly'));
      expect(set, contains('SameSite=Strict'));
      final s = sessions.all.single;
      expect(s.role, CommandRole.web);
      expect(s.face, CommandFace.web);
      expect(s.name, 'Por tátil x');
      // El mismo secreto ya no vale.
      final (again, _, _) = await post('/api/v1/pair', {'s': invite.secret});
      expect(again, 403);
      expect(sessions.all, hasLength(1));
    });

    test('con el código escrito; cinco fallos queman la invitación', () async {
      final invite = gate.invite();
      final wrong = invite.code == '000000' ? '111111' : '000000';
      for (var i = 0; i < 5; i++) {
        expect((await post('/api/v1/pair', {'code': wrong})).$1, 403);
      }
      expect((await post('/api/v1/pair', {'code': invite.code})).$1, 403,
          reason: 'ya no vale ni el bueno');
      expect(sessions.isEmpty, isTrue);
    });

    test('freno por dirección: al séptimo intento del minuto, 429', () async {
      for (var i = 0; i < 6; i++) {
        gate.invite();
        await post('/api/v1/pair', {'code': 'x'});
      }
      final invite = gate.invite();
      expect((await post('/api/v1/pair', {'s': invite.secret})).$1, 429);
      now = now.add(const Duration(minutes: 2));
      expect((await post('/api/v1/pair', {'s': invite.secret})).$1, 200);
    });

    test('la invitación caduca', () async {
      final invite = gate.invite();
      now = now.add(const Duration(minutes: 6));
      final (status, json, _) = await post('/api/v1/pair', {'s': invite.secret});
      expect(status, 403);
      expect(json['e'], 'expired');
    });

    test('desde otra web (otro Origin) o sin Origin no se empareja', () async {
      final invite = gate.invite();
      expect(
          (await post('/api/v1/pair', {'s': invite.secret},
                  from: 'http://malo.example'))
              .$1,
          403);
      final req = await http.postUrl(base.replace(path: '/api/v1/pair'));
      req.write(jsonEncode({'s': invite.secret}));
      expect((await req.close()).statusCode, 403);
      expect(sessions.isEmpty, isTrue);
    });

    test('sin invitación en pantalla no hay nada que adivinar', () async {
      expect((await post('/api/v1/pair', {'code': '123456'})).$1, 403);
    });

    test('un cuerpo enorme o que no es JSON se rechaza sin más', () async {
      gate.invite();
      expect((await post('/api/v1/pair', 'x' * 5000)).$1, 400);
      expect((await post('/api/v1/pair', '[1]')).$1, 400);
    });
  });

  group('órdenes', () {
    test('un navegador emparejado pide órdenes con su papel; sin huellas de '
        'dirección por esta puerta', () async {
      final ws = await socket(await pair());
      final it = StreamIterator<dynamic>(ws);
      final r = await ask(it, ws, {'i': 1, 'm': 'item.open'});
      expect(r['ok'], isTrue);
      expect((r['r'] as Map)['url'], isTrue);
      expect(calls.single.$2.role, CommandRole.web);
      expect(calls.single.$2.face, CommandFace.web);
      expect(calls.single.$2.deviceName, 'Portátil');
      expect(
          (await ask(it, ws, {'i': 2, 'm': 'backup.read'}))['e'], 'forbidden');
      expect((await ask(it, ws, {'i': 3, 'm': 'no.existe'}))['e'], 'unknown');
      expect((await ask(it, ws, {'i': 4, 'm': 7}))['e'], 'bad');
      await ws.close();
    });

    test('una visita solo puede lo de las visitas', () async {
      final ws = await socket(await pair(role: CommandRole.guest));
      final it = StreamIterator<dynamic>(ws);
      expect((await ask(it, ws, {'i': 1, 'm': 'item.open'}))['ok'], isTrue);
      expect(
          (await ask(it, ws, {'i': 2, 'm': 'player.pause'}))['e'], 'forbidden');
      await ws.close();
    });

    test('sin cookie, con una inventada o desde otra web: no hay socket',
        () async {
      final cookie = await pair();
      for (final (c, from) in [
        ('${HubGate.cookieName}=inventada', null),
        ('otra=1', null),
        (cookie, 'http://malo.example'),
      ]) {
        await expectLater(socket(c, from: from), throwsA(anything),
            reason: '$c $from');
      }
    });

    test('el pase de un aparato con la app NO vale por la puerta sin cifrar',
        () async {
      sessions.add('pase-de-tv');
      await expectLater(
          socket('${HubGate.cookieName}=pase-de-tv'), throwsA(anything));
    });

    test('«Olvidar» corta el socket abierto y la cookie deja de valer',
        () async {
      final cookie = await pair();
      final ws = await socket(cookie);
      final done = ws.drain<void>();
      sessions.forget(sessions.all.single.id);
      await done.timeout(const Duration(seconds: 2));
      await expectLater(socket(cookie), throwsA(anything));
    });

    test('quitarle un permiso vale desde la siguiente orden', () async {
      final ws = await socket(await pair());
      final it = StreamIterator<dynamic>(ws);
      expect((await ask(it, ws, {'i': 1, 'm': 'player.pause'}))['ok'], isTrue);
      sessions.setAllowed(sessions.all.single.id, {HubPermission.send});
      expect(
          (await ask(it, ws, {'i': 2, 'm': 'player.pause'}))['e'], 'forbidden');
      await ws.close();
    });

    test('avisos: se suscribe y recibe {ev, d}; al irse deja de escuchar',
        () async {
      final ws = await socket(await pair());
      final got = <Map<String, dynamic>>[];
      final replies = StreamController<dynamic>();
      ws.listen((d) {
        final j = jsonDecode(d as String) as Map<String, dynamic>;
        j.containsKey('ev') ? got.add(j) : replies.add(d);
      });
      ws.add(jsonEncode({
        'i': 1,
        'm': EventCommands.subscribe,
        'a': {
          'topics': [HubTopic.player]
        }
      }));
      await replies.stream.first;
      await commands.events.publish(HubTopic.player, (c) => {'pos': 5});
      for (var i = 0; i < 100 && got.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(got.single, {
        'ev': 'player',
        'd': {'pos': 5}
      });
      await ws.close();
      for (var i = 0;
          i < 100 && commands.events.hasSubscribers(HubTopic.player);
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(commands.events.hasSubscribers(HubTopic.player), isFalse);
    });

    test('un pase sin el permiso del tema no puede suscribirse; y si se lo '
        'quitan después, deja de recibir', () async {
      final ws = await socket(await pair());
      final got = <Map<String, dynamic>>[];
      final replies = <Map<String, dynamic>>[];
      ws.listen((d) {
        final j = jsonDecode(d as String) as Map<String, dynamic>;
        (j.containsKey('ev') ? got : replies).add(j);
      });
      Future<void> settle(bool Function() ok) async {
        for (var i = 0; i < 100 && !ok(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      final id = sessions.all.single.id;
      sessions.setAllowed(id, {});
      ws.add(jsonEncode({
        'i': 1,
        'm': EventCommands.subscribe,
        'a': {
          'topics': [HubTopic.player]
        }
      }));
      await settle(() => replies.length == 1);
      expect(replies.single['e'], 'forbidden');

      sessions.setAllowed(id, {HubPermission.control});
      ws.add(jsonEncode({
        'i': 2,
        'm': EventCommands.subscribe,
        'a': {
          'topics': [HubTopic.player]
        }
      }));
      await settle(() => replies.length == 2);
      expect(replies.last['ok'], isTrue);
      await commands.events.publish(HubTopic.player, (c) => {'pos': 1});
      await settle(() => got.isNotEmpty);
      expect(got, hasLength(1));
      sessions.setAllowed(id, {HubPermission.send});
      await commands.events.publish(HubTopic.player, (c) => {'pos': 2});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(got, hasLength(1));
      await ws.close();
    });

    test('apagar el interruptor corta los sockets ya abiertos: ni órdenes ni '
        'avisos', () async {
      final ws = await socket(await pair());
      final frames = <Map<String, dynamic>>[];
      final closed = Completer<void>();
      ws.listen((d) => frames.add(jsonDecode(d as String) as Map<String, dynamic>),
          onDone: closed.complete);
      ws.add(jsonEncode({
        'i': 1,
        'm': EventCommands.subscribe,
        'a': {
          'topics': [HubTopic.player]
        }
      }));
      for (var i = 0; i < 100 && frames.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      on = false;
      await commands.events.publish(HubTopic.player, (c) => {'pos': 9});
      ws.add(jsonEncode({'i': 2, 'm': 'item.open'}));
      await closed.future.timeout(const Duration(seconds: 2));
      expect(frames, hasLength(1), reason: 'solo la respuesta de antes');
      expect(calls, isEmpty);
    });

    test('LocalHub.sync con el interruptor apagado cierra los sockets',
        () async {
      var web = true;
      final hub = LocalHub(
          commands: commands,
          sessions: sessions,
          webEnabled: () => web,
          port: 0,
          addresses: [InternetAddress.loopbackIPv4]);
      addTearDown(hub.stop);
      final invite = (await hub.invite())!;
      final req = await http.postUrl(invite.uri.replace(path: '/api/v1/pair', fragment: ''));
      final o = 'http://${invite.uri.host}:${invite.uri.port}';
      req.headers
        ..set('origin', o)
        ..set('content-type', 'application/json');
      req.add(utf8.encode(jsonEncode({'code': invite.code})));
      final res = await req.close();
      expect(res.statusCode, 200);
      final cookie = res.headers[HttpHeaders.setCookieHeader]!.first.split(';').first;
      await res.drain<void>();
      final ws = await WebSocket.connect(
          'ws://${invite.uri.host}:${invite.uri.port}/api/v1/ws',
          headers: {'cookie': cookie, 'origin': o});
      final done = ws.drain<void>();
      hub.closeInvite();
      web = false;
      await hub.sync();
      await done.timeout(const Duration(seconds: 2));
      expect(hub.listening, isFalse);
    });

    test('volver a emparejar desde un navegador con pase retira el viejo; '
        'una cookie con el pase de un aparato no retira nada', () async {
      final first = await pair();
      final invite = gate.invite();
      final (status, _, set) =
          await post('/api/v1/pair', {'s': invite.secret}, cookie: first);
      expect(status, 200);
      expect(sessions.all, hasLength(1));
      expect(set!.split(';').first, isNot(first));
      sessions.add('pase-de-tv');
      final again = gate.invite();
      await post('/api/v1/pair', {'s': again.secret},
          cookie: '${HubGate.cookieName}=pase-de-tv');
      expect(sessions.find('pase-de-tv'), isNotNull);
    });

    test('/api/v1/me: 200 con pase, 401 olvidado, 404 apagado', () async {
      gate.deviceName = () => 'Salón';
      Future<(int, String)> me(String? cookie) async {
        final req = await http.getUrl(base.replace(path: '/api/v1/me'));
        if (cookie != null) req.headers.set('cookie', cookie);
        final res = await req.close();
        return (res.statusCode, await utf8.decodeStream(res));
      }

      final cookie = await pair();
      final (status, body) = await me(cookie);
      expect(status, 200);
      final r = (jsonDecode(body) as Map)['r'] as Map;
      expect(r['role'], 'web');
      expect(r['tv'], 'Salón');
      expect(r['commands'], isNot(contains('backup.read')));
      expect(body, isNot(contains(cookie.split('=').last)));
      expect((await me(null)).$1, 401);
      sessions.add('pase-de-tv');
      expect((await me('${HubGate.cookieName}=pase-de-tv')).$1, 401);
      sessions.forget(sessions.all.first.id);
      expect((await me(cookie)).$1, 401);
      on = false;
      expect((await me(cookie)).$1, 404);
    });

    test('un mismo pase no acapara la puerta: dos pestañas como mucho',
        () async {
      final cookie = await pair();
      final a = await socket(cookie), b = await socket(cookie);
      await expectLater(socket(cookie), throwsA(anything));
      await a.close();
      await b.close();
    });

    test('canario: una orden con algo del proveedor no sale por el socket',
        () async {
      commands
        ..secrets = (() => ['clave-canario-9'])
        ..register(AppCommand(
            name: 'fuga.total',
            roles: CommandRoles.everyone,
            run: (_, __) => const CommandResult.ok(
                {'u': 'http://proveedor.example/live/u/clave-canario-9/1.ts'})));
      final ws = await socket(await pair());
      final it = StreamIterator<dynamic>(ws);
      ws.add(jsonEncode({'i': 1, 'm': 'fuga.total'}));
      await it.moveNext();
      expect(it.current, isNot(contains('canario')));
      expect(it.current, isNot(contains('://')));
      expect((jsonDecode(it.current as String) as Map)['e'], 'failed');
      await ws.close();
    });

    test('app cerrada con PIN: por la web tampoco', () async {
      commands.locked = () async => true;
      final ws = await socket(await pair());
      final it = StreamIterator<dynamic>(ws);
      expect((await ask(it, ws, {'i': 1, 'm': 'item.open'}))['e'], 'locked');
      expect(calls, isEmpty);
      await ws.close();
    });

    test('demasiadas órdenes seguidas: se frenan', () async {
      final ws = await socket(await pair());
      final out = <Map<String, dynamic>>[];
      final all = Completer<void>();
      ws.listen((d) {
        out.add(jsonDecode(d as String) as Map<String, dynamic>);
        if (out.length == 30) all.complete();
      });
      for (var i = 1; i <= 30; i++) {
        ws.add(jsonEncode({'i': i, 'm': 'item.open'}));
      }
      await all.future.timeout(const Duration(seconds: 5));
      expect(out.where((r) => r['e'] == 'rate'), hasLength(10));
      await ws.close();
    });

    test('apagado en Ajustes: no hay nada', () async {
      final cookie = await pair();
      on = false;
      gate.invite();
      expect((await post('/api/v1/pair', {'code': 'x'})).$1, 404);
      await expectLater(socket(cookie), throwsA(anything));
    });

    test('salir olvida este navegador', () async {
      final cookie = await pair();
      expect((await post('/api/v1/leave', {}, cookie: cookie)).$1, 200);
      expect(sessions.isEmpty, isTrue);
    });
  });

  group('página de un solo uso', () {
    Future<(int, String)> get(Uri u) async {
      final res = await (await http.getUrl(u)).close();
      return (res.statusCode, await utf8.decodeStream(res));
    }

    test('se sirve en una ruta al azar, acepta un envío y desaparece',
        () async {
      final got = <Map<String, String>>[];
      final s = gate.publishOnce(
          base: base,
          page: const OneTimePage(
              html: '<form method=post><input name=key></form>',
              fields: {'key': 64}),
          onSubmit: (f) async {
            got.add(f);
            return const OneTimeReply.done('<p>hecho</p>');
          })!;
      expect(s.address.pathSegments.last.length, greaterThanOrEqualTo(22));
      expect((await get(s.address)).$2, contains('<form'));
      expect((await get(base.replace(path: '/o/otra-ruta'))).$1, 404);
      final (status, _, _) = await post(
          s.address.path, 'key=abc&colado=1&otro=${'x' * 10}',
          type: 'application/x-www-form-urlencoded');
      expect(status, 200);
      expect(got.single, {'key': 'abc'}, reason: 'solo lo declarado');
      expect((await get(s.address)).$1, 404, reason: 'un uso');
      await s.closed;
    });

    test('intentos contados, otra web no puede enviar, y caduca sola',
        () async {
      var n = 0;
      final s = gate.publishOnce(
          base: base,
          page: const OneTimePage(html: 'x', fields: {'code': 8}),
          maxTries: 2,
          life: const Duration(minutes: 1),
          onSubmit: (f) async {
            n++;
            return const OneTimeReply.retry('code');
          })!;
      const form = 'application/x-www-form-urlencoded';
      expect(
          (await post(s.address.path, 'code=1',
                  type: form, from: 'http://malo.example'))
              .$1,
          403);
      expect((await post(s.address.path, '{"code":1}')).$1, 403,
          reason: 'solo formularios');
      expect(n, 0);
      expect((await post(s.address.path, 'code=1', type: form)).$1, 422);
      expect((await post(s.address.path, 'code=2', type: form)).$1, 422);
      expect((await post(s.address.path, 'code=3', type: form)).$1, 404,
          reason: 'agotada');
      expect(n, 2);

      final t = gate.publishOnce(
          base: base,
          page: const OneTimePage(html: 'x'),
          life: const Duration(minutes: 1),
          onSubmit: (_) async => const OneTimeReply.done())!;
      now = now.add(const Duration(minutes: 2));
      expect((await get(t.address)).$1, 404);
    });

    test('un reintento con página: el navegador ve el formulario otra vez, en '
        'la misma dirección y con las mismas cabeceras', () async {
      final s = gate.publishOnce(
          base: base,
          page: const OneTimePage(html: '<form>uno</form>', fields: {'code': 8}),
          maxTries: 2,
          onSubmit: (f) async => f['code'] == 'bien'
              ? const OneTimeReply.done()
              : const OneTimeReply.retry('badCode', '<form>otra vez</form>'))!;
      Future<HttpClientResponse> send(String body) async {
        final req = await http.postUrl(s.address);
        req.headers
          ..set('origin', origin())
          ..set('content-type', 'application/x-www-form-urlencoded');
        req.write(body);
        return req.close();
      }

      final res = await send('code=mal');
      expect(res.statusCode, 422);
      expect(res.headers.contentType!.mimeType, 'text/html');
      expect(res.headers.value('content-security-policy'),
          contains("default-src 'none'"));
      expect(res.headers.value('cache-control'), 'no-store');
      expect(await utf8.decodeStream(res), '<form>otra vez</form>');
      expect((await get(s.address)).$1, 200, reason: 'sigue viva');
      // Cuenta el intento: era el primero de dos; el bueno aún entra.
      final ok = await send('code=bien');
      expect(ok.statusCode, 204);
      await ok.drain<void>();
      expect((await get(s.address)).$1, 404);
    });

    test('un campo más largo que su tope se descarta entero, no se recorta',
        () async {
      final got = <Map<String, String>>[];
      final s = gate.publishOnce(
          base: base,
          page: const OneTimePage(html: 'x', fields: {'code': 4, 'nick': 8}),
          onSubmit: (f) async {
            got.add(f);
            return const OneTimeReply.done();
          })!;
      await post(s.address.path, 'code=12345&nick=Ana',
          type: 'application/x-www-form-urlencoded');
      expect(got.single, {'nick': 'Ana'});
    });

    test('doble envío: mientras se atiende uno, el otro recibe 403 sin llamar '
        'ni gastar intento', () async {
      var n = 0;
      final gateOpen = Completer<void>();
      final s = gate.publishOnce(
          base: base,
          page: const OneTimePage(html: 'x', fields: {'code': 8}),
          maxTries: 1,
          onSubmit: (f) async {
            n++;
            await gateOpen.future;
            return const OneTimeReply.done();
          })!;
      const form = 'application/x-www-form-urlencoded';
      final first = post(s.address.path, 'code=1', type: form);
      for (var i = 0; i < 100 && n == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect((await post(s.address.path, 'code=1', type: form)).$1, 403);
      gateOpen.complete();
      expect((await first).$1, 204);
      expect(n, 1);
    });

    test('como mucho cuatro a la vez; lo enviado no vuelve en la respuesta',
        () async {
      final all = [
        for (var i = 0; i < 5; i++)
          gate.publishOnce(
              base: base,
              page: const OneTimePage(html: 'x', fields: {'key': 64}),
              onSubmit: (_) async => throw StateError('clave-super-secreta'))
      ];
      expect(all.take(4), everyElement(isNotNull));
      expect(all.last, isNull);
      final req = await http.postUrl(all.first!.address);
      req.headers
        ..set('origin', origin())
        ..set('content-type', 'application/x-www-form-urlencoded');
      req.write('key=clave-super-secreta');
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      expect(res.statusCode, 422);
      expect(body, isNot(contains('clave-super-secreta')));
      expect(res.headers.value('cache-control'), 'no-store');
    });
  });

  group('LocalHub', () {
    test('solo escucha mientras hace falta: invitación, página publicada o un '
        'navegador con pase y el interruptor encendido', () async {
      var web = false;
      final hub = LocalHub(
          commands: AppCommands(),
          sessions: sessions,
          webEnabled: () => web,
          port: 0,
          addresses: [InternetAddress.loopbackIPv4]);
      addTearDown(hub.stop);
      await hub.sync();
      expect(hub.listening, isFalse);
      expect(await hub.invite(), isNull, reason: 'apagado');

      web = true;
      final invite = (await hub.invite())!;
      expect(hub.listening, isTrue);
      expect(invite.uri.fragment, startsWith('s='));
      expect(invite.code, hasLength(6));
      hub.closeInvite();
      await hub.sync();
      expect(hub.listening, isFalse);

      sessions.add('w', role: CommandRole.web, face: CommandFace.web);
      await hub.sync();
      expect(hub.listening, isTrue);
      web = false;
      await hub.sync();
      expect(hub.listening, isFalse);

      // Una página de un solo uso no depende del interruptor del navegador.
      final page = (await hub.publishOnce(
          page: const OneTimePage(html: 'x'),
          onSubmit: (_) async => const OneTimeReply.done()))!;
      expect(hub.listening, isTrue);
      await page.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await hub.sync();
      expect(hub.listening, isFalse);
    });
  });

  group('HubPages', () {
    test('solo rutas exactas; «/» es el índice; CSP con el socket de ESTA '
        'dirección', () async {
      gate.pages = HubPages({
        '/index.html': HubPage('text/html; charset=utf-8', utf8.encode('<p>hola')),
        '/app.js': HubPage('text/javascript', utf8.encode('1')),
      }).call;
      Future<HttpClientResponse> get(String path) async =>
          (await http.getUrl(Uri.parse('${base.toString()}$path'))).close();
      final index = await get('/');
      expect(index.statusCode, 200);
      expect(index.headers.contentType!.mimeType, 'text/html');
      final csp = index.headers.value('content-security-policy')!;
      expect(csp, contains("connect-src 'self' ws://${base.host}:${base.port};"));
      expect(csp, contains("default-src 'none'"));
      expect(index.headers.value('cache-control'), 'no-store');
      expect(await utf8.decodeStream(index), '<p>hola');
      for (final path in [
        '/app.js/',
        '/x/../app.js',
        '/APP.JS',
        '//app.js',
        '/%2e%2e/app.js',
        '/otro.js',
        '/api/x',
      ]) {
        final res = await get(path);
        // `/x/../app.js` lo normaliza el cliente: llega `/app.js`, que sí existe.
        // y `%2e%2e` igual. No hay disco detrás: lo que no es una clave exacta
        // del mapa no existe.
        expect(res.statusCode,
            path == '/x/../app.js' || path == '/%2e%2e/app.js' ? 200 : 404,
            reason: path);
        await res.drain<void>();
      }
      // Comprimido solo si el navegador lo pide y compensa.
      gate.pages = HubPages({
        '/index.html': HubPage('text/html', utf8.encode('a' * 5000)),
      }).call;
      final client = HttpClient()..autoUncompress = false;
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(base);
      req.headers.set('accept-encoding', 'gzip');
      final packed = await req.close();
      expect(packed.headers.value('content-encoding'), 'gzip');
      final body = await packed.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(body.length, lessThan(500));
      expect(utf8.decode(gzip.decode(body)), 'a' * 5000);
      final plainReq = await client.getUrl(base);
      plainReq.headers.removeAll('accept-encoding');
      final plain = await plainReq.close();
      expect(plain.headers.value('content-encoding'), isNull);
      await plain.drain<void>();
      on = false;
      expect((await get('/')).statusCode, 404);
    });
  });
}
