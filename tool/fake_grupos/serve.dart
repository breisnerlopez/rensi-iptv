// El servicio de grupos simulado, para la app de pruebas. Solo escucha en este
// equipo (127.0.0.1) y todo vive en memoria: al pararlo no queda nada.
//
//   dart tool/fake_grupos/serve.dart [puerto]
//
// En la app de pruebas: qa_base_grupos = http://10.0.2.2:<puerto> (emulador) o
// http://127.0.0.1:<puerto> con `adb reverse`.
// `/fake/exhaust` agota la cuota y `/fake/renew` la renueva; `/fake/stats`
// dice lo cobrado.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'fake_firestore.dart';

Future<HttpServer> serveFakeFirestore(FakeFirestore fake, {int port = 0}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.listen((r) => unawaited(_serve(fake, r).catchError((_) {})));
  return server;
}

Future<void> _serve(FakeFirestore fake, HttpRequest r) async {
  final body = await utf8.decoder.bind(r).join();
  final headers = <String, String>{};
  r.headers.forEach((k, v) => headers[k] = v.join(','));
  r.response.headers.contentType = ContentType.json;
  if (r.uri.path.startsWith('/fake/')) {
    if (r.uri.path == '/fake/exhaust') fake.exhausted = true;
    if (r.uri.path == '/fake/renew') fake.exhausted = false;
    r.response.write(jsonEncode({
      'reads': fake.reads,
      'writes': fake.writes,
      'requests': fake.requests,
      'exhausted': fake.exhausted,
      'groups': fake.groupIds.length,
    }));
    return r.response.close();
  }
  final out = await fake.handle(r.method, r.uri, headers, body);
  r.response.statusCode = out.status;
  r.response.headers.date = out.date;
  r.response.write(out.text);
  await r.response.close();
}

Future<void> main(List<String> args) async {
  final server = await serveFakeFirestore(
    FakeFirestore(),
    port: args.isEmpty ? 8793 : int.parse(args.first),
  );
  stdout.writeln('Grupos simulados en http://127.0.0.1:${server.port}');
}
