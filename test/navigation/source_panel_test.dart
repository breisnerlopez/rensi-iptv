import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

import '../integration/seed.dart';
import 'nav_harness.dart';

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  tearDown(tearDownHarness);

  Future<Playlist> seedTwo(WidgetTester tester) async {
    late Playlist p;
    await tester.runAsync(() async {
      p = await seedXtreamHome(harnessDb);
      await harnessDb.insertPlaylist(Playlist(
          id: 'otra',
          name: 'Otra lista',
          type: PlaylistType.m3u,
          url: 'http://otra.example/l.m3u',
          createdAt: DateTime(2025)));
    });
    return p;
  }

  testWidgets('TV: la fuente abre el panel; ATRÁS vuelve al raíl; elegir otra '
      'cambia de lista', (tester) async {
    await setUpHarness();
    final p = await seedTwo(tester);
    await pumpAt(tester,
        XtreamCodeHomeScreen(playlist: p, initialIndex: 4), tv960);
    expect(shell(tester).current, AppSection.myList);
    await key(tester, kLeft);
    await key(tester, kUp, times: 8);
    expect(focusedKey(), 'f:rail:source');
    await key(tester, kOk);
    await settle(tester);
    await shot(tester, 'nav_sources.png');
    expect(focusedKey(), 'f:source:${p.id}', reason: 'foco en la activa');
    await androidBack(tester);
    await settle(tester);
    expect(focusedKey(), 'f:rail:source');

    await key(tester, kOk);
    await settle(tester);
    for (var i = 0; i < 4 && focusedKey() != 'f:source:otra'; i++) {
      await key(tester, i < 2 ? kDown : kUp);
    }
    expect(focusedKey(), 'f:source:otra');
    await key(tester, kOk);
    await settle(tester);
    expect(find.byType(M3UHomeScreen), findsOneWidget);
    expect(find.byType(XtreamCodeHomeScreen), findsNothing);
    expect(AppState.currentPlaylist?.id, 'otra');
    expect(shell(tester).current, AppSection.myList,
        reason: 'se abre en la misma sección');
  });

  testWidgets('teléfono: hoja con «Añadir fuente»', (tester) async {
    await setUpHarness(tv: false);
    final p = await seedTwo(tester);
    await pumpAt(tester, XtreamCodeHomeScreen(playlist: p), phone390);
    await tester.tap(find.text('Test Xtream'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Otra lista'), findsOneWidget);
    await tester.tap(find.text('Añadir fuente'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistTypeScreen), findsOneWidget);
  });

  testWidgets('con las listas protegidas, el panel pide el PIN antes de cambiar',
      (tester) async {
    await setUpHarness();
    FlutterSecureStorage.setMockInitialValues({});
    final p = await seedTwo(tester);
    final parental = ParentalService.instance;
    addTearDown(parental.relock);
    await tester.runAsync(() async {
      await parentalScopePref.write([ParentalScope.sources.name]);
      await parental.setPin('1234');
    });
    parental.relock();
    await pumpAt(tester,
        XtreamCodeHomeScreen(playlist: p, initialIndex: 4), tv960);

    Future<void> choose(String id) async {
      await key(tester, kOk);
      await settle(tester);
      for (var i = 0; i < 8 && focusedKey() != id; i++) {
        await key(tester, i < 4 ? kDown : kUp);
      }
      expect(focusedKey(), id);
      await key(tester, kOk);
      await settle(tester);
    }

    await key(tester, kLeft);
    await key(tester, kUp, times: 8);
    for (final id in ['f:source:otra', 'f:source:add', 'f:source:manage']) {
      expect(focusedKey(), 'f:rail:source');
      await choose(id);
      expect(find.text('Introduce el PIN'), findsOneWidget, reason: id);
      await androidBack(tester);
      await settle(tester);
      expect(find.byType(XtreamCodeHomeScreen), findsOneWidget, reason: id);
      expect(AppState.currentPlaylist?.id, p.id, reason: id);
    }

    await choose('f:source:otra');
    for (final d in ['1', '2', '3', '4']) {
      await tester.tap(find.descendant(
          of: find.byType(TvPinPad), matching: find.text(d)));
      await tester.pump();
    }
    tester.widget<TvPinPad>(find.byType(TvPinPad)).onSubmit();
    for (var i = 0; i < 60 && find.byType(M3UHomeScreen).evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(M3UHomeScreen), findsOneWidget);
    expect(AppState.currentPlaylist?.id, 'otra');
  });
}
