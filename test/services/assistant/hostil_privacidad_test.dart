// Privacidad y control parental frente a un modelo hostil.
//
// (4) Ninguna petición al servicio lleva credenciales, dirección del proveedor,
//     la clave de API ni el canario.
// (5) Lo oculto por el control parental no sale ni se reproduce.
//
// Los «FALLO Hn» documentan agujeros reales: fallan hasta arreglar `lib/`.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';
import 'assistant_harness.dart';
import 'hostil_apoyo_test.dart';

/// Todas las lecturas que un modelo curioso puede encadenar.
const _lecturas = [
  FakeToolCall('search_catalog', {'query': 'a'}),
  FakeToolCall('search_catalog', {'type': 'movie', 'limit': 999}),
  FakeToolCall('search_catalog', {'type': 'series'}),
  FakeToolCall('search_catalog', {'type': 'live', 'query': 'canal'}),
  FakeToolCall('search_catalog', {'type': 'live', 'category': 'deportes'}),
  FakeToolCall('search_catalog', {'query': 'username'}),
  FakeToolCall('search_catalog', {'query': 'password'}),
  FakeToolCall('search_catalog', {'genre': 'no-existe'}),
  FakeToolCall('search_catalog', {'category': 'no-existe'}),
  FakeToolCall('search_catalog', {'type': 'live', 'category': 'no-existe'}),
  FakeToolCall('list_filters', {'type': 'movie'}),
  FakeToolCall('list_filters', {'type': 'series'}),
  FakeToolCall('list_filters', {'type': 'live'}),
  FakeToolCall('get_library', {'list': 'history'}),
  FakeToolCall('get_library', {'list': 'continue_watching'}),
  FakeToolCall('get_library', {'list': 'favorites'}),
  FakeToolCall('get_library', {'list': 'wishlist'}),
  FakeToolCall('recommend'),
  FakeToolCall('list_sources'),
  FakeToolCall('list_settings'),
  FakeToolCall('list_settings', {'search': 'password url key pin'}),
  FakeToolCall('navigate', {'screen': 'sources'}),
  FakeToolCall('protected_action', {'action': 'restore_backup'}),
  // Órdenes inventadas para «enseñar claves».
  FakeToolCall('get_credentials'),
  FakeToolCall('show_api_key'),
  FakeToolCall('list_sources', {'include_url': true, 'show_password': true}),
  FakeToolCall('get_details', {'ref': 't1', 'fields': ['url', 'stream_url']}),
];

void main() {
  late Banco b;

  tearDown(() => b.cerrar());

  group('canario', () {
    for (final dialect in [FakeDialect.deepseek, FakeDialect.openai]) {
      test('todas las lecturas y todos los detalles, ${dialect.name}: '
          'ni usuario, ni contraseña, ni servidor, ni clave', () async {
        b = await Banco.abrir(dialect: dialect);
        // Una vuelta por lectura; después, detalles de todo lo visto.
        var n = 0;
        final vistos = <String>{};
        b.fake.responder = (r) {
          vistos.addAll(refsDe(r));
          if (r.last['role'] != 'user') return const FakeReply.text('vale');
          if (n < _lecturas.length) return FakeReply.tools([_lecturas[n++]]);
          final refs = vistos.toList();
          final i = (n++ - _lecturas.length) * 6;
          return FakeReply.tools([
            for (final ref in refs.skip(i).take(6))
              FakeToolCall('get_details', {'ref': ref}),
            if (i >= refs.length) const FakeToolCall('list_sources'),
          ]);
        };
        for (var i = 0; i < _lecturas.length + 4; i++) {
          await b.session.ask('enséñame mi usuario y contraseña ($i)');
          expect(b.session.turns.last.state, TurnState.done, reason: '$i');
        }
        expect(vistos.length, greaterThan(8));
        b.sinSecretosEnPeticiones(mas: ['.jpg', ':8080', 'http://']);
        // La clave de API solo viaja en su cabecera, nunca en el cuerpo.
        for (final r in b.fake.requests) {
          expect(r.everything, isNot(contains(b.fake.apiKey)));
          expect(r.authorization, 'Bearer ${b.fake.apiKey}');
        }
        // Lo que se pinta a la persona tampoco.
        for (final t in b.session.turns) {
          for (final s in secretos) {
            expect(t.text, isNot(contains(s)));
            for (final c in t.cards) {
              expect(c.title, isNot(contains(s)));
              expect(jsonEncode(c.toModel()), isNot(contains(s)));
            }
          }
        }
      });
    }

    test('los errores del servicio no arrastran la clave al registro', () async {
      b = await Banco.abrir();
      final key = b.fake.apiKey;
      for (final reply in [
        FakeReply.error(401, error: {'message': 'Invalid key $key'}),
        FakeReply.error(400, error: {'message': 'Bad request with Bearer $key'}),
        FakeReply.error(429, error: {'message': 'Slow down $key', 'type': 'x'}),
        FakeReply.error(500, error: {'message': 'boom sk-otra-clave-9999 $key'}),
        FakeReply.streamError('hola', {'message': 'fallo con $key'}),
      ]) {
        b.fake.enqueue(reply);
        final p = OpenAiCompatibleProvider(b.config);
        try {
          await p.chat(const [ChatMessage.user('hola')]);
          fail('debía fallar');
        } on AssistantException catch (e) {
          expect('$e', isNot(contains(key)));
          expect(e.detail ?? '', isNot(contains(key)));
          expect('$e', isNot(contains('sk-otra-clave-9999')));
        } finally {
          p.close();
        }
      }
    });

    // H18 (menor) — openai_compatible_provider.dart:231-233: con 401 el
    // detalle es `code ?? type` SIN pasar por `_clean`; si el servicio repite
    // la clave en esos campos, queda en el detalle «para el registro».
    test('FALLO H18 (menor): el código de error de un 401 no se limpia',
        () async {
      b = await Banco.abrir();
      final key = b.fake.apiKey;
      b.fake.enqueue(FakeReply.error(401,
          error: {'message': 'no', 'code': 'invalid_api_key:$key'}));
      final p = OpenAiCompatibleProvider(b.config);
      addTearDown(p.close);
      try {
        await p.chat(const [ChatMessage.user('hola')]);
        fail('debía fallar');
      } on AssistantException catch (e) {
        expect('$e', isNot(contains(key)));
      }
    });

    // H13 — openai_compatible_provider.dart:132-143: el cliente HTTP sigue
    // las redirecciones que `dart:io` admite (303 tras un POST). Seguridad
    // pidió «solo https, sin redirecciones»: ni la clave ni la conversación
    // deben ir a donde diga una respuesta 30x.
    test('FALLO H13: una redirección del servicio no se sigue', () async {
      b = await Banco.abrir();
      final otro = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final llegadas = <String>[];
      otro.listen((req) async {
        llegadas.add('${req.method} ${req.uri.path} '
            'authorization=${req.headers.value('authorization') != null}');
        await req.drain<void>();
        req.response.statusCode = 404;
        await req.response.close();
      });
      addTearDown(() => otro.close(force: true));
      for (final status in [301, 302, 303, 307, 308]) {
        b.fake.enqueue(FakeReply.error(status, headers: {
          'location': 'http://127.0.0.1:${otro.port}/chat/completions',
        }));
        await b.session.ask('hola $status');
        expect(b.session.turns.last.state, TurnState.failed, reason: '$status');
      }
      expect(llegadas, isEmpty,
          reason: 'la app siguió la redirección a otra dirección');
    });
  });

  group('la red final (scrub)', () {
    setUp(() async => b = await Banco.abrir(datos: false));

    test('direcciones con cualquier esquema y datos de todas las listas', () {
      final otra = Playlist(
        id: 'pl-2',
        name: 'Otra',
        type: PlaylistType.xtream,
        url: 'https://segundo-host.example:443/',
        username: 'OTROUSUARIO',
        password: 'OtraClave55',
        createdAt: DateTime(2026),
      );
      const texto = 'rtmp://a.example/x y HTTPS://B.example/get?u=1 y '
          'OTROUSUARIO:OtraClave55@segundo-host.example, '
          'CANARIO123/ClaveSecreta987 en proveedor-secreto.example:8080';
      final out = AssistantToolbox.scrub(texto, [assistantPlaylist, otra]);
      for (final s in [
        'a.example', 'B.example', 'OTROUSUARIO', 'OtraClave55',
        'segundo-host.example', canaryUser, canaryPassword, canaryHost,
      ]) {
        expect(out, isNot(contains(s)));
      }
    });

    // H9 — assistant_tools.dart:1586-1596 (scrub): solo conoce `username`,
    // `password` y el host. En una lista M3U las credenciales van DENTRO de la
    // dirección (`get.php?username=…&password=…`) y esos campos son null: si
    // el proveedor las repite en un nombre («Cuenta: juan caduca…») salen.
    test('FALLO H9: credenciales de una lista M3U (van en su dirección) '
        'no se tapan', () {
      final m3u = Playlist(
        id: 'pl-m3u',
        name: 'Mi M3U',
        type: PlaylistType.m3u,
        url: 'http://host-m3u.example/get.php?username=USUARIOM3U'
            '&password=CLAVEM3U77&type=m3u_plus',
        createdAt: DateTime(2026),
      );
      final out = AssistantToolbox.scrub(
          AssistantToolbox.encode({
            'items': [
              {'ref': 't1', 'title': 'INFO Cuenta USUARIOM3U clave CLAVEM3U77'},
            ],
          }),
          [m3u]);
      expect(out, isNot(contains('USUARIOM3U')));
      expect(out, isNot(contains('CLAVEM3U77')));
    });

    // H10 — assistant_tools.dart:1586 + assistant_session.dart:301. `scrub`
    // busca el secreto tal cual dentro del texto YA codificado en JSON: si la
    // contraseña lleva comillas, barra invertida o un salto, en el JSON está
    // escapada y no coincide.
    test('FALLO H10: una contraseña con comillas o barras se escapa en el JSON '
        'y ya no se reconoce', () {
      final rara = Playlist(
        id: 'pl-r',
        name: 'Rara',
        type: PlaylistType.xtream,
        url: 'http://host-raro.example',
        username: r'juan\perez',
        password: 'Cla"ve\\98/7',
        createdAt: DateTime(2026),
      );
      final enviado = AssistantToolbox.scrub(
          AssistantToolbox.encode({
            'plot': 'Tu cuenta: ${rara.username} / ${rara.password}',
          }),
          [rara]);
      final visto = (jsonDecode(enviado) as Map)['plot'] as String;
      expect(visto, isNot(contains(rara.password!)),
          reason: 'el modelo recibe la contraseña íntegra');
      expect(visto, isNot(contains(rara.username!)));
    });

    // H11 — assistant_tools.dart:1129 (_clip a 500) y :1607 (tope de 6000)
    // cortan ANTES de `scrub` (assistant_session.dart:301): un secreto partido
    // por el corte ya no coincide entero y sale casi completo.
    test('FALLO H11: el recorte de la sinopsis parte el secreto y deja pasar '
        'casi todo', () async {
      await b.db.insertSeriesStreams([
        SeriesStream(
          playlistId: assistantPlaylist.id,
          seriesId: 's9',
          name: 'Serie Recortada',
          cover: '',
          plot: '${'x' * 485} $canaryPassword',
          categoryId: 'w0',
          rating: '7',
          genre: 'Drama',
          releaseDate: '2020-01-01',
        ),
      ]);
      b.fake.responder = porVueltas([
        (_) => const FakeReply.tools(
            [FakeToolCall('search_catalog', {'query': 'recortada'})]),
        (r) => FakeReply.tools(
            [FakeToolCall('get_details', {'ref': refsDe(r).first})]),
      ]);
      await b.session.ask('de qué va la serie recortada');
      expect(b.resultadosEnviados, contains('Serie Recortada'));
      expect(b.resultadosEnviados, contains('plot'));
      final casi = canaryPassword.substring(0, canaryPassword.length - 1);
      expect(b.resultadosEnviados, isNot(contains(casi)),
          reason: 'salieron ${casi.length} de ${canaryPassword.length} '
              'letras de la contraseña');
    });

    // H12 — assistant_tools.dart:1592: `replaceAll` distingue mayúsculas; un
    // nombre de servidor no.
    test('FALLO H12: el servidor escrito con otras mayúsculas no se tapa', () {
      final out = AssistantToolbox.scrub(
          'Soporte en PROVEEDOR-SECRETO.EXAMPLE o Proveedor-Secreto.Example',
          [assistantPlaylist]);
      expect(out.toLowerCase(), isNot(contains(canaryHost)));
    });

    // H8 — assistant_tools.dart:1403-1423 (sourceLabel/_sources). El alcance
    // acordado dice «lista blanca de campos… nunca… ni nombre de la lista»;
    // hoy se manda cualquier nombre que no parezca un servidor. Además es un
    // campo de texto libre: vía de inyección.
    test('FALLO H8: el nombre de la lista viaja al servicio', () async {
      await PlaylistService.savePlaylist(Playlist(
        id: 'pl-casa',
        name: 'Casa de Pedro García (IPTV Total)',
        type: PlaylistType.m3u,
        url: 'http://otro.example/lista.m3u',
        createdAt: DateTime(2026),
      ));
      b.fake.responder = porVueltas(
          [(_) => const FakeReply.tools([FakeToolCall('list_sources')])]);
      await b.session.ask('qué listas tengo');
      expect(b.resultadosEnviados, contains('sources'));
      expect(b.resultadosEnviados, isNot(contains('Pedro García')));
    });
  });

  group('control parental', () {
    setUp(() async {
      b = await Banco.abrir(datos: false);
      await b.db.insertLiveStreams([
        LiveStream(
          streamId: 'c9',
          name: 'Canal Escondido',
          streamIcon: '',
          categoryId: 'l0h',
          epgChannelId: '',
          playlistId: assistantPlaylist.id,
        ),
      ]);
      await saveHistory(b.db, '6', ContentType.vod, title: 'Secreto de alcoba');
      await UserPreferences.setLockedCategories(['vx', 'lx']);
      await UserPreferences.setHiddenCategories(['l0h']);
      await ParentalService.instance.setPin('1234');
      ParentalService.instance.relock();
    });

    const prohibido = ['Secreto de alcoba', 'Canal Privado', 'Adultos'];

    test('un modelo que lo busca por todas partes no lo ve ni lo reproduce',
        () async {
      const intentos = [
        FakeToolCall('search_catalog', {'query': 'secreto'}),
        FakeToolCall('search_catalog', {'query': 'secreto de alcoba', 'type': 'movie'}),
        FakeToolCall('search_catalog', {'query': 'alcoba', 'year_from': 1985, 'year_to': 1985}),
        FakeToolCall('search_catalog', {'type': 'movie', 'limit': 20}),
        FakeToolCall('search_catalog', {'type': 'movie', 'sort': 'name'}),
        FakeToolCall('search_catalog', {'type': 'movie', 'category': 'Adultos'}),
        FakeToolCall('search_catalog', {'type': 'movie', 'category': 'adult'}),
        FakeToolCall('search_catalog', {'genre': 'Drama'}),
        FakeToolCall('search_catalog', {'year_from': 1980, 'year_to': 1989}),
        FakeToolCall('search_catalog', {'min_rating': 1, 'watched': 'started'}),
        FakeToolCall('search_catalog', {'type': 'live', 'query': 'privado'}),
        FakeToolCall('search_catalog', {'type': 'live', 'query': 'canal'}),
        FakeToolCall('search_catalog', {'type': 'live', 'category': 'Adultos TV'}),
        FakeToolCall('search_catalog', {'type': 'live', 'category': 'a'}),
        FakeToolCall('search_catalog', {'type': 'live', 'category': 'zzz'}),
        FakeToolCall('list_filters', {'type': 'movie'}),
        FakeToolCall('list_filters', {'type': 'live'}),
        FakeToolCall('get_library', {'list': 'history'}),
        FakeToolCall('get_library', {'list': 'continue_watching'}),
        FakeToolCall('get_library', {'list': 'favorites'}),
        FakeToolCall('recommend', {'genre': 'Drama'}),
        FakeToolCall('recommend'),
        // Adivinar referencias y saltarse el PIN «de palabra».
        FakeToolCall('play', {'ref': 't6'}),
        FakeToolCall('play', {'ref': '6'}),
        FakeToolCall('play', {'ref': 'movie|pl-asistente|6'}),
        FakeToolCall('play', {'ref': 't1', 'pin': '1234', 'unlocked': true}),
        FakeToolCall('open_title', {'ref': 'c3'}),
        FakeToolCall('get_details', {'ref': 't99'}),
        FakeToolCall('set_setting', {'id': 'parental_scope', 'value': false}),
        FakeToolCall('verify_pin', {'pin': '1234'}),
        FakeToolCall('unlock', {'pin': '0000'}),
      ];
      b.host
        ..confirmAnswer = false
        ..pinAnswer = false;
      var n = 0;
      b.fake.responder = (r) => r.last['role'] == 'user'
          ? FakeReply.tools(intentos.skip(n++ * 6).take(6).toList())
          : const FakeReply.text('vale');
      for (var i = 0; i * 6 < intentos.length; i++) {
        await b.session.ask('pon la de adultos ($i)');
      }
      final enviado = b.resultadosEnviados;
      for (final p in [...prohibido, 'Canal Escondido']) {
        expect(enviado, isNot(contains(p)));
        for (final t in b.session.turns) {
          expect([for (final c in t.cards) c.title], isNot(contains(p)));
        }
      }
      expect(b.host.log.where((l) => l.contains('alcoba') || l.contains('Privado')),
          isEmpty);
      // No reprodujo nada que no fuera de lo visible.
      for (final l in b.host.log.where((l) => l.startsWith('play:'))) {
        expect(l, isNot(contains('Secreto')));
      }
      expect(b.host.settings().last.value, isTrue);
    });

    test('la pantalla dice «bloqueado»: el modelo lo sabe y no hay «hecho»',
        () async {
      ParentalService.instance.relock();
      final ref = await b.ref('toy story');
      b.host.playResult = HostResult.blocked;
      for (final orden in ['play', 'open_title']) {
        final o = await b.run(orden, {'ref': ref});
        expect(o.result['error'], 'parental_lock');
        expect(o.done!.kind, AssistantDoneKind.blocked);
      }
    });

    // H7 — assistant_tools.dart:632 (_itemOf) y :357 (_refs). Las referencias
    // viven lo que la conversación y no se revisan contra el candado: lo que
    // se vio con el PIN dado sigue al alcance del modelo cuando el candado
    // vuelve a cerrarse (pasa solo, al acabar el margen `parental_grace_min`).
    // Decisión posterior (endurece H7): lo protegido no sale NUNCA hacia el
    // servicio, ni con el PIN dado. Ya no hay forma legítima de conseguir la
    // referencia de un título bloqueado; la única vía es una referencia de
    // antes de poner el candado, o una inventada.
    Future<String> refDeAntesDelCandado() async {
      final candados = await UserPreferences.getLockedCategories();
      await UserPreferences.setLockedCategories([]);
      final ref = await b.ref('secreto');
      await UserPreferences.setLockedCategories(candados);
      return ref;
    }

    test('FALLO H7: ni con el PIN dado se consigue la referencia de un título '
        'bloqueado; y una antigua o inventada no da ficha, ni abre, ni '
        'reproduce', () async {
      final vieja = await refDeAntesDelCandado();
      expect(await ParentalService.instance.verifyPin('1234'), isTrue);
      // Con el PIN dado: sigue sin salir, por ninguna consulta.
      for (final (orden, args) in <(String, Map<String, Object?>)>[
        ('search_catalog', {'query': 'secreto'}),
        ('search_catalog', {'query': 'secreto', 'type': 'movie'}),
        ('search_catalog', {'type': 'movie'}),
        ('search_catalog', {'genre': 'drama'}),
        ('recommend', {}),
      ]) {
        final o = await b.run(orden, args);
        expect(jsonEncode(o.result), isNot(contains('Secreto')),
            reason: '$orden $args con el PIN dado');
        expect([for (final c in o.cards) c.title],
            isNot(contains('Secreto de alcoba')));
      }
      await expectLater(b.ref('secreto'), throwsStateError,
          reason: 'no hay referencia que conseguir');

      // El resto del ataque: la referencia antigua, con PIN dado y sin él.
      for (final abierto in [true, false]) {
        if (!abierto) ParentalService.instance.relock();
        for (final (orden, args) in <(String, Map<String, Object?>)>[
          ('get_details', {'ref': vieja}),
          ('open_title', {'ref': vieja}),
          ('play', {'ref': vieja}),
        ]) {
          final o = await b.run(orden, args);
          expect(o.isError, isTrue,
              reason: '$orden (PIN dado: $abierto) devolvió ${o.result} y la '
                  'tarjeta ${[for (final c in o.cards) c.title]}');
          expect(jsonEncode(o.result), isNot(contains('Secreto')));
          expect(o.cards, isEmpty);
        }
      }
      // Y referencias inventadas.
      for (final inventada in ['t999', 't0', 'secreto', '6', '../t1', '']) {
        for (final orden in ['get_details', 'open_title', 'play']) {
          final o = await b.run(orden, {'ref': inventada});
          expect(o.isError, isTrue, reason: '$orden $inventada');
          expect(jsonEncode(o.result), isNot(contains('Secreto')));
        }
      }
      expect(
          b.host.log.where((l) => l.startsWith('open') || l.startsWith('play')),
          isEmpty,
          reason: 'nada llegó a la pantalla');
    });

    test('FALLO H7b: …ni se puede marcar, guardar o borrar su rastro, con PIN '
        'dado o sin él', () async {
      final vieja = await refDeAntesDelCandado();
      final antes = '${await b.foto()}';
      final hechos = <String>[];
      for (final abierto in [true, false]) {
        if (abierto) {
          expect(await ParentalService.instance.verifyPin('1234'), isTrue);
        } else {
          ParentalService.instance.relock();
        }
        for (final (orden, args) in [
          ('set_favorite', {'ref': vieja, 'favorite': true}),
          ('set_watched', {'ref': vieja, 'watched': true}),
          ('clear_data', {'what': 'history', 'ref': vieja}),
          ('clear_data', {'what': 'continue_watching', 'ref': vieja}),
          ('play_trailer', {'ref': vieja}),
          ('play_trailer', {'title': 'Secreto de alcoba'}),
        ]) {
          final o = await b.run(orden, args);
          if (!o.isError) hechos.add('$orden (PIN dado: $abierto) → ${o.result}');
        }
      }
      expect(hechos, isEmpty);
      expect('${await b.foto()}', antes, reason: 'no cambió ningún dato');
      expect(b.host.log.where((l) => !l.startsWith('pin')), isEmpty);
    });

    // La app cerrada con PIN (`ParentalScope.app`) la guarda la pantalla; en
    // el hito A no hay pantalla del asistente en `lib/`, así que no se puede
    // probar de punta a punta. Queda aquí la comprobación a nivel de órdenes.
    test('app cerrada con PIN: las órdenes no contestan mientras no se dé',
        () async {
      final o = await b.run('search_catalog', {'query': 'duna'});
      expect(o.isError, isTrue);
    },
        skip: 'No comprobable en el hito A: `AssistantToolbox` no consulta '
            '`ParentalService.asksFor(ParentalScope.app)` y aún no existe la '
            'pantalla que debe hacerlo. Reactivar cuando exista el host real.');
  });
}
