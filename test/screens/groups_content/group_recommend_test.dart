import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiToast;
import 'package:rensi_iptv/widgets/groups/group_recommend.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';

import '../../widgets/groups/group_world.dart';
import '../detail/detail_harness.dart';

const _more = ValueKey('f:ficha:mas');

const _tmdb = TmdbDetailResult(
  id: 7,
  mediaType: TmdbMediaType.movie,
  title: 'El faro',
  posterPath: '/faro.jpg',
  voteAverage: 7.4,
);

/// «Recomendar al grupo» desde la ficha REAL de película y de serie.
void main() {
  late GroupWorld w;
  late GroupDevice ana;

  tearDown(() async {
    await w.close();
    await tearDownDetail();
  });

  /// La ficha con su exterior simulado y Ana en un grupo. [attach]: la
  /// función está encendida (alguien inyectó el servicio).
  Future<void> world(WidgetTester tester,
      {required bool tv, bool attach = true, bool group = true}) async {
    await setUpDetail(FakeServices(info: movieInfo, tmdbResult: _tmdb),
        tv: tv);
    await tester.runAsync(() async {
      w = GroupWorld();
      ana = await w.device('Ana');
      await ana.use();
      if (group) await w.together(ana, []);
    });
    if (attach) GroupScope.attach(ana.service);
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await calm(tester);
  }

  Future<void> openMore(WidgetTester tester) async {
    await tester.tap(find.byKey(_more), warnIfMissed: false);
    await wait(tester);
  }

  final series = ContentItem(
    's1',
    'Los Faros',
    '',
    ContentType.series,
    seriesStream: SeriesStream(
        playlistId: 'lista', seriesId: 's1', name: 'Los Faros', categoryId: 'c2'),
  );

  groupTest('nace apagada: sin servicio inyectado, la ficha no cambia',
      (tester) async {
    await world(tester, tv: true, attach: false);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await wait(tester);
    await openMore(tester);
    expect(find.text('Más información'), findsWidgets);
    expect(find.text('Recomendar al grupo'), findsNothing);
  });

  groupTest('sin grupo no se ofrece', (tester) async {
    await world(tester, tv: true, group: false);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await wait(tester);
    await openMore(tester);
    expect(find.text('Recomendar al grupo'), findsNothing);
  });

  groupTest('TV, película: un OK recomienda; el panel nace en «Listo» y '
      'desde él se deshace', (tester) async {
    await world(tester, tv: true);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await wait(tester);
    await openMore(tester);
    expect(find.text('Recomendar al grupo'), findsOneWidget);

    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    // Ya está en la lista, sin confirmación previa.
    final item = ana.service.list.single;
    expect(item.key, 'movie|7');
    expect(item.title, 'El faro');
    expect(item.poster, '/faro.jpg');
    expect(item.by, 'Ana');
    expect(find.text('Recomendada al grupo'), findsOneWidget);
    expect(find.textContaining('«Casa»'), findsOneWidget);
    expect(focusKey(), 'f:grp:rec:listo');

    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focusKey(), 'f:grp:rec:deshacer');
    await key(tester, LogicalKeyboardKey.select);
    await wait(tester);
    expect(ana.service.list, isEmpty);
    expect(find.text('Recomendación retirada'), findsOneWidget);
    // El foco vuelve a la ficha: no se queda en el aire.
    expect(focusKey(), startsWith('f:ficha:'));
    expect(tester.takeException(), isNull);
  });

  groupTest('TV: un segundo OK sobre «Listo» no deshace nada, y la entrada '
      'pasa a «Quitar del grupo»', (tester) async {
    await world(tester, tv: true);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await wait(tester);
    await openMore(tester);
    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    await key(tester, LogicalKeyboardKey.select);
    await wait(tester);
    expect(ana.service.list, hasLength(1));

    await openMore(tester);
    expect(find.text('Recomendar al grupo'), findsNothing);
    await tester.tap(find.text('Quitar del grupo'), warnIfMissed: false);
    await wait(tester);
    expect(ana.service.list, isEmpty);
    expect(find.text('Recomendación retirada'), findsOneWidget);
  });

  groupTest('TV: desde el panel se llega a «Lista del grupo»',
      (tester) async {
    await world(tester, tv: true);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await wait(tester);
    await openMore(tester);
    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    await key(tester, LogicalKeyboardKey.arrowDown, times: 2);
    expect(focusKey(), 'f:grp:rec:lista');
    await key(tester, LogicalKeyboardKey.select);
    await wait(tester);
    expect(find.byType(GroupListScreen), findsOneWidget);
    expect(find.text('Lista del grupo'), findsOneWidget);
  });

  groupTest('teléfono, serie: el aviso lleva «Deshacer»', (tester) async {
    await world(tester, tv: false);
    services.tmdbResult = const TmdbDetailResult(
      id: 1399,
      mediaType: TmdbMediaType.tv,
      title: 'Los faros',
      posterPath: '/serie.jpg',
      voteAverage: 8,
    );
    await openDetail(tester, SeriesScreen(contentItem: series), dp: phoneDp);
    await wait(tester);
    await openMore(tester);
    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    expect(ana.service.list.single.key, 'tv|1399');
    expect(ana.service.list.single.isShow, isTrue);
    expect(find.text('Recomendada al grupo'), findsOneWidget);
    await tester.tap(find.text('Deshacer'));
    await wait(tester);
    expect(ana.service.list, isEmpty);
    expect(tester.takeException(), isNull);
  });

  groupTest('sin conexión con el grupo no promete de más: «Se enviará…»',
      (tester) async {
    await world(tester, tv: false);
    await tester.runAsync(() async {
      w.server.offline = true;
      await ana.sync();
    });
    await openDetail(tester, MovieScreen(contentItem: movieItem()),
        dp: phoneDp);
    await wait(tester);
    await openMore(tester);
    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    expect(find.text('Se enviará cuando vuelva la conexión con el grupo'),
        findsOneWidget);
    expect(find.text('Recomendada al grupo'), findsNothing);
    // Guardada aquí: no se pierde.
    expect(ana.service.list.single.key, 'movie|7');
  });

  groupTest('con la cuota agotada tampoco promete de más, ni pide nada',
      (tester) async {
    await world(tester, tv: false);
    await tester.runAsync(() async {
      w.server.exhausted = true;
      w.clock.advance(const Duration(minutes: 5));
      await ana.sync();
    });
    final requests = w.server.requests;
    await openDetail(tester, MovieScreen(contentItem: movieItem()),
        dp: phoneDp);
    await wait(tester);
    await openMore(tester);
    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    expect(find.text('Se enviará cuando vuelva la conexión con el grupo'),
        findsOneWidget);
    expect(ana.service.list.single.key, 'movie|7');
    expect(ana.service.hasPending, isTrue);
    expect(w.server.requests, requests);
  });

  groupTest('lo de una categoría bloqueada u oculta ni se ofrece',
      (tester) async {
    await world(tester, tv: true);
    await tester
        .runAsync(() => UserPreferences.setLockedCategories(['c1']));
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await wait(tester);
    await openMore(tester);
    expect(find.text('Más información'), findsWidgets);
    expect(find.text('Recomendar al grupo'), findsNothing);
  });

  groupTest('una ficha de la que no se sabe la categoría no ofrece recomendar',
      (tester) async {
    await world(tester, tv: false);
    await openDetail(
        tester,
        SeriesScreen(
            contentItem:
                ContentItem('s9', 'Sin fila', '', ContentType.series)),
        dp: phoneDp);
    await wait(tester);
    await openMore(tester);
    expect(find.text('Recomendar al grupo'), findsNothing);
  });

  groupTest('la categoría se bloquea con la ficha abierta: al pulsar no sale '
      'nada, y lo dice', (tester) async {
    await world(tester, tv: false);
    await openDetail(tester, MovieScreen(contentItem: movieItem()),
        dp: phoneDp);
    await wait(tester);
    await openMore(tester);
    expect(find.text('Recomendar al grupo'), findsOneWidget);
    await tester
        .runAsync(() => UserPreferences.setLockedCategories(['c1']));
    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    expect(ana.service.list, isEmpty);
    expect(find.text('Este título no se puede recomendar desde este aparato.'),
        findsOneWidget);
    RensiToast.hide();
    await wait(tester);
    // Y la próxima vez que se abre el menú, ya ni se ofrece.
    await openMore(tester);
    expect(find.text('Recomendar al grupo'), findsNothing);
  });

  groupTest('sale del grupo con la ficha abierta: la entrada desaparece',
      (tester) async {
    await world(tester, tv: false, group: false);
    await tester.runAsync(() async {
      final olga = await w.device('Olga');
      await w.together(olga, [ana]);
      await ana.use();
    });
    await openDetail(tester, MovieScreen(contentItem: movieItem()),
        dp: phoneDp);
    await wait(tester);
    expect(GroupScope.active, isNotNull);
    await tester.runAsync(() => ana.service.leave());
    await wait(tester);
    await openMore(tester);
    expect(find.text('Recomendar al grupo'), findsNothing);
  });

  groupTest('película corregida a mano y TMDb aún sin responder: viaja la '
      'identidad elegida, no la del proveedor', (tester) async {
    await world(tester, tv: false);
    services.manual['m1'] = 99;
    await openDetail(tester, MovieScreen(contentItem: movieItem()),
        dp: phoneDp);
    await wait(tester);
    await openMore(tester);
    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    final item = ana.service.list.single;
    expect(item.key, 'movie|99');
    // Lo que se sabe de TMDb es de OTRO título (7): ni su nombre ni su póster.
    expect(item.poster, isEmpty);
  });

  groupTest('un título desmesurado o con caracteres invisibles sale recortado '
      'y limpio', (tester) async {
    await world(tester, tv: false);
    await openDetail(tester, MovieScreen(contentItem: movieItem()),
        dp: phoneDp);
    await wait(tester);
    final context = tester.element(find.byType(MovieScreen));
    await tester.runAsync(() => GroupRecommend.toggle(
        context,
        ana.service,
        GroupPick(
            isShow: false,
            tmdb: 321,
            title: 'Fa\u200Bro\u202E ${'ñ' * 5000}',
            year: 2001)));
    await wait(tester);
    final title = ana.service.list.single.title;
    expect(title.characters.length, lessThanOrEqualTo(GroupPick.maxTitle + 1));
    expect(title, startsWith('Faro ñññ'));
  });

  groupTest('canario: del proveedor no viaja nada, solo la identidad común',
      (tester) async {
    await world(tester, tv: true);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await wait(tester);
    await openMore(tester);
    await tester.tap(find.text('Recomendar al grupo'), warnIfMissed: false);
    await wait(tester);
    late String plain;
    await tester.runAsync(() async {
      await w.settle();
      plain = await w.plainOf(ana);
    });
    expect(plain, contains('movie|7'));
    expect(plain, contains('El faro'));
    expect(plain, contains('/faro.jpg'));
    for (final leak in [
      'http', 'example.test', 'm1', 'ES|', '4K', 'mkv', 'c1', //
      'lista-de-Ana', 'proveedor-de-Ana', 'usuario-Ana', 'clave-Ana',
    ]) {
      expect(plain.contains(leak), isFalse, reason: 'se escapó «$leak»');
    }
  });
}
