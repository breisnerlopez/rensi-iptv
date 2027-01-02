import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiToast;
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/widgets/groups/group_parts.dart';
import 'package:rensi_iptv/widgets/groups/group_status.dart';

import '../../navigation/nav_harness.dart';
import '../../widgets/groups/group_world.dart';

/// «Lista del grupo» con el mando (TV, 960×540) y al tacto (teléfono).
void main() {
  setUpAll(loadFonts);

  late GroupWorld w;
  late GroupDevice ana, beto;
  final opened = <ContentItem>[];

  tearDown(() async {
    RensiToast.hide();
    await w.close();
    await tearDownHarness();
  });

  /// Ana y Beto en «Casa». Beto tiene Matrix y Tronos; Ana recomienda esas dos
  /// y dos que el proveedor de Beto no tiene.
  Future<void> world(WidgetTester tester,
      {bool tv = true, bool recommend = true, bool alone = false}) async {
    await setUpHarness(tv: tv);
    opened.clear();
    await tester.runAsync(() async {
      w = GroupWorld();
      ana = await w.device('Ana');
      beto = await w.device('Beto');
      await beto.movie('b-77', 'The Matrix [4K]', tmdb: 603);
      await beto.series('b-s', 'Juego de tronos', tmdb: 1399);
      if (alone) {
        await w.together(beto, []);
      } else {
        await w.together(ana, [beto]);
        if (recommend) {
          await w.use(ana);
          for (final (show, id, title) in [
            (false, 13, 'Forrest Gump'),
            (true, 1399, 'Juego de tronos'),
            (false, 550, 'El club de la lucha'),
            (false, 603, 'Matrix'),
          ]) {
            await ana.service.addToList(
                isShow: show, tmdb: id, title: title, year: 1999);
            w.clock.advance(const Duration(seconds: 1));
          }
        }
        await w.settle();
      }
      await w.use(beto);
    });
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    await settle(tester);
  }

  Future<void> show(WidgetTester tester, {bool tv = true}) async {
    await pumpAt(
      tester,
      GroupListScreen(
        service: beto.service,
        onOpen: (it) => opened.add(it),
      ),
      tv ? tv960 : phone390,
    );
    await wait(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey k,
      {int times = 1}) async {
    await key(tester, k, times: times);
    await wait(tester);
  }

  GroupListItem item(String key) =>
      beto.service.list.firstWhere((i) => i.key == key);

  groupTest('TV: arriba lo que puedo abrir; el resto, plegado con su cuenta',
      (tester) async {
    await world(tester);
    await show(tester);

    expect(find.text('Lista del grupo'), findsOneWidget);
    expect(find.text('Casa'), findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
    expect(find.text('Juego de tronos'), findsOneWidget);
    expect(find.text('No está en tu proveedor (2)'), findsOneWidget);
    expect(find.text('Forrest Gump'), findsNothing);
    expect(find.textContaining('Lo recomienda Ana'), findsNWidgets(2));
    // El foco nace en el primero que se puede abrir: lo último recomendado.
    expect(focusedKey(), 'f:grp:lista:movie|603');

    await press(tester, kDown, times: 2);
    expect(focusedKey(), 'f:grp:lista:faltan');
    await press(tester, kOk);
    expect(find.text('Forrest Gump'), findsOneWidget);
    expect(find.text('El club de la lucha'), findsOneWidget);
    expect(focusedKey(), 'f:grp:lista:faltan');
    await press(tester, kOk);
    expect(find.text('Forrest Gump'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  groupTest('TV: OK abre las acciones; «Abrir» lleva a MI copia',
      (tester) async {
    await world(tester);
    await show(tester);

    await press(tester, kOk);
    expect(focusedKey(), 'f:grp:titulo:abrir');
    expect(find.text('La vi'), findsOneWidget);
    expect(find.text('Me apunto'), findsOneWidget);
    expect(find.text('Quitar de la lista'), findsOneWidget);
    expect(find.text('Buscar en mi catálogo'), findsNothing);

    await press(tester, kOk);
    expect(opened.single.id, 'b-77');
    expect(opened.single.url, contains('proveedor-de-Beto'));
    // Al cerrar el panel el foco vuelve al título.
    expect(focusedKey(), 'f:grp:lista:movie|603');
  });

  groupTest('TV: «La vi» y «Me apunto» se marcan, se cambian y se quitan',
      (tester) async {
    await world(tester);
    await show(tester);

    await press(tester, kOk);
    await press(tester, kDown);
    expect(focusedKey(), 'f:grp:titulo:vista');
    await press(tester, kOk);
    expect(item('movie|603').mine, GroupMark.seen);
    // El panel sigue abierto y dice lo que hay.
    expect(find.textContaining('Tú la viste'), findsWidgets);

    await press(tester, kDown);
    await press(tester, kOk);
    expect(item('movie|603').mine, GroupMark.joining);

    await press(tester, kOk);
    expect(item('movie|603').mine, isNull);

    await androidBack(tester);
    await wait(tester);
    expect(focusedKey(), 'f:grp:lista:movie|603');
    expect(tester.takeException(), isNull);
  });

  groupTest('las marcas de los demás se leen con su nombre', (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      await w.use(ana);
      await ana.service.setMark('movie|603', GroupMark.seen);
      await w.settle();
      await w.use(beto);
    });
    await show(tester);
    expect(find.textContaining('La vio Ana'), findsOneWidget);
  });

  groupTest('TV: lo que no está en mi proveedor no es un foco muerto',
      (tester) async {
    await world(tester);
    await show(tester);

    await press(tester, kDown, times: 2);
    await press(tester, kOk);
    await press(tester, kDown);
    expect(focusedKey(), 'f:grp:lista:movie|550');
    await press(tester, kOk);
    expect(find.textContaining('Tu proveedor no tiene este título'),
        findsOneWidget);
    expect(find.text('Abrir'), findsNothing);
    expect(focusedKey(), 'f:grp:titulo:vista');
    expect(find.text('Buscar en mi catálogo'), findsOneWidget);
    await press(tester, kDown);
    await press(tester, kOk);
    expect(item('movie|550').mine, GroupMark.joining);
  });

  groupTest('TV: quitar pregunta, nace en «Cancelar» y no deja el foco '
      'en el aire', (tester) async {
    await world(tester);
    await show(tester);

    await press(tester, kOk);
    await press(tester, kDown, times: 3);
    expect(focusedKey(), 'f:grp:titulo:quitar');
    await press(tester, kOk);
    expect(find.text('¿Quitar «Matrix» de la lista?'), findsOneWidget);
    expect(find.textContaining('para todo el grupo'), findsOneWidget);
    expect(focusedKey(), 'f:dialogo:0');
    // Cancelar no quita nada.
    await press(tester, kOk);
    expect(beto.service.list.any((i) => i.key == 'movie|603'), isTrue);
    expect(focusedKey(), 'f:grp:lista:movie|603');

    await press(tester, kOk);
    await press(tester, kDown, times: 3);
    await press(tester, kOk);
    await press(tester, kRight);
    expect(focusedKey(), 'f:dialogo:1');
    await press(tester, kOk);
    expect(beto.service.list.any((i) => i.key == 'movie|603'), isFalse);
    expect(find.text('Matrix'), findsNothing);
    expect(focusedKey(), 'f:grp:lista:tv|1399');
    expect(tester.takeException(), isNull);
  });

  groupTest('nada abrible: texto, cuenta y un botón que lo enseña',
      (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      await beto.service.removeFromList('movie|603');
      await beto.service.removeFromList('tv|1399');
    });
    await show(tester);
    expect(find.text('Nada de la lista está en tu proveedor'), findsOneWidget);
    expect(
        find.text(
            'Tu grupo ha recomendado 2 títulos que tu proveedor no tiene.'),
        findsOneWidget);
    await press(tester, kOk);
    expect(find.text('Forrest Gump'), findsOneWidget);
    expect(focusedKey(), 'f:grp:lista:faltan');
  });

  groupTest('lista vacía: texto que dice cómo se recomienda, y salida',
      (tester) async {
    await world(tester, recommend: false);
    await show(tester);
    expect(find.text('Aún no hay recomendaciones'), findsOneWidget);
    expect(find.textContaining('«Recomendar al grupo»'), findsOneWidget);
    expect(find.text('Volver'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
  });

  groupTest('grupo de uno: lo dice, y ofrece invitar si hay cómo',
      (tester) async {
    await world(tester, alone: true);
    var invited = 0;
    await pumpAt(
        tester,
        GroupListScreen(service: beto.service, onInvite: () => invited++),
        tv960);
    await wait(tester);
    expect(find.text('De momento solo estás tú'), findsOneWidget);
    expect(find.text('Invitar a alguien'), findsOneWidget);
    await press(tester, kOk);
    expect(invited, 1);
  });

  groupTest('sin grupo: lo dice y deja volver', (tester) async {
    await world(tester);
    await tester.runAsync(() async => beto.service.leave());
    await show(tester);
    expect(find.text('No estás en ningún grupo'), findsOneWidget);
    expect(find.text('Volver'), findsOneWidget);
  });

  groupTest('me quitaron del grupo con la lista abierta: lo dice',
      (tester) async {
    await world(tester);
    await show(tester);
    await tester.runAsync(() async {
      await w.use(ana);
      await ana.service.expel(ana.idOf(beto));
      await w.use(beto);
      w.clock.advance(const Duration(hours: 2));
      await beto.sync(full: true);
    });
    await wait(tester);
    expect(find.text('Ya no estás en este grupo.'), findsOneWidget);
    expect(find.text('Matrix'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  groupTest('sin red: se ve lo último con su aviso, sin «Reintentar»',
      (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      w.server.offline = true;
      w.clock.advance(const Duration(hours: 2));
      await beto.sync();
    });
    expect(beto.service.error, GroupError.offline);
    final reads = w.server.reads;
    await show(tester);
    expect(find.textContaining('Sin conexión · datos de'), findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
    expect(find.text('Reintentar'), findsNothing);
    expect(focusedKey(), 'f:grp:lista:movie|603');
    expect(w.server.reads, reads);
  });

  groupTest('cuota diaria agotada: un aviso con la hora de vuelta, lo último '
      'a la vista y NI UNA petición al abrir', (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      w.server.exhausted = true;
      w.clock.advance(const Duration(minutes: 20));
      await beto.sync();
    });
    expect(beto.service.quotaUntil, isNotNull);
    final requests = w.server.requests;
    await show(tester);
    expect(
        find.textContaining(RegExp(
            r'^Se alcanzó el límite de hoy\. Tu grupo se pondrá al día hacia '
            r'las \d{1,2}:\d\d; no se pierde nada\.$')),
        findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
    expect(find.text('Reintentar'), findsNothing);
    // Marcar sigue funcionando: se guarda aquí y saldrá después.
    await press(tester, kOk);
    await press(tester, kDown);
    await press(tester, kOk);
    expect(item('movie|603').mine, GroupMark.seen);
    expect(beto.service.hasPending, isTrue);
    expect(w.server.requests, requests);
    expect(tester.takeException(), isNull);
  });

  groupTest('la franja dice la antigüedad de los datos',
      (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      w.server.offline = true;
      w.clock.advance(const Duration(hours: 2));
      await beto.sync();
    });
    await pumpAt(
        tester,
        Scaffold(
            body: GroupStatusBanner(service: beto.service, now: beto.now)),
        tv960);
    expect(find.text('Sin conexión · datos de hace 2 h'), findsOneWidget);
  });

  groupTest('abrir la lista diez veces seguidas gasta una sola consulta; '
      'pasados tres minutos, otra', (tester) async {
    await world(tester);
    GroupStatus.debugNow = () => w.clock.now;
    addTearDown(() => GroupStatus.debugNow = null);
    Future<void> reopen() async {
      await tester.pumpWidget(const SizedBox());
      await show(tester);
    }

    // Recién sincronizado (por el planificador o por otra pantalla): nada.
    final before = w.server.reads;
    await show(tester);
    expect(w.server.reads, before);

    w.clock.advance(const Duration(minutes: 4));
    await reopen();
    final once = w.server.reads;
    expect(once, greaterThan(before));
    for (var i = 0; i < 10; i++) {
      w.clock.advance(const Duration(seconds: 5));
      await reopen();
    }
    expect(w.server.reads, once, reason: 'abrir y cerrar no gasta');

    w.clock.advance(const Duration(minutes: 4));
    await reopen();
    expect(w.server.reads, greaterThan(once));
    expect(find.text('Matrix'), findsOneWidget);
  });

  groupTest('la consulta al abrir cuenta en el presupuesto del día: agotado, '
      'no sale', (tester) async {
    await world(tester);
    GroupStatus.debugNow = () => w.clock.now;
    addTearDown(() => GroupStatus.debugNow = null);
    // Se gasta el presupuesto de hoy con consultas «de la app».
    await tester.runAsync(() async {
      for (var i = 0; i < 80; i++) {
        w.clock.advance(const Duration(seconds: 61));
        if (!await beto.sync(auto: true)) break;
      }
    });
    expect(beto.service.budget.allowsAuto(beto.service.usage), isFalse);
    w.clock.advance(const Duration(minutes: 4));
    final reads = w.server.reads;
    await show(tester);
    expect(w.server.reads, reads);
    expect(find.text('Matrix'), findsOneWidget);
  });

  groupTest('una lista de 300 títulos solo construye las filas que se ven',
      (tester) async {
    await world(tester, recommend: false);
    await tester.runAsync(() async {
      for (var n = 0; n < 300; n++) {
        await beto.movie('b-m$n', 'Película $n', tmdb: 5000 + n);
        await beto.service.addToList(
            isShow: false, tmdb: 5000 + n, title: 'Película $n', year: 2001);
      }
    });
    await show(tester);
    expect(beto.service.list, hasLength(300));
    final built = find.byType(GroupThumb).evaluate().length;
    expect(built, greaterThan(3));
    expect(built, lessThan(40));
    // Y con el mando se sigue bajando sin perder el foco.
    await press(tester, kDown, times: 12);
    expect(focusedKey(), startsWith('f:grp:lista:movie|'));
    expect(tester.takeException(), isNull);
  });

  groupTest('con el catálogo aún sin cargar no dice «No está en tu '
      'proveedor»: dice que todavía no se sabe', (tester) async {
    await setUpHarness(tv: true);
    opened.clear();
    await tester.runAsync(() async {
      w = GroupWorld();
      ana = await w.device('Ana');
      beto = await w.device('Beto'); // recién instalada: sin catálogo
      await w.together(ana, [beto]);
      await w.use(ana);
      await ana.service
          .addToList(isShow: false, tmdb: 603, title: 'Matrix', year: 1999);
      await w.settle();
      await w.use(beto);
    });
    await show(tester);
    expect(find.byKey(const ValueKey('grp:lista:comprobando')), findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
    expect(find.textContaining('No está en tu proveedor'), findsNothing);
    expect(focusedKey(), 'f:grp:lista:movie|603');
    await press(tester, kOk);
    expect(find.textContaining('todavía no se sabe'), findsWidgets);
    expect(find.textContaining('Tu proveedor no tiene'), findsNothing);
    await androidBack(tester);
    await wait(tester);

    // Llega el catálogo: la fila se recoloca sola.
    await tester.runAsync(() async {
      await beto.movie('b-77', 'The Matrix', tmdb: 603);
      EventBus().emit('catalogue_changed', null);
    });
    await wait(tester);
    expect(find.byKey(const ValueKey('grp:lista:comprobando')), findsNothing);
    expect(find.textContaining('No está en tu proveedor'), findsNothing);
  });

  groupTest('teléfono: tocar un título abre sus acciones', (tester) async {
    await world(tester, tv: false);
    await show(tester, tv: false);
    expect(find.text('Matrix'), findsOneWidget);
    await tester.tap(find.text('Matrix'));
    await wait(tester);
    expect(find.text('Abrir'), findsOneWidget);
    await tester.tap(find.text('La vi'));
    await wait(tester);
    expect(item('movie|603').mine, GroupMark.seen);
    await tester.tap(find.text('Abrir'));
    await wait(tester);
    expect(opened.single.id, 'b-77');
    expect(tester.takeException(), isNull);
  });
}
