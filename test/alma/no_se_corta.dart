// Ayudante común: un texto de «Detalles con alma» no se corta en ningún
// idioma. Pinta lo que devuelve [builder] en los 10 idiomas × 12/24 h × letra
// normal y grande (el árabe va de derecha a izquierda por su idioma) y afirma
// que ningún párrafo pasa de sus líneas ni se desborda.
//
// Mide con la tipografía de pruebas de Flutter (cada letra es un cuadrado del
// tamaño del texto) salvo que la prueba cargue las de la casa (`loadFonts`):
// es una medida pesimista, y por eso vale como garantía.
//
//   await expectNoSeCorta(tester, size: tv960,
//       builder: (context) => MiTarjeta(alma: Alma.of(context, now: ...)));
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Los tamaños de texto que ofrece la app en TV: el menor y el mayor.
final List<double> escalasDeTexto = [
  RensiDisplay.textScales.first,
  RensiDisplay.textScales.last,
];

/// Falla si en alguna combinación un texto se corta (pasa de `maxLines`) o
/// algo se desborda. Enciende los detalles mientras dura.
Future<void> expectNoSeCorta(
  WidgetTester tester, {
  required WidgetBuilder builder,
  Size size = const Size(960, 540),
  Iterable<Locale>? locales,
  Iterable<double>? escalas,
}) async {
  final antes = AlmaSwitches.now;
  AlmaSwitches.debugSet(
      const AlmaSwitches(detalles: true, sorpresas: true, juegos: true));
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final cortes = <String>[];
  var combinaciones = 0;
  try {
    for (final locale in locales ?? AppLocalizations.supportedLocales) {
      for (final h24 in [true, false]) {
        for (final escala in escalas ?? escalasDeTexto) {
          final caso = '${locale.languageCode} · ${h24 ? 24 : 12} h · ×$escala';
          combinaciones++;
          await tester.pumpWidget(MaterialApp(
            key: ValueKey(caso),
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                alwaysUse24HourFormat: h24,
                textScaler: TextScaler.linear(escala),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: KeyedSubtree(
                key: const ValueKey('no-se-corta'),
                child: Builder(builder: builder),
              ),
            ),
          ));
          await tester.pump();
          final error = tester.takeException();
          if (error != null) cortes.add('$caso: $error'.split('\n').first);
          final parrafos = tester.renderObjectList<RenderParagraph>(
              find.descendant(
                  of: find.byKey(const ValueKey('no-se-corta')),
                  matching: find.byType(RichText)));
          for (final p in parrafos) {
            if (p.didExceedMaxLines) {
              cortes.add('$caso: «${p.text.toPlainText()}» se corta');
            }
          }
          if (locale.languageCode == 'ar') {
            expect(
                Directionality.of(tester
                    .element(find.byKey(const ValueKey('no-se-corta')))),
                TextDirection.rtl);
          }
        }
      }
    }
  } finally {
    AlmaSwitches.debugSet(antes);
  }
  expect(combinaciones, greaterThan(0));
  expect(cortes, isEmpty, reason: cortes.join('\n'));
}
