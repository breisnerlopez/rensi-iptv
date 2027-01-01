import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/continue_watching_all_screen.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import '../helpers/android_hold.dart';
import '../integration/seed.dart';
import 'nav_harness.dart';

/// «Seguir viendo › Quitar del historial», solo con el mando: el aviso nace en
/// «Cancelar», la cruceta llega a «Eliminar», OK quita y ATRÁS no.

WatchHistory _movie(String id) => WatchHistory(
      playlistId: 'p1',
      contentType: ContentType.vod,
      streamId: id,
      title: 'Película $id',
      watchDuration: const Duration(minutes: 30),
      totalDuration: const Duration(minutes: 64),
      lastWatched: DateTime(2026),
    );

WatchHistory _episode(String id) => WatchHistory(
      playlistId: 'p1',
      contentType: ContentType.series,
      streamId: id,
      seriesId: 's$id',
      title: 'Episodio $id',
      watchDuration: const Duration(minutes: 10),
      totalDuration: const Duration(minutes: 45),
      lastWatched: DateTime(2026),
    );

CategoryViewModel _cat(int n) => CategoryViewModel(
      category: Category(
          categoryId: 'c$n',
          categoryName: 'Categoría $n',
          parentId: 0,
          playlistId: 'p1',
          type: CategoryType.vod),
      contentItems: [
        for (var i = 0; i < 8; i++)
          ContentItem('$n-$i', 'Peli $n $i', '', ContentType.vod),
      ],
    );

class _Home extends StatefulWidget {
  const _Home(this.watching, {this.categories = 0});
  final List<WatchHistory> watching;
  final int categories;
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  late List<WatchHistory> watching = widget.watching;
  void show(List<WatchHistory> rows) => setState(() => watching = rows);

  @override
  Widget build(BuildContext context) => HomeShell(
        playlist: fakePlaylist,
        sections: AppSection.values,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) => s != AppSection.home
            ? const SizedBox()
            : RedesignHome(
                movieCategories: [
                  for (var i = 0; i < widget.categories; i++) _cat(i),
                ],
                seriesCategories: const [],
                continueWatching: watching,
                onOpen: (_) {},
                onPlay: (_) {},
                onResume: (_) {},
                onRemove: (h) => setState(() => watching = [
                      for (final w in watching)
                        if (w.streamId != h.streamId) w,
                    ]),
                onSeeAll: (_) {},
                onSeeAllContinue: () {},
              ),
      );
}

/// OK mantenido en la tarjeta enfocada y, en el menú, hasta «Quitar del
/// historial» con la cruceta.
Future<void> _openConfirm(WidgetTester t, AppLocalizations loc) async {
  await holdAndroidKey(t, kOk, const Duration(milliseconds: 900));
  await t.pumpAndSettle();
  expect(focusedKey(), startsWith('f:menu:'), reason: 'el menú no se abrió');
  for (var i = 0; i < 6 && focusedLabel() != loc.remove_from_history; i++) {
    await key(t, kDown);
  }
  expect(focusedLabel(), loc.remove_from_history);
  // Como en el mando: OK baja, el aviso se abre, y OK sube ya dentro de él.
  await t.sendKeyDownEvent(kOk);
  await t.pump();
  await t.pump(const Duration(milliseconds: 120));
  await t.sendKeyUpEvent(kOk);
  await t.pumpAndSettle();
  expect(find.text(loc.remove_from_history_confirmation), findsOneWidget);
}

/// Recorre el aviso con la cruceta y devuelve los botones por los que pasa.
Future<void> _expectReachable(WidgetTester t, AppLocalizations loc,
    {required bool rtl}) async {
  expect(focusedKey(), 'f:dialogo:0', reason: 'nace en la opción segura');
  expect(focusedLabel(), loc.cancel);
  // «Eliminar» va después de «Cancelar»: a la derecha, o a la izquierda en
  // árabe. ABAJO y ARRIBA no sacan el foco del aviso.
  await key(t, kDown);
  await key(t, kUp);
  expect(focusedKey(), startsWith('f:dialogo:'));
  await key(t, rtl ? kRight : kLeft);
  expect(focusedKey(), 'f:dialogo:0', reason: 'no hay nada antes de Cancelar');
  await key(t, rtl ? kLeft : kRight);
  expect(focusedKey(), 'f:dialogo:1', reason: '«Eliminar» no se alcanza');
  expect(focusedLabel(), loc.remove);
  await key(t, rtl ? kLeft : kRight);
  expect(focusedKey(), 'f:dialogo:1', reason: 'el foco no se escapa');
  await key(t, rtl ? kRight : kLeft);
  expect(focusedKey(), 'f:dialogo:0');
}

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(tearDownHarness);

  for (final lang in ['es', 'ar', 'de', 'ru']) {
    final rtl = lang == 'ar';
    final loc = lookupAppLocalizations(Locale(lang));

    for (final (name, row) in [
      ('película', _movie('m1')),
      ('episodio', _episode('e1')),
    ]) {
      testWidgets('Inicio · $name · $lang: la cruceta llega a «Eliminar» y '
          'OK quita', (t) async {
        await pumpAt(t, _Home([row, _movie('m2')]), tv960,
            locale: Locale(lang));
        expect(focusedKey(), 'f:home:continue:${row.seriesId ?? row.streamId}');
        await _openConfirm(t, loc);
        await _expectReachable(t, loc, rtl: rtl);

        // ATRÁS cierra sin quitar nada y el foco vuelve a la tarjeta.
        await androidBack(t);
        await t.pumpAndSettle();
        expect(find.text(loc.remove_from_history_confirmation), findsNothing);
        expect(t.state<_HomeState>(find.byType(_Home)).watching, hasLength(2));
        expect(focusedKey(), 'f:home:continue:${row.seriesId ?? row.streamId}');

        // «Cancelar» con OK tampoco.
        await _openConfirm(t, loc);
        await key(t, kOk);
        await t.pumpAndSettle();
        expect(t.state<_HomeState>(find.byType(_Home)).watching, hasLength(2));

        // Y ahora sí: hasta «Eliminar» y OK.
        await _openConfirm(t, loc);
        await key(t, rtl ? kLeft : kRight);
        expect(focusedLabel(), loc.remove);
        await key(t, kOk);
        await t.pumpAndSettle();
        expect(
            t.state<_HomeState>(find.byType(_Home)).watching.map((w) => w.streamId),
            ['m2']);
        expect(focusedKey(), 'f:home:continue:m2');
      });
    }
  }

  testWidgets('Inicio · película con ficha (menú con «Desde el principio» e '
      '«Ir a la ficha»): también se alcanza', (t) async {
    late WatchHistory row;
    await t.runAsync(() async {
      final p = await seedXtreamHome(harnessDb);
      AppState.currentPlaylist = p;
      final id =
          (await harnessDb.select(harnessDb.vodStreams).get()).first.streamId;
      final m = _movie(id);
      row = WatchHistory(
        playlistId: p.id,
        contentType: m.contentType,
        streamId: id,
        title: m.title,
        watchDuration: m.watchDuration,
        totalDuration: m.totalDuration,
        lastWatched: m.lastWatched,
      );
    });
    final loc = lookupAppLocalizations(const Locale('es'));
    await pumpAt(t, _Home([row]), tv960);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await holdAndroidKey(t, kOk, const Duration(milliseconds: 900));
    for (var i = 0; i < 20 && focusedKey()?.startsWith('f:menu:') != true; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pumpAndSettle();
    expect(find.text(loc.nav_go_to_detail), findsOneWidget,
        reason: 'la variante con todos los botones del menú');
    for (var i = 0; i < 6 && focusedLabel() != loc.remove_from_history; i++) {
      await key(t, kDown);
    }
    await key(t, kOk);
    await t.pumpAndSettle();
    await _expectReachable(t, loc, rtl: false);
    await key(t, kRight);
    await key(t, kOk);
    await t.pumpAndSettle();
    expect(t.state<_HomeState>(find.byType(_Home)).watching, isEmpty);
  });

  testWidgets('el Inicio se rehace con el aviso abierto (el historial se '
      'recarga, llega una fila): el foco sigue en el aviso', (t) async {
    final loc = lookupAppLocalizations(const Locale('es'));
    await pumpAt(t, _Home([_movie('m1'), _movie('m2')], categories: 3), tv960);
    _HomeState home() => t.state<_HomeState>(find.byType(_Home));
    // El mando ya se ha usado: el foco es del usuario.
    await key(t, kRight);
    await key(t, kLeft);
    await _openConfirm(t, loc);
    expect(focusedKey(), 'f:dialogo:0');

    // La fila de «Seguir viendo» desaparece mientras se recarga…
    final rows = home().watching;
    home().show(const []);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(focusedKey(), 'f:dialogo:0',
        reason: 'el Inicio le quitó el foco al aviso');
    // …y vuelve.
    home().show(rows);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(focusedKey(), 'f:dialogo:0');
    await _expectReachable(t, loc, rtl: false);
    await key(t, kRight);
    await key(t, kOk);
    await t.pumpAndSettle();
    expect(home().watching.map((w) => w.streamId), ['m2']);
    expect(focusedKey(), startsWith('f:home:'),
        reason: 'al cerrar, el foco vuelve al Inicio');
  });

  group('lo que se abre encima conserva el foco aunque lo pidan debajo:', () {
    for (final kind in ['diálogo', 'menú', 'panel', 'elección', 'PIN', 'configuración']) {
      testWidgets(kind, (t) async {
        final below = FocusNode(debugLabel: 'debajo');
        addTearDown(below.dispose);
        late BuildContext root;
        await pumpAt(
            t,
            Scaffold(
              body: Builder(builder: (context) {
                root = context;
                return Center(
                  child: RensiButton(
                      key: const ValueKey('f:debajo'),
                      focusNode: below,
                      label: 'Debajo',
                      onPressed: () {}),
                );
              }),
            ),
            tv960);
        Object? result = 'sin cerrar';
        final Future<Object?> open = switch (kind) {
          'diálogo' => showRensiDialog<bool>(root, title: 'Título', actions: const [
              RensiDialogAction(label: 'Cancelar', value: false),
              RensiDialogAction(
                  label: 'Eliminar',
                  value: true,
                  style: RensiButtonStyle.destructive),
            ]),
          'menú' => showRensiMenu<bool>(root, items: const [
              RensiMenuItem(label: 'Uno', value: false),
              RensiMenuItem(label: 'Dos', value: true),
            ]),
          'panel' => showRensiPanel<bool>(root,
              title: 'Panel',
              builder: (c) => ListView(shrinkWrap: true, children: [
                    RensiListRow(
                        key: const ValueKey('f:panel:0'),
                        title: 'Uno',
                        autofocus: true,
                        onPressed: () {}),
                    RensiListRow(
                        key: const ValueKey('f:panel:1'),
                        title: 'Dos',
                        onPressed: () => Navigator.of(c).pop(true)),
                  ])),
          'PIN' => showNewParentalPinDialog(root).then((v) => v != null || true),
          'configuración' => askReceiveConfig(Navigator.of(root), 'Teléfono'),
          _ => showRensiChoice<bool>(root,
              title: 'Elige',
              options: const [(false, 'Uno'), (true, 'Dos')], current: false),
        };
        unawaited(open.then((v) => result = v));
        await t.pumpAndSettle();
        // Los botones de Material no llevan clave: vale el propio nodo.
        Object? where() => focusedKey() ?? FocusManager.instance.primaryFocus;
        final first = where();
        expect(first, isNot('f:debajo'));
        expect(first, isNotNull);
        expect(FocusManager.instance.primaryFocus, isNot(below));

        // La pantalla de debajo se rehace y enfoca lo suyo.
        below.requestFocus();
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(where(), first, reason: 'el foco se fue debajo');

        if (kind == 'PIN') {
          // Sigue en el teclado del PIN; ATRÁS lo cierra y el foco vuelve.
          await key(t, kRight);
          expect(focusedKey(), isNot('f:debajo'));
          await androidBack(t);
          await t.pumpAndSettle();
          expect(focusedKey(), 'f:debajo');
          return;
        }
        // La cruceta sigue moviéndose por lo de encima, y OK elige ahí.
        await key(t, kind == 'diálogo' || kind == 'configuración' ? kRight : kDown);
        expect(focusedKey(), isNot(first));
        expect(focusedKey(), isNot('f:debajo'));
        await key(t, kOk);
        await t.pumpAndSettle();
        expect(result, isTrue);
        expect(focusedKey(), 'f:debajo', reason: 'al cerrar vuelve abajo');
      });
    }
  });

  for (final withSettings in [false, true]) {
    for (final lang in ['es', 'ar']) {
      testWidgets('«Ver todo» · ${withSettings ? 'con' : 'sin'} Ajustes en el '
          'menú · $lang', (t) async {
        final loc = lookupAppLocalizations(Locale(lang));
        final removed = <String>[];
        await pumpAt(
            t,
            ContinueWatchingAllScreen(
              listenable: ValueNotifier(0),
              itemsBuilder: () => [_movie('m1'), _episode('e1'), _movie('m2')],
              onResume: (_) {},
              onRemove: (h) => removed.add(h.streamId),
              onSettings: withSettings ? () {} : null,
            ),
            tv960,
            locale: Locale(lang));
        expect(focusedKey(), 'f:continue_all:m1');
        await _openConfirm(t, loc);
        await _expectReachable(t, loc, rtl: lang == 'ar');
        await androidBack(t);
        await t.pumpAndSettle();
        expect(removed, isEmpty);
        expect(focusedKey(), 'f:continue_all:m1');
        await _openConfirm(t, loc);
        await key(t, lang == 'ar' ? kLeft : kRight);
        await key(t, kOk);
        await t.pumpAndSettle();
        expect(removed, ['m1']);
      });
    }
  }
}
