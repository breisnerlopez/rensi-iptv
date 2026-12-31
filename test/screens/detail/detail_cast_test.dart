// «Enviar a la TV» en las fichas de teléfono y tableta: qué se envía y con qué
// cola.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';

import 'detail_harness.dart';

const _send = ValueKey('f:ficha:enviar-tv');

/// Ya conectado a una TV: anota lo que se le manda.
class _Cast extends CastSenderController {
  final sent = <({List<CastMedia> queue, int index})>[];
  @override
  bool get isCasting => true;
  @override
  Future<bool> castNext(CastMedia media,
      {List<CastMedia>? queue, int index = 0}) async {
    expect(queue![index].channelId, media.channelId);
    sent.add((queue: queue, index: index));
    return true;
  }
}

void main() {
  late _Cast cast;
  setUp(() => cast = _Cast());
  tearDown(() async {
    cast.dispose();
    await tearDownDetail();
  });

  Future<void> open(WidgetTester t, Widget screen, FakeServices s,
      {bool tv = false, Size? dp, double scale = 1}) async {
    await setUpDetail(s, tv: tv);
    await openDetail(
        t,
        ChangeNotifierProvider<CastSenderController>.value(
            value: cast, child: screen),
        dp: dp ?? (tv ? tvDp : phoneDp),
        textScale: scale);
  }

  FakeServices series() => FakeServices(
      fetched: seriesDetail({1: 3, 2: 4}), tmdbResult: movieTmdb);

  for (final dp in [phoneDp, tabletDp]) {
    testWidgets('película en $dp: un título, con su ficha', (t) async {
      await open(t, MovieScreen(contentItem: movieItem()),
          FakeServices(info: movieInfo, tmdbResult: movieTmdb),
          dp: dp, scale: 1.3);
      expect(t.takeException(), isNull);
      await t.tap(find.byKey(_send));
      await calm(t);
      final (:queue, :index) = cast.sent.single;
      expect(index, 0);
      final m = queue.single;
      expect((m.channelId, m.historyId, m.contentType, m.ext, m.playlistId),
          ('m1', 'm1', 'vod', 'mkv', 'lista'));
      expect(m.meta!.overview, isNotEmpty);
      expect(m.meta!.cast, isNotEmpty);
      expect(services.played, isEmpty, reason: 'aquí no se abre nada');
    });
  }

  testWidgets('serie: desde el episodio que toca, con todos en cola', (t) async {
    await open(t, SeriesScreen(contentItem: seriesItem()),
        series()..rows['s1e2'] = seen('s1e2', 20, 47), scale: 1.3);
    expect(t.takeException(), isNull);
    await t.tap(find.byKey(_send));
    await calm(t);
    final (:queue, :index) = cast.sent.single;
    expect(queue.map((m) => m.channelId),
        ['s1e1', 's1e2', 's1e3', 's2e1', 's2e2', 's2e3', 's2e4']);
    expect(index, 1);
    final m = queue[index];
    expect((m.contentType, m.season, m.episode), ('series', 1, 2));
    expect(m.seriesId, isNotEmpty);
    expect(m.seriesTitle, isNotEmpty);
  });

  testWidgets('episodio y temporada, desde sus menús', (t) async {
    await open(t, SeriesScreen(contentItem: seriesItem()),
        series()..rows['s1e1'] = seen('s1e1', 47, 47));
    final more = find.byKey(const ValueKey('f:ficha:temporada-mas'));
    await t.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await calm(t);
    await t.ensureVisible(more);
    await calm(t);
    await t.tap(more);
    await calm(t);
    await t.tap(find.byKey(const ValueKey('f:menu:enviar-temporada')));
    await calm(t);
    expect(cast.sent.single.index, 1, reason: 'el 1 ya está visto');

    final row = find.byKey(const ValueKey('f:ficha:episodio-mas:s1e3'));
    await t.ensureVisible(row);
    await calm(t);
    await t.tap(row);
    await calm(t);
    await t.tap(find.byKey(const ValueKey('f:menu:enviar-tv')));
    await calm(t);
    expect(cast.sent.last.index, 2);
  });

  testWidgets('en la TV no aparece', (t) async {
    await open(t, MovieScreen(contentItem: movieItem()),
        FakeServices(info: movieInfo), tv: true);
    expect(find.byKey(_send), findsNothing);
  });
}
