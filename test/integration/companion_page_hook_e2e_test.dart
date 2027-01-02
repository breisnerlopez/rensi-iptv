// El enganche que carga la página del navegador que viaja en la app: sin él
// la puerta contesta 404 y «Conectar el móvil» no ofrece el QR. Con él, la
// página REAL (assets/companion) se sirve: aquí, por un servidor en
// 127.0.0.1 que pasa las peticiones al mismo manejador que usa la puerta.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/devices/conectar_movil_model.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';
import 'package:rensi_iptv/widgets/cast/handoff_notice.dart';

import 'harness.dart';

void main() {
  late CastReceiverRuntime tv;
  HttpServer? server;

  setUp(() async {
    await setUpHarness(prefs: {'companion_control': true, 'companion_web': true});
    HttpOverrides.global = null;
    tv = CastReceiverRuntime(
      navigator: () => null,
      advertise: false,
      useTls: false,
      preferredPort: 0,
      commands: AppCommands(),
    );
  });
  tearDown(() async {
    await server?.close(force: true);
    server = null;
    await tv.stop();
    await tearDownHarness();
  });

  Future<void> until(bool Function() ok, String why) async {
    for (var i = 0; i < 300 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue, reason: why);
  }

  test('sin el enganche no hay página y «Conectar el móvil» no ofrece el '
      'navegador', () async {
    expect(tv.hub.gate.pages, isNull);
    final model = RuntimeConectarMovil(tv);
    addTearDown(model.dispose);
    expect(model.webAvailable, isFalse);
  });

  test('con el enganche del arranque: la página real se carga al arrancar el '
      'receptor y se sirve (inicio, guion y estilos), con su política de '
      'contenido; lo que no es suyo, no', () async {
    AppHandoffNotices.install(runtime: tv); // el arranque de la app
    await tv.ensureStarted();
    await until(() => tv.hub.gate.pages != null, 'carga la página');
    final model = RuntimeConectarMovil(tv);
    addTearDown(model.dispose);
    // Oculto hasta validarlo en aparato; con la bandera, se ofrece.
    expect(model.webAvailable, isFalse);
    RuntimeConectarMovil.webValidated = true;
    addTearDown(() => RuntimeConectarMovil.webValidated = false);
    expect(model.webAvailable, isTrue);
    expect(tv.webOn, isTrue);

    final pages = tv.hub.gate.pages!;
    final http = server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((request) async {
      if (!await pages(request)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      }
    });
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    Future<(int, String, HttpHeaders)> get(String path) async {
      final request =
          await client.getUrl(Uri.parse('http://127.0.0.1:${http.port}$path'));
      final response = await request.close();
      return (
        response.statusCode,
        await utf8.decodeStream(response),
        response.headers
      );
    }

    final (status, html, headers) = await get('/');
    expect(status, 200);
    expect(headers.contentType?.mimeType, 'text/html');
    expect(html.toLowerCase(), contains('<html'));
    expect(headers.value('content-security-policy'), contains("default-src 'none'"));
    for (final asset in ['/app.js', '/app.css']) {
      final (code, body, _) = await get(asset);
      expect(code, 200, reason: asset);
      expect(body, isNotEmpty, reason: asset);
    }
    final (missing, _, _) = await get('/../pubspec.yaml');
    expect(missing, 404);
    final (other, _, _) = await get('/no-existe.js');
    expect(other, 404);
  });
}
