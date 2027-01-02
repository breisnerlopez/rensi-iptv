// Montaje común de las pruebas de la segunda entrega de «Detalles con alma»
// («Tu año», sorpresas y el juego): la app con su tema, en el idioma, tamaño
// y letra que se pidan; con mando (TV) o al tacto.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

const Size tv = Size(960, 540);
const Size movil = Size(390, 844);
const Size movilApaisado = Size(844, 390);

const arriba = LogicalKeyboardKey.arrowUp;
const abajo = LogicalKeyboardKey.arrowDown;
const izquierda = LogicalKeyboardKey.arrowLeft;
const derecha = LogicalKeyboardKey.arrowRight;
const ok = LogicalKeyboardKey.select;

Future<void> montar(
  WidgetTester tester,
  Widget pantalla, {
  Size size = tv,
  Locale locale = const Locale('es'),
  double letra = 1,
  bool? mando,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final conMando = mando ?? size == tv;
  await tester.pumpWidget(MaterialApp(
    key: ValueKey('$size $locale $letra'),
    debugShowCheckedModeBanner: false,
    theme: AppThemes.darkTheme,
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, app) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        navigationMode: conMando
            ? NavigationMode.directional
            : NavigationMode.traditional,
        textScaler: TextScaler.linear(letra),
      ),
      child: app!,
    ),
    home: pantalla,
  ));
  await tester.pump();
  await tester.pump();
}

Future<void> pulsar(WidgetTester tester, LogicalKeyboardKey tecla,
    {int veces = 1}) async {
  for (var i = 0; i < veces; i++) {
    await tester.sendKeyEvent(tecla);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
}

AppLocalizations textos(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(Scaffold).first))!;

/// El foco está en algo concreto (no se ha perdido en un ámbito).
void expectConFoco() => expect(
    FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()),
    reason: 'el foco se perdió');

/// El elemento con foco está dentro de [donde].
bool focoEn(WidgetTester tester, Finder donde) {
  final foco = FocusManager.instance.primaryFocus?.context;
  if (foco == null) return false;
  final dentro = donde.evaluate().toList();
  var esta = false;
  foco.visitAncestorElements((e) {
    if (dentro.contains(e)) esta = true;
    return !esta;
  });
  return esta || dentro.contains(foco);
}

/// Los textos de [rotulos] que se pintan cortados (pasan de sus líneas).
List<String> cortados(WidgetTester tester, Iterable<String> rotulos) {
  final buscados = rotulos.toSet();
  return [
    for (final p in tester.allRenderObjects.whereType<RenderParagraph>())
      if (p.didExceedMaxLines && buscados.contains(p.text.toPlainText()))
        p.text.toPlainText(),
  ];
}
