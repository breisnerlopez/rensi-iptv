import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/screens/onboarding/account_check.dart';
import 'package:rensi_iptv/screens/onboarding/local_setup_server.dart';

const pageTexts = SetupPageTexts(
  language: 'es',
  rtl: false,
  title: 'Título </script><b>',
  intro: 'i',
  code: 'c',
  addList: 'a',
  name: 'n',
  url: 'u',
  username: 'us',
  password: 'pa',
  m3u: 'm',
  send: 'e',
  restore: 'r',
  backupPassword: 'bp',
  chooseFile: 'f',
  working: 'w',
  done: '</script>',
  errors: {'other': 'o'}, //
);

void main() {
  late LocalSetupServer server;
  final lists = <SetupRequest>[];
  final backups = <(int, String)>[];
  final codes = <String>[];
  String? answer;
  var visits = 0;

  setUp(() async {
    HttpOverrides.global = null;
    lists.clear();
    backups.clear();
    codes.clear();
    answer = null;
    visits = 0;
    server = await LocalSetupServer.start(
      texts: pageTexts,
      address: InternetAddress.loopbackIPv4,
      onPlaylist: (r) async {
        lists.add(r);
        return answer;
      },
      onBackup: (Uint8List b, String p) async {
        backups.add((b.length, p));
        return answer;
      },
      onVisit: () => visits++,
      onCodeChanged: codes.add,
    );
  });
  tearDown(() => server.close());

  Future<(int, String?)> send(
    String path,
    Object body, {
    String? code,
    Map<String, String> headers = const {},
  }) async {
    final r = await http.post(
      server.uri.replace(path: path),
      headers: {'x-codigo': code ?? server.code, ...headers},
      body: body,
    );
    return (
      r.statusCode,
      (jsonDecode(r.body) as Map<String, dynamic>)['error'] as String?,
    );
  }

  String wrongCode() => server.code == '0000' ? '1111' : '0000';

  test('la página se abre, avisa de la visita y escapa los textos', () async {
    final r = await http.get(server.uri);
    expect(r.statusCode, 200);
    expect(visits, 1);
    expect(r.body, isNot(contains('<b>')));
    expect('</script>'.allMatches(r.body), hasLength(1));
    // El código no viaja en la página: solo se ve en la TV.
    expect(r.body, isNot(contains(server.code)));
    expect(server.qrUri.fragment, server.code);
  });

  test('el formulario crea la lista', () async {
    final result = await send('/lista', {
      'type': 'xtream',
      'name': 'Casa',
      'url': 'panel.example:8080/',
      'username': ' ana ',
      'password': 'c&l=ave',
    });
    expect(result, (200, null));
    final r = lists.single;
    expect(r.isXtream, isTrue);
    expect(r.url, 'http://panel.example:8080');
    expect(r.username, 'ana');
    expect(r.password, 'c&l=ave');
  });

  test('un error de la cuenta llega al teléfono y se puede corregir', () async {
    answer = 'credentials';
    const form = {'url': 'http://a.b', 'username': 'u', 'password': 'p'};
    expect(await send('/lista', form), (200, 'credentials'));
    answer = null;
    expect(await send('/lista', form), (200, null));
  });

  test('sin el código de la TV no entra nada', () async {
    const form = {'url': 'http://a.b', 'username': 'u', 'password': 'p'};
    expect(await send('/lista', form, code: wrongCode()), (403, 'code'));
    expect(await send('/copia', 'x', code: wrongCode()), (403, 'code'));
    final r = await http.post(server.uri.replace(path: '/lista'), body: form);
    expect(r.statusCode, 403);
    expect(lists, isEmpty);
    expect(backups, isEmpty);
  });

  test('probar códigos no lleva a ninguna parte', () async {
    final old = server.code;
    final clock = Stopwatch()..start();
    var tried = 0, refused = 0;
    while (clock.elapsedMilliseconds < 2500) {
      final r = await send('/lista', const <String, String>{}, code: 'mal');
      r.$1 == 403 ? tried++ : refused++;
    }
    // Tres seguidos, y después al segundo y a los dos segundos.
    expect(tried, inInclusiveRange(3, 5));
    expect(refused, greaterThan(20));
    // Durante la espera ni el bueno entra: no se puede saber si acertó.
    expect(await send('/lista', const <String, String>{}), (429, 'busy'));
    expect(lists, isEmpty);
    expect(old, hasLength(4));
  });

  test('campos que faltan', () async {
    expect((await send('/lista', {'url': 'no vale'})).$2, 'url');
    expect((await send('/lista', {'url': 'ftp://a.b'})).$2, 'url');
    expect((await send('/lista', {'url': 'http://a.b'})).$2, 'username');
    expect(
      (await send('/lista', {'url': 'http://a.b', 'username': 'u'})).$2,
      'password',
    );
    expect(lists, isEmpty);
  });

  test('subir una copia, con contraseña', () async {
    expect(
      await send('/copia', 'contenido', headers: {'x-clave': 'cl%C3%A1ve'}),
      (200, null),
    );
    expect(backups, [(9, 'cláve')]);
    expect((await send('/copia', '')).$2, 'file');
  });

  test('otras rutas no existen', () async {
    expect((await http.get(server.uri.replace(path: '/etc'))).statusCode, 404);
  });

  group('lo que la gente pega en «Dirección»', () {
    SetupRequest form(String url, {String type = 'xtream'}) =>
        SetupRequest.fromForm({'url': url, 'type': type});

    test('una dirección get.php es una cuenta Xtream', () {
      final r = form(
        'http://p.example:80/get.php?username=ana&password=x1&type=m3u',
      );
      expect(r.isXtream, isTrue);
      expect(r.url, 'http://p.example:80'.replaceAll(':80', ''));
      expect(r.username, 'ana');
      expect(r.password, 'x1');
      expect(r.invalidField, isNull);
    });

    test('un .m3u sin marcar la casilla sigue siendo M3U, entero', () {
      final r = form('https://p.example/lista.m3u?k=1');
      expect(r.isXtream, isFalse);
      expect(r.invalidField, isNull);
    });

    test('M3U marcado: la dirección no se toca', () {
      const url = 'http://p.example/get.php?username=a&password=b';
      expect(form(url, type: 'm3u').url, url);
    });
  });

  group('comprobar la cuenta', () {
    Future<String?> check(int status, Object body) => checkXtreamAccount(
      const SetupRequest(
        isXtream: true,
        name: 'n',
        url: 'http://a.b',
        username: 'u',
        password: 'p',
      ),
      client: MockClient(
        (_) async =>
            http.Response(body is String ? body : jsonEncode(body), status),
      ),
    );
    Map<String, Object> user(Object auth, String status) => {
      'user_info': {'auth': auth, 'status': status},
    };

    test('cada fallo con su motivo', () async {
      expect(await check(200, user(1, 'Active')), isNull);
      expect(await check(200, user(0, '')), 'credentials');
      expect(await check(200, user('1', 'Expired')), 'expired');
      expect(await check(200, user(1, 'Banned')), 'expired');
      expect(await check(403, ''), 'credentials');
      expect(await check(500, ''), 'panel');
      expect(await check(200, '<html>'), 'panel');
      expect(await check(200, <String, String>{}), 'panel');
    });

    test('no responde', () async {
      Future<String?> run(MockClientHandler h) => checkXtreamAccount(
        const SetupRequest(isXtream: true, name: 'n', url: 'http://a.b'),
        client: MockClient(h),
        timeout: const Duration(milliseconds: 30),
      );
      expect(await run((_) => throw http.ClientException('x')), 'unreachable');
      expect(
        await run(
          (_) => Future.delayed(
            const Duration(milliseconds: 200),
            () => http.Response('', 200),
          ),
        ),
        'timeout',
      );
    });
  });
}
