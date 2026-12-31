import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/redesign/search_detail_sheet.dart';
import 'package:rensi_iptv/services/global_search_service.dart';

import 'detail_harness.dart';

class _Service implements GlobalSearchService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<TmdbDetailResult> getDetail(
    TmdbSearchResult item, {
    Locale? locale,
    bool withCredits = false,
  }) async => movieTmdb;

  @override
  Future<int?> seasonCountFor(LocalContentMatch match) async => 7;
}

const _tmdb = TmdbSearchResult(
  id: 7,
  mediaType: TmdbMediaType.movie,
  title: 'El faro',
  overview: longText,
  releaseDate: '2021-05-01',
  voteAverage: 7.4,
);

LocalContentMatch _match(String list, String id) => LocalContentMatch(
  playlist: Playlist(
    id: list,
    name: 'Lista $list',
    type: PlaylistType.xtream,
    createdAt: DateTime(2026),
  ),
  content: movieItem(id: id),
);

Future<List<String>> _open(
  WidgetTester tester,
  GlobalSearchResult result, {
  required bool tv,
}) async {
  final log = <String>[];
  await setUpDetail(FakeServices(), tv: tv);
  await openDetail(
    tester,
    Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            autofocus: true,
            onPressed: () => SearchDetailSheet.show(
              context,
              result: result,
              service: _Service(),
              onPlayLocal: (m) => log.add('play ${m.playlist.id}'),
              onToggleWishlist: () async {
                log.add('lista');
                return true;
              },
              onActorTap: (c) => log.add('actor ${c.name}'),
            ),
            child: const Text('ABRIR'),
          ),
        ),
      ),
    ),
    dp: tv ? tvDp : phoneDp,
  );
  await tester.tap(find.text('ABRIR'));
  await calm(tester);
  return log;
}

void main() {
  tearDown(tearDownDetail);

  testWidgets('TV: foco en la primera copia, la segunda y el reparto', (
    tester,
  ) async {
    final log = await _open(
      tester,
      GlobalSearchResult(
        tmdb: _tmdb,
        localMatches: [_match('A', 'm1'), _match('B', 'm2')],
        isWishlisted: false,
      ),
      tv: true,
    );
    await shot(tester, 'fichas/hoja_tv.png');
    expect(focusedLabel(), 'Lista A');
    expectFocusVisible();
    await key(tester, abajo);
    expect(focusedLabel(), 'Lista B');
    await key(tester, abajo);
    expect(movieTmdb.cast.map((c) => c.name), contains(focusedLabel()));
    expectFocusVisible();
    await key(tester, arriba);
    await key(tester, okKey);
    expect(log, ['play B']);
    expect(find.byType(SearchDetailSheet), findsNothing);
  });

  testWidgets('TV: sin copias, guardar conserva el foco; ATRÁS cierra', (
    tester,
  ) async {
    final log = await _open(
      tester,
      const GlobalSearchResult(
        tmdb: _tmdb,
        localMatches: [],
        isWishlisted: false,
      ),
      tv: true,
    );
    await key(tester, okKey);
    expect(log, ['lista']);
    expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
    await key(tester, okKey);
    expect(log, ['lista', 'lista']);
    await atras(tester);
    expect(find.byType(SearchDetailSheet), findsNothing);
  });

  testWidgets('teléfono: sin desbordes y se reproduce al tocar', (
    tester,
  ) async {
    final log = await _open(
      tester,
      GlobalSearchResult(
        tmdb: _tmdb,
        localMatches: [_match('A', 'm1')],
        isWishlisted: false,
      ),
      tv: false,
    );
    await shot(tester, 'fichas/hoja_telefono.png');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Lista A'));
    await calm(tester);
    expect(log, ['play A']);
  });
}
