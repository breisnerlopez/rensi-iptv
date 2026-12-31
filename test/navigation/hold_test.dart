import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';

import '../helpers/android_hold.dart';
import '../integration/seed.dart';
import 'nav_harness.dart';

/// Mantener la cruceta, con las teclas tal como llegan de Android.
void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  const time = Duration(seconds: 3);

  testWidgets('en cualquier lista: unos diez pasos por segundo', (t) async {
    await pumpAt(
        t,
        RensiScreen(
          child: ListView(children: [
            for (var i = 0; i < 80; i++)
              RensiFocusable(
                key: ValueKey('f:row:$i'),
                autofocus: i == 0,
                onPressed: () {},
                child: SizedBox(height: 44, child: Text('$i')),
              ),
          ]),
        ),
        tv960);
    await t.pump();
    final repeats = await holdAndroidKey(t, kDown, time);
    expect(repeats, greaterThan(40));
    final at = int.parse(focusedKey()!.split(':').last);
    expect(at, inInclusiveRange(20, 1 + 3000 ~/ 83));
  });

  testWidgets('Inicio, Películas y TV en vivo', (t) async {
    late Playlist p;
    await t.runAsync(() async {
      p = await seedXtreamHome(harnessDb);
      await harnessDb.insertCategories([
        Category(
            categoryId: 'grande',
            categoryName: 'Grande',
            parentId: 0,
            playlistId: p.id,
            type: CategoryType.live),
      ]);
      await harnessDb.insertLiveStreams([
        for (var i = 0; i < 400; i++)
          LiveStream(
              streamId: 'g$i',
              name: 'Canal $i',
              streamIcon: '',
              categoryId: 'grande',
              epgChannelId: '',
              playlistId: p.id),
      ]);
      await harnessDb.insertVodStreams([
        for (var i = 0; i < 700; i++)
          VodStream(
              streamId: 'v$i',
              name: 'Obra ${'$i'.padLeft(3, '0')}',
              streamIcon: '',
              categoryId: 'vod_1',
              rating: '7',
              rating5based: 3.5,
              containerExtension: 'mp4',
              playlistId: p.id,
              createdAt: DateTime(2026)),
      ]);
    });
    await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
    await settle(t);
    final first = focusedKey();
    await holdAndroidKey(t, kRight, time);
    await settle(t);
    // Tarjetas saltadas: más de una pantalla de un carril de 13.
    expect(focusedKey(), isNot(first));
    expect(t.getRect(find.byKey(ValueKey(focusedKey()!))).left,
        greaterThan(500));
    final row = focusedKey();
    await holdAndroidKey(t, kDown, time);
    await settle(t);
    expect(focusedKey(), 'f:home:customize',
        reason: 'llega al final del Inicio desde $row');

    shell(t).goTo(AppSection.movies);
    await settle(t);
    for (var i = 0; i < 6 && !'${focusedKey()}'.startsWith('f:catalogo:'); i++) {
      await key(t, kRight);
    }
    expect(focusedKey(), startsWith('f:catalogo:'));
    await holdAndroidKey(t, kDown, time);
    await settle(t);
    expect(int.parse(focusedKey()!.split(':').last), greaterThan(20 * 6));

    shell(t).goTo(AppSection.live);
    await settle(t);
    await holdAndroidKey(t, kDown, time);
    await settle(t);
    expect(int.parse(focusedKey()!.split(':').last), greaterThan(20));
  });
}
