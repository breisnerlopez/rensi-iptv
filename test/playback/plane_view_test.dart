import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart'
    show SubtitleViewConfiguration;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/playback/plane_view.dart';
import 'package:rensi_iptv/playback/video_surface_setting_tile.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _surface(WidgetTester tester, Size size, double dpr) {
  tester.view
    ..devicePixelRatio = dpr
    ..physicalSize = size * dpr;
  addTearDown(tester.view.reset);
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
        body: SingleChildScrollView(child: VideoSurfaceSettingTile()),
      ),
    );

void main() {
  group('PlaneBackdrop', () {
    tearDown(() => planeHoles.value = 0);

    Color colorOf(WidgetTester t) => t
        .widget<ColoredBox>(find
            .descendant(
                of: find.byType(PlaneBackdrop), matching: find.byType(ColoredBox))
            .first)
        .color;

    testWidgets('opaco salvo mientras alguien enseña el plano', (tester) async {
      var builds = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: PlaneBackdrop(child: Builder(builder: (_) {
          builds++;
          return const SizedBox.expand();
        })),
      ));
      expect(colorOf(tester).a, 1);
      planeHoles.value++;
      await tester.pump();
      expect(colorOf(tester).a, 0);
      planeHoles.value--;
      await tester.pump();
      expect(colorOf(tester).a, 1);
      expect(builds, 1, reason: 'la app no se reconstruye al abrir el hueco');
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
      await tester.pumpAndSettle();
      expect(find.text('Salida de vídeo'), findsOneWidget);
      expect(find.text('Automática'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(await UserPreferences.getVideoSurface(), 'plano');
      expect(tester.takeException(), isNull);
    });

    testWidgets('en teléfono no aparece', (tester) async {
      _surface(tester, const Size(390, 844), 3);
      await tester.pumpWidget(_settings(tv: false));
      await tester.pumpAndSettle();
      expect(find.text('Salida de vídeo'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  test('la clave viaja en la copia y de fábrica es auto', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await UserPreferences.getVideoSurface(), 'auto');
    expect(UserPreferences.backupKeys, contains('video_surface'));
  });
}
