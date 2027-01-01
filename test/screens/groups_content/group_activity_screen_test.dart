import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiToast;
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/groups_content/group_activity_screen.dart';

import '../../navigation/nav_harness.dart';
import '../../widgets/groups/group_world.dart';

/// «Actividad del grupo» y «Seguir donde lo dejó {nombre}», con el mando y al
/// tacto.
void main() {
  setUpAll(loadFonts);

  late GroupWorld w;
  late GroupDevice ana, beto, caro;
  final opened = <ContentItem>[];

  tearDown(() async {
    RensiToast.hide();
    await w.close();
    await tearDownHarness();
  });

  /// Beto crea «Casa»; entran Ana (que comparte tres títulos) y Caro (que lo
  /// tiene en pausa). Beto tiene dos de los tres títulos de Ana.
  Future<void> world(WidgetTester tester, {bool tv = true}) async {
    await setUpHarness(tv: tv);
    opened.clear();
    await tester.runAsync(() async {
      w = GroupWorld();
      beto = await w.device('Beto');
      ana = await w.device('Ana');
      caro = await w.device('Caro');
      await ana.movie('a-1', 'Matrix (1999)', tmdb: 603);
      await ana.series('a-s', 'Tronos', tmdb: 1399);
      await ana.movie('a-2', 'Solo de Ana (2001)', tmdb: 77);
      await beto.movie('b-77', 'The Matrix [4K]', tmdb: 603);
      await beto.series('b-s', 'Juego de tronos', tmdb: 1399);
      await w.together(beto, [ana, caro]);
      await caro.use();
      await caro.service.setShare(false);
      await ana.watch('a-1', 0.4, title: 'Matrix (1999)');
      w.clock.advance(const Duration(minutes: 1));
      await ana.watch('a-s-e2', 0.5, episode: true, title: 'Episodio 2');
      w.clock.advance(const Duration(minutes: 1));
      await ana.watch('a-2', 0.2, title: 'Solo de Ana (2001)');
      await w.settle();
      await w.use(beto);
    });
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    await settle(tester);
  }

  Future<void> show(WidgetTester tester,
      {bool tv = true, Future<bool> Function(BuildContext)? askPin}) async {
    await pumpAt(
      tester,
      GroupActivityScreen(
        service: beto.service,
        onOpen: (it) => opened.add(it),
        askPin: askPin ?? (_) async => true,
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

  String anaId() => beto.idOf(ana);

  groupTest('TV: una fila por persona, sin «visto por última vez»',
      (tester) async {
    await world(tester);
    await show(tester);

    expect(find.text('Actividad del grupo'), findsOneWidget);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('3 títulos compartidos'), findsOneWidget);
    expect(find.text('Caro'), findsOneWidget);
    expect(find.text('Caro ha pausado lo que comparte'), findsOneWidget);
    expect(find.text('Tú'), findsOneWidget);
    expect(find.textContaining('última vez'), findsNothing);
    expect(find.textContaining('conectad'), findsNothing);
    expect(focusedKey(), 'f:grp:miembro:${anaId()}');
  });

  groupTest('el resumen no cuenta lo que el control parental de aquí esconde',
      (tester) async {
    await world(tester);
    await tester.runAsync(() => UserPreferences.setHiddenCategories(['1']));
    await show(tester);
    // De los tres de Ana, Matrix está aquí en una categoría oculta.
    expect(find.text('2 títulos compartidos'), findsOneWidget);
    expect(find.text('3 títulos compartidos'), findsNothing);
    await press(tester, kOk);
    expect(find.text('Matrix'), findsNothing);
    expect(find.text('Solo de Ana'), findsOneWidget);
  });

  groupTest('TV: la actividad de Ana, con lo que tengo y lo que no',
      (tester) async {
    await world(tester);
    await show(tester);
    await press(tester, kOk);

    expect(find.text('Actividad de Ana'), findsOneWidget);
    expect(find.text('Solo de Ana'), findsOneWidget);
    expect(find.text('Tronos · T1 E2'), findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
    expect(find.textContaining('40 % visto'), findsOneWidget);
    expect(find.textContaining('No está en tu proveedor'), findsOneWidget);
    // Lo más reciente primero.
    expect(focusedKey(), 'f:grp:act:m:77');

    // Lo que no tengo no es un foco muerto: lo dice y ofrece buscar.
    await press(tester, kOk);
    expect(find.textContaining('aquí no se puede seguir'), findsOneWidget);
    expect(find.textContaining('Seguir donde lo dejó'), findsNothing);
    expect(focusedKey(), 'f:grp:act:buscar');
    await androidBack(tester);
    await wait(tester);
    expect(focusedKey(), 'f:grp:act:m:77');
    expect(tester.takeException(), isNull);
  });

  groupTest('TV: lo que tengo por haberlo emparejado a mano se abre, y dice '
      'por qué no se ofrece seguir', (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      await beto.movie('b-mano', 'Cosa sin identificar');
      await UserPreferences.setTmdbMatch('${beto.playlist}|movie|b-mano', 77);
    });
    await show(tester);
    await press(tester, kOk);
    expect(focusedKey(), 'f:grp:act:m:77');
    await press(tester, kOk);
    expect(find.textContaining('lo emparejaste a mano'), findsOneWidget);
    expect(find.textContaining('Seguir donde lo dejó'), findsNothing);
    expect(find.textContaining('aquí no se puede seguir'), findsNothing);
    expect(focusedKey(), 'f:grp:act:abrir');
    await press(tester, kOk);
    expect(opened.single.id, 'b-mano');
    expect(tester.takeException(), isNull);
  });

  groupTest('TV: «Seguir donde lo dejó Ana» pone MI copia donde iba ella, '
      'y se deshace', (tester) async {
    await world(tester);
    // Nada de Ana ha llegado solo a mi historial.
    expect(await tester.runAsync(() => beto.positionOf('b-77')), isNull);
    await show(tester);
    await press(tester, kOk);
    await press(tester, kDown, times: 2);
    expect(focusedKey(), 'f:grp:act:m:603');
    await press(tester, kOk);
    expect(find.text('Seguir donde lo dejó Ana'), findsOneWidget);
    expect(focusedKey(), 'f:grp:act:seguir');

    await press(tester, kOk);
    expect(await tester.runAsync(() => beto.positionOf('b-77')),
        const Duration(minutes: 40));
    expect(find.text('«Matrix» queda donde lo dejó Ana'), findsOneWidget);
    // Un segundo OK no deshace: el foco nace en «Listo».
    expect(focusedKey(), 'f:grp:seguir:listo');

    await press(tester, kDown);
    expect(focusedKey(), 'f:grp:seguir:deshacer');
    await press(tester, kOk);
    expect(await tester.runAsync(() => beto.positionOf('b-77')), isNull);
    expect(find.text('Tu avance ha vuelto a como estaba'), findsOneWidget);
    expect(focusedKey(), 'f:grp:act:m:603');
    expect(tester.takeException(), isNull);
  });

  groupTest('TV: lo seguido lleva su marca de origen y se deshace después, '
      'volviendo a MI avance de antes', (tester) async {
    await world(tester);
    await tester.runAsync(() => beto.watch('b-77', 0.1));
    await show(tester);
    await press(tester, kOk);
    await press(tester, kDown, times: 2);
    await press(tester, kOk);
    await press(tester, kOk); // Seguir
    await press(tester, kOk); // Listo
    expect(await tester.runAsync(() => beto.positionOf('b-77')),
        const Duration(minutes: 40));
    expect(find.textContaining('Tu avance viene de Ana'), findsOneWidget);

    await press(tester, kOk);
    expect(find.text('Deshacer: volver a mi avance de antes'), findsOneWidget);
    await press(tester, kDown, times: 2);
    expect(focusedKey(), 'f:grp:act:deshacer');
    await press(tester, kOk);
    expect(await tester.runAsync(() => beto.positionOf('b-77')),
        const Duration(minutes: 10));
    expect(find.textContaining('Tu avance viene de Ana'), findsNothing);
  });

  groupTest('TV: de un episodio se sigue el episodio y se abre su serie',
      (tester) async {
    await world(tester);
    await show(tester);
    await press(tester, kOk);
    await press(tester, kDown);
    expect(focusedKey(), 'f:grp:act:e:1399:1:2');
    await press(tester, kOk);
    await press(tester, kDown);
    expect(focusedKey(), 'f:grp:act:abrir');
    await press(tester, kOk);
    expect(opened.single.id, 'b-s');
    expect(opened.single.seriesStream, isNotNull);

    await press(tester, kOk);
    await press(tester, kOk); // Seguir
    expect(await tester.runAsync(() => beto.positionOf('b-s-e2')), isNotNull);
  });

  groupTest('con PIN parental, sin darlo no se ve nada de nadie',
      (tester) async {
    await world(tester);
    var allow = false;
    await show(tester, askPin: (_) async => allow);
    expect(find.textContaining('protegida por el PIN parental'),
        findsOneWidget);
    expect(find.text('Ana'), findsNothing);
    expect(find.text('Introducir el PIN'), findsOneWidget);
    expect(find.text('Volver'), findsOneWidget);

    allow = true;
    await press(tester, kOk);
    expect(find.text('Ana'), findsOneWidget);
  });

  groupTest('lo que en MI aparato está oculto no asoma en la actividad',
      (tester) async {
    await world(tester);
    await tester.runAsync(() => UserPreferences.setHiddenCategories(['1']));
    await show(tester);
    await press(tester, kOk);
    expect(find.text('Solo de Ana'), findsOneWidget);
    expect(find.text('Matrix'), findsNothing);
  });

  groupTest('quien pausa lo que comparte: se dice, sin lista',
      (tester) async {
    await world(tester);
    await show(tester);
    await press(tester, kDown);
    await press(tester, kOk);
    expect(find.text('Caro ha pausado lo que comparte'), findsOneWidget);
    expect(find.textContaining('no recibe nada nuevo'), findsOneWidget);
    expect(find.text('Volver'), findsOneWidget);
  });

  groupTest('la persona sale con su actividad abierta: se explica',
      (tester) async {
    await world(tester);
    await show(tester);
    await press(tester, kOk);
    expect(find.text('Actividad de Ana'), findsOneWidget);
    await tester.runAsync(() async {
      await ana.use();
      await ana.service.leave();
      await w.use(beto);
      w.clock.advance(const Duration(hours: 2));
      await beto.sync(full: true);
    });
    await wait(tester);
    expect(find.text('Esa persona ya no está en el grupo'), findsOneWidget);
    expect(find.text('Matrix'), findsNothing);
    expect(find.text('Volver'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  groupTest('nadie comparte: se dice, y las personas siguen ahí',
      (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      await ana.use();
      await ana.service.setShare(false);
      await w.settle();
      await w.use(beto);
    });
    await show(tester);
    expect(find.text('Nadie comparte su actividad'), findsOneWidget);
    expect(find.text('Ana'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
  });

  groupTest('teléfono: seguir avisa con «Deshacer» en el propio aviso',
      (tester) async {
    await world(tester, tv: false);
    await show(tester, tv: false);
    await tester.tap(find.text('Ana'));
    await wait(tester);
    await tester.tap(find.text('Matrix'));
    await wait(tester);
    await tester.tap(find.text('Seguir donde lo dejó Ana'));
    await wait(tester);
    expect(await tester.runAsync(() => beto.positionOf('b-77')),
        const Duration(minutes: 40));
    expect(find.text('«Matrix» queda donde lo dejó Ana'), findsOneWidget);
    await tester.tap(find.text('Deshacer'));
    await wait(tester);
    expect(await tester.runAsync(() => beto.positionOf('b-77')), isNull);
    expect(tester.takeException(), isNull);
  });
}

