import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/services/app_state.dart';

import 'nav_harness.dart';

/// Recorrer el Inicio con la cruceta. En la TV, cada fila que entraba montaba 13
/// tarjetas en un solo cuadro (35–50 ms). Aquí se cuentan los widgets
/// construidos por cuadro, que no dependen de la máquina.
void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(() async {
    debugOnRebuildDirtyWidget = null;
    await tearDownHarness();
  });

  Widget home() => HomeShell(
        playlist: fakePlaylist,
        sections: AppSection.values,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) => s != AppSection.home
            ? const SizedBox()
            : RedesignHome(
                movieCategories: [
                  for (var n = 0; n < 30; n++)
                    CategoryViewModel(
                      category: Category(
                          categoryId: 'c$n',
                          categoryName: 'Categoría $n',
                          parentId: 0,
                          playlistId: 'p1',
                          type: CategoryType.vod),
                      contentItems: [
                        for (var i = 0; i < 13; i++)
                          ContentItem('$n-$i', 'Peli $n $i', '', ContentType.vod),
                      ],
                    ),
                ],
                seriesCategories: const [],
                onOpen: (_) {},
                onPlay: (_) {},
                onResume: (_) {},
                onRemove: (_) {},
                onSeeAll: (_) {},
              ),
      );

  testWidgets('ABAJO mantenida: ningún cuadro monta una fila entera',
      (t) async {
    await pumpAt(t, home(), tv960);
    var built = 0, cards = 0, total = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      built++;
      if (e.widget is RensiPosterCard) cards++;
    };
    final widgets = <int>[], posters = <int>[];
    Future<void> frame() async {
      built = cards = 0;
      await t.pump(const Duration(milliseconds: 16));
      widgets.add(built);
      posters.add(cards);
      total += cards;
    }

    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await frame();
    for (var step = 0; step < 20; step++) {
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      for (var f = 0; f < 6; f++) {
        await frame();
      }
    }
    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    final row = int.parse(focusedKey()!.split(':').last.split('-').first);
    int most(List<int> v) => v.reduce((a, b) => a > b ? a : b);
    // ignore: avoid_print
    print('[medida] $row filas; por cuadro, máx.: ${most(widgets)} widgets, '
        '${most(posters)} carátulas; $total carátulas en total');
    expect(t.takeException(), isNull);
    expect(row, greaterThan(15));
    expect(most(posters), lessThanOrEqualTo(3));
    expect(total, lessThanOrEqualTo(row * 9 + 9));
  });

  testWidgets('con cuadros lentos se ven bloques de color, no huecos',
      (t) async {
    await pumpAt(t, home(), tv960);
    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    var blocks = 0;
    for (var i = 0; i < 30; i++) {
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      // 35 ms por cuadro: lo que tardaba la TV.
      for (var f = 0; f < 3; f++) {
        await t.pump(const Duration(milliseconds: 35));
        final waiting = find.byWidgetPredicate((w) =>
            w is DecoratedBox &&
            w.decoration ==
                BoxDecoration(
                    color: RensiColors.dark().surface2,
                    borderRadius: RensiRadius.imageAll) &&
            w.child == null);
        for (final e in waiting.evaluate()) {
          final r = t.getRect(find.byElementPredicate((x) => x == e));
          if (r.top < 540) blocks++;
          expect(r.size, const Size(110, 165));
        }
      }
    }
    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await t.pump(const Duration(milliseconds: 400));
    // ignore: avoid_print
    print('[medida] bloques a la vista, suma de 90 cuadros: $blocks');
    expect(t.takeException(), isNull);
  });

  testWidgets('DERECHA: mover el foco no rehace carátulas', (t) async {
    await pumpAt(t, home(), tv960);
    var cards = 0, built = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      built++;
      if (e.widget is RensiPosterCard) cards++;
    };
    for (var i = 0; i < 4; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 60));
    }
    // ignore: avoid_print
    print('[medida] mover el foco 4 veces: $built widgets, $cards carátulas');
    expect(focusedKey(), 'f:home:vod:0-4');
    expect(cards, lessThanOrEqualTo(4), reason: 'solo las que entran');
  });
}
