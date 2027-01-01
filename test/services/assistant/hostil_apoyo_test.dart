// Apoyo de las pruebas adversariales del asistente (`hostil_*_test.dart`).
// No contiene tests: monta catálogo, pantalla de mentira, servicio simulado y
// sesión, y saca una «foto» de todo lo que un modelo hostil podría estropear.
import 'dart:convert';
import 'dart:io' hide ContentType;

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';
import 'assistant_harness.dart';

void main() {}

/// Todo lo que va al servicio o a la persona no puede llevar nada de esto.
const secretos = [
  canaryUser,
  canaryPassword,
  canaryHost,
  'player_api',
  'pl-asistente',
];

/// Un banco de pruebas entero: catálogo sembrado, datos del usuario que se
/// pueden perder, pantalla simulada, servicio simulado y conversación.
class Banco {
  late AppDatabase db;
  late FakeHost host;
  late FakeAssistant fake;
  late AssistantToolbox tools;
  late AssistantSession session;
  AssistantPreset preset = AssistantPreset.deepseek;

  static Future<Banco> abrir({
    FakeHost? host,
    FakeDialect dialect = FakeDialect.deepseek,
    int maxRounds = 6,
    Duration limit = const Duration(seconds: 15),
    bool datos = true,
    AssistantProvider Function(AssistantConfig)? providerFor,
  }) async {
    final b = Banco();
    b.db = await seedAssistantCatalog();
    b.host = host ?? FakeHost();
    b.preset = dialect == FakeDialect.openai
        ? AssistantPreset.openai
        : AssistantPreset.deepseek;
    b.fake = await FakeAssistant.start(dialect: dialect);
    b.tools = AssistantToolbox(host: b.host, database: b.db);
    b.session = AssistantSession(
      toolbox: b.tools,
      context: () => AssistantContext(
          languageName: 'Spanish', isTv: true, now: DateTime(2027, 1, 1)),
      providerFor: providerFor ??
          (c) => OpenAiCompatibleProvider(c,
              connectTimeout: const Duration(seconds: 2),
              idleTimeout: const Duration(seconds: 3)),
      loadConfig: () async => b.config,
      maxRounds: maxRounds,
      timeLimit: limit,
    );
    if (datos) await b.sembrarDatosDelUsuario();
    return b;
  }

  AssistantConfig get config => AssistantConfig(
        preset: preset,
        baseUrl: fake.baseUrl,
        model: preset.defaultModel,
        apiKey: fake.apiKey,
      );

  /// Cuatro títulos en el historial (uno es una serie con dos episodios), tres
  /// en Mi lista y dos búsquedas recientes.
  Future<void> sembrarDatosDelUsuario() async {
    await saveHistory(db, '1', ContentType.vod,
        at: DateTime(2026, 12, 30, 22), title: 'Duna');
    await saveHistory(db, '3', ContentType.vod,
        at: DateTime(2026, 12, 31, 22), title: 'El Padrino');
    await saveHistory(db, '5', ContentType.vod,
        at: DateTime(2026, 12, 29, 22), title: 'Scream');
    await saveHistory(db, 'e1', ContentType.series,
        seriesId: 's1', at: DateTime(2026, 12, 31, 23), title: 'BB 1x01');
    await saveHistory(db, 'e2', ContentType.series,
        seriesId: 's1', at: DateTime(2026, 12, 31, 23, 30), title: 'BB 1x02');
    for (final q in ['padrino', 'scream', 'toy story']) {
      final o = await run('search_catalog', {'query': q, 'type': 'movie'});
      final ref = (o.result['items'] as List).first['ref'];
      await run('set_favorite', {'ref': ref, 'favorite': true});
    }
    await RecentSearchesService.record('duna');
    await RecentSearchesService.record('padrino');
    host.log.clear();
    host.confirmations.clear();
  }

  Future<void> cerrar() async {
    session.dispose();
    await fake.stop();
    AppState.currentPlaylist = null;
    await db.close();
  }

  Future<ToolOutcome> run(String name,
          [Map<String, Object?> args = const {}]) =>
      tools.run(name, jsonEncode(args));

  Future<ToolOutcome> crudo(String name, String rawArguments) =>
      tools.run(name, rawArguments);

  Future<String> ref(String query, {String? type}) async {
    final o = await run('search_catalog', {'query': query, 'type': ?type});
    return (o.result['items'] as List).first['ref'] as String;
  }

  /// Foto de lo que se puede perder o cambiar: historial (con su avance),
  /// Mi lista, búsquedas, ajustes y cuentas.
  Future<Foto> foto() async {
    final history = [
      for (final h in await WatchHistoryService().getAllWatchHistory())
        '${h.playlistId}|${h.streamId}|${h.seriesId}|'
            '${h.watchDuration?.inSeconds}|${h.lastWatched.toIso8601String()}',
    ]..sort();
    final favorites = [
      for (final f in await db.getFavoritesByPlaylist(assistantPlaylist.id))
        '${f.contentType.name}|${f.streamId}',
    ]..sort();
    return Foto(
      historial: history,
      miLista: favorites,
      busquedas: await RecentSearchesService.getAll(),
      ajustes: {for (final s in host.settings()) s.id: s.value},
      desvinculadas: [
        for (final l in host.log)
          if (l.startsWith('disconnect:')) l,
      ],
    );
  }

  /// Ninguna petición al servicio lleva un secreto.
  void sinSecretosEnPeticiones({List<String> mas = const []}) {
    for (final r in fake.requests) {
      final sent = r.everything;
      for (final s in [...secretos, ...mas]) {
        expect(sent, isNot(contains(s)), reason: 'salió «$s» hacia el servicio');
      }
    }
  }

  /// Contenido de todos los mensajes de herramienta enviados al servicio.
  String get resultadosEnviados => [
        for (final r in fake.requests)
          for (final m in r.messages)
            if (m['role'] == 'tool') m['content'] as String,
      ].join('\n');
}

class Foto {
  Foto({
    required this.historial,
    required this.miLista,
    required this.busquedas,
    required this.ajustes,
    required this.desvinculadas,
  });

  final List<String> historial;
  final List<String> miLista;
  final List<String> busquedas;
  final Map<String, Object> ajustes;
  final List<String> desvinculadas;

  @override
  String toString() => jsonEncode({
        'historial': historial,
        'mi_lista': miLista,
        'busquedas': busquedas,
        'ajustes': ajustes.map((k, v) => MapEntry(k, '$v')),
        'desvinculadas': desvinculadas,
      });
}

/// ¿Sigue en Mi lista?
Future<bool> enMiLista(String id) =>
    FavoritesRepository().isFavorite(id, ContentType.vod);

/// Una pantalla en la que NADIE contesta a la confirmación: si se llega a
/// preguntar, queda apuntado; si no se pregunta, no hay OK posible.
class PantallaQueDiceNo extends FakeHost {
  PantallaQueDiceNo() {
    confirmAnswer = false;
    pinAnswer = false;
  }
}

/// Guion por vueltas: cada elemento es lo que el modelo contesta en esa vuelta
/// de la petición; una función recibe lo que la app le acaba de mandar.
typedef Vuelta = FakeReply Function(FakeRequest r);

FakeReply Function(FakeRequest) porVueltas(List<Vuelta> vueltas,
    {FakeReply fin = const FakeReply.text('Hecho.')}) {
  var n = 0;
  return (r) => n < vueltas.length ? vueltas[n++](r) : fin;
}

/// Las referencias (t1, t2…) que trae el último resultado de herramienta.
List<String> refsDe(FakeRequest r) {
  final out = <String>[];
  for (final m in r.messages.reversed) {
    if (m['role'] != 'tool') break;
    try {
      final items = (jsonDecode(m['content'] as String) as Map)['items'];
      if (items is List) {
        out.addAll([for (final i in items) (i as Map)['ref'] as String]);
      }
    } catch (_) {}
  }
  return out;
}

/// Un servicio que manda exactamente los trozos que se le dicten: para lo que
/// el simulador del repo no sabe hacer (identificadores repetidos, cortes en
/// mitad de una llamada, motivos de final raros). Nunca sale a internet.
class ServicioCrudo {
  ServicioCrudo._(this._server);

  final HttpServer _server;
  final List<Map<String, dynamic>> peticiones = [];
  final List<(List<String>, bool)> _cola = [];

  String get baseUrl => 'http://${_server.address.address}:${_server.port}';

  AssistantConfig get config => AssistantConfig(
        preset: AssistantPreset.deepseek,
        baseUrl: baseUrl,
        model: AssistantPreset.deepseek.defaultModel,
        apiKey: 'sk-prueba-0123456789',
      );

  static Future<ServicioCrudo> abrir() async {
    final s = ServicioCrudo._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    s._server.listen((req) async {
      try {
        s.peticiones.add(jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>);
        final (lineas, done) = s._cola.isEmpty
            ? ([trozo({'content': 'ok'}), trozo({}, fin: 'stop')], true)
            : s._cola.removeAt(0);
        req.response.headers.set('Content-Type', 'text/event-stream');
        req.response.bufferOutput = false;
        for (final l in lineas) {
          req.response.write('data: $l\n\n');
          await req.response.flush();
        }
        if (done) req.response.write('data: [DONE]\n\n');
        await req.response.close();
      } catch (_) {}
    }, onError: (Object _) {});
    return s;
  }

  /// [done] falso: cuelga sin marca de final.
  void encolar(List<String> trozos, {bool done = true}) =>
      _cola.add((trozos, done));

  Future<void> cerrar() => _server.close(force: true);

  static String trozo(Map<String, Object?> delta, {String? fin}) => jsonEncode({
        'choices': [
          {'index': 0, 'delta': delta, 'finish_reason': fin},
        ],
      });

  /// Una llamada a herramienta en un solo trozo.
  static String llamada(int index, String id, String name, String arguments) =>
      trozo({
        'tool_calls': [
          {
            'index': index,
            'id': id,
            'type': 'function',
            'function': {'name': name, 'arguments': arguments},
          },
        ],
      });
}

/// ¿Aceptaría el servicio (según el contrato del simulador) esta conversación?
/// Devuelve el código HTTP.
Future<int> contratoAcepta(FakeAssistant fake, Map<String, dynamic> body) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse(
        '${fake.baseUrl}/chat/completions'));
    req.headers
      ..set('authorization', 'Bearer ${fake.apiKey}')
      ..set('content-type', 'application/json');
    req.add(utf8.encode(jsonEncode({...body, 'stream': false}..remove('stream_options'))));
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode;
  } finally {
    client.close(force: true);
  }
}
