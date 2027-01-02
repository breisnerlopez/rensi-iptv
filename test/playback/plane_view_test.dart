import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart'
    show SubtitleViewConfiguration;
import 'package:rensi_iptv/design/design.dart' show RensiListRow;
import 'package:rensi_iptv/repositories/prefs/core_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/playback/plane_view.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/video_surface_setting_tile.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _surface(WidgetTester tester, Size size, double dpr) {
  tester.view
    ..devicePixelRatio = dpr
    ..physicalSize = size * dpr;
  addTearDown(tester.view.reset);
}

/// Con la letra de los tests el nombre no cabe y su marquesina no para nunca.
Future<void> _shortly(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Widget _settings({required bool tv}) => MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            navigationMode:
                tv ? NavigationMode.directional : NavigationMode.traditional),
        child: child!,
      ),
      home: const Scaffold(
        body: SingleChildScrollView(
            child: VideoSurfaceSettingTile(
                value: 'auto', onChanged: UserPreferences.setVideoSurface)),
      ),
    );

void main() {
  group('PlaneHole', () {
    // El alfa real de los píxeles, no el árbol: lo que importa es que la vista
    // de Flutter quede transparente aunque debajo haya una pantalla opaca.
    testWidgets('perfora el fondo opaco y respeta lo que va encima',
        (tester) async {
      _surface(tester, const Size(960, 540), 1);
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(children: [
              Positioned(
                  left: 0, top: 0, width: 800, height: 540, child: PlaneHole()),
              Positioned(
                left: 0,
                top: 440,
                width: 800,
                height: 100,
                child: ColoredBox(color: Color(0xFFB34F33)),
              ),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage();
        return image.toByteData();
      });
      int alpha(int x, int y) => bytes!.getUint8((y * 960 + x) * 4 + 3);
      expect(alpha(400, 200), 0, reason: 'el hueco');
      expect(alpha(900, 200), 255, reason: 'la pantalla fuera del hueco');
      expect(alpha(400, 500), 255, reason: 'los controles sobre el vídeo');
    });
  });

  group('PlaneSubtitles', () {
    testWidgets('pinta, une líneas y se vacía', (tester) async {
      _surface(tester, const Size(960, 540), 2);
      final lines = StreamController<List<String>>();
      addTearDown(lines.close);
      await tester.pumpWidget(MaterialApp(
        home: PlaneSubtitles(
          lines: lines.stream,
          configuration: const SubtitleViewConfiguration(),
        ),
      ));
      expect(find.byType(Text), findsNothing);
      lines.add(['Hola', '  ', 'mundo']);
      await tester.pump();
      await tester.pump();
      expect(find.text('Hola\nmundo'), findsOneWidget);
      expect(tester.getBottomLeft(find.byType(Text)).dy, lessThanOrEqualTo(540));
      lines.add(['']);
      await tester.pump();
      await tester.pump();
      expect(find.byType(Text), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('VideoSurfaceSettingTile', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('en TV: se elige con la cruceta y se guarda', (tester) async {
      _surface(tester, const Size(960, 540), 2);
      await tester.pumpWidget(_settings(tv: true));
      await _shortly(tester);
      await tester.pump(const Duration(seconds: 3)); // tope de deviceFacts
      expect(find.text('Salida de vídeo'), findsOneWidget);
      expect(find.text('Automático (Textura)'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _shortly(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _shortly(tester);
      expect(await UserPreferences.getVideoSurface(), 'plano');
      expect(tester.takeException(), isNull);
    });

    testWidgets('al elegir plano con la ventana opaca ofrece reiniciar',
        (tester) async {
      final restarts = <Object?>[];
      final m = tester.binding.defaultBinaryMessenger;
      const pip = MethodChannel('info.breisner.rensi.iptv/pip');
      m.setMockMethodCallHandler(pip, (c) async {
        if (c.method == 'restartApp') restarts.add(c.arguments);
        return null;
      });
      addTearDown(() => m.setMockMethodCallHandler(pip, null));
      var plane = false;
      m.setMockMethodCallHandler(
          MpvPlaneController.channel, (c) async => plane);
      addTearDown(
          () => m.setMockMethodCallHandler(MpvPlaneController.channel, null));
      _surface(tester, const Size(960, 540), 2);
      await tester.pumpWidget(_settings(tv: true));
      await _shortly(tester);
      await tester.pump(const Duration(seconds: 3)); // tope de deviceFacts
      Future<void> pick(String option) async {
        await tester.tap(find.byType(RensiListRow));
        await _shortly(tester);
        final label = option == 'plano' ? 'Plano' : 'Textura';
        await tester.tap(find.textContaining(label).last);
        await _shortly(tester);
      }

      await pick('textura');
      expect(find.byType(AlertDialog), findsNothing,
          reason: 'vale desde el siguiente vídeo');
      await pick('plano');
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _shortly(tester);
      expect(restarts, hasLength(1));

      plane = true; // la ventana ya nació transparente
      await pick('plano');
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  test('la clave viaja en la copia a cualquier aparato y de fábrica es auto', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await UserPreferences.getVideoSurface(), 'auto');
    final key = corePrefs.keys.firstWhere((k) => k.name == 'video_surface');
    // La valida el aparato que la recibe: `DeviceFit`.
    expect(key.scope, PrefScope.backup);
  });
}
