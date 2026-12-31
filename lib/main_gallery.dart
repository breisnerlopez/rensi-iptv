// Punto de entrada SOLO para QA: la galería del sistema de diseño, sin base de
// datos ni red.
//   flutter build apk --debug -t lib/main_gallery.dart
//   flutter run -t lib/main_gallery.dart
// Sección inicial: --dart-define=GALLERY_SECTION=2
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/gallery/design_gallery_screen.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ResponsiveHelper.initTelevisionFlag();
  await RensiDisplay.instance.load();
  runApp(MaterialApp(
    title: 'Rensi · galería',
    debugShowCheckedModeBanner: false,
    theme: AppThemes.darkTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: const DesignGalleryScreen(
      initialSection: int.fromEnvironment('GALLERY_SECTION'),
    ),
  ));
}
