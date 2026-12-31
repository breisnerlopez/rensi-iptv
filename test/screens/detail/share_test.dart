import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';

import 'detail_harness.dart';

const _channel = MethodChannel('dev.fluttercommunity.plus/share');
const _more = ValueKey('f:ficha:mas');

void main() {
  tearDown(tearDownDetail);

  final series = ContentItem('s1', 'Los Faros', '', ContentType.series);
  for (final (what, kind, screen) in [
    ('película', 'movie', () => MovieScreen(contentItem: movieItem())),
    ('serie', 'tv', () => SeriesScreen(contentItem: series)),
  ]) {
    testWidgets('$what en el teléfono: Compartir manda la ficha, no el vídeo',
        (tester) async {
      final sent = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        sent.add('${(call.arguments as Map)['text']}');
        return 'ok';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      await setUpDetail(
          FakeServices(info: movieInfo, tmdbResult: movieTmdb), tv: false);
      await openDetail(tester, screen(), dp: phoneDp);
      await tester.tap(find.byKey(_more));
      await calm(tester);
      await tester.tap(find.text('Compartir'), warnIfMissed: false);
      await calm(tester);
      expect(sent, hasLength(1));
      expect(sent.single, contains('https://www.themoviedb.org/$kind/'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('$what en la TV: no aparece', (tester) async {
      await setUpDetail(
          FakeServices(info: movieInfo, tmdbResult: movieTmdb), tv: true);
      await openDetail(tester, screen());
      await tester.tap(find.byKey(_more), warnIfMissed: false);
      await calm(tester);
      expect(find.text('Más información'), findsWidgets);
      expect(find.text('Compartir'), findsNothing);
    });
  }
}
