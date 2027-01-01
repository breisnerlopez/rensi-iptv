// «Manejar la TV» montada como en el teléfono, contra una TV en memoria
// (test/controllers/companion_fake_hub.dart).
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_controller.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/screens/companion/companion_screen.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import '../../controllers/companion_fake_hub.dart';

export '../../controllers/companion_fake_hub.dart';

Finder k(String id) => find.byKey(ValueKey(id));

/// Un teléfono pequeño: 320×640 dp.
const phone = Size(320, 640);

class Rig {
  Rig({bool two = false}) {
    net = FakeNetwork([salon, if (two) dormitorio]);
  }
  final salon = FakeTvBox('Salón', 'tv-salon', pin: '111111');
  final dormitorio = FakeTvBox('Dormitorio', 'tv-dormitorio', pin: '222222');
  late final FakeNetwork net;
  late CompanionController c;

  /// Ya emparejado con [tv], como la segunda noche.
  Future<void> known(FakeTvBox tv, {bool remembered = true}) async {
    await net.trust.save(tv.id, tv.issue(), name: tv.name);
    if (remembered) net.memory.device = tv.asDevice;
  }

  /// Monta la pantalla y arranca. Las esperas las da quien prueba.
  Future<void> open(
    WidgetTester tester, {
    String locale = 'es',
    double textScale = 1,
    Size size = phone,
    bool start = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    c = net.controller(
      pollEvery: const Duration(seconds: 1),
      fastReply: const Duration(seconds: 2),
      typingGap: const Duration(milliseconds: 100),
    );
    await tester.pumpWidget(MaterialApp(
      locale: Locale(locale),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppThemes.themeFor(Brightness.dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      // Pantalla nueva en cada montaje: cada una se queda con su controlador.
      home: CompanionScreen(key: ObjectKey(c), controller: c),
    ));
    if (start) {
      // ignore: unawaited_futures
      c.start();
      await settle(tester);
    }
  }
}

/// Deja pasar lo pendiente sin esperar a animaciones sin fin (las ruedas de
/// «cargando» y el sondeo no terminan nunca).
Future<void> settle(WidgetTester tester, [int ms = 600]) async {
  for (var t = 0; t < ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

AppLocalizations locOf(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(CompanionScreen)))!;
