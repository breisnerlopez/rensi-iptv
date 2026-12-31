import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/xtream_sign_in_check.dart';
import 'package:rensi_iptv/utils/playlist_utils.dart';
import 'package:rensi_iptv/widgets/status_card_widget.dart';

import '../../integration/harness.dart';
import '../onboarding/support.dart';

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
    expect(find.byType(AlertDialog), findsNothing);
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
        expect(find.byType(AlertDialog), findsOneWidget);
      }
      await _close(tester);
    }
  });

  testWidgets('«Conectado» solo si el panel contesta', (tester) async {
    for (final (up, text) in [(false, 'Sin Conexión'), (true, 'Conectado')]) {
      XtreamSignInCheck.debugGet = (_) async => up
          ? http.Response('{"user_info":{"auth":1,"status":"Active"}}', 200)
          : throw const SocketException('caído');
      await pumpOn(
        tester,
        StatusCardWidget(
            key: ValueKey(up), serverInfo: null, playlist: _playlist),
        tv: true,
      );
      expect(find.text(text), findsOneWidget);
    }
  });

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
