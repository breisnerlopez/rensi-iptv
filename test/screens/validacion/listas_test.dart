import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_actions.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_store.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/xtream_sign_in_check.dart';
import 'package:rensi_iptv/utils/playlist_utils.dart';
import 'package:rensi_iptv/widgets/playlist_card.dart';

import '../onboarding/support.dart' hide systemBack;
import '../settings/settings_harness.dart';

// Validación en emulador de la integración: alta con errores, «Actualizar» sin
// panel, «Conectado» sin preguntar y fechas en turco.

/// Una lista cuyo servidor no existe (puerto cerrado).
final _playlist = Playlist(
  id: 'x1',
  name: 'Casa',
  type: PlaylistType.xtream,
  url: 'http://127.0.0.1:9',
  username: 'usuario',
  password: 'secreto',
  createdAt: DateTime(2026),
);

Future<void> _store(WidgetTester tester, {required bool channels}) =>
    tester.runAsync(() async {
      if ((await PlaylistService.getPlaylists()).isEmpty) {
        await PlaylistService.savePlaylist(_playlist);
      }
      if (!channels) return;
      await harnessDb.insertLiveStreams([
        LiveStream(
          streamId: '1',
          name: 'Canal 1',
          streamIcon: '',
          categoryId: '1',
          epgChannelId: '',
          playlistId: 'x1',
        ),
      ]);
    });

/// «¿Salir de la app?», por su primer botón.
final _exitDialog = find.byKey(const ValueKey('f:dialogo:0'));

void _panel(bool up) => XtreamSignInCheck.debugGet = (_) async => up
    ? http.Response('{"user_info":{"auth":1,"status":"Active"}}', 200)
    : throw const SocketException('caído');

Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
    await real(tester, times: 1);
  }
  expect(finder, findsWidgets);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  for (var i = 0; i < 4; i++) {
    await real(tester, times: 2);
    await tester.pump(const Duration(seconds: 30));
  }
}

void main() {
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    HttpOverrides.global = null;
  });
  tearDown(() async {
    XtreamSignInCheck.debugGet = null;
    await tearDownHarness();
  });

  testWidgets('un campo con error y foco lleva el anillo Y el rojo',
      (tester) async {
    await pumpOn(tester, const NewXtreamCodePlaylistScreen(), tv: true);
    final theme = Theme.of(tester.element(find.byType(TextFormField).first));
    final fields = theme.inputDecorationTheme;
    final ring = fields.focusedBorder!.borderSide.color;
    final red = theme.colorScheme.error;
    expect(ring, isNot(red));
    expect(
      (Canvas canvas) => fields.focusedErrorBorder!
          .paint(canvas, const Rect.fromLTWH(0, 0, 300, 56)),
      paints
        ..rrect(color: red, strokeWidth: 5)
        ..rrect(color: ring, strokeWidth: 3),
    );
    // Y ningún formulario lo pisa con el suyo.
    for (final f in tester.widgetList<InputDecorator>(
        find.byType(InputDecorator))) {
      expect(f.decoration.focusedErrorBorder, fields.focusedErrorBorder);
    }
  });

  testWidgets('en pantalla: el anillo por fuera y el rojo por dentro',
      (tester) async {
    await pumpOn(tester, const NewXtreamCodePlaylistScreen(), tv: true);
    await down(tester, times: 4);
    await ok(tester); // Guardar vacío: el foco va a la dirección, con error
    await tester.pumpAndSettle();
    final theme = Theme.of(tester.element(find.byType(TextFormField).first));
    final ring =
        theme.inputDecorationTheme.focusedBorder!.borderSide.color.toARGB32();
    final red = theme.colorScheme.error.toARGB32();
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    late ByteData pixels;
    await tester.runAsync(() async {
      final image = await layer.toImage(const Rect.fromLTWH(0, 0, 1920, 1080));
      pixels = (await image.toByteData())!;
    });
    // De fuera adentro por el borde izquierdo, a media altura (2 px por dp).
    (int, int) scan(int field, int color) {
      final box = tester.getRect(find.byType(TextFormField).at(field));
      final y = ((box.top + 28) * 2).round();
      var n = 0, first = -1;
      for (var x = (box.left * 2).round() - 8; x < box.left * 2 + 20; x++) {
        final rgba = pixels.getUint32((y * 1920 + x) * 4);
        if ((rgba >> 8 | (rgba & 0xFF) << 24) != color) continue;
        if (first < 0) first = x;
        n++;
      }
      return (n, first);
    }

    final (ringPx, ringAt) = scan(1, ring);
    final (redPx, redAt) = scan(1, red);
    expect(ringPx, greaterThanOrEqualTo(5), reason: 'anillo de 3 dp');
    expect(redPx, greaterThanOrEqualTo(2), reason: 'y el rojo');
    expect(ringAt, lessThan(redAt), reason: 'el anillo, por fuera');
    // El otro campo con error, sin foco: solo rojo.
    expect(scan(2, ring).$1, 0);
    expect(scan(2, red).$1, greaterThan(0));
  });

  testWidgets('alta en la TV: un solo título, sin barra, nombre en español',
      (tester) async {
    await pumpOn(tester, const NewXtreamCodePlaylistScreen(), tv: true);
    expect(find.text('Lista Xtream Codes'), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('Lista 1'), findsOneWidget);
    expect(find.text('Dirección del servidor'), findsOneWidget);
    // Los cuatro campos caben sin desplazar.
    final last = tester.getRect(find.byType(TextFormField).last);
    expect(last.bottom, lessThan(540 - 27));
  });

  testWidgets('alta en el teléfono: el título, solo en la barra',
      (tester) async {
    await tearDownHarness();
    await setUpHarness(tv: false);
    await pumpOn(tester, const NewXtreamCodePlaylistScreen(), tv: false);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Lista Xtream Codes'), findsOneWidget);
  });

  testWidgets('actualizar sin panel: dice por qué y ATRÁS vuelve a donde se '
      'estaba', (tester) async {
    await _store(tester, channels: true);
    await pumpOn(
      tester,
      Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => XtreamCodeDataLoaderScreen(
                playlist: _playlist, refreshAll: true, overApp: true),
          )),
          child: const Text('Ajustes'),
        ),
      ),
      tv: true,
    );
    await ok(tester);
    await _until(tester, find.text('Volver al catálogo'));
    expect(find.textContaining('no responde'), findsOneWidget);
    expect(find.textContaining('información del usuario'), findsNothing);
    await systemBack(tester);
    expect(find.text('Ajustes'), findsOneWidget);
    expect(_exitDialog, findsNothing);
    await _close(tester);
  });

  testWidgets('sin nada debajo, ATRÁS abre el catálogo guardado; sin catálogo, '
      'pregunta', (tester) async {
    for (final stored in [false, true]) {
      await _store(tester, channels: stored);
      await pumpOn(
        tester,
        XtreamCodeDataLoaderScreen(
            key: ValueKey(stored), playlist: _playlist, refreshAll: true),
        tv: true,
      );
      await _until(tester, find.text('No se pudo descargar el contenido'));
      expect(find.text('Volver al catálogo'),
          stored ? findsOneWidget : findsNothing);
      await systemBack(tester);
      if (stored) {
        await _until(tester, find.byType(XtreamCodeHomeScreen));
      } else {
        expect(_exitDialog, findsOneWidget);
      }
      await _close(tester);
    }
  });

  testWidgets('«Conectado» solo si el panel contesta', (tester) async {
    await seedSource(tester);
    for (final (up, text) in [(false, 'Sin conexión'), (true, 'Conectado')]) {
      _panel(up);
      await pumpTv(tester, SettingsScreen(key: ValueKey(up)));
      expect(find.text(text), findsOneWidget);
      expect(find.textContaining('no responde'),
          up ? findsNothing : findsOneWidget);
    }
  });

  testWidgets('Ajustes › Listas: ATRÁS vuelve a Ajustes, sin preguntar',
      (tester) async {
    _panel(true);
    final source = await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await right(tester);
    await downTo(tester, 'Listas');
    await ok(tester);
    await letDataIn(tester);
    expect(find.byType(PlaylistScreen), findsOneWidget);
    expect(find.textContaining('1 ene 2026'), findsOneWidget);
    expect(find.textContaining('Bugün'), findsNothing);
    await systemBack(tester);
    expect(_exitDialog, findsNothing);
    expect(find.byType(PlaylistScreen), findsNothing);
    expect(focusedLabel(), 'Listas');

    // Elegir la que ya se ve también vuelve.
    await ok(tester);
    await letDataIn(tester);
    await tester.runAsync(() => tester.tap(find.text(source.name).last));
    await letDataIn(tester);
    expect(find.byType(PlaylistScreen), findsNothing);
    expect(focusedLabel(), 'Listas');

    // Borrada la activa, debajo no queda nada a lo que volver.
    await ok(tester);
    await letDataIn(tester);
    final controller = tester
        .element(find.byType(PlaylistCard).first)
        .read<PlaylistController>();
    await tester.runAsync(() => controller.deletePlaylist(source.id));
    await letDataIn(tester);
    await systemBack(tester);
    expect(_exitDialog, findsOneWidget);
  });

  testWidgets('Ajustes › Actualizar sin panel: ATRÁS vuelve a la misma fila',
      (tester) async {
    _panel(false);
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await right(tester);
    await downTo(tester, 'Actualizar contenido');
    await ok(tester);
    await _until(tester, find.text('Volver al catálogo'));
    await systemBack(tester);
    expect(_exitDialog, findsNothing);
    expect(focusedLabel(), 'Actualizar contenido');
    await _close(tester);
  });

  testWidgets('una cuenta rechazada no es «Sin conexión»', (tester) async {
    XtreamSignInCheck.debugGet =
        (_) async => http.Response('{"user_info":{"auth":0}}', 200);
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    expect(find.text('Necesita atención'), findsOneWidget);
    expect(find.text('Sin conexión'), findsNothing);
  });

  for (final cancel in [true, false]) {
    testWidgets(
        'actualizar una M3U que falla ${cancel ? 'tras ATRÁS' : 'dice por qué'}: '
        'la pantalla de debajo sigue', (tester) async {
      AppState.currentPlaylist = Playlist(
        id: 'm1',
        name: 'Casa M3U',
        type: PlaylistType.m3u,
        url: 'http://127.0.0.1:9/lista.m3u',
        createdAt: DateTime(2026),
      );
      final store = SettingsStore();
      addTearDown(store.dispose);
      late Future<void> refresh;
      await pumpOn(
        tester,
        Builder(
          builder: (context) => TextButton(
            autofocus: true,
            onPressed: () => refresh = refreshContents(context, store),
            child: const Text('Ajustes'),
          ),
        ),
        tv: true,
      );
      await tester.tap(find.text('Ajustes'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(Dialog), findsOneWidget);
      if (cancel) {
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(Dialog), findsNothing);
      }
      var done = false;
      unawaited(refresh.then((_) => done = true));
      for (var i = 0; i < 200 && !done; i++) {
        await real(tester, times: 1);
      }
      expect(done, isTrue);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Ajustes'), findsOneWidget);
      expect(find.textContaining('sigue disponible'),
          cancel ? findsNothing : findsOneWidget);
      await tester.pump(const Duration(seconds: 10)); // el aviso se va
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('la fecha de una lista, en el idioma de la app', (tester) async {
    await pumpOn(tester, const Text('x'), tv: true);
    final context = tester.element(find.text('x'));
    String at(DateTime d) => PlaylistUtils.formatDate(context, d,
        now: DateTime(2026, 12, 31, 0, 30));
    expect(at(DateTime(2026, 12, 31)), 'Hoy');
    expect(at(DateTime(2026, 12, 30, 23, 50)), 'Ayer');
    expect(at(DateTime(2026, 12, 1)), '1 dic 2026');
  });

  test('ni una frase en turco en el código', () {
    final turkish = RegExp(r"'[^'\n]*[ığşĞŞİ][^'\n]*'");
    final found = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.contains('l10n') &&
            !f.path.endsWith('adult_content.dart'))
          for (final line in f.readAsLinesSync())
            if (!line.trimLeft().startsWith('//') &&
                turkish.hasMatch(line) &&
                RegExp(r"'[^']*\p{L}{3,} \p{L}{3,}", unicode: true)
                    .hasMatch(line))
              '${f.path}: ${line.trim()}',
    ];
    expect(found, isEmpty);
  });
}
