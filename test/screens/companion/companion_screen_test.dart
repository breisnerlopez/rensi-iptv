// La pantalla «Manejar la TV» del teléfono, estado por estado: lo que se lee,
// lo que se pulsa y lo que le llega a la TV.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_controller.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/screens/companion/companion_wiring.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';

import 'companion_harness.dart';

void main() {
  late Rig rig;
  setUp(() => rig = Rig());

  Future<void> ready(WidgetTester tester, {bool field = true}) async {
    if (!field) rig.salon.app.field = null;
    await rig.known(rig.salon);
    await rig.open(tester);
    expect(rig.c.phase, CompanionPhase.ready);
  }

  group('conectar', () {
    testWidgets('mientras busca lo dice', (tester) async {
      rig.net.discoverTakes = const Duration(seconds: 3);
      await rig.open(tester);
      expect(find.text('Manejar la TV'), findsOneWidget);
      expect(find.text('Buscando tu TV…'), findsOneWidget);
      await settle(tester, 3200);
    });

    testWidgets('sin TV: el texto acordado y Reintentar, que funciona',
        (tester) async {
      rig.net.tvs.clear();
      await rig.open(tester);
      expect(
          find.text('No encuentro la TV. Comprueba que está encendida y que '
              'el móvil sigue en la misma wifi.'),
          findsOneWidget);
      rig.net.tvs.add(rig.salon);
      await tester.tap(find.text('Reintentar'));
      await settle(tester);
      expect(find.text('¿Qué TV quieres manejar?'), findsOneWidget);
    });

    testWidgets('«No veo mi TV»: la búsqueda no la encuentra, se escribe su '
        'dirección y pide el código como al elegirla', (tester) async {
      rig.net.findable = false;
      await rig.open(tester);
      expect(rig.c.problem, CompanionProblem.noTv);
      await tester.tap(find.text('No veo mi TV'));
      await settle(tester);
      expect(k('companion:address-sheet'), findsOneWidget);
      expect(
          find.textContaining('escribe la dirección que muestra la TV en '
              'Ajustes'),
          findsOneWidget);
      // Algo que no es una dirección: se dice y no se intenta nada.
      await tester.enterText(k('companion:address'), 'no vale/esto');
      await tester.tap(k('companion:address-connect'));
      await settle(tester);
      expect(find.text('Esa dirección no es válida'), findsOneWidget);
      expect(rig.salon.connects, 0);
      // La de la TV (con su puerto): entra y pide el código.
      final tv = rig.salon.asDevice;
      await tester.enterText(
          k('companion:address'), ' ${tv.host}:${tv.port} ');
      await tester.tap(k('companion:address-connect'));
      await settle(tester);
      expect(k('companion:address-sheet'), findsNothing);
      expect(find.text('Escribe el código de la TV'), findsOneWidget);
      await tester.enterText(k('companion:pin'), '111111');
      await settle(tester);
      expect(rig.c.phase, CompanionPhase.ready);
      expect(tester.takeException(), isNull);
    });

    testWidgets('«No veo mi TV» también desde la lista; una dirección donde '
        'no hay nadie lo dice y deja volver a intentarlo', (tester) async {
      await rig.open(tester, locale: 'de', textScale: 1.3);
      await tester.scrollUntilVisible(k('companion:not-listed'), 80);
      await tester.tap(k('companion:not-listed'));
      await settle(tester);
      await tester.enterText(k('companion:address'), '192.0.2.77');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await settle(tester);
      expect(k('companion:address-sheet'), findsNothing);
      expect(rig.c.problem, CompanionProblem.unreachable);
      expect(rig.c.tvName, '192.0.2.77');
      expect(tester.takeException(), isNull);
      // Cancelar no toca nada.
      await rig.c.search();
      await settle(tester);
      await tester.scrollUntilVisible(k('companion:not-listed'), 80);
      await tester.tap(k('companion:not-listed'));
      await settle(tester);
      await tester.ensureVisible(k('companion:address-cancel'));
      await tester.pump();
      await tester.tap(k('companion:address-cancel'));
      await settle(tester);
      expect(rig.c.phase, CompanionPhase.choosing);
    });

    testWidgets('el móvil con datos móviles', (tester) async {
      rig.net.wifi = false;
      await rig.open(tester);
      expect(find.text('El móvil no está en la wifi'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
    });

    testWidgets('la primera vez: elegir, código equivocado, código bueno',
        (tester) async {
      await rig.open(tester);
      expect(find.text('Salón'), findsOneWidget);
      expect(find.text('La primera vez te pedirá un código'), findsOneWidget);
      await tester.tap(k('companion:tv:0'));
      await settle(tester);
      expect(find.text('Escribe el código de la TV'), findsOneWidget);
      expect(
          find.text('Salón enseña ahora un código de 6 cifras en la pantalla.'),
          findsOneWidget);
      // Con menos de 6 cifras no se puede conectar.
      await tester.enterText(k('companion:pin'), '123');
      await tester.pump();
      expect(
          tester.widget<FilledButton>(k('companion:pin-connect')).onPressed,
          isNull);
      // Con 6 se envía solo.
      await tester.enterText(k('companion:pin'), '000000');
      await settle(tester);
      expect(find.text('Ese código no es. Mira el que enseña la TV ahora.'),
          findsOneWidget);
      expect(
          tester.widget<TextField>(k('companion:pin')).controller!.text, '');
      await tester.enterText(k('companion:pin'), '111111');
      await settle(tester);
      expect(rig.c.phase, CompanionPhase.ready);
      expect(k('companion:tab:write'), findsOneWidget);
    });

    testWidgets('el código solo admite cifras', (tester) async {
      await rig.open(tester);
      await tester.tap(k('companion:tv:0'));
      await settle(tester);
      await tester.enterText(k('companion:pin'), '12a-4');
      expect(
          tester.widget<TextField>(k('companion:pin')).controller!.text, '124');
    });

    testWidgets('la TV olvidó el móvil: lo explica al pedir el código',
        (tester) async {
      await rig.known(rig.salon);
      rig.salon.tokens.clear();
      await rig.open(tester);
      expect(
          find.text('Salón ya no recuerda este móvil. Escribe el código que '
              'enseña ahora para volver a conectarlo.'),
          findsOneWidget);
    });

    testWidgets('TV dormida: dice cuál, y deja reintentar o elegir otra',
        (tester) async {
      await rig.known(rig.salon);
      rig.salon.asleep = true;
      await rig.open(tester);
      expect(find.text('La TV no responde'), findsOneWidget);
      expect(find.textContaining('Salón no responde.'), findsOneWidget);
      expect(find.text('Elegir otra TV'), findsOneWidget);
      rig.salon.asleep = false;
      await tester.tap(find.text('Reintentar'));
      await settle(tester);
      expect(rig.c.phase, CompanionPhase.ready);
    });

    testWidgets('TV con Rensi antiguo', (tester) async {
      await rig.known(rig.salon);
      rig.salon.noCommands = true;
      await rig.open(tester);
      expect(find.text('La TV necesita actualizarse'), findsOneWidget);
      expect(find.textContaining('Actualiza Rensi en la TV'), findsOneWidget);
    });

    testWidgets('función apagada en la TV', (tester) async {
      await rig.known(rig.salon);
      rig.salon.app.switchOn = false;
      await rig.open(tester);
      expect(find.text('Está apagado en la TV'), findsOneWidget);
      expect(find.textContaining('Ajustes › Conectar el móvil'), findsOneWidget);
    });

    testWidgets('a este móvil no le dejan manejar', (tester) async {
      await rig.known(rig.salon);
      rig.salon.allowed = {'send', 'bring'};
      await rig.open(tester);
      expect(find.text('Este móvil no tiene permiso'), findsOneWidget);
      expect(find.textContaining('Salón no deja que este móvil la maneje.'),
          findsOneWidget);
      rig.salon.allowed = null;
      await tester.tap(find.text('Reintentar'));
      await settle(tester);
      expect(rig.c.phase, CompanionPhase.ready);
    });

    testWidgets('la segunda noche entra directo y dice con qué TV habla',
        (tester) async {
      await ready(tester);
      expect(find.descendant(of: k('companion:tv'), matching: find.text('Salón')),
          findsOneWidget);
      expect(find.bySemanticsLabel('TV: Salón. Cambiar de TV'), findsOneWidget);
    });

    testWidgets('se pierde la conexión: «Reconectando…» y vuelve solo',
        (tester) async {
      await ready(tester);
      rig.salon.asleep = true;
      for (final h in List.of(rig.salon.hubs)) {
        h.drop();
      }
      rig.net.discoverTakes = const Duration(seconds: 2);
      await tester.tap(k('companion:tab:remote'));
      await tester.pump();
      await tester.tap(k('companion:key:ok'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Reconectando…'), findsOneWidget);
      rig.salon.asleep = false;
      await settle(tester, 2500);
      // No volvió a tiempo para esa tecla: lo dice, y la conexión está.
      expect(rig.c.phase, anyOf(CompanionPhase.ready, CompanionPhase.problem));
    });
  });

  group('escribir', () {
    testWidgets('si la TV espera texto, abre en Escribir y dice en qué campo',
        (tester) async {
      await ready(tester);
      expect(find.text('Escribiendo en «Buscar» de la TV'), findsOneWidget);
      expect(k('companion:write:field'), findsOneWidget);
    });

    testWidgets('lo que se teclea llega a la TV; Aceptar hace Intro allí',
        (tester) async {
      await ready(tester);
      await tester.enterText(k('companion:write:field'), 'dune');
      await settle(tester);
      expect(rig.salon.app.field!.value, 'dune');
      expect(rig.salon.app.field!.writers.last, 'Pixel');
      await tester.tap(k('companion:write:submit'));
      await settle(tester);
      expect(rig.salon.app.field!.submitted, 1);
      expect(find.text('Aceptado en la TV'), findsOneWidget);
    });

    testWidgets('Borrar todo vacía también el campo de la TV', (tester) async {
      rig.salon.app.field!.value = 'algo';
      await ready(tester);
      expect(
          tester
              .widget<TextField>(k('companion:write:field'))
              .controller!
              .text,
          'algo',
          reason: 'empieza con lo que ya había en la TV');
      await tester.tap(k('companion:write:clear'));
      await settle(tester);
      expect(rig.salon.app.field!.value, '');
    });

    testWidgets('Pegar', (tester) async {
      await ready(tester);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': 'clave\npegada'};
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.tap(k('companion:write:paste'));
      await settle(tester);
      expect(rig.salon.app.field!.value, 'clave pegada');
      expect(find.text('Pegado en la TV'), findsOneWidget);
    });

    testWidgets('una clave: se escribe tapada, se puede ver, no se pide a la TV',
        (tester) async {
      rig.salon.app.field =
          FakeField(label: 'Clave del asistente', secret: true, value: 'vieja');
      await ready(tester);
      final field = tester.widget<TextField>(k('companion:write:field'));
      expect(field.obscureText, isTrue);
      expect(field.controller!.text, '', reason: 'la TV no devuelve claves');
      expect(find.textContaining('Viaja cifrada'), findsOneWidget);
      await tester.tap(find.byTooltip('Mostrar lo escrito'));
      await tester.pump();
      expect(
          tester.widget<TextField>(k('companion:write:field')).obscureText,
          isFalse);
      await tester.enterText(k('companion:write:field'), 'sk-nueva');
      await settle(tester);
      expect(rig.salon.app.field!.value, 'sk-nueva');
    });

    testWidgets('un campo que la TV no cuenta (el usuario de una lista): se '
        'dice, y se escribe a la vista', (tester) async {
      rig.salon.app.field = FakeField(
          label: 'Usuario',
          kind: RemoteTextKind.text,
          echo: false,
          value: 'lo-que-habia');
      await ready(tester);
      final field = tester.widget<TextField>(k('companion:write:field'));
      expect(field.controller!.text, '');
      expect(field.obscureText, isFalse);
      expect(
          find.text('La TV no enseña lo que ya había en este campo: escribe '
              'el texto entero.'),
          findsOneWidget);
      expect(find.textContaining('lo-que-habia'), findsNothing);
      await tester.enterText(k('companion:write:field'), 'nuevo');
      await settle(tester);
      expect(rig.salon.app.field!.value, 'nuevo');
      // El sondeo no borra lo que se está escribiendo.
      await settle(tester, 4000);
      expect(
          tester
              .widget<TextField>(k('companion:write:field'))
              .controller!
              .text,
          'nuevo');
    });

    testWidgets('la TV pregunta algo a quien está delante: se explica',
        (tester) async {
      await ready(tester);
      final asking = TvOnlyPrompts.enter('prueba');
      addTearDown(() => TvOnlyPrompts.leave(asking));
      await tester.enterText(k('companion:write:field'), 'x');
      await settle(tester);
      expect(
          find.text('La TV está preguntando algo. Contéstalo con su mando.'),
          findsOneWidget);
      await tester.tap(k('companion:tab:remote'));
      await tester.pump();
      await tester.tap(k('companion:key:ok'));
      await settle(tester);
      expect(rig.salon.app.nav.pressed, isEmpty);
      expect(
          find.text('La TV está preguntando algo. Contéstalo con su mando.'),
          findsWidgets);
    });

    testWidgets('lo escrito en la TV con el mando aparece en el móvil',
        (tester) async {
      await ready(tester);
      rig.salon.app.field!.value = 'desde la tv';
      await rig.salon.publishText();
      await settle(tester);
      expect(
          tester
              .widget<TextField>(k('companion:write:field'))
              .controller!
              .text,
          'desde la tv');
    });

    testWidgets('sin campo en la TV: lo dice y lleva a Buscar', (tester) async {
      await ready(tester, field: false);
      // Abre en Buscar, porque no hay nada que escribir.
      expect(k('companion:search:field'), findsOneWidget);
      await tester.tap(k('companion:tab:write'));
      await tester.pump();
      expect(find.text('Nada que escribir ahora'), findsOneWidget);
      await tester.tap(find.text('Ir a Buscar'));
      await tester.pump();
      expect(find.text('Nada que escribir ahora'), findsNothing);
    });

    testWidgets('la TV cierra el campo mientras se escribe: lo dice',
        (tester) async {
      await ready(tester);
      rig.salon.app.field = null;
      await tester.enterText(k('companion:write:field'), 'x');
      await settle(tester);
      expect(find.text('Nada que escribir ahora'), findsOneWidget);
    });
  });

  group('buscar', () {
    testWidgets('portada: Seguir viendo con su progreso y Ver después vacío',
        (tester) async {
      await ready(tester, field: false);
      expect(find.text('Seguir viendo'), findsOneWidget);
      expect(find.text('Dune'), findsOneWidget);
      expect(find.text('Ver después'), findsOneWidget);
      expect(find.text('Guarda aquí lo que quieras ver otro día.'),
          findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Dune, Película, Visto el 7 %')),
          findsOneWidget);
    });

    testWidgets('«Seguir viendo» a un toque: abre en la TV por donde iba',
        (tester) async {
      await ready(tester, field: false);
      await tester.tap(find.byTooltip('Ver «Dune» en la TV'));
      await settle(tester);
      expect(rig.salon.app.catalog.watched.single.posMs, 600000);
      expect(find.text('Ya está en la TV'), findsOneWidget);
      // Y aparece abajo lo que se ve.
      await settle(tester, 1200);
      expect(k('companion:now'), findsOneWidget);
    });

    testWidgets('resultados por tipo; «Ver en la TV» en dos toques',
        (tester) async {
      await ready(tester, field: false);
      await tester.enterText(k('companion:search:field'), 'dune');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Buscando en la TV…'), findsOneWidget);
      await settle(tester, 800);
      expect(find.text('Películas'), findsOneWidget);
      expect(find.text('Dune: Parte Dos'), findsOneWidget);
      await tester.tap(find.byTooltip('Ver «Dune: Parte Dos» en la TV'));
      await settle(tester);
      expect(rig.salon.app.catalog.watched.single.ref.id, '9');
    });

    testWidgets('sin resultados', (tester) async {
      await ready(tester, field: false);
      await tester.enterText(k('companion:search:field'), 'zzz');
      await settle(tester, 800);
      expect(find.text('Sin resultados'), findsOneWidget);
      expect(
          find.text('No hay nada que se llame «zzz» en la lista de la TV.'),
          findsOneWidget);
      await tester.tap(k('companion:search:clear'));
      await tester.pump();
      expect(find.text('Seguir viendo'), findsOneWidget);
    });

    testWidgets('la TV sin lista', (tester) async {
      rig.salon.app.catalog.hasSource = false;
      await ready(tester, field: false);
      expect(find.text('La TV no tiene ninguna lista'), findsOneWidget);
      rig.salon.app.catalog.hasSource = true;
      await tester.tap(find.text('Reintentar'));
      await settle(tester);
      expect(find.text('Seguir viendo'), findsOneWidget);
    });

    testWidgets('la TV cerrada con PIN: «Desbloquea en la TV»', (tester) async {
      await ready(tester, field: false);
      rig.salon.app.locked = true;
      await tester.enterText(k('companion:search:field'), 'dune');
      await settle(tester, 800);
      expect(
          find.text('Rensi está bloqueado en la TV. Desbloquea en la TV.'),
          findsOneWidget);
    });

    testWidgets('las opciones de un título: ver, ficha y guardar',
        (tester) async {
      await ready(tester, field: false);
      await tester.enterText(k('companion:search:field'), 'dune');
      await settle(tester, 800);
      await tester.tap(find.text('Dune: Parte Dos'));
      await settle(tester);
      expect(k('companion:entry:watch'), findsOneWidget);
      expect(find.text('Ver en la TV'), findsOneWidget);
      expect(find.text('Abrir ficha'), findsOneWidget);
      // Guardar: cambia el botón y lo confirma.
      await tester.tap(k('companion:entry:save'));
      await settle(tester);
      expect(rig.salon.app.catalog.saved, contains('ref:9'));
      expect(find.text('Quitar de la lista'), findsOneWidget);
      // Ficha.
      await tester.tap(k('companion:entry:detail'));
      await settle(tester);
      expect(rig.salon.app.catalog.detailsOpened, ['ref:9']);
      expect(find.text('Ficha abierta en la TV'), findsOneWidget);
    });

    testWidgets('protegido por control parental: no es un error rojo, es qué '
        'hacer', (tester) async {
      await ready(tester, field: false);
      rig.salon.app.catalog.watchCode = CompanionCode.parental;
      await tester.tap(find.byTooltip('Ver «Dune» en la TV'));
      await settle(tester);
      expect(find.text('Está protegido. Escribe el PIN en la TV, con su mando.'),
          findsOneWidget);
    });

    testWidgets('una serie: elegir episodio y ponerlo en la TV',
        (tester) async {
      await ready(tester, field: false);
      await tester.enterText(k('companion:search:field'), 'sever');
      await settle(tester, 800);
      expect(find.text('Series'), findsOneWidget);
      await tester.tap(find.text('Severance'));
      await settle(tester);
      await tester.tap(k('companion:entry:episodes'));
      await settle(tester);
      expect(find.text('Episodio 2'), findsOneWidget);
      expect(find.textContaining('T1 E2'), findsOneWidget);
      await tester.tap(find.text('Episodio 2'));
      await settle(tester);
      expect(rig.salon.app.catalog.watched.single.ref.id, 'e2');
      expect(find.text('Ya está en la TV'), findsOneWidget);
    });

    testWidgets('serie sin episodios en la lista: lo dice y deja salir',
        (tester) async {
      rig.salon.app.catalog.episodesOf['77'] = [];
      await ready(tester, field: false);
      await tester.enterText(k('companion:search:field'), 'sever');
      await settle(tester, 800);
      await tester.tap(find.text('Severance'));
      await settle(tester);
      await tester.tap(k('companion:entry:episodes'));
      await settle(tester);
      expect(
          find.text('Esta serie no tiene episodios en la lista de la TV.'),
          findsOneWidget);
      await tester.tap(find.text('Cerrar'));
      await settle(tester);
      expect(find.text('Severance'), findsOneWidget);
    });
  });

  group('mando', () {
    testWidgets('cruceta, OK, Atrás y Menú llegan a la TV', (tester) async {
      await ready(tester, field: false);
      await tester.tap(k('companion:tab:remote'));
      await tester.pump();
      for (final key in ['up', 'left', 'ok', 'right', 'down', 'back', 'menu']) {
        await tester.ensureVisible(k('companion:key:$key'));
        await tester.tap(k('companion:key:$key'));
        await settle(tester, 100);
      }
      expect(rig.salon.app.nav.pressed,
          ['up', 'left', 'ok', 'right', 'down', 'back', 'menu']);
    });

    testWidgets('Atrás con vídeo en la TV: no sale, y dice cómo dejar de ver',
        (tester) async {
      await ready(tester, field: false);
      rig.salon.app.nav.playerInFront = true;
      await tester.tap(k('companion:tab:remote'));
      await tester.pump();
      await tester.ensureVisible(k('companion:key:back'));
      await tester.tap(k('companion:key:back'));
      await settle(tester);
      expect(rig.salon.app.nav.pressed, isEmpty);
      expect(
          find.text(
              'Atrás no saca del vídeo. Para dejar de ver, usa el botón de detener.'),
          findsOneWidget);
    });

    testWidgets('Atrás en la primera pantalla no saca de la app: lo dice',
        (tester) async {
      await ready(tester, field: false);
      rig.salon.app.nav.atRoot = true;
      await tester.tap(k('companion:tab:remote'));
      await tester.pump();
      await tester.ensureVisible(k('companion:key:back'));
      await tester.tap(k('companion:key:back'));
      await settle(tester);
      expect(rig.salon.app.nav.pressed, isEmpty);
      expect(find.text('Ya estás en el inicio.'), findsOneWidget);
    });

    testWidgets('en árabe la cruceta no se da la vuelta', (tester) async {
      await rig.known(rig.salon);
      rig.salon.app.field = null;
      await rig.open(tester, locale: 'ar');
      await tester.tap(k('companion:tab:remote'));
      await tester.pump();
      final left = tester.getCenter(k('companion:key:left')).dx;
      final right = tester.getCenter(k('companion:key:right')).dx;
      expect(left, lessThan(right));
      await tester.tap(k('companion:key:left'));
      await settle(tester, 100);
      expect(rig.salon.app.nav.pressed, ['left']);
    });
  });

  group('lo que se ve', () {
    Future<void> playing(WidgetTester tester) async {
      rig.salon.app.player.on = true;
      await ready(tester, field: false);
      await settle(tester, 1200);
      expect(k('companion:now'), findsOneWidget);
    }

    testWidgets('sin nada reproduciéndose no hay barra', (tester) async {
      await ready(tester, field: false);
      await settle(tester, 1200);
      expect(k('companion:now'), findsNothing);
    });

    testWidgets('la barra dice qué se ve y pausa de un toque', (tester) async {
      await playing(tester);
      Finder inBar(Finder f) =>
          find.descendant(of: k('companion:now'), matching: f);
      expect(inBar(find.text('Episodio 1')), findsOneWidget);
      expect(inBar(find.textContaining('Severance')), findsOneWidget);
      await tester.tap(k('companion:now:toggle'));
      await tester.pump();
      expect(find.byTooltip('Reproducir'), findsOneWidget,
          reason: 'cambia sin esperar a la TV');
      await settle(tester);
      expect(rig.salon.app.player.playing, isFalse);
    });

    testWidgets('controles completos: ±10 s, siguiente y barra de tiempo',
        (tester) async {
      await playing(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.tap(k('companion:play:forward10'));
      await settle(tester);
      expect(rig.salon.app.player.posMs, 70000);
      await tester.tap(k('companion:play:back10'));
      await settle(tester);
      expect(rig.salon.app.player.posMs, 60000);
      await tester.tap(k('companion:play:next'));
      await settle(tester);
      expect(rig.salon.app.player.index, 1);
      final slider = tester.widget<Slider>(k('companion:seek'));
      expect(slider.max, 3000000);
      expect(slider.semanticFormatterCallback!(60000), '01:00 de 50:00');
    });

    testWidgets('audio y subtítulos con nombres legibles, no códigos',
        (tester) async {
      await playing(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:audio'));
      await tester.tap(k('companion:option:audio'));
      await settle(tester);
      expect(find.text('Español'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('spa'), findsNothing);
      expect(find.textContaining('5.1'), findsOneWidget);
      await tester.tap(find.text('English'));
      await settle(tester, 1000);
      expect(rig.salon.app.player.audio, '2');
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:subtitles'));
      await tester.tap(k('companion:option:subtitles'));
      await settle(tester);
      expect(find.text('Sin subtítulos'), findsOneWidget);
      expect(find.text('Español · forzados'), findsOneWidget);
      await tester.tap(find.text('Español · forzados'));
      await settle(tester, 1000);
      expect(rig.salon.app.player.subtitle, '3');
    });

    testWidgets('velocidad', (tester) async {
      await playing(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:speed'));
      await tester.tap(k('companion:option:speed'));
      await settle(tester);
      await tester.tap(find.text('1.5×'));
      await settle(tester);
      expect(rig.salon.app.player.rate, 1.5);
    });

    testWidgets('en directo no hay barra de tiempo, saltos ni velocidad',
        (tester) async {
      rig.salon.app.player.live = true;
      await playing(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      expect(k('companion:seek'), findsNothing);
      expect(k('companion:play:back10'), findsNothing);
      expect(k('companion:option:speed'), findsNothing);
      expect(k('companion:play:toggle'), findsOneWidget);
    });

    testWidgets('Detener pregunta antes, y cierra lo de la TV', (tester) async {
      await playing(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:stop'));
      await tester.tap(k('companion:option:stop'));
      await settle(tester);
      expect(find.text('¿Dejar de ver en la TV?'), findsOneWidget);
      expect(find.text('Se cerrará lo que se está viendo en Salón.'),
          findsOneWidget);
      expect(rig.salon.app.player.stopped, 0);
      await tester.tap(k('companion:stop:confirm'));
      await settle(tester);
      expect(rig.salon.app.player.stopped, 1);
      expect(find.text('Detenido en la TV'), findsOneWidget);
      expect(k('companion:now'), findsNothing);
    });

    testWidgets('«Ver después» de lo que se está viendo', (tester) async {
      rig.salon.app.player.nowRef = movieRef();
      await playing(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:save'));
      await tester.tap(k('companion:option:save'));
      await settle(tester);
      expect(rig.salon.app.catalog.saved, contains('ref:4711'));
      expect(find.text('Guardado para ver después'), findsOneWidget);
    });

    testWidgets('lo que no deja rastro: se maneja, no se dice qué es',
        (tester) async {
      rig.salon.app.player.private = true;
      await playing(tester);
      expect(find.text('Reproduciendo en la TV'), findsOneWidget);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      expect(k('companion:option:save'), findsNothing);
      expect(k('companion:option:move'), findsNothing);
      expect(k('companion:play:toggle'), findsOneWidget);
    });
  });

  group('dos TV', () {
    setUp(() => rig = Rig(two: true));

    Future<void> playingOnSalon(WidgetTester tester) async {
      rig.salon.app.field = null;
      rig.salon.app.player
        ..on = true
        ..nowRef = movieRef()
        ..posMs = 90000;
      await rig.known(rig.salon);
      await rig.open(tester);
      await settle(tester, 1200);
    }

    testWidgets('pasar a la otra TV (ya conocida)', (tester) async {
      await rig.net.trust.save(rig.dormitorio.id, rig.dormitorio.issue());
      await playingOnSalon(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:move'));
      await tester.tap(k('companion:option:move'));
      await settle(tester, 1500);
      expect(rig.dormitorio.app.catalog.watched.single.posMs, 90000);
      expect(rig.salon.app.player.stopped, 1);
      expect(find.text('Ya está en Dormitorio'), findsOneWidget);
      expect(
          find.descendant(
              of: k('companion:tv'), matching: find.text('Dormitorio')),
          findsOneWidget);
    });

    testWidgets('la otra TV pide su código: se explica, se escribe y pasa',
        (tester) async {
      await playingOnSalon(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:move'));
      await tester.tap(k('companion:option:move'));
      await settle(tester, 1000);
      expect(
          find.text('Dormitorio pide su código para pasarle lo que estás '
              'viendo.'),
          findsOneWidget);
      await tester.enterText(k('companion:pin'), '222222');
      await settle(tester, 1500);
      expect(rig.dormitorio.app.catalog.watched.single.ref.id, '4711');
      expect(find.text('Ya está en Dormitorio'), findsOneWidget);
    });

    testWidgets('cancelar el código vuelve a la TV de antes', (tester) async {
      await playingOnSalon(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:move'));
      await tester.tap(k('companion:option:move'));
      await settle(tester, 1000);
      await tester.tap(k('companion:pin-cancel'));
      await settle(tester, 1200);
      expect(rig.c.tvName, 'Salón');
      expect(k('companion:now'), findsOneWidget);
    });

    testWidgets('si la TV sabe pasarlo ella, se le pide a ella',
        (tester) async {
      rig.salon.knowsHandoffSend([
        ('0123456789abcdef', 'Dormitorio'),
        ('fedcba9876543210', 'Cocina'),
      ]);
      await playingOnSalon(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:move'));
      await tester.tap(k('companion:option:move'));
      await settle(tester);
      expect(find.text('¿A qué TV lo pasas?'), findsOneWidget);
      await tester.tap(find.text('Cocina'));
      await settle(tester, 1200);
      expect(rig.salon.sent, ['fedcba9876543210']);
      expect(rig.dormitorio.connects, 0);
      expect(find.text('Ya está en Cocina'), findsOneWidget);
      expect(rig.c.tvName, 'Salón');
    });

    testWidgets('la TV lo intenta y la otra no tiene la lista', (tester) async {
      rig.salon.knowsHandoffSend([('0123456789abcdef', 'Dormitorio')],
          sendCode: 'no_source');
      await playingOnSalon(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:move'));
      await tester.tap(k('companion:option:move'));
      await settle(tester, 1200);
      expect(find.text('Dormitorio no tiene esta lista.'), findsOneWidget);
      expect(k('companion:now'), findsOneWidget, reason: 'aquí sigue');
    });

    testWidgets('sin otra TV encendida lo dice', (tester) async {
      rig.dormitorio.asleep = true;
      await playingOnSalon(tester);
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await tester.ensureVisible(k('companion:option:move'));
      await tester.tap(k('companion:option:move'));
      await settle(tester);
      expect(
          find.text(
              'No hay otra TV encendida con Rensi en la misma wifi.'),
          findsOneWidget);
    });

    testWidgets('cambiar de TV desde el nombre de arriba', (tester) async {
      await rig.net.trust.save(rig.dormitorio.id, rig.dormitorio.issue());
      await playingOnSalon(tester);
      await tester.tap(k('companion:tv'));
      await settle(tester);
      expect(find.text('¿Qué TV quieres manejar?'), findsOneWidget);
      await tester.tap(find.text('Dormitorio'));
      await settle(tester);
      expect(rig.c.tvName, 'Dormitorio');
      expect(rig.c.phase, CompanionPhase.ready);
    });
  });

  test('la última TV manejada es de este aparato: no viaja en copias ni en '
      'la sincronía', () async {
    final key = PrefsRegistry.keys
        .singleWhere((k) => k.name == PrefsCompanionMemory.key);
    expect(key.scope, PrefScope.device);
    expect(key.scope.travels, isFalse);
    expect(key.reason, isNotEmpty);
    SharedPreferences.setMockInitialValues(
        {PrefsCompanionMemory.key: '{"host":"192.0.2.20"}'});
    final prefs = await SharedPreferences.getInstance();
    for (final scope in PrefScope.values.where((s) => s.travels)) {
      expect(
          PrefsRegistry.exportValues(prefs, scope: scope)
              .containsKey(PrefsCompanionMemory.key),
          isFalse,
          reason: scope.name);
    }
  });

  test('la última TV se recuerda sin nada que no sea dónde estaba', () {
    final tv = CastDevice(
        name: 'Salón',
        host: '192.0.2.20',
        port: 48655,
        tvId: 'tv-salon',
        otherHosts: const ['192.0.2.21']);
    final raw = PrefsCompanionMemory.encode(tv);
    final back = PrefsCompanionMemory.decode(raw)!;
    expect(back.name, 'Salón');
    expect(back.hosts, ['192.0.2.20', '192.0.2.21']);
    expect(back.port, 48655);
    expect(back.tvId, 'tv-salon');
    expect(raw.contains('pase'), isFalse);
    expect(PrefsCompanionMemory.decode('{"host":1}'), isNull);
    expect(PrefsCompanionMemory.decode('[]'), isNull);
    expect(HandoffCode.opened, 'opened');
  });
}
