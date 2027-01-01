// Las órdenes del compañero con la app de VERDAD debajo (base de datos,
// buscador, favoritos, control parental, campo de texto con foco): lo que
// contestaría la TV, sin red y sin proveedor.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_tv_host.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';

import '../integration/harness.dart';
import '../integration/seed.dart';

String key(String url) => 'k';

/// Lo que la semilla tiene de cuenta: nada de esto puede salir.
const account = ['example.test', 'testuser', 'testpass'];

void main() {
  group('catálogo de verdad', () {
    late AppSearchHost search;
    late AppLibraryHost library;

    setUp(() async {
      await setUpHarness();
      AppState.currentPlaylist = await seedXtreamHome(harnessDb);
      await SearchRepository.instance.warmUp();
      search = AppSearchHost();
      library = AppLibraryHost();
    });
    tearDown(tearDownHarness);

    Future<List<CatalogEntry>> find(String q, String type) async =>
        (await search.search(q,
                type: type, offset: 0, limit: 20, urlKey: key))!
            .items;

    test('busca películas, series y canales de la lista activa', () async {
      final movie = (await find('matrix', CatalogEntry.vod)).single;
      expect(movie.title, 'The Matrix');
      expect(movie.kind, CatalogEntry.vod);
      expect(movie.ref!.id, 'vod_1_movie_4');
      expect(movie.ref!.isValid, isTrue);

      final show = (await find('breaking', CatalogEntry.show)).single;
      expect(show.kind, CatalogEntry.show);
      expect(show.showId, 'series_1_series_0');
      expect(show.title, 'Breaking Bad');

      final channels = await find('cnn', CatalogEntry.live);
      expect(channels.map((c) => c.title),
          containsAll(['CNN', 'CNN en Español']));
      expect(channels.every((c) => c.kind == CatalogEntry.live), isTrue);

      expect(await find('zzzz', CatalogEntry.vod), isEmpty);
    });

    test('nada de la cuenta viaja en lo que se contesta', () async {
      final all = [
        ...await find('matrix', CatalogEntry.vod),
        ...await find('the', CatalogEntry.show),
        ...await find('espn', CatalogEntry.live),
      ];
      expect(all, isNotEmpty);
      final wire = jsonEncode(entriesToWire(all));
      for (final s in account) {
        expect(wire.contains(s), isFalse, reason: s);
      }
      expect(wire.contains('://'), isFalse);
    });

    test('una categoría oculta por el control parental no aparece',
        () async {
      await UserPreferences.setHiddenCategories(['vod_1']);
      await SearchRepository.instance.warmUp();
      expect(await find('matrix', CatalogEntry.vod), isEmpty);
      expect(await find('superbad', CatalogEntry.vod), hasLength(1));
    });

    test('sin lista en la TV', () async {
      AppState.currentPlaylist = null;
      expect(
          await search.search('matrix',
              type: CatalogEntry.vod, offset: 0, limit: 5, urlKey: key),
          isNull);
      expect(await library.continueWatching(5, key), isNull);
      expect(await library.later(5, key), isNull);
    });

    test('«Ver después»: guardar una película y una serie, verlas y quitarlas',
        () async {
      expect(await library.later(10, key), isEmpty);
      final movie = (await find('matrix', CatalogEntry.vod)).single;
      final show = (await find('breaking', CatalogEntry.show)).single;
      final movieKey = CatalogKey.ref(movie.ref!);
      final showKey = CatalogKey.show(ShowKey(show.showId, show.source));

      expect(await library.isSaved(movieKey, key), isFalse);
      expect(await library.save(movieKey, true, key), isTrue);
      expect(await library.save(movieKey, true, key), isTrue,
          reason: 'guardar dos veces no lo duplica');
      expect(await library.save(showKey, true, key), isTrue);
      expect(await library.isSaved(movieKey, key), isTrue);

      final later = (await library.later(10, key))!;
      expect(later.map((e) => e.title),
          unorderedEquals(['The Matrix', 'Breaking Bad']));
      expect(later.every((e) => e.saved == true), isTrue);
      expect(later.firstWhere((e) => e.title == 'Breaking Bad').kind,
          CatalogEntry.show);
      final wire = jsonEncode(entriesToWire(later));
      for (final s in account) {
        expect(wire.contains(s), isFalse, reason: s);
      }

      expect(await library.save(movieKey, false, key), isFalse);
      expect((await library.later(10, key))!.map((e) => e.title),
          ['Breaking Bad']);
    });

    test('guardar algo que no está en la lista: no se inventa', () async {
      final movie = (await find('matrix', CatalogEntry.vod)).single;
      final ghost = CatalogKey.show(ShowKey('no-existe', movie.ref!.source));
      expect(await library.save(ghost, true, key), isNull);
      expect(await library.isSaved(ghost, key), isNull);
      // De otra lista.
      final other = CatalogKey.show(const ShowKey('series_1_series_0', 'otra'));
      expect(await library.save(other, true, key), isNull);
    });

    test('«Seguir viendo» sin nada a medias', () async {
      expect(await library.continueWatching(10, key), isEmpty);
    });

    test('episodios de una serie que la TV aún no abrió: sin red, ninguno',
        () async {
      final show = (await find('breaking', CatalogEntry.show)).single;
      expect(await search.episodes(ShowKey(show.showId, show.source)), isEmpty);
      expect(await search.episodes(const ShowKey('no-existe', 'x')), isNull);
    });

    test('las órdenes enteras sobre la app: buscar por el registro',
        () async {
      final registry = AppCommands()
        ..registerAll(appCompanionCommands(enabled: () => true));
      const ctx = CommandContext(role: CommandRole.web, face: CommandFace.web);
      final r = await registry.dispatch(
          ctx, SearchCommands.query, {'q': 'matrix', 'type': 'vod'});
      expect(r.ok, isTrue);
      final wire = jsonEncode(r.toJson());
      expect(wire, contains('The Matrix'));
      for (final s in account) {
        expect(wire.contains(s), isFalse, reason: s);
      }
      // Nada reproduciéndose.
      expect((await registry.dispatch(ctx, PlaybackCommands.state, {})).error,
          CompanionCode.nothing);
      expect((await registry.dispatch(ctx, PlaybackCommands.toggle, {})).error,
          CompanionCode.nothing);
    });
  });

  group('el campo con foco en la TV', () {
    tearDown(RemoteTextTargets.reset);

    Future<void> field(WidgetTester tester, TextField f) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: f)));
      await tester.pump();
    }

    testWidgets('sin foco en un campo no hay dónde escribir', (tester) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: TextButton(
                  autofocus: true,
                  onPressed: () {},
                  child: const Text('x')))));
      await tester.pump();
      expect(focusedTextTarget(), isNull);
    });

    testWidgets('un campo corriente: se lee, se escribe entero y se acepta',
        (tester) async {
      final c = TextEditingController(text: 'hola');
      final submitted = <String>[];
      final changed = <String>[];
      await field(
          tester,
          TextField(
            controller: c,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(labelText: 'Buscar'),
            onChanged: changed.add,
            onSubmitted: submitted.add,
          ));
      final t = focusedTextTarget()!;
      expect(t.read(), 'hola');
      expect(t.label, 'Buscar');
      expect(t.kind, RemoteTextKind.search);
      expect(t.secret, isFalse);
      t.write('dune', from: 'Pixel');
      await tester.pump();
      expect(c.text, 'dune');
      expect(c.selection.baseOffset, 4);
      expect(changed, ['dune'], reason: 'la pantalla se entera como si se '
          'hubiera tecleado');
      // El mismo campo, aunque se pregunte otra vez.
      expect(focusedTextTarget()!.sameFieldAs(t), isTrue);
      t.submit!();
      await tester.pump();
      expect(submitted, ['dune']);
    });

    testWidgets('una clave se reconoce y no se cuenta', (tester) async {
      final c = TextEditingController(text: 'sk-secreta');
      await field(
          tester,
          TextField(
              controller: c,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Clave')));
      final t = focusedTextTarget()!;
      expect(t.secret, isTrue);
      final wire = jsonEncode(textStateOf(t));
      expect(wire.contains('sk-secreta'), isFalse);
      expect(textStateOf(t)['secret'], isTrue);
    });

    testWidgets('número, dirección y solo lectura', (tester) async {
      await field(tester,
          const TextField(autofocus: true, keyboardType: TextInputType.number));
      expect(focusedTextTarget()!.kind, RemoteTextKind.number);
      await field(
          tester,
          const TextField(
              key: ValueKey('url'),
              autofocus: true,
              keyboardType: TextInputType.url));
      expect(focusedTextTarget()!.kind, RemoteTextKind.url);
      await field(
          tester,
          const TextField(
              key: ValueKey('ro'), autofocus: true, readOnly: true));
      expect(focusedTextTarget(), isNull);
    });

    testWidgets('al cambiar el foco se avisa a los móviles suscritos',
        (tester) async {
      final commands = AppCommands();
      final sent = <Map<String, dynamic>>[];
      final connection = Object();
      var on = true;
      defineCompanionTopics(commands.events, enabled: () => on);
      const ctx = CommandContext(role: CommandRole.device, face: CommandFace.app);
      commands.events.subscribe(connection, ctx,
          (event, data) async => sent.add({'ev': event, 'd': data}), {'text'});
      publishTextChanges(commands: commands);
      await field(
          tester,
          const TextField(
              autofocus: true,
              decoration: InputDecoration(labelText: 'Nombre de la lista')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(sent, isNotEmpty);
      expect(sent.last['ev'], 'text');
      expect((sent.last['d'] as Map)['label'], 'Nombre de la lista');
      // Y lo que se escribe en la TV con su mando, también.
      final before = sent.length;
      await tester.enterText(find.byType(TextField), 'Casa');
      await tester.pump(const Duration(milliseconds: 300));
      expect(sent.length, greaterThan(before));
      expect((sent.last['d'] as Map)['value'], 'Casa');
      // Apagan «Conectar el móvil»: ya no sale nada, aunque siga suscrito.
      on = false;
      final quiet = sent.length;
      await tester.enterText(find.byType(TextField), 'Casa 2');
      await tester.pump(const Duration(milliseconds: 300));
      expect(sent.length, quiet);
      commands.events.unsubscribe(connection);
      stopPublishingTextChanges();
      await tester.pump(const Duration(milliseconds: 300));
    });

    test('los avisos son para quien puede manejar, con la función encendida',
        () {
      final events = AppCommands().events;
      const full = CommandContext(role: CommandRole.device);
      const limited =
          CommandContext(role: CommandRole.device, allowed: {'send', 'bring'});
      const guest = CommandContext(role: CommandRole.guest);
      expect(events.allows('text', full), isFalse, reason: 'sin declarar');
      var on = true;
      defineCompanionTopics(events, enabled: () => on);
      expect(events.allows('text', full), isTrue);
      expect(events.allows('state', full), isTrue);
      expect(events.allows('text', limited), isFalse);
      expect(events.allows('text', guest), isFalse);
      on = false;
      expect(events.allows('text', full), isFalse);
    });

    test('registrar el área dos veces no la duplica', () {
      final before = CastReceiverRuntime.areas.length;
      registerCompanionArea();
      registerCompanionArea();
      expect(CastReceiverRuntime.areas.length,
          anyOf(before, before + 1));
      expect(
          CastReceiverRuntime.areas
              .where((a) => a.names.contains(TextCommands.set)),
          hasLength(1));
    });
  });
}
