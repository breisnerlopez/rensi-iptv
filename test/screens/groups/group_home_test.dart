import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/groups/group_home_screen.dart';
import 'package:rensi_iptv/screens/groups_content/group_activity_screen.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/screens/settings/group_settings_card.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

import 'group_screen_support.dart';

void main() {
  groupScreenSetUp();

  late GroupWorld world;
  late Person ana, beto, caro;

  setUp(() async {
    world = GroupWorld();
    ana = await world.person('Ana');
    beto = await world.person('Beto');
    caro = await world.person('Caro');
    await ana.device.use();
  });

  tearDown(() => world.close());

  var pinOk = true;

  Widget home(Person p,
          {List<GroupHomeEntry>? entries,
          List<GroupMemberAction>? actions,
          String? code}) =>
      GroupHomeScreen(
        service: p.service,
        now: () => p.device.now,
        entries: entries,
        memberActions: actions,
        initialCode: code,
        askPin: (_) async => pinOk,
      );

  /// Baja con el mando hasta [k].
  Future<void> downTo(WidgetTester tester, String k) async {
    for (var i = 0; i < 14 && focused() != k; i++) {
      await key(tester, down);
    }
    expect(focused(), k);
  }

  group('lista y actividad desde «Mi grupo», con el mando', () {
    setUp(() => pinOk = true);

    testWidgets('«Lista del grupo» se abre con OK y Atrás vuelve a su fila',
        (tester) async {
      await world.together(ana, [beto]);
      await ana.device.use();
      await show(tester, home(ana), tvSurface);
      await downTo(tester, 'f:grupo:lista');
      await key(tester, ok);
      expect(find.byType(GroupListView), findsOneWidget);
      expect(find.text('Lista del grupo'), findsOneWidget);
      expect(hasLiveFocus(), isTrue);
      await back(tester);
      expect(find.byType(GroupListView), findsNothing);
      expect(focused(), 'f:grupo:lista');
      await finish(tester);
    });

    testWidgets('«Actividad del grupo» se abre con OK y Atrás vuelve a su '
        'fila', (tester) async {
      await world.together(ana, [beto]);
      await ana.device.use();
      await show(tester, home(ana), tvSurface);
      await downTo(tester, 'f:grupo:actividad');
      await key(tester, ok);
      expect(find.byType(GroupActivityView), findsOneWidget);
      expect(find.text('Actividad del grupo'), findsOneWidget);
      expect(hasLiveFocus(), isTrue);
      await back(tester);
      expect(find.byType(GroupActivityView), findsNothing);
      expect(focused(), 'f:grupo:actividad');
      await finish(tester);
    });

    testWidgets('sin el PIN parental la actividad no se ve, y hay salida',
        (tester) async {
      pinOk = false;
      await world.together(ana, [beto]);
      await ana.device.use();
      await show(tester, home(ana), tvSurface);
      await downTo(tester, 'f:grupo:actividad');
      await key(tester, ok);
      expect(find.byType(GroupActivityView), findsNothing);
      expect(find.textContaining('protegida por el PIN parental'),
          findsOneWidget);
      expect(hasLiveFocus(), isTrue);
      await back(tester);
      expect(focused(), 'f:grupo:actividad');
      await finish(tester);
    });

    testWidgets('la ficha de una persona lleva a su actividad, tras el PIN',
        (tester) async {
      await world.together(ana, [beto]);
      await ana.device.use();
      await show(tester, home(ana), tvSurface);
      final betoId = beto.service.membership!.person;
      await downTo(tester, 'f:grupo:miembro:$betoId');
      await key(tester, ok);
      expect(find.text('Actividad de Beto'), findsOneWidget);
      await tester.tap(find.text('Actividad de Beto'));
      await settle(tester);
      expect(find.byType(GroupMemberActivityScreen), findsOneWidget);
      await back(tester);
      expect(find.byType(GroupMemberActivityScreen), findsNothing);
      expect(hasLiveFocus(), isTrue);
      await finish(tester);
    });

    testWidgets('en el teléfono se llega tocando', (tester) async {
      await world.together(ana, [beto]);
      await ana.device.use();
      await show(tester, home(ana), phoneSurface);
      await tapKey(tester, 'f:grupo:lista');
      expect(find.byType(GroupListView), findsOneWidget);
      await back(tester);
      await tapKey(tester, 'f:grupo:actividad');
      expect(find.byType(GroupActivityView), findsOneWidget);
      await back(tester);
      expect(find.byType(GroupActivityView), findsNothing);
      await finish(tester);
    });
  });


  test('la renovación del límite es la medianoche del Pacífico', () {
    // Invierno: UTC−8. Las 20:00 UTC son las 12:00 allí; renueva a las 08:00 UTC.
    expect(groupQuotaRenewal(DateTime.utc(2027, 1, 10, 20)).toUtc(),
        DateTime.utc(2027, 1, 11, 8));
    // Verano: UTC−7.
    expect(groupQuotaRenewal(DateTime.utc(2027, 7, 10, 20)).toUtc(),
        DateTime.utc(2027, 7, 11, 7));
    // Justo después de renovar, la siguiente es un día más tarde.
    expect(groupQuotaRenewal(DateTime.utc(2027, 1, 11, 8, 1)).toUtc(),
        DateTime.utc(2027, 1, 12, 8));
    // El cambio de hora: segundo domingo de marzo y primero de noviembre.
    expect(groupQuotaRenewal(DateTime.utc(2027, 3, 14, 9)).toUtc(),
        DateTime.utc(2027, 3, 15, 7));
    expect(groupQuotaRenewal(DateTime.utc(2027, 11, 7, 10)).toUtc(),
        DateTime.utc(2027, 11, 8, 8));
  });

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    final tv = surface == tvSurface;
    group(name, () {
      testWidgets('sin grupo: qué es, crear, unirse y qué ven los demás',
          (tester) async {
        await show(tester, home(ana), surface);
        expect(find.text('Mi grupo'), findsOneWidget);
        expect(find.textContaining('su propia suscripción'), findsOneWidget);
        expect(focused(), 'f:grupo:crear');
        if (tv) {
          await key(tester, right);
          expect(focused(), 'f:grupo:unirme');
          await key(tester, right);
          expect(focused(), 'f:grupo:privacidad');
          await key(tester, ok);
        } else {
          await tapKey(tester, 'f:grupo:privacidad');
        }
        expect(find.textContaining('Nunca ven tu proveedor'), findsOneWidget);
        expect(ana.net.calls, 0);
        await finish(tester);
      });

      testWidgets('crear desde «Mi grupo» lleva a invitar y vuelve al grupo',
          (tester) async {
        await show(tester, home(ana), surface);
        await tapKey(tester, 'f:grupo:crear');
        await tapKey(tester, 'f:grupo-crear:crear');
        expect(find.byKey(const ValueKey('f:grupo-invitar:codigo')),
            findsOneWidget);
        await back(tester);
        expect(section('Personas: 1 de 8'), findsOneWidget);
        expect(find.textContaining('De momento solo estás tú'), findsOneWidget);
        expect(focused(), 'f:grupo:invitar');
        await finish(tester);
      });

      testWidgets('un enlace abre «Unirme» ya relleno', (tester) async {
        await ana.service.create(name: 'Casa', nick: 'Ana');
        final code = (await ana.service.invite()).code;
        await beto.device.use();
        await show(tester, home(beto, code: 'https://e.org/g#$code'), surface);
        expect(find.text('Unirme con un código'), findsOneWidget);
        await tapKey(tester, 'f:grupo-unirse:unirme');
        expect(beto.service.hasGroup, isTrue);
        expect(find.text('Casa'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('con grupo: personas con su aparato, quién lo creó y yo '
          'primero', (tester) async {
        await world.together(ana, [beto, caro]);
        await ana.device.use();
        await show(tester, home(ana), surface);
        expect(find.text('Casa'), findsOneWidget);
        expect(section('Personas: 3 de 8'), findsOneWidget);
        expect(find.textContaining('Tú · Lleva el grupo'), findsOneWidget);
        expect(find.text('TV de Beto'), findsOneWidget);
        expect(find.text('TV de Caro'), findsOneWidget);
        final rows = [
          for (final m in ana.service.members)
            tester.getTopLeft(find.byKey(ValueKey('f:grupo:miembro:${m.id}'))).dy,
        ];
        expect(rows, orderedEquals([...rows]..sort()));
        expect(focused(), 'f:grupo:invitar');
        expect(tester.takeException(), isNull);
        await finish(tester);
      });

      testWidgets('quien no creó el grupo no invita ni quita: se le dice a '
          'quién pedírselo', (tester) async {
        await world.together(ana, [beto]);
        await beto.device.use();
        await show(tester, home(beto), surface);
        expect(find.byKey(const ValueKey('f:grupo:invitar')), findsNothing);
        expect(find.textContaining('Solo Ana puede invitar'), findsOneWidget);
        expect(find.byKey(const ValueKey('f:grupo:borrar')), findsNothing);
        final anaId = beto.service.members.firstWhere((m) => !m.isMe).id;
        await tapKey(tester, 'f:grupo:miembro:$anaId');
        expect(find.text('Quitar del grupo'), findsNothing);
        expect(find.textContaining('Solo quien lleva el grupo puede quitar'),
            findsOneWidget);
        if (tv) expect(focused(), 'f:grupo-miembro:actividad');
        // Las acciones, una debajo de otra y a todo lo ancho.
        final first = tester
            .getRect(find.byKey(const ValueKey('f:grupo-miembro:actividad')));
        final close =
            tester.getRect(find.byKey(const ValueKey('f:grupo-miembro:cerrar')));
        expect(close.top, greaterThanOrEqualTo(first.bottom));
        expect(close.width, first.width);
        await tapKey(tester, 'f:grupo-miembro:cerrar');
        expect(find.byKey(const ValueKey('f:grupo-miembro:cerrar')),
            findsNothing);
        if (tv) expect(hasLiveFocus(), isTrue);
        await finish(tester);
      });

      testWidgets('quitar: confirma con el foco en «Cancelar», dice qué pasa '
          'y para quién, y lo quita', (tester) async {
        await world.together(ana, [beto, caro]);
        await ana.device.use();
        await show(tester, home(ana), surface);
        final betoId = beto.service.membership!.person;
        await tapKey(tester, 'f:grupo:miembro:$betoId');
        if (tv) expect(focused(), 'f:grupo-miembro:actividad');
        await tester.tap(find.text('Quitar del grupo'));
        await settle(tester);
        expect(find.text('¿Quitar a Beto del grupo?'), findsOneWidget);
        expect(find.textContaining('Beto no recibirá nada nuevo'),
            findsOneWidget);
        expect(find.textContaining('ya no puede ver'), findsNothing);
        expect(focused(), 'f:dialogo:0');
        expect(
            find.descendant(
                of: find.byKey(const ValueKey('f:dialogo:0')),
                matching: find.text('Cancelar')),
            findsOneWidget);
        // Cancelar no quita a nadie.
        await tapKey(tester, 'f:dialogo:0');
        expect(ana.service.members.length, 3);
        await tapKey(tester, 'f:grupo:miembro:$betoId');
        await tester.tap(find.text('Quitar del grupo'));
        await settle(tester);
        await tapKey(tester, 'f:dialogo:1');
        expect(ana.service.members.length, 2);
        expect(section('Personas: 2 de 8'), findsOneWidget);
        expect(find.text('Beto ya no está en el grupo'), findsOneWidget);
        // El veto es al aparato: el de Beto no vuelve a entrar.
        expect(world.server.banned.values.single, hasLength(1));
        if (tv) expect(hasLiveFocus(), isTrue);
        await finish(tester);
      });

      testWidgets('quitar sin red: lo dice y nadie desaparece', (tester) async {
        await world.together(ana, [beto]);
        await ana.device.use();
        await show(tester, home(ana), surface);
        ana.net.fail = GroupError.offline;
        final betoId = beto.service.membership!.person;
        await tapKey(tester, 'f:grupo:miembro:$betoId');
        await tester.tap(find.text('Quitar del grupo'));
        await settle(tester);
        await tapKey(tester, 'f:dialogo:1');
        expect(find.byKey(const ValueKey('f:grupo:fallo')), findsOneWidget);
        expect(find.textContaining('Sin conexión.'), findsWidgets);
        expect(ana.service.members.length, 2);
        if (tv) expect(hasLiveFocus(), isTrue);
        await finish(tester);
      });

      testWidgets('salir: confirma, sale y queda «sin grupo»', (tester) async {
        await world.together(ana, [beto]);
        await beto.device.use();
        await show(tester, home(beto), surface);
        await tapKey(tester, 'f:grupo:salir');
        expect(find.text('¿Salir del grupo?'), findsOneWidget);
        expect(find.textContaining('se queda en tu historial'), findsOneWidget);
        expect(focused(), 'f:dialogo:0');
        await tapKey(tester, 'f:dialogo:0');
        expect(beto.service.hasGroup, isTrue);
        await tapKey(tester, 'f:grupo:salir');
        await tapKey(tester, 'f:dialogo:1');
        expect(beto.service.hasGroup, isFalse);
        expect(find.text('Has salido de «Casa»'), findsOneWidget);
        expect(focused(), 'f:grupo:crear');
        expect(world.server.membersOf(world.server.groups.keys.single).length, 1);
        await finish(tester);
      });

      testWidgets('borrar: dice para cuántos, confirma y lo borra para todos',
          (tester) async {
        await world.together(ana, [beto, caro]);
        await ana.device.use();
        await show(tester, home(ana), surface);
        expect(find.byKey(const ValueKey('f:grupo:salir')), findsNothing);
        await tapKey(tester, 'f:grupo:borrar');
        expect(find.text('¿Borrar el grupo para todos?'), findsOneWidget);
        expect(find.textContaining('las otras 2 personas'), findsOneWidget);
        expect(find.textContaining('No se puede deshacer'), findsOneWidget);
        expect(focused(), 'f:dialogo:0');
        await tapKey(tester, 'f:dialogo:1');
        expect(ana.service.hasGroup, isFalse);
        expect(world.server.groups, isEmpty);
        expect(find.text('Grupo borrado'), findsOneWidget);
        expect(focused(), 'f:grupo:crear');
        await finish(tester);

        // Y a los demás se les dice al abrir, una sola vez.
        await beto.device.use();
        await show(tester, home(beto), surface);
        expect(find.text('Este grupo se ha borrado.'), findsOneWidget);
        expect(focused(), 'f:grupo:crear');
        await show(tester, home(beto), surface);
        expect(find.text('Este grupo se ha borrado.'), findsNothing);
        await finish(tester);
      });

      testWidgets('a quien quitaron se le dice al abrir', (tester) async {
        await world.together(ana, [beto]);
        await ana.device.use();
        await ana.service.expel(beto.service.membership!.person);
        await beto.device.use();
        await show(tester, home(beto), surface);
        expect(find.text('Ya no estás en este grupo.'), findsOneWidget);
        expect(beto.service.hasGroup, isFalse);
        expect(focused(), 'f:grupo:crear');
        await finish(tester);
      });

      testWidgets('sin red: «Sin conexión · datos de hace 2 h» y todo lo '
          'conocido a la vista', (tester) async {
        await world.together(ana, [beto]);
        await ana.device.use();
        world.clock.advance(const Duration(hours: 2, minutes: 5));
        ana.net.fail = GroupError.offline;
        await show(tester, home(ana), surface);
        expect(find.textContaining('Sin conexión · datos de hace 2 h'),
            findsOneWidget);
        expect(find.text('TV de Beto'), findsOneWidget);
        // Lo que se cambie ahora no se pierde, y se dice.
        expect(find.textContaining('Tus cambios se enviarán'), findsNothing);
        await tapKey(tester, 'f:grupo:pausar');
        expect(
            find.textContaining('Tus cambios se enviarán cuando vuelva la '
                'conexión con el grupo.'),
            findsOneWidget);
        expect(focused(), 'f:grupo:invitar');
        await finish(tester);
      });

      testWidgets('límite del día: aviso con la hora, una sola petición y '
          'ninguna más hasta que vuelva', (tester) async {
        await world.together(ana, [beto]);
        await ana.device.use();
        ana.net.fail = GroupError.quota;
        await show(tester, home(ana), surface);
        expect(find.textContaining('Se alcanzó el límite de hoy. Tu grupo se '
            'pondrá al día hacia las'), findsOneWidget);
        expect(find.textContaining('no se pierde nada'), findsOneWidget);
        expect(find.text('Reintentar'), findsNothing);
        expect(ana.service.quotaUntil, isNotNull);
        final calls = ana.net.calls;
        // Volver a abrir la pantalla no gasta nada.
        await show(tester, const SizedBox(), surface);
        await show(tester, home(ana), surface);
        expect(ana.net.calls, calls);
        if (!tv) {
          await tester.drag(section('Personas: 2 de 8'), const Offset(0, 400));
          await settle(tester);
          await tester.pump(const Duration(seconds: 2));
          expect(ana.net.calls, calls);
        }
        // Pasada la renovación vuelve sola a intentarlo.
        world.clock.advance(const Duration(hours: 30));
        ana.net.fail = null;
        await show(tester, const SizedBox(), surface);
        await show(tester, home(ana), surface);
        expect(ana.net.calls, greaterThan(calls));
        expect(find.byKey(const ValueKey('f:grupo:estado')), findsNothing);
        await finish(tester);
      });

      testWidgets('alguien entra con la pantalla abierta: «Caro se ha unido»',
          (tester) async {
        final code = await world.together(ana, [beto]);
        await caro.device.use();
        await caro.service.join(code: code, nick: 'Caro');
        await ana.device.use();
        await show(tester, home(ana), surface);
        expect(find.text('Caro se ha unido'), findsOneWidget);
        expect(section('Personas: 3 de 8'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('mi nombre: se cambia, con tope de 20, y vacío no se guarda',
          (tester) async {
        await world.together(ana, [beto]);
        await ana.device.use();
        await show(tester, home(ana), surface);
        await tapKey(tester, 'f:grupo:apodo');
        final field = find.byKey(const ValueKey('f:grupo-apodo:campo'));
        expect(find.text('3 de 20'), findsOneWidget);
        if (tv) {
          // En la TV el campo no se edita hasta pulsar OK (aquí, tocarlo).
          await tester.tap(field);
          await tester.pump();
        }
        await tester.enterText(field, '   ');
        await settle(tester);
        expect(find.text('Escribe un nombre.'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('f:grupo-apodo:guardar')),
            warnIfMissed: false);
        await settle(tester);
        expect(ana.service.membership!.nick, 'Ana');
        await tester.enterText(field, 'Ana María de los Ángeles Pérez');
        await settle(tester);
        expect(find.text('20 de 20'), findsOneWidget);
        await tapKey(tester, 'f:grupo-apodo:guardar');
        expect(ana.service.membership!.nick, 'Ana María de los Áng');
        expect(find.text('Nombre cambiado'), findsOneWidget);
        expect(find.text('Ana María de los Áng'), findsWidgets);
        // Y llega a los demás cuando toca subirlo: la pantalla no gasta nada.
        await world.syncAll([ana, beto]);
        expect(beto.service.members.map((m) => m.name),
            contains('Ana María de los Áng'));
        await finish(tester);
      });

      testWidgets('«Pausar lo que comparto» se ve en palabras, aquí y en los '
          'demás', (tester) async {
        await world.together(ana, [beto]);
        await beto.device.use();
        await show(tester, home(beto), surface);
        await tapKey(tester, 'f:grupo:pausar');
        expect(beto.service.membership!.share, isFalse);
        expect(find.textContaining('En pausa: los demás no ven lo que ves'),
            findsOneWidget);
        expect(find.textContaining('Has pausado lo que compartes'),
            findsOneWidget);
        await finish(tester);
        await world.syncAll([beto, ana]);
        await ana.device.use();
        await show(tester, home(ana), surface);
        expect(find.textContaining('No comparte lo que ve'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('otras partes de la app enchufan filas y acciones sin tocar '
          'la pantalla', (tester) async {
        await world.together(ana, [beto]);
        await ana.device.use();
        final opened = <String>[];
        await show(
          tester,
          home(
            ana,
            entries: [
              GroupHomeEntry(
                id: 'lista',
                title: (_) => 'Lista del grupo',
                subtitle: (_, s) => '${s.list.length} títulos',
                open: (_, __) async => opened.add('lista'),
              ),
            ],
            actions: [
              GroupMemberAction(
                id: 'actividad',
                label: (_, m) => 'Actividad de ${m.name}',
                run: (_, __, m) async => opened.add(m.name),
              ),
            ],
          ),
          surface,
        );
        await tapKey(tester, 'f:grupo:lista');
        final betoId = beto.service.membership!.person;
        await tapKey(tester, 'f:grupo:miembro:$betoId');
        await tester.tap(find.text('Actividad de Beto'));
        await settle(tester);
        expect(opened, ['lista', 'Beto']);
        await finish(tester);
      });
    });
  }

  group('TV: todo con la cruceta', () {
    testWidgets('de arriba abajo se llega a todo y ATRÁS sale',
        (tester) async {
      await world.together(ana, [beto, caro]);
      await ana.device.use();
      await showPushed(tester, home(ana), tvSurface);
      final seen = <String>[];
      for (var i = 0; i < 12; i++) {
        seen.add(focused() ?? '?');
        await key(tester, down);
      }
      final betoId = beto.service.membership!.person;
      expect(
          seen,
          containsAllInOrder([
            'f:grupo:invitar',
            'f:grupo:miembro:${ana.service.membership!.person}',
            'f:grupo:apodo',
            'f:grupo:pausar',
            'f:grupo:privacidad',
            'f:grupo:borrar',
          ]));
      expect(seen, contains('f:grupo:miembro:$betoId'));
      expect(seen, isNot(contains('?')));
      await back(tester);
      expect(find.text('abrir'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('quitar a alguien solo con el mando, desde su fila'
        '', (tester) async {
      await world.together(ana, [beto]);
      await ana.device.use();
      await show(tester, home(ana), tvSurface);
      final betoId = beto.service.membership!.person;
      while (focused() != 'f:grupo:miembro:$betoId') {
        await key(tester, down);
      }
      await key(tester, ok); // ficha: foco en «Actividad de Beto»
      expect(focused(), 'f:grupo-miembro:actividad');
      await key(tester, down);
      expect(focused(), 'f:grupo-miembro:traspasar');
      await key(tester, down);
      expect(focused(), 'f:grupo-miembro:quitar');
      await key(tester, down);
      expect(focused(), 'f:grupo-miembro:cerrar');
      // «Cerrar» devuelve el foco a la fila de esa persona; ATRÁS, también.
      await key(tester, ok);
      expect(focused(), 'f:grupo:miembro:$betoId');
      await key(tester, ok);
      await back(tester);
      expect(focused(), 'f:grupo:miembro:$betoId');
      await key(tester, ok);
      await key(tester, down);
      await key(tester, down);
      expect(focused(), 'f:grupo-miembro:quitar');
      await key(tester, ok); // confirmación: foco en «Cancelar»
      expect(find.text('¿Quitar a Beto del grupo?'), findsOneWidget);
      await key(tester, right);
      await key(tester, ok);
      expect(ana.service.members.length, 1);
      expect(hasLiveFocus(), isTrue);
      await finish(tester);
    });
  });

  group('tarjeta de Ajustes', () {
    testWidgets('compilada sin el servicio no ocupa nada', (tester) async {
      final off = GroupService(
        backend: null,
        progress: ana.service.progress,
        deviceName: () async => 'TV',
        store: ana.device.store,
        secrets: ana.device.secrets,
      );
      GroupService.debugInstance = off;
      await show(tester, const GroupSettingsCard(), tvSurface);
      expect(find.byKey(const ValueKey('f:ajustes:grupo')), findsNothing);
      expect(find.text('Mi grupo'), findsNothing);
      await finish(tester);
    });

    testWidgets('sin grupo invita a crear o unirse; con grupo, su nombre y '
        'cuántos son', (tester) async {
      GroupService.debugInstance = ana.service;
      await show(
          tester, GroupSettingsCard(guard: (_) async => true), tvSurface);
      expect(find.text('Crea un grupo o únete con un código'), findsOneWidget);
      await world.together(ana, [beto]);
      await ana.device.use();
      await settle(tester);
      expect(find.text('Casa · 2 personas'), findsOneWidget);
      await tapKey(tester, 'f:ajustes:grupo');
      expect(section('Personas: 2 de 8'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('el PIN parental decide si se entra', (tester) async {
      var asked = 0;
      await show(
        tester,
        GroupSettingsCard(
          service: ana.service,
          guard: (_) async {
            asked++;
            return false;
          },
        ),
        tvSurface,
      );
      await tapKey(tester, 'f:ajustes:grupo');
      expect(asked, 1);
      expect(find.text('Crear un grupo'), findsNothing);
      await finish(tester);
    });
  });
}
