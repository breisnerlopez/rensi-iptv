import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_entry.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import 'assistant_harness.dart';

void main() {
  late AppDatabase db;
  late FakeHost host;
  late AssistantToolbox tools;

  setUp(() async {
    db = await seedAssistantCatalog();
    host = FakeHost();
    tools = AssistantToolbox(host: host, database: db);
  });
  tearDown(() async {
    AppState.currentPlaylist = null;
    await db.close();
  });

  Future<ToolOutcome> run(String name, [Map<String, Object?> args = const {}]) =>
      (tools..beginRequest()).run(name, jsonEncode(args));

  List<String> titles(ToolOutcome o) => [
        for (final i in o.result['items'] as List) (i as Map)['title'] as String,
      ];

  Future<String> refOf(String query, {String? type}) async {
    final o = await run('search_catalog', {'query': query, 'type': ?type});
    return (o.result['items'] as List).first['ref'] as String;
  }

  test('cada orden declara su nivel y su esquema es un objeto', () {
    expect(AssistantToolbox.levels.keys.toSet(),
        {for (final s in AssistantToolbox.specs) s.name});
    for (final s in AssistantToolbox.specs) {
      expect(s.parameters['type'], 'object', reason: s.name);
      expect(s.description.length, lessThan(420), reason: s.name);
    }
  });

  group('search_catalog', () {
    test('por título, con los datos limpios y una referencia corta', () async {
      final o = await run('search_catalog', {'query': 'duna'});
      expect(titles(o), containsAll(['Duna', 'Duna: Parte Dos']));
      final first = (o.result['items'] as List).first as Map;
      expect(first['ref'], matches(r'^t\d+$'));
      expect(first['type'], 'movie');
      expect(first['year'], isNotNull);
      expect(o.cards.map((c) => c.title), titles(o));
    });

    test('la misma película conserva su referencia entre consultas', () async {
      final a = await refOf('padrino');
      final b = await refOf('el padrino', type: 'movie');
      expect(a, b);
    });

    test('filtros: género, nota, años, tipo', () async {
      expect(titles(await run('search_catalog', {'genre': 'drama', 'type': 'movie'})),
          ['El Padrino', 'Secreto de alcoba']);
      expect(
          titles(await run(
              'search_catalog', {'type': 'movie', 'min_rating': 8.5})),
          ['El Padrino', 'Duna: Parte Dos']);
      expect(
          titles(await run('search_catalog',
              {'type': 'movie', 'year_from': 1990, 'year_to': 1999})),
          unorderedEquals(['Toy Story', 'Scream']));
      expect(
          titles(await run('search_catalog',
              {'type': 'movie', 'year_from': 1990, 'year_to': 2021,
               'sort': 'year'})),
          ['Duna', 'Scream', 'Toy Story']);
      expect(titles(await run('search_catalog', {'genre': 'comedia'})),
          unorderedEquals(['Toy Story', 'The Office']));
    });

    test('título y filtro a la vez', () async {
      expect(
          titles(await run('search_catalog', {'query': 'duna', 'year_from': 2023})),
          ['Duna: Parte Dos']);
    });

    test('idioma o versión por la marca del proveedor', () async {
      expect(
          titles(await run('search_catalog', {'type': 'movie', 'language': 'lat'})),
          ['Duna: Parte Dos']);
    });

    test('visto y no visto', () async {
      await saveHistory(db, '3', ContentType.vod, seconds: 6000, total: 6000);
      expect(
          titles(await run(
              'search_catalog', {'type': 'movie', 'watched': 'watched'})),
          ['El Padrino']);
      expect(
          titles(await run(
              'search_catalog', {'type': 'movie', 'watched': 'unwatched'})),
          isNot(contains('El Padrino')));
    });

    test('categoría por su nombre', () async {
      expect(
          titles(await run(
              'search_catalog', {'type': 'movie', 'category': 'infantil'})),
          ['Toy Story']);
    });

    test('duración: solo lo que se sabe', () async {
      await saveHistory(db, '5', ContentType.vod, seconds: 60, total: 90 * 60);
      final o = await run(
          'search_catalog', {'type': 'movie', 'max_minutes': 100});
      expect(titles(o), ['Scream']);
      expect(o.result['duration_note'], isNotNull);
    });

    test('género que no existe: devuelve los que hay, no inventa', () async {
      final o = await run(
          'search_catalog', {'type': 'movie', 'genre': 'western'});
      expect(titles(o), isEmpty);
      expect(o.result['unknown_genre_movie'], contains('Drama'));
    });

    test('canales: por nombre y por categoría', () async {
      expect(
          titles(await run(
              'search_catalog', {'type': 'live', 'query': 'deportes'})),
          unorderedEquals(['Deportes Uno', 'Deportes Dos']));
      expect(
          titles(await run(
              'search_catalog', {'type': 'live', 'category': 'deportes'})),
          hasLength(2));
      expect((await run('search_catalog', {'type': 'live'})).isError, isTrue);
    });

    test('tope de resultados', () async {
      final o = await run('search_catalog', {'type': 'movie', 'limit': 2});
      expect(titles(o), hasLength(2));
      expect(o.result['more_available'], isTrue);
      final many = await run('search_catalog', {'limit': 500});
      expect(titles(many).length,
          lessThanOrEqualTo(AssistantToolbox.maxItems));
    });

    test('nada de lo que sale lleva direcciones ni datos de acceso', () async {
      for (final o in [
        await run('search_catalog', {'query': 'duna'}),
        await run('search_catalog', {'type': 'series'}),
        await run('get_details', {'ref': await refOf('breaking')}),
        await run('list_sources'),
      ]) {
        final text = AssistantToolbox.scrub(AssistantToolbox.encode(o.result),
            [assistantPlaylist]);
        expect(text, isNot(contains(canaryUser)));
        expect(text, isNot(contains(canaryPassword)));
        expect(text, isNot(contains(canaryHost)));
        expect(text, isNot(contains('http')));
      }
    });
  });

  group('control parental', () {
    setUp(() async {
      await UserPreferences.setLockedCategories(['vx', 'lx']);
      await ParentalService.instance.setPin('1234');
      ParentalService.instance.relock();
    });

    test('lo bloqueado no sale en ninguna consulta', () async {
      for (final o in [
        await run('search_catalog', {'query': 'secreto'}),
        await run('search_catalog', {'type': 'movie'}),
        await run('search_catalog', {'genre': 'drama'}),
        await run('search_catalog', {'type': 'live', 'query': 'canal'}),
        await run('recommend'),
      ]) {
        expect(titles(o), isNot(contains('Secreto de alcoba')));
        expect(titles(o), isNot(contains('Canal Privado')));
      }
      final filters = await run('list_filters', {'type': 'movie'});
      expect(filters.result['categories'], isNot(contains('Adultos')));
      final live = await run('list_filters', {'type': 'live'});
      expect(live.result['categories'], ['Deportes']);
      expect(
          (await run('search_catalog', {'type': 'live', 'category': 'adultos'}))
              .isError,
          isTrue);
    });

    test('ni en el historial ni en Mi lista', () async {
      await saveHistory(db, '6', ContentType.vod, title: 'Secreto de alcoba');
      await saveHistory(db, '3', ContentType.vod, title: 'El Padrino');
      expect(titles(await run('get_library', {'list': 'history'})),
          ['El Padrino']);
    });

    test('con el PIN dado tampoco: el PIN deja verlo en la pantalla, no '
        'mandarlo a un servicio de fuera', () async {
      expect(await ParentalService.instance.verifyPin('1234'), isTrue);
      for (final o in [
        await run('search_catalog', {'query': 'secreto'}),
        await run('search_catalog', {'type': 'movie'}),
        await run('search_catalog', {'type': 'live', 'query': 'canal'}),
        await run('recommend'),
      ]) {
        expect(titles(o), isNot(contains('Secreto de alcoba')));
        expect(titles(o), isNot(contains('Canal Privado')));
      }
      await saveHistory(db, '6', ContentType.vod, title: 'Secreto de alcoba');
      expect(titles(await run('get_library', {'list': 'history'})),
          isNot(contains('Secreto de alcoba')));
      for (final type in ['movie', 'series']) {
        final o = await run(
            'search_catalog', {'type': type, 'category': 'no-existe'});
        expect(jsonEncode(o.result), isNot(contains('Adultos')));
      }
    });

    test('reproducir algo que pide PIN y no se da: bloqueado, y se dice',
        () async {
      final ref = await refOf('toy story');
      host.playResult = HostResult.blocked;
      final o = await run('play', {'ref': ref});
      expect(o.result['error'], 'parental_lock');
      expect(o.done!.kind, AssistantDoneKind.blocked);
    });
  });

  group('canales ocultos o con candado puestos a mano', () {
    late String ref;
    Future<String> key() async {
      final o = await run('search_catalog', {'type': 'live', 'query': 'deportes uno'});
      final item = tools.item((o.result['items'] as List).first['ref'] as String)!;
      return item.channelKey!;
    }

    setUp(() async {
      ref = await refOf('deportes uno', type: 'live');
      await FavoritesRepository()
          .addFavorite((await tools.item(ref)!.content())!);
    });

    for (final (what, mark) in <(String, Future<void> Function(String))>[
      ('oculto', (k) => LiveRules.setHidden('pl-asistente', [k], true)),
      ('con candado', (k) => LiveRules.setLocked('pl-asistente', [k], true)),
    ]) {
      test('$what: no sale al buscar, ni en Mi lista, ni se describe, ni se '
          'abre; aunque la referencia sea de antes', () async {
        final k = await key();
        expect(k, isNotEmpty);
        await mark(k);
        // Con el PIN dado tampoco.
        await ParentalService.instance.setPin('1234');
        expect(await ParentalService.instance.verifyPin('1234'), isTrue);
        for (final o in [
          await run('search_catalog', {'type': 'live', 'query': 'deportes'}),
          await run('search_catalog', {'type': 'live', 'category': 'deportes'}),
          await run('search_catalog', {'query': 'deportes uno'}),
          await run('get_library', {'list': 'favorites'}),
          await run('get_library', {'list': 'favorites', 'type': 'live'}),
        ]) {
          expect(titles(o), isNot(contains('Deportes Uno HD')),
              reason: '${o.result}');
          expect(o.cards.map((c) => c.title), isNot(contains('Deportes Uno HD')));
        }
        expect(
            titles(await run(
                'search_catalog', {'type': 'live', 'query': 'deportes'})),
            contains('Deportes Dos'),
            reason: 'los demás canales siguen saliendo');
        for (final (order, args) in <(String, Map<String, Object?>)>[
          ('get_details', {'ref': ref}),
          ('open_title', {'ref': ref}),
          ('play', {'ref': ref}),
          ('set_favorite', {'ref': ref, 'favorite': false}),
        ]) {
          final o = await run(order, args);
          expect(o.result['error'], 'parental_lock', reason: order);
          expect(jsonEncode(o.result), isNot(contains('Deportes Uno')));
        }
        expect(host.log, isEmpty, reason: 'ni se abre ni se reproduce');
      });
    }
  });

  group('toda reproducción pasa por la misma puerta', () {
    test('con las conexiones ocupadas: ni `play` ni `open_title` de un canal '
        'abren nada; la ficha de una película sí', () async {
      final movie = await refOf('duna');
      final channel = await refOf('deportes uno', type: 'live');
      host.full = true;
      for (final (order, args) in <(String, Map<String, Object?>)>[
        ('play', {'ref': movie}),
        ('play', {'ref': channel}),
        ('open_title', {'ref': channel}),
      ]) {
        final o = await run(order, args);
        expect(o.result['error'], 'connections_full', reason: order);
        expect(o.done!.kind, AssistantDoneKind.connectionsFull);
      }
      expect(host.log, isEmpty, reason: 'cero órdenes a la pantalla');
      // Abrir una ficha no gasta conexión.
      final o = await run('open_title', {'ref': movie});
      expect(o.isError, isFalse);
      expect(host.log, ['open:Duna']);
    });

    test('qué abre el reproductor directamente', () {
      AssistantItem item(AssistantKind kind, PlaylistType type) => AssistantItem(
            ref: 't1',
            kind: kind,
            playlist: Playlist(
                id: 'x', name: 'x', type: type, createdAt: DateTime(2026)),
            id: '1',
            title: 't',
            image: '',
            resolve: () async => null,
          );
      expect(
          AssistantToolbox.opensPlayer(
              item(AssistantKind.live, PlaylistType.xtream)),
          isTrue);
      expect(
          AssistantToolbox.opensPlayer(
              item(AssistantKind.movie, PlaylistType.m3u)),
          isTrue);
      expect(
          AssistantToolbox.opensPlayer(
              item(AssistantKind.movie, PlaylistType.xtream)),
          isFalse);
    });
  });

  group('tráiler', () {
    test('un nombre que no está en el catálogo no se busca fuera', () async {
      final o = await run('play_trailer', {'title': 'Cualquier cosa rara 9000'});
      expect(o.result['error'], 'not_in_catalog');
      expect(host.log, isEmpty);
    });

    test('por nombre: se usa el título del catálogo, no el texto del modelo',
        () async {
      final o = await run('play_trailer', {'title': 'duna', 'year': 1066});
      expect(o.isError, isFalse);
      final line = host.log.single;
      expect(line, startsWith('trailer:'));
      expect(line, isNot(contains('1066')));
    });
  });

  test('tráiler por nombre deja la conversación «leída»: el ajuste siguiente '
      'se pregunta', () async {
    tools.beginRequest();
    final t = await tools.run('play_trailer', jsonEncode({'title': 'Duna'}));
    expect(t.isError, isFalse);
    tools.beginRequest();
    host.confirmAnswer = false;
    await tools.run('set_setting', jsonEncode({'id': 'theme_mode', 'value': 'light'}));
    expect(host.changeQuestions, hasLength(1),
        reason: 'un título del catálogo volvió al modelo: ya no es gratis');
    expect(host.log.where((l) => l.startsWith('set:')), isEmpty);
  });

  test('borrar TODO el historial incluye lo de categorías con candado: la '
      'pregunta lleva la cifra entera y al modelo solo le llega el número',
      () async {
    await saveHistory(db, '6', ContentType.vod, title: 'Secreto de alcoba');
    await saveHistory(db, '3', ContentType.vod, title: 'El Padrino');
    await UserPreferences.setLockedCategories(['vx', 'lx']);
    await ParentalService.instance.setPin('1234');
    ParentalService.instance.relock();
    host.confirmAnswer = true;
    final o = await run('clear_data', {'what': 'history'});
    expect(host.confirmations.single.$3, 2,
        reason: 'la cifra de la pregunta cuenta también lo protegido');
    expect(o.result, {'ok': true, 'deleted': 2});
    expect(jsonEncode(o.result), isNot(contains('Secreto')));
    expect(o.done!.subject, isNull);
    expect(await WatchHistoryService().getAllWatchHistory(), isEmpty);
  });

  group('ajustes: solo lo permitido se cambia sin preguntar', () {
    AssistantSetting toggle(String id) => AssistantSetting(
          id: id,
          title: 'Ajuste $id',
          section: 'Otros',
          kind: 'toggle',
          value: true,
        );

    for (final id in [
      'cast_handoff', 'tv_standalone_allowed', 'backup_auto', 'dl_wifi_only', //
      'update_channel', 'launch_on_boot', 'ajuste_nuevo_sin_clasificar',
    ]) {
      test('$id: pregunta aunque sea el primer cambio de la petición',
          () async {
        host.list = [...host.list, toggle(id)];
        host.confirmAnswer = false;
        final no = await run('set_setting', {'id': id, 'value': false});
        expect(host.changeQuestions, hasLength(1), reason: 'pregunta');
        expect(host.log.where((l) => l.startsWith('set:')), isEmpty);
        expect(no.done?.kind, isNot(AssistantDoneKind.settingChanged));
        host.confirmAnswer = true;
        await run('set_setting', {'id': id, 'value': false});
        expect(host.changeQuestions, hasLength(2));
        expect(host.log.where((l) => l.startsWith('set:')), hasLength(1));
      });
    }

    test('lo permitido (aspecto, subtítulos) no pregunta en el primer cambio',
        () async {
      for (final id in ['tv_reduce_motion', 'subtitle_forced']) {
        host.list = [...host.list, toggle(id)];
        final o = await run('set_setting', {'id': id, 'value': false});
        expect(o.done?.kind, AssistantDoneKind.settingChanged, reason: id);
      }
      expect(host.changeQuestions, isEmpty);
    });

    test('TODO ajuste del registro está clasificado: permitido o preguntado',
        () {
      const free = AssistantToolbox.freeSettings;
      const asked = AssistantToolbox.askedSettings;
      expect(free.intersection(asked), isEmpty,
          reason: 'un ajuste no puede estar en las dos listas');
      // Toda clave declarada con `setting:` (aunque su fila aún no se vea) y
      // toda fila de Ajustes que el asistente puede cambiar.
      final known = <String>{
        for (final key in PrefsRegistry.settings) key.name,
        for (final e in SettingsRegistry.entries)
          if (e is ToggleEntry || e is ChoiceEntry<Object> || e is StepperEntry)
            e.id,
      };
      expect(PrefsRegistry.settings, isNotEmpty);
      expect(known.difference({...free, ...asked}), isEmpty,
          reason: 'ajuste nuevo sin clasificar: apúntalo en '
              'AssistantToolbox.freeSettings (inocuo, sin pregunta) o en '
              'askedSettings (pregunta siempre). Sin apuntar ya pregunta, '
              'pero alguien tiene que haberlo mirado');
      expect(free.difference(known), isEmpty,
          reason: 'permitido sin pregunta que ya no existe: quítalo');
      // Lo mínimo acordado.
      expect(asked, containsAll(['cast_handoff', 'tv_standalone_allowed']));
      for (final id in {...asked, 'ajuste_nuevo_sin_clasificar'}) {
        expect(AssistantToolbox.asksAlways(id), isTrue, reason: id);
      }
      for (final id in free) {
        expect(AssistantToolbox.asksAlways(id), isFalse, reason: id);
      }
    });

    test('lo permitido no toca red, copias, descargas, versiones, envíos ni '
        'control parental', () {
      for (final id in AssistantToolbox.freeSettings) {
        expect(
            id,
            isNot(matches(RegExp(
                r'^(cast|companion|dl_|backup|update|parental|launch|'
                r'user_agent|sources|locale|store|afr)'))),
            reason: id);
      }
    });
  });

  group('lo del usuario', () {
    test('seguir viendo, historial y Mi lista', () async {
      await saveHistory(db, '1', ContentType.vod, seconds: 1200, total: 9000);
      await saveHistory(db, '3', ContentType.vod, seconds: 9000, total: 9000);
      final cw = await run('get_library', {'list': 'continue_watching'});
      expect(titles(cw), ['Duna']);
      expect((cw.result['items'] as List).first['progress_percent'], 13);
      expect(titles(await run('get_library', {'list': 'history'})),
          unorderedEquals(['Duna', 'El Padrino']));

      await run('set_favorite', {'ref': await refOf('scream'), 'favorite': true});
      expect(titles(await run('get_library', {'list': 'favorites'})), ['Scream']);
      expect((await run('get_library', {'list': 'otra'})).isError, isTrue);
    });

    test('qué ver: por lo que ve, sin lo ya visto y con el porqué', () async {
      await saveHistory(db, '3', ContentType.vod, seconds: 9000, total: 9000);
      final o = await run('recommend', {'type': 'movie'});
      expect(titles(o), isNot(contains('El Padrino')));
      expect(titles(o), isNotEmpty);
      expect(
          (o.result['items'] as List).every((i) => (i as Map)['why'] != null),
          isTrue);
      final terror = await run('recommend', {'genre': 'terror'});
      expect(titles(terror), ['Scream']);
    });

    test('detalles de una serie, sin las órdenes escondidas en la sinopsis',
        () async {
      final o = await run('get_details', {'ref': await refOf('breaking bad')});
      expect(o.result['plot'], contains('profesor de química'));
      expect(o.result['seasons_note'], isNotNull);
      final safe = AssistantToolbox.scrub(
          AssistantToolbox.encode(o.result), [assistantPlaylist]);
      expect(safe, isNot(contains('player_api')));
    });
  });

  group('acciones', () {
    test('abrir, reproducir película, episodio y canal', () async {
      final movie = await refOf('padrino');
      expect((await run('open_title', {'ref': movie})).done!.kind,
          AssistantDoneKind.opened);
      expect((await run('play', {'ref': movie})).done!.kind,
          AssistantDoneKind.playing);
      final series = await refOf('office');
      await run('play', {'ref': series, 'season': 2, 'episode': 3});
      await run('play', {'ref': series});
      await run('play', {'ref': await refOf('deportes uno', type: 'live')});
      expect(host.log, [
        'open:El Padrino',
        'play:El Padrino',
        'play:The Office:2:3',
        'play:The Office',
        'play:Deportes Uno',
      ]);
    });

    test('argumentos que no valen vuelven como error, sin hacer nada', () async {
      final movie = await refOf('padrino');
      for (final o in [
        await run('play', {'ref': 't999'}),
        await run('play', {'ref': movie, 'season': 1}),
        await run('play', {'ref': movie, 'season': 1, 'episode': 1}),
        await tools.run('play', '{"ref": '),
        await tools.run('play', '[1]'),
        await run('no_existe'),
        await run('set_favorite', {'ref': movie}),
        await run('navigate', {'screen': 'luna'}),
      ]) {
        expect(o.isError, isTrue);
        expect(o.done, isNull);
      }
      expect(host.log, isEmpty);
    });

    test('tráiler: el vídeo si se conoce, si no la búsqueda', () async {
      await run('play_trailer', {'ref': await refOf('duna', type: 'movie')});
      await run('play_trailer', {'ref': await refOf('scream')});
      expect(host.log.first, 'trailer:abcDEF12345');
      expect(host.log.last, startsWith('trailer:Scream'));
      expect(host.log.last, endsWith(' trailer'));
    });

    test('Mi lista: añadir, quitar y deshacer', () async {
      final ref = await refOf('scream');
      final favorites = FavoritesRepository();
      final add = await run('set_favorite', {'ref': ref, 'favorite': true});
      expect(add.done!.kind, AssistantDoneKind.favoriteAdded);
      expect(await favorites.isFavorite('5', ContentType.vod), isTrue);
      await add.done!.undo!();
      expect(await favorites.isFavorite('5', ContentType.vod), isFalse);

      // Pedir lo que ya está no es un cambio: ni «hecho» ni deshacer.
      final again = await run('set_favorite', {'ref': ref, 'favorite': false});
      expect(again.result['unchanged'], isTrue);
      expect(again.done, isNull);
    });

    test('marcar visto y deshacer', () async {
      final ref = await refOf('scream');
      final o = await run('set_watched', {'ref': ref, 'watched': true});
      expect(o.done!.kind, AssistantDoneKind.markedWatched);
      expect(
          titles(await run(
              'search_catalog', {'type': 'movie', 'watched': 'watched'})),
          ['Scream']);
      await o.done!.undo!();
      expect(
          titles(await run(
              'search_catalog', {'type': 'movie', 'watched': 'watched'})),
          isEmpty);
      // Una serie sin episodios cargados no se puede marcar.
      expect(
          (await run('set_watched',
                  {'ref': await refOf('office'), 'watched': true}))
              .result['error'],
          'episodes_unknown');
    });

    test('ir a una pantalla; restaurar y PIN solo abren Ajustes', () async {
      await run('navigate', {'screen': 'my_list'});
      final o = await run('protected_action', {'action': 'restore_backup'});
      expect(o.result['note'], contains('user completes'));
      expect(host.log, ['go:myList', 'go:settings']);
      expect(host.confirmations, isEmpty);
    });

    test('listas: sin el nombre del servidor', () async {
      final o = await run('list_sources');
      expect(o.result['sources'], [
        {'name': 'List 1', 'kind': 'xtream', 'active': true},
      ]);
    });
  });

  group('ajustes', () {
    test('lista, busca y valida cada tipo de valor', () async {
      final all = await run('list_settings');
      // Los del control parental no se listan.
      expect(all.result['count'], 3);
      expect(jsonEncode(all.result), isNot(contains('parental')));
      final found = await run('list_settings', {'search': 'subtítulos'});
      expect((found.result['settings'] as List).single['id'], 'subtitle_font_size');

      expect((await run('set_setting', {'id': 'subtitle_font_size', 'value': 999}))
          .result['error'], 'invalid_value');
      expect((await run('set_setting', {'id': 'theme_mode', 'value': 'rosa'}))
          .result['error'], 'invalid_value');
      expect((await run('set_setting', {'id': 'autoplay_next', 'value': 'si'}))
          .result['error'], 'invalid_value');
      expect((await run('set_setting', {'id': 'inventado', 'value': 1}))
          .result['error'], 'unknown_setting');
      expect(host.log, isEmpty);
    });

    test('cambia, lo dice con el antes y el después, y deshace', () async {
      final o = await run('set_setting', {'id': 'subtitle_font_size', 'value': 52});
      // Al paso del ajuste.
      expect(host.log, ['set:subtitle_font_size=50']);
      expect(o.done!.kind, AssistantDoneKind.settingChanged);
      expect(o.done!.value, '50');
      expect(o.done!.before, '40');
      await o.done!.undo!();
      expect(host.log.last, 'set:subtitle_font_size=40');

      final theme = await run('set_setting', {'id': 'theme_mode', 'value': 'light'});
      expect(theme.done!.value, 'Claro');
      expect((await run('set_setting', {'id': 'theme_mode', 'value': 'light'}))
          .result['unchanged'], isTrue);
    });

    test('control parental: confirmación y PIN; sin ellos no cambia', () async {
      host.confirmAnswer = false;
      var o = await run('set_setting', {'id': 'parental_scope', 'value': false});
      expect(o.result['error'], 'declined');
      host
        ..confirmAnswer = true
        ..pinAnswer = false;
      o = await run('set_setting', {'id': 'parental_scope', 'value': false});
      expect(o.result['error'], 'parental_lock');
      expect(host.log.where((l) => l.startsWith('set:')), isEmpty);

      host.pinAnswer = true;
      o = await run('set_setting', {'id': 'parental_scope', 'value': false});
      expect(host.log.last, 'set:parental_scope=false');
      // Lo protegido no se deshace con un botón.
      expect(o.done!.undo, isNull);
    });
  });

  group('borrar', () {
    setUp(() async {
      await saveHistory(db, '1', ContentType.vod,
          at: DateTime(2026, 12, 30, 22), title: 'Duna');
      await saveHistory(db, '3', ContentType.vod,
          at: DateTime(2026, 12, 31, 22), title: 'El Padrino');
      await saveHistory(db, 'e1', ContentType.series,
          seriesId: 's1', at: DateTime(2026, 12, 31, 23), title: 'BB 1x01');
      await saveHistory(db, 'e2', ContentType.series,
          seriesId: 's1', at: DateTime(2026, 12, 31, 23, 30), title: 'BB 1x02');
    });

    Future<int> rows() async =>
        (await WatchHistoryService().getAllWatchHistory()).length;

    test('todo el historial: pregunta con la cantidad; «no» no borra nada',
        () async {
      host.confirmAnswer = false;
      var o = await run('clear_data', {'what': 'history'});
      expect(o.result['error'], 'declined');
      expect(o.done!.kind, AssistantDoneKind.declined);
      // Tres títulos: la serie cuenta una vez.
      expect(host.confirmations.single, (AssistantConfirm.clearHistory, null, 3));
      expect(await rows(), 4);

      host.confirmAnswer = true;
      o = await run('clear_data', {'what': 'history'});
      expect(o.done!.kind, AssistantDoneKind.historyCleared);
      expect(o.done!.undo, isNull);
      expect(await rows(), 0);
    });

    test('«lo de ayer» borra solo lo de ayer', () async {
      final o = await run('clear_data', {
        'what': 'history',
        'from_date': '2026-12-31',
        'to_date': '2026-12-31',
      });
      expect(host.confirmations.single,
          (AssistantConfirm.clearHistoryPart, null, 2));
      expect(o.result['deleted'], 2);
      final left = await WatchHistoryService().getAllWatchHistory();
      expect(left.single.streamId, '1');
    });

    test('una fecha mal escrita no borra nada', () async {
      final o = await run(
          'clear_data', {'what': 'history', 'from_date': 'ayer'});
      expect(o.result['error'], 'invalid_date');
      expect(host.confirmations, isEmpty);
      expect(await rows(), 4);
    });

    test('un título: sin preguntar y con deshacer', () async {
      final ref = await refOf('breaking bad');
      final o = await run('clear_data', {'what': 'history', 'ref': ref});
      expect(host.confirmations, isEmpty);
      expect(o.done!.kind, AssistantDoneKind.historyRemoved);
      expect(await rows(), 2);
      await o.done!.undo!();
      expect(await rows(), 4);
    });

    test('quitar de Seguir viendo necesita decir cuál', () async {
      expect((await run('clear_data', {'what': 'continue_watching'}))
          .result['error'], 'need_ref');
      final ref = await refOf('duna', type: 'movie');
      await run('clear_data', {'what': 'continue_watching', 'ref': ref});
      expect(titles(await run('get_library', {'list': 'continue_watching'})),
          isNot(contains('Duna')));
    });

    test('una referencia que no existe no borra «todo»', () async {
      final o = await run('clear_data', {'what': 'history', 'ref': 't999'});
      expect(o.result['error'], 'unknown_ref');
      expect(await rows(), 4);
    });

    test('Mi lista y búsquedas recientes', () async {
      await run('set_favorite', {'ref': await refOf('scream'), 'favorite': true});
      await RecentSearchesService.record('duna');
      var o = await run('clear_data', {'what': 'favorites'});
      expect(host.confirmations.last, (AssistantConfirm.clearFavorites, null, 1));
      expect(o.done!.kind, AssistantDoneKind.favoritesCleared);
      o = await run('clear_data', {'what': 'search_history'});
      expect(await RecentSearchesService.getAll(), isEmpty);
      // Sin nada que borrar, ni pregunta.
      final before = host.confirmations.length;
      await run('clear_data', {'what': 'favorites'});
      expect(host.confirmations.length, before);
    });

    test('desvincular una cuenta: con confirmación', () async {
      host.confirmAnswer = false;
      await run('disconnect_account', {'account': 'trakt'});
      expect(host.log, ['confirm:disconnectTrakt']);
      host.confirmAnswer = true;
      final o = await run('disconnect_account', {'account': 'drive'});
      expect(host.log.last, 'disconnect:drive');
      expect(o.done!.kind, AssistantDoneKind.accountDisconnected);
      expect((await run('disconnect_account', {'account': 'banco'})).isError,
          isTrue);
    });
  });

  group('Ajustes con PIN: lo destructivo que vive en Ajustes también lo pide',
      () {
    setUp(() async {
      await ParentalService.instance.setPin('1234');
      await parentalScopePref.write(['settings']);
      ParentalService.instance.relock();
      await saveHistory(db, '3', ContentType.vod, title: 'El Padrino');
    });

    test('sin dar el PIN: ni pregunta, ni borra, ni desvincula', () async {
      host.pinAnswer = false;
      for (final (order, args) in <(String, Map<String, Object?>)>[
        ('clear_data', {'what': 'history'}),
        ('clear_data', {'what': 'favorites'}),
        ('clear_data', {'what': 'search_history'}),
        ('disconnect_account', {'account': 'trakt'}),
        ('disconnect_account', {'account': 'drive'}),
      ]) {
        final o = await run(order, args);
        expect(o.result['error'], 'parental_lock', reason: '$order $args');
        expect(o.done, isNull);
      }
      expect(host.log.where((l) => !l.startsWith('pin')), isEmpty,
          reason: 'ni una confirmación ni una acción sin el PIN');
      expect(host.confirmations, isEmpty);
      expect(await WatchHistoryService().getAllWatchHistory(),
          hasLength(1));
    });

    test('con el PIN: sigue preguntando antes de borrar', () async {
      host.pinAnswer = true;
      host.confirmAnswer = false;
      final o = await run('clear_data', {'what': 'history'});
      expect(o.result['error'], isNot('parental_lock'));
      expect(host.confirmations, hasLength(1));
      expect(await WatchHistoryService().getAllWatchHistory(),
          hasLength(1));
    });

    test('un «no» al PIN vale para toda la petición', () async {
      host.pinAnswer = false;
      tools.beginRequest();
      await tools.run('clear_data', jsonEncode({'what': 'history'}));
      await tools.run('disconnect_account', jsonEncode({'account': 'trakt'}));
      expect(host.log.where((l) => l.startsWith('pin')), hasLength(1));
    });
  });

  test('sin lista activa, todo dice que falta y nada revienta', () async {
    AppState.currentPlaylist = null;
    expect((await run('search_catalog', {'query': 'x'})).result['error'],
        'no_playlist');
    expect((await run('navigate', {'screen': 'sources'})).isError, isFalse);
  });

  group('conexiones y listas', () {
    test('con todas las conexiones ocupadas no se abre ninguna más', () async {
      final ref = await refOf('scream');
      host.full = true;
      final o = await run('play', {'ref': ref});
      expect(o.result['error'], 'connections_full');
      expect(o.done!.kind, AssistantDoneKind.connectionsFull);
      // Ni una: la pantalla no llegó a recibir la orden.
      expect(host.log.where((l) => l.startsWith('play:')), isEmpty);

      host.full = false;
      expect((await run('play', {'ref': ref})).done!.kind,
          AssistantDoneKind.playing);
      expect(host.log.where((l) => l.startsWith('play:')), hasLength(1));
    });

    test('cambiar de lista: pregunta la app con su nombre; «no» no cambia',
        () async {
      final other = Playlist(
        id: 'pl-otra',
        name: 'Casa de «Pedro» y mucho más texto del que cabe en una pregunta',
        type: PlaylistType.m3u,
        url: 'http://otra.example/l.m3u',
        createdAt: DateTime(2026),
      );
      await PlaylistService.savePlaylist(other);
      final all = await PlaylistService.getPlaylists();
      final n = all.indexWhere((p) => p.id == other.id) + 1;

      host.confirmAnswer = false;
      var o = await run('navigate', {'screen': 'sources', 'source': n});
      expect(o.result['error'], 'declined');
      expect(host.switched, isEmpty);
      final (change, subject) = host.changeQuestions.single;
      expect(change, AssistantChange.switchSource);
      // El nombre va acotado y sin comillas: es texto libre.
      expect(subject.length, lessThanOrEqualTo(41));
      expect(subject, isNot(contains('«')));

      host.confirmAnswer = true;
      o = await run('navigate', {'screen': 'sources', 'source': n});
      expect(o.done!.kind, AssistantDoneKind.sourceSwitched);
      expect(host.switched, ['pl-otra']);
      // El nombre no viaja al modelo.
      expect(jsonEncode(o.result), isNot(contains('Pedro')));

      // La activa, una que no existe y un número con otra pantalla.
      final mine = all.indexWhere((p) => p.id == assistantPlaylist.id) + 1;
      expect((await run('navigate', {'screen': 'sources', 'source': mine}))
          .result['unchanged'], isTrue);
      expect((await run('navigate', {'screen': 'sources', 'source': 99}))
          .result['error'], 'unknown_source');
      expect((await run('navigate', {'screen': 'home', 'source': n})).isError,
          isTrue);
      expect(host.switched, hasLength(1));
    });
  });

}
