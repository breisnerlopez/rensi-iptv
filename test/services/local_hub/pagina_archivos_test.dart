// La puerta HTTP sirve la página del móvil (`assets/companion`) tal como va
// empaquetada: cada archivo con su tipo, nada más que esos archivos, con una
// política que no deja cargar nada de fuera, y dentro del peso acordado.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'pagina_soporte.dart';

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

  Future<(int, String, HttpHeaders)> get(String path) async {
    final res = await browser.get(path);
    return (res.statusCode, await utf8.decodeStream(res), res.headers);
  }

  test('el manifiesto nombra exactamente los archivos que hay', () {
    final onDisk = Directory(pageRoot)
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path.substring(pageRoot.length).replaceAll('\\', '/'))
        .where((p) => p != '/manifest.json')
        .toSet();
    expect(pageManifest().keys.toSet(), onDisk);
  });

  test('pubspec.yaml empaqueta la página y sus idiomas', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('    - assets/companion/\n'));
    expect(pubspec, contains('    - assets/companion/i18n/\n'));
  });

  test('sirve cada archivo con su tipo y su contenido, y `/` es la página',
      () async {
    for (final MapEntry(key: path, value: type) in pageManifest().entries) {
      final (status, body, headers) = await get(path);
      expect(status, 200, reason: path);
      expect(headers.value('content-type'), type, reason: path);
      expect(body, File('$pageRoot$path').readAsStringSync(), reason: path);
    }
    final (status, body, _) = await get('/');
    expect(status, 200);
    expect(body, File('$pageRoot/index.html').readAsStringSync());
  });

  test('cabeceras: sin caché, sin marcos, y nada de fuera salvo carátulas',
      () async {
    final (_, _, headers) = await get('/');
    expect(headers.value('cache-control'), 'no-store');
    expect(headers.value('x-content-type-options'), 'nosniff');
    expect(headers.value('referrer-policy'), 'no-referrer');
    expect(headers.value('x-frame-options'), 'DENY');
    final csp = headers.value('content-security-policy')!;
    expect(csp, contains("default-src 'none'"));
    expect(csp, contains("script-src 'self'"));
    expect(csp, isNot(contains('unsafe')));
    final outside = RegExp(r'https?://[^\s;]+')
        .allMatches(csp)
        .map((m) => m.group(0))
        .toSet();
    expect(outside, {'https://image.tmdb.org'});
  });

  test('comprimido para el teléfono: app.js viaja en menos de la mitad',
      () async {
    final raw = HttpClient()..autoUncompress = false;
    addTearDown(() => raw.close(force: true));
    final req = await raw.getUrl(tv.base.replace(path: '/app.js'));
    req.headers.set('accept-encoding', 'gzip');
    final res = await req.close();
    final sent = await res.fold<int>(0, (a, b) => a + b.length);
    expect(res.headers.value('content-encoding'), 'gzip');
    expect(sent, lessThan(File('$pageRoot/app.js').lengthSync() ~/ 2));
  });

  test('la política deja abrir el canal de órdenes a esta misma dirección',
      () async {
    final (_, _, headers) = await get('/');
    expect(headers.value('content-security-policy'),
        contains("connect-src 'self' ws://${tv.base.host}:${tv.base.port};"));
  });

  test('`/api/v1/me`: sin pase 401; con pase, papel, órdenes y nombre de la TV',
      () async {
    expect((await browser.get('/api/v1/me')).statusCode, 401);
    await browser.pair();
    final res = await browser.get('/api/v1/me');
    expect(res.statusCode, 200);
    final r = (jsonDecode(await utf8.decodeStream(res)) as Map)['r'] as Map;
    expect(r['role'], 'web');
    expect(r['tv'], 'Salón');
    expect(r['commands'], containsAll(['text.set', 'item.watch', 'player.state']));
  });

  test('lo que no es de la página no existe: ni rutas vecinas ni del proyecto',
      () async {
    for (final path in [
      '/manifest.json',
      '/pubspec.yaml',
      '/i18n/',
      '/i18n/xx.json',
      '/%2e%2e/pubspec.yaml',
      '/i18n/%2e%2e/%2e%2e/%2e%2e/pubspec.yaml',
      '/index.html/',
      '/INDEX.HTML',
    ]) {
      final (status, body, _) = await get(path);
      expect(status, 404, reason: path);
      expect(body, isEmpty, reason: path);
    }
  });

  test('con la función apagada no se sirve ni la página', () async {
    tv.on = false;
    for (final path in ['/', '/app.js', '/version.json', '/i18n/es.json']) {
      expect((await get(path)).$1, 404, reason: path);
    }
  });

  test('peso: un teléfono descarga menos de 150 kB (la página y su idioma)',
      () {
    // El inglés de respaldo solo se pide si el idioma propio no llega (lo
    // prueba test/companion_page/idiomas.test.mjs), así que no cuenta.
    int size(String p) => File('$pageRoot$p').lengthSync();
    final files = pageManifest().keys;
    final common =
        files.where((p) => !p.startsWith('/i18n/')).fold(0, (a, p) => a + size(p));
    final languages = files.where((p) => p.startsWith('/i18n/')).toList();
    expect(languages, hasLength(10));
    for (final lang in languages) {
      final total = common + size(lang);
      // Con holgura: si queda a menos de 5 kB del tope, toca decidir antes de
      // añadir la siguiente función, no después.
      expect(total, lessThan(145 * 1000), reason: '$lang: $total bytes');
    }
  });
}
