import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

/// Superficies de referencia en dp. La de TV es la real: 960×540 con dpr 2.
const Size tvSurface = Size(960, 540);
const Size phoneSurface = Size(390, 844);
const Size tabletSurface = Size(800, 1280);

Future<void> loadDesignFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (family, file) in [
    (RensiFonts.display, 'BricolageGrotesque.ttf'),
    (RensiFonts.ui, 'HankenGrotesk.ttf'),
    ('MaterialIcons', null),
  ]) {
    // Los iconos salen de la caché de Flutter; sin ella, se pintan cuadrados.
    final source = File(file != null
        ? 'assets/fonts/$file'
        : '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
            'material_fonts/MaterialIcons-Regular.otf');
    if (!source.existsSync()) continue;
    final bytes = source.readAsBytesSync();
    await (FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
  }
}

/// Monta [child] dentro de un [RensiScreen] (o tal cual si [raw]) en la
/// superficie pedida. La de TV navega con mando.
Future<void> pumpDesign(
  WidgetTester tester,
  Widget child, {
  Size surface = tvSurface,
  bool raw = false,
  ThemeData? theme,
  Locale locale = const Locale('es'),
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = surface * 2;
  addTearDown(tester.view.reset);
  final tv = surface == tvSurface;
  await tester.pumpWidget(MaterialApp(
    key: ValueKey(surface),
    debugShowCheckedModeBanner: false,
    theme: theme ?? AppThemes.darkTheme,
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, app) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        navigationMode:
            tv ? NavigationMode.directional : NavigationMode.traditional,
      ),
      child: app!,
    ),
    home: raw ? Material(child: child) : RensiScreen(child: child),
  ));
  await tester.pump();
  await tester.pump();
}

/// Pulsa y suelta una tecla del mando y deja asentarse la interfaz.
Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Rect focusedRect(WidgetTester tester) {
  final box = FocusManager.instance.primaryFocus!.context!.findRenderObject()!
      as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}
