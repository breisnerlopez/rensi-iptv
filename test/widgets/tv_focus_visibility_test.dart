import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

import '../integration/harness.dart';

// El elemento enfocado —ya crecido un 6% y con su anillo— tiene que verse
// ENTERO: ni recortado por su carrusel ni pegado al borde de la tele.

const _overscanV = 27.0;
const _overscanH = 48.0;

CategoryViewModel _cat(int n) => CategoryViewModel(
      category: Category(
        categoryId: 'c$n',
        categoryName: 'Categoría $n',
        parentId: 0,
        playlistId: 'pl',
        type: CategoryType.vod,
      ),
      contentItems: List.generate(
        12,
        (i) => ContentItem('c${n}_$i', 'Peli $n $i', '', ContentType.vod),
      ),
    );

Future<void> _pumpHome(WidgetTester tester,
    {List<WatchHistory> watching = const []}) async {
  AppState.currentPlaylist = Playlist(
    id: 'pl',
    name: 'PL',
    type: PlaylistType.xtream,
    createdAt: DateTime(2026, 1, 1),
  );
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(1920, 1080);
  addTearDown(tester.view.reset);
  await pumpScreen(
    tester,
    RedesignHome(
      onResume: (_) {},
      onRemove: (_) {},
      continueWatching: watching,
      movieCategories: [for (var i = 0; i < 5; i++) _cat(i)],
      seriesCategories: const [],
      onOpen: (_) {},
      onPlay: (_) {},
    ),
    size: null,
  );
}

/// The focused FocusHighlight as painted (scale included).
Rect _focusedTile() {
  final ctx = FocusManager.instance.primaryFocus!.context!;
  RenderBox? box;
  ctx.visitAncestorElements((e) {
    if (e.widget is AnimatedContainer) {
      box = e.renderObject as RenderBox;
      return false;
    }
    return true;
  });
  return MatrixUtils.transformRect(
      box!.getTransformTo(null), Offset.zero & box!.size);
}

/// Bounds of the horizontal carousel holding the focus.
Rect _carousel() {
  final box = Scrollable.of(FocusManager.instance.primaryFocus!.context!)
      .context
      .findRenderObject() as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

void _expectWhole(WidgetTester tester, String where) {
  final tile = _focusedTile();
  final rail = _carousel();
  expect(tile.top, greaterThanOrEqualTo(rail.top), reason: '$where: $tile');
  expect(tile.bottom, lessThanOrEqualTo(rail.bottom), reason: '$where: $tile');
  expect(tile.bottom, lessThanOrEqualTo(540 - _overscanV), reason: where);
}

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('cada fila del inicio entra entera, con título y margen',
      (tester) async {
    await _pumpHome(tester);
    for (var row = 0; row < 5; row++) {
      await down(tester);
      expect(
          FocusManager.instance.primaryFocus!.context!
              .findAncestorWidgetOfExactType<RensiPoster>()!
              .item
              .name,
          startsWith('Peli $row '));
      _expectWhole(tester, 'fila $row');
      final title = tester.getRect(find.text('Categoría $row'));
      expect(title.top, greaterThanOrEqualTo(_overscanV),
          reason: 'título de la fila $row');
      expect(_focusedTile().left, greaterThanOrEqualTo(_overscanH - 10));
    }
    // Y al subir.
    for (var row = 3; row >= 0; row--) {
      await up(tester);
      _expectWhole(tester, 'subiendo, fila $row');
      expect(tester.getRect(find.text('Categoría $row')).top,
          greaterThanOrEqualTo(_overscanV));
    }
    await up(tester);
    expect(focusedInfo(), contains('Comenzar a ver'));
    expect(find.text('Rensi').hitTestable(), findsOneWidget,
        reason: 'volver al hero recupera la cabecera');
  });

  testWidgets('recorrer una fila hacia la derecha no recorta el póster',
      (tester) async {
    await _pumpHome(tester);
    await down(tester);
    for (var i = 0; i < 11; i++) {
      await right(tester);
      _expectWhole(tester, 'póster $i');
      final tile = _focusedTile();
      expect(tile.left, greaterThanOrEqualTo(0), reason: 'póster $i');
      expect(tile.right, lessThanOrEqualTo(960), reason: 'póster $i');
    }
  });

  testWidgets('Seguir viendo tampoco recorta la tarjeta enfocada',
      (tester) async {
    await _pumpHome(tester, watching: [
      for (var i = 0; i < 3; i++)
        WatchHistory(
          playlistId: 'pl',
          contentType: ContentType.vod,
          streamId: 's$i',
          title: 'Vista $i',
          lastWatched: DateTime(2026, 1, 1),
          watchDuration: const Duration(minutes: 10),
          totalDuration: const Duration(minutes: 90),
        ),
    ]);
    await down(tester);
    _expectWhole(tester, 'seguir viendo');
    expect(_focusedTile().left, greaterThanOrEqualTo(_overscanH - 10));
  });

  testWidgets('en vertical, un elemento cortado por la página se desplaza',
      (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    final node = FocusNode();
    addTearDown(node.dispose);
    // El carrusel lo muestra entero; es la página la que lo corta.
    await pumpScreen(
      tester,
      Scaffold(
        body: ListView(children: [
          const SizedBox(height: 440),
          SizedBox(
            height: 220,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              FocusHighlight(
                child: InkWell(
                  focusNode: node,
                  onTap: () {},
                  child: const SizedBox(width: 150, height: 200),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 600),
        ]),
      ),
      size: null,
    );
    node.requestFocus();
    await settle(tester);
    expect(_focusedTile().bottom, lessThanOrEqualTo(540));
  });
}
