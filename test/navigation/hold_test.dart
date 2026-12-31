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

  group('OK mantenido', () {
    const hold = Duration(milliseconds: 1200);

    testWidgets('no pulsa lo que haya en la pantalla que acaba de abrir',
        (t) async {
      var pressed = 0;
      await pumpAt(
          t,
          Builder(
            builder: (context) => RensiFocusable(
              key: const ValueKey('f:open'),
              autofocus: true,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    body: TextButton(
                      autofocus: true,
                      onPressed: () => pressed++,
                      child: const Text('Reproducir'),
                    ),
                  ),
                ),
              ),
              child: const Text('Abrir'),
            ),
          ),
          tv960);
      await t.pump();
      await holdAndroidKey(t, kOk, hold);
      await settle(t);
      expect(find.text('Reproducir'), findsOneWidget);
      expect(pressed, 0);
      await key(t, kOk);
      expect(pressed, 1, reason: 'una pulsación nueva sí cuenta');
    });

    testWidgets('OK con ABAJO apretado: ni otra fila aquí ni pasos allí',
        (t) async {
      await pumpAt(
          t,
          Builder(
            builder: (context) => RensiScreen(
              child: ListView(children: [
                for (var i = 0; i < 9; i++)
                  RensiFocusable(
                    key: ValueKey('f:row:$i'),
                    autofocus: i == 0,
                    // Como la ficha: tarda un poco en abrirse.
                    onPressed: () => Future<void>.delayed(
                        const Duration(milliseconds: 200),
                        () => context.mounted
                            ? Navigator.of(context).push(MaterialPageRoute<void>(
                                builder: (_) => RensiScreen(
                                      child: Column(children: [
                                        for (var j = 0; j < 9; j++)
                                          RensiFocusable(
                                            key: ValueKey('f:ficha:$j'),
                                            autofocus: j == 0,
                                            onPressed: () {},
                                            child: Text('$j'),
                                          ),
                                      ]),
                                    )))
                            : null),
                    child: SizedBox(height: 40, child: Text('$i')),
                  ),
              ]),
            ),
          ),
          tv960);
      await t.pump();
      Future<void> hold(int times) async {
        for (var i = 0; i < times; i++) {
          await t.sendKeyRepeatEvent(kDown);
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      await t.sendKeyDownEvent(kDown);
      await hold(2);
      final row = focusedKey();
      expect(row, isNot('f:row:0'));
      await t.sendKeyDownEvent(kOk);
      await t.sendKeyUpEvent(kOk);
      await hold(10);
      expect(focusedKey(), 'f:ficha:0');
      await t.sendKeyUpEvent(kDown);
      await key(t, kDown);
      expect(focusedKey(), 'f:ficha:1', reason: 'una pulsación nueva sí');
      await androidBack(t);
      await settle(t);
      expect(focusedKey(), row);

      // La pantalla se abre sola con la flecha ya apretada.
      await key(t, kOk);
      await t.sendKeyDownEvent(kUp);
      final up = focusedKey();
      await hold(0);
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.sendKeyRepeatEvent(kUp);
      }
      expect(focusedKey(), 'f:ficha:0');
      await t.sendKeyUpEvent(kUp);
      expect(up, isNotNull);
    });

    testWidgets('en un póster del Inicio y de Mi lista: «Más opciones»',
        (t) async {
      late Playlist p;
      await t.runAsync(() async => p = await seedXtreamHome(harnessDb));
      await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
      await settle(t);
      for (var i = 0;
          i < 9 && !'${focusedKey()}'.startsWith('f:home:vod:');
          i++) {
        await key(t, kDown);
      }
      final card = focusedKey();
      expect(card, startsWith('f:home:vod:'));
      await holdAndroidKey(t, kOk, hold);
      await settle(t);
      expect(find.text('Añadir a Mi lista'), findsOneWidget);
      expect(find.text('Marcar como visto'), findsOneWidget);
      expect(focusedKey(), 'f:menu:0');
      await shot(t, 'nav_title_menu.png');
      await key(t, kOk);
      await settle(t);
      expect(focusedKey(), card, reason: 'el foco vuelve al póster');
      expect(await t.runAsync(harnessDb.getAllFavorites), hasLength(1));
      await t.pump(const Duration(seconds: 6));

      shell(t).goTo(AppSection.myList);
      await settle(t);
      expect(focusedKey(), startsWith('f:list:'));
      expect(focusedKey(), isNot(contains('chip')),
          reason: 'se entra por el primer póster');
      await holdAndroidKey(t, kOk, hold);
      await settle(t);
      expect(find.text('Quitar de Mi lista'), findsOneWidget);
      await key(t, kOk);
      await settle(t);
      expect(await t.runAsync(harnessDb.getAllFavorites), isEmpty);
      await t.pump(const Duration(seconds: 6));
    });
  });
}
