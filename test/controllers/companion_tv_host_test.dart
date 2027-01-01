// Las órdenes del compañero con la app de VERDAD debajo (base de datos,
// buscador, favoritos, control parental, campo de texto con foco): lo que
// contestaría la TV, sin red y sin proveedor.
import 'dart:convert';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_tv_host.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/widgets/cast/handoff_host.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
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
      expect(t.echo, isFalse, reason: 'nadie lo declaró inofensivo');
      expect(textStateOf(t, CommandRole.device).containsKey('value'), isFalse);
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
      for (final role in CommandRole.values) {
        expect(jsonEncode(textStateOf(t, role)).contains('sk-secreta'), isFalse,
            reason: role.name);
      }
      expect(textStateOf(t, CommandRole.device)['secret'], isTrue);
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
      await tester.enterText(find.byType(TextField), 'Casa');
      await tester.pump(const Duration(milliseconds: 300));
      // Avisa de que cambió, pero de un campo que ninguna pantalla apuntó no
      // sale lo escrito: ni a un aparato emparejado.
      expect((sent.last['d'] as Map)['echo'], isFalse);
      expect(jsonEncode(sent).contains('Casa'), isFalse);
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

  group('los formularios de lista de verdad: nada de la cuenta sale', () {
    const secretUser = 'usuario-de-la-lista';
    const secretPass = 'clave-de-la-lista';
    const secretHost = 'servidor-de-la-lista.example';
    final other = Playlist(
      id: 'otra-lista',
      name: 'Otra lista',
      type: PlaylistType.xtream,
      url: 'http://$secretHost:8080',
      username: secretUser,
      password: secretPass,
      createdAt: DateTime(2026),
    );
    final m3u = Playlist(
      id: 'lista-m3u',
      name: 'Lista de archivo',
      type: PlaylistType.m3u,
      url: 'http://$secretHost/get.php?username=$secretUser&password=$secretPass',
      createdAt: DateTime(2026),
    );
    const secrets = [secretUser, secretPass, secretHost];

    setUp(() => setUpHarness(tv: false));
    tearDown(() async {
      stopPublishingTextChanges();
      RemoteTextTargets.reset();
      await tearDownHarness();
    });

    /// Enfoca uno a uno todos los campos de la pantalla y comprueba lo que
    /// contestaría `text.state` a cada papel y lo que se avisa a los suscritos.
    Future<int> sweep(WidgetTester tester, String state) async {
      final commands = AppCommands();
      defineCompanionTopics(commands.events, enabled: () => true);
      final sent = <String>[];
      for (final role in [CommandRole.device, CommandRole.web]) {
        commands.events.subscribe(
            Object(),
            CommandContext(role: role),
            (event, data) async => sent.add(jsonEncode({'ev': event, 'd': data})),
            {'text'});
      }
      publishTextChanges(commands: commands);
      var seen = 0;
      final count = tester
          .stateList<EditableTextState>(find.byType(EditableText))
          .length;
      for (var i = 0; i < count; i++) {
        // De nuevo cada vez: al cambiar el foco la pantalla se repinta.
        final fields = tester
            .stateList<EditableTextState>(find.byType(EditableText))
            .toList();
        if (i >= fields.length) break;
        final field = fields[i];
        if (field.widget.readOnly) continue;
        field.widget.focusNode.requestFocus();
        await tester.pump(const Duration(milliseconds: 300));
        final target = focusedTextTarget();
        expect(target, isNotNull, reason: '$state: campo sin destino');
        seen++;
        final has = field.textEditingValue.text;
        for (final role in CommandRole.values) {
          final wire = textStateOf(target, role);
          expect(wire.containsKey('value'), isFalse,
              reason: '$state · ${role.name} · «${wire['label']}»');
          final text = jsonEncode(wire);
          for (final s in secrets) {
            expect(text.contains(s), isFalse,
                reason: '$state · ${role.name}: sale «$s»');
          }
          if (has.length > 3) {
            expect(text.contains(has), isFalse,
                reason: '$state · ${role.name}: sale lo escrito');
          }
        }
        // Lo tecleado con el mando tampoco llega a los suscritos.
        field.userUpdateTextEditingValue(
            TextEditingValue(text: '$has-tecleado-en-la-tv'),
            SelectionChangedCause.keyboard);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(sent, isNotEmpty, reason: '$state: nadie fue avisado');
      for (final line in sent) {
        expect(line.contains('tecleado-en-la-tv'), isFalse, reason: state);
        for (final s in secrets) {
          expect(line.contains(s), isFalse, reason: '$state: aviso con «$s»');
        }
      }
      stopPublishingTextChanges();
      await tester.pump(const Duration(milliseconds: 300));
      return seen;
    }

    testWidgets('editar una lista Xtream (otra que la activa), con la clave '
        'tapada y a la vista', (tester) async {
      await pumpScreen(tester, NewXtreamCodePlaylistScreen(editing: other),
          size: phoneSize);
      expect(find.text(secretUser), findsOneWidget,
          reason: 'la pantalla sí lo tiene escrito');
      expect(await sweep(tester, 'xtream'), greaterThanOrEqualTo(4));
      // «Mostrar contraseña», alcanzable con teclas desde fuera.
      await tester.ensureVisible(find.byTooltip('Mostrar contraseña'));
      await tester.tap(find.byTooltip('Mostrar contraseña'));
      await tester.pump();
      expect(await sweep(tester, 'xtream, clave a la vista'),
          greaterThanOrEqualTo(4));
    });

    testWidgets('editar una lista M3U por dirección', (tester) async {
      await pumpScreen(tester, NewM3uPlaylistScreen(editing: m3u),
          size: phoneSize);
      expect(await sweep(tester, 'm3u'), greaterThanOrEqualTo(1));
    });

    testWidgets('alta de lista nueva: lo que se va tecleando no sale',
        (tester) async {
      await pumpScreen(tester, const NewXtreamCodePlaylistScreen(),
          size: phoneSize);
      expect(await sweep(tester, 'alta xtream'), greaterThanOrEqualTo(4));
    });
  });

  group('preguntas que se contestan delante de la TV', () {
    late AppCommands registry;
    late NavigatorState nav;
    const phone = CommandContext(
        role: CommandRole.device, face: CommandFace.app, deviceName: 'Pixel');

    setUp(() {
      TvOnlyPrompts.reset();
      registry = AppCommands()..registerAll(appCompanionCommands());
      // En la app es el navegador raíz; aquí, el de la prueba.
      TvOnlyPrompts.reset();
      TvOnlyPrompts.checks.add(() => tvDialogOnTop(nav));
    });
    tearDown(() {
      TvOnlyPrompts.reset();
      TvOnlyScreens.reset();
      RemoteTextTargets.reset();
    });

    Future<void> home(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('es'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppThemes.themeFor(Brightness.dark),
        home: Builder(builder: (context) {
          nav = Navigator.of(context);
          return const Scaffold(
              body: TextField(autofocus: true, key: ValueKey('campo')));
        }),
      ));
      await tester.pump();
    }

    /// Con [question] abierta: ni teclas ni texto desde fuera, y sigue abierta.
    Future<void> refuses(WidgetTester tester, String question) async {
      expect(tvDialogOnTop(nav), isTrue, reason: question);
      for (final key in NavCommands.keys) {
        final r = await registry.dispatch(phone, NavCommands.key, {'key': key});
        expect(r.error, HandoffCode.busy, reason: '$question · $key');
      }
      expect(
          (await registry.dispatch(phone, TextCommands.set, {'value': 'x'}))
              .error,
          anyOf(HandoffCode.busy, CompanionCode.noField),
          reason: question);
      expect((await registry.dispatch(phone, TextCommands.submit, {})).error,
          anyOf(HandoffCode.busy, CompanionCode.noField),
          reason: question);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tvDialogOnTop(nav), isTrue,
          reason: '$question: la cerraron desde fuera');
    }

    testWidgets('«¿Recibir la configuración?»', (tester) async {
      await home(tester);
      bool? answer;
      unawaited(askReceiveConfig(nav, 'Pixel').then((a) => answer = a));
      await tester.pumpAndSettle();
      await refuses(tester, 'configuración');
      expect(answer, isNull, reason: 'nadie contestó por el de delante');
      nav.pop(false);
      await tester.pumpAndSettle();
      expect(answer, isFalse);
      expect(tvDialogOnTop(nav), isFalse);
      // Sin pregunta, las teclas vuelven a entrar.
      expect(
          (await registry.dispatch(phone, NavCommands.key, {'key': 'up'})).error,
          isNot(HandoffCode.busy));
    });

    testWidgets('el código para emparejar, a pantalla completa',
        (tester) async {
      await home(tester);
      final pin = CastPinPresenter()
        ..show(nav, '123456', compact: false, onClosed: () {});
      await tester.pumpAndSettle();
      await refuses(tester, 'código');
      expect(pin.visible, isTrue);
      nav.pop();
      await tester.pumpAndSettle();
    });

    testWidgets('«¿Sigues ahí?»', (tester) async {
      await home(tester);
      bool? answer;
      CastStillThereDialog().show(nav, (a) => answer = a);
      await tester.pumpAndSettle();
      await refuses(tester, 'sigues ahí');
      expect(answer, isNull);
      nav.pop(true);
      await tester.pumpAndSettle();
    });

    testWidgets('el PIN parental', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      await tester.runAsync(() => ParentalService.instance.setPin('4321'));
      addTearDown(() => tester.runAsync(ParentalService.instance.clearPin));
      await home(tester);
      bool? answer;
      unawaited(showParentalPinDialog(nav.context, always: true)
          .then((a) => answer = a));
      // Con tiempos fijos: el teclado del PIN tiene animaciones propias.
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await refuses(tester, 'PIN parental');
      expect(answer, isNull);
      nav.pop(false);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('una confirmación cualquiera («¿Borrar…?»)', (tester) async {
      await home(tester);
      unawaited(showDialog<bool>(
          context: nav.context,
          builder: (_) => const AlertDialog(title: Text('¿Borrar la lista?'))));
      await tester.pumpAndSettle();
      await refuses(tester, 'confirmación');
      nav.pop();
      await tester.pumpAndSettle();
    });

    testWidgets('«¿Borrar la lista?» (diálogo de la app, showRensiDialog): OK '
        'desde fuera no lo confirma', (tester) async {
      await home(tester);
      bool? answer;
      var answered = false;
      // El foco en «Borrar», como lo dejaría quien va a confirmarlo.
      unawaited(showRensiDialog<bool>(
        nav.context,
        title: '¿Borrar la lista?',
        message: 'Se borrará de esta TV.',
        actions: const [
          RensiDialogAction(label: 'Cancelar', value: false),
          RensiDialogAction(
              label: 'Borrar',
              value: true,
              style: RensiButtonStyle.destructive,
              autofocus: true),
        ],
      ).then((a) {
        answered = true;
        answer = a;
      }));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('¿Borrar la lista?'), findsOneWidget);
      await refuses(tester, 'borrar lista');
      expect(answered, isFalse, reason: 'nadie pulsó «Borrar» desde fuera');
      expect(answer, isNull);
      nav.pop(false);
      await tester.pump(const Duration(seconds: 1));
      expect(answer, isFalse);
    });

    testWidgets('un menú emergente tampoco se maneja desde fuera',
        (tester) async {
      await home(tester);
      unawaited(showMenu<int>(
          context: nav.context,
          position: RelativeRect.fill,
          items: const [PopupMenuItem(value: 1, child: Text('Borrar'))]));
      await tester.pumpAndSettle();
      await refuses(tester, 'menú');
      nav.pop();
      await tester.pumpAndSettle();
    });

    testWidgets('una hoja sin marcar también es una pregunta; marcada con '
        '`remoteNavigable`, se recorre', (tester) async {
      await home(tester);
      unawaited(showModalBottomSheet<void>(
          context: nav.context, builder: (_) => const Text('opciones')));
      await tester.pumpAndSettle();
      await refuses(tester, 'hoja sin marcar');
      nav.pop();
      await tester.pumpAndSettle();
      unawaited(remoteNavigable(
          nav.context,
          () => showModalBottomSheet<void>(
              context: nav.context, builder: (_) => const Text('ordenar'))));
      await tester.pumpAndSettle();
      expect(tvDialogOnTop(nav), isFalse);
      expect(
          (await registry.dispatch(phone, NavCommands.key, {'key': 'down'}))
              .error,
          isNot(HandoffCode.busy));
      nav.pop();
      await tester.pumpAndSettle();
      expect(TvOnlyScreens.navigable, isEmpty);
    });
  });

  group('lo que se pide al proveedor desde fuera', () {
    late List<String> asked;
    late AppSearchHost search;
    late _CountingHandoff handoff;
    var answer = false;

    setUp(() async {
      await setUpHarness();
      AppState.currentPlaylist = await seedXtreamHome(harnessDb);
      await SearchRepository.instance.warmUp();
      asked = [];
      answer = false;
      handoff = _CountingHandoff();
      search = AppSearchHost(
          handoff: handoff,
          provider: ProviderGate((key) async {
            asked.add(key);
            return answer; // false: el proveedor no tiene nada (o no contesta)
          }));
    });
    tearDown(tearDownHarness);

    test('30 veces los episodios de una serie sin abrir: una consulta',
        () async {
      const show = ShowKey('series_1_series_0', '');
      final real = ShowKey(
          show.id,
          (await search.search('breaking',
                  type: CatalogEntry.show, offset: 0, limit: 1, urlKey: key))!
              .items
              .single
              .source);
      for (var i = 0; i < 30; i++) {
        expect(await search.episodes(real, session: 'guest:'), isEmpty);
      }
      expect(asked, hasLength(1));
      // Otras series, ya por encima del tope de quien pregunta: lo dice.
      await search.episodes(ShowKey('series_1_series_2', real.source),
          session: 'guest:');
      await expectLater(
          search.episodes(ShowKey('series_1_series_3', real.source),
              session: 'guest:'),
          throwsA(isA<ProviderLimited>()));
      expect(asked, hasLength(2));
      // Y diez a la vez de otra serie: una.
      final other = ShowKey('series_1_series_1', real.source);
      await Future.wait([
        for (var i = 0; i < 10; i++) search.episodes(other, session: 'web:$i')
      ]);
      expect(asked, hasLength(3));
    });

    test('«Ver en la TV» con episodios inventados: tope, y no se abre nada',
        () async {
      final source = (await search.search('breaking',
              type: CatalogEntry.show, offset: 0, limit: 1, urlKey: key))!
          .items
          .single
          .source;
      final codes = <String>[];
      for (var i = 0; i < 30; i++) {
        codes.add(await search.watch(
          HandoffRef(
              contentType: 'series',
              id: 'episodio-inventado-$i',
              seriesId: 'serie-inventada-$i',
              source: source),
          posMs: 0,
          urlKey: key,
          session: 'guest:',
        ));
      }
      expect(codes.toSet(), {CompanionCode.notFound, CommandError.rate});
      expect(codes.where((c) => c == CompanionCode.notFound), hasLength(2));
      expect(asked.length, 2, reason: 'tope por quien pregunta');
      expect(handoff.opened, 0,
          reason: 'lo que no existe no llega a abrirse (abrirlo preguntaría '
              'otra vez al proveedor)');
      // El mismo episodio inventado de una serie real: una consulta y ya.
      for (var i = 0; i < 10; i++) {
        await search.watch(
          HandoffRef(
              contentType: 'series',
              id: 'no-existe',
              seriesId: 'series_1_series_0',
              source: source),
          posMs: 0,
          urlKey: key,
          session: 'device:movil',
        );
      }
      expect(asked.where((k) => k.endsWith('series_1_series_0')), hasLength(1));
      expect(handoff.opened, 0);
    });

    test('`item.open` (relevo) y `search.episodes` comparten el tope de la TV',
        () async {
      final counted = <String>[];
      ProviderGate.series = ProviderGate((k) async {
        counted.add(k);
        return false;
      });
      addTearDown(() => ProviderGate.series = null);
      final shared = AppSearchHost(); // sin paso propio: el de la base
      final relay = AppHandoffHost(navigator: () => null);
      final source = (await search.search('breaking',
              type: CatalogEntry.show, offset: 0, limit: 1, urlKey: key))!
          .items
          .single
          .source;
      // La misma serie por las dos puertas: una sola consulta.
      await relay.open(
          HandoffRef(
              contentType: 'series',
              id: 'no-existe',
              seriesId: 'comun',
              source: source),
          posMs: 0,
          urlKey: key,
          from: 'otra tele');
      expect(await shared.episodes(ShowKey('comun', source), session: 'movil'),
          anyOf(isNull, isEmpty));
      expect(counted, ['comun']);
      // Diez aparatos por el relevo, todas series distintas: el tope entre
      // todos (6 por minuto) se gasta ahí…
      final codes = <String>[];
      for (var i = 0; i < 10; i++) {
        codes.add(await relay.open(
            HandoffRef(
                contentType: 'series',
                id: 'e$i',
                seriesId: 'relevo-$i',
                source: source),
            posMs: 0,
            urlKey: key,
            from: 'tele-$i'));
      }
      expect(counted, hasLength(6));
      expect(codes, contains(CommandError.rate));
      // …y la búsqueda de la cara app, que es OTRA área y otro aparato, ya no
      // puede hacer preguntar: son 6 de la TV entera, no 6 cada una.
      await expectLater(
          shared.episodes(ShowKey('series_1_series_1', source),
              session: 'movil-nuevo'),
          throwsA(isA<ProviderLimited>()));
      expect(counted, hasLength(6));
    });

    testWidgets('abrir fichas desde fuera: con tope, sin apilar y sin tapar '
        'una pregunta', (tester) async {
      late NavigatorState nav;
      await pumpScreen(tester, Builder(builder: (context) {
        nav = Navigator.of(context);
        return const Scaffold(body: Text('inicio'));
      }));
      final gateAsked = <String>[];
      final host = AppSearchHost(
          navigator: () => nav,
          provider: ProviderGate((key) async {
            gateAsked.add(key);
            return false;
          }));
      Future<String> detail(CatalogKey k, {String session = 'web:'}) async =>
          (await tester.runAsync(
              () => host.showDetail(k, key, session: session)))!;
      // Una ruta encima de la de inicio, o ninguna.
      int depth() => nav.canPop() ? 2 : 1;

      final source = (await tester.runAsync(() => search.search('breaking',
              type: CatalogEntry.show, offset: 0, limit: 1, urlKey: key)))!
          .items
          .single
          .source;
      // Serie sin episodios aquí: pasa por el tope; el proveedor no tiene
      // nada → no se abre ninguna ficha (abrirla volvería a preguntar).
      final series = CatalogKey.show(ShowKey('series_1_series_0', source));
      expect(await detail(series), CompanionCode.notFound);
      expect(gateAsked, hasLength(1));
      expect(depth(), 1);
      // Demasiado seguido.
      expect(await detail(series), CommandError.rate);
      // Más series por encima del tope de quien pregunta: `rate`, sin abrir.
      await tester.pump(const Duration(seconds: 2));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1600)));
      expect(await detail(CatalogKey.show(ShowKey('series_1_series_1', source))),
          CompanionCode.notFound);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1600)));
      expect(await detail(CatalogKey.show(ShowKey('series_1_series_2', source))),
          CommandError.rate);
      expect(gateAsked, hasLength(2));
      expect(depth(), 1);
      // Con una pregunta abierta en la TV no se abre nada encima.
      unawaited(showRensiDialog<bool>(nav.context,
          title: '¿Borrar la lista?',
          message: 'No se puede deshacer',
          actions: const [
            RensiDialogAction(label: 'Borrar', value: true, autofocus: true),
          ]));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1600)));
      final movie = (await tester.runAsync(() => search.search('matrix',
              type: CatalogEntry.vod, offset: 0, limit: 1, urlKey: key)))!
          .items
          .single;
      expect(await detail(CatalogKey.ref(movie.ref!)), HandoffCode.busy);
      nav.pop();
      await tester.pump(const Duration(seconds: 1));
      // Sin apilar: la segunda ficha abierta desde fuera sustituye a la
      // primera si sigue encima.
      for (var i = 0; i < 2; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 1600)));
        expect(await detail(CatalogKey.ref(movie.ref!)), SearchCommands.opened);
        await tester.pump(const Duration(milliseconds: 600));
        expect(depth(), 2);
      }
      nav.pop();
      await tester.pump(const Duration(seconds: 1));
      expect(depth(), 1, reason: 'había una sola ficha, no dos apiladas');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    test('una película que sí está se abre sin preguntar nada al proveedor',
        () async {
      final movie = (await search.search('matrix',
              type: CatalogEntry.vod, offset: 0, limit: 1, urlKey: key))!
          .items
          .single;
      expect(
          await search.watch(movie.ref!, posMs: 0, urlKey: key, session: 'x'),
          HandoffCode.opened);
      expect(handoff.opened, 1);
      expect(asked, isEmpty);
    });
  });
}

class _CountingHandoff implements HandoffHost {
  int opened = 0;

  @override
  Future<String> open(HandoffRef ref,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = ''}) async {
    opened++;
    return HandoffCode.opened;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
