import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/legal/rensi_licenses.dart';
import 'package:rensi_iptv/screens/about/about_screen.dart';
import 'package:rensi_iptv/screens/about/license_text_screen.dart';
import 'package:rensi_iptv/screens/about/licenses_screen.dart';

import '../../design/design_harness.dart';

const _down = LogicalKeyboardKey.arrowDown;
const _up = LogicalKeyboardKey.arrowUp;
const _ok = LogicalKeyboardKey.select;

final _long = LicensedPackage('FFmpeg', [
  LicenseEntryWithLineBreaks(
      const ['FFmpeg'], List.generate(120, (i) => 'Párrafo $i.').join('\n\n')),
  const LicenseEntryWithLineBreaks(['FFmpeg'], 'Segunda licencia.'),
]);

Finder _key(String k) => find.byKey(ValueKey('f:$k'));

bool _focused(WidgetTester tester, String key) => _key(key)
    .evaluate()
    .single
    .renderObject!
    .paintBounds
    .shift((tester.renderObject(_key(key)) as RenderBox)
        .localToGlobal(Offset.zero))
    .overlaps(focusedRect(tester).deflate(4));

void main() {
  setUpAll(loadDesignFonts);

  testWidgets('TV: foco inicial, recorrido, QR y vuelta', (tester) async {
    await pumpDesign(tester, const AboutScreen(version: '2.24.0 (72)'),
        raw: true);
    expect(find.text('Versión 2.24.0 (72)'), findsOneWidget);
    expect(find.textContaining('no incluye contenido'), findsOneWidget);
    expect(find.text(RensiNotices.tmdb), findsOneWidget);
    expect(find.text(RensiNotices.trakt), findsOneWidget);
    expect(find.bySemanticsLabel('TMDB'), findsOneWidget);
    expect(find.textContaining('Another IPTV Player'), findsOneWidget);
    expect(_focused(tester, 'acerca:licencias'), isTrue);

    for (final k in ['origen', 'codigo', 'privacidad']) {
      await press(tester, _down);
      expect(_focused(tester, 'acerca:$k'), isTrue, reason: k);
    }
    await press(tester, _ok);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(
      find.text('${RensiLinks.source}/blob/main/docs/PRIVACIDAD.md'),
      findsOneWidget,
    );
    await press(tester, _ok); // Cerrar
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsNothing);
    expect(_focused(tester, 'acerca:privacidad'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('los avisos y la política, en los diez idiomas y enteros en la TV',
      (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      await pumpDesign(tester, const AboutScreen(version: '2.24.0 (72)'),
          raw: true, locale: locale);
      for (final notice in [RensiNotices.tmdb, RensiNotices.trakt]) {
        final box = tester.getRect(find.text(notice));
        expect(box.bottom, lessThanOrEqualTo(540), reason: '$locale');
      }
      expect(_key('acerca:privacidad'), findsOneWidget);
      // El mando no llega a esta columna: si no cabe, no se puede leer.
      expect(
        tester
            .stateList<ScrollableState>(find.byType(Scrollable))
            .first
            .position
            .maxScrollExtent,
        0,
        reason: '$locale',
      );
      final url = RensiLinks.privacy(locale);
      expect(
        File(url.replaceFirst('${RensiLinks.source}/blob/main/', ''))
            .existsSync(),
        isTrue,
        reason: url,
      );
    }
  });

  for (final (name, size) in [
    ('TV', tvSurface),
    ('teléfono', const Size(360, 640)),
    ('tableta', tabletSurface),
  ]) {
    for (final lang in ['es', 'de', 'ru', 'ar']) {
      testWidgets('sin desbordes: $name $lang a 1,3', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpDesign(tester, const AboutScreen(version: '2.24.0 (72)'),
            surface: size, raw: true, locale: Locale(lang));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('TV: la lista de licencias se abre y el texto se lee entero',
      (tester) async {
    await pumpDesign(
      tester,
      LicensesScreen(load: () async => [
            _long,
            for (var i = 0; i < 200; i++)
              LicensedPackage('paquete_$i', _long.entries),
          ]),
      raw: true,
    );
    await tester.pump();
    expect(find.text('2 licencias'), findsWidgets);
    // Perezosa: no se montan las 200 filas.
    expect(find.byType(RensiListRow).evaluate().length, lessThan(40));
    for (var i = 0; i < 15; i++) {
      await press(tester, _down);
    }
    expect(_focused(tester, 'licencias:paquete_14'), isTrue);
    for (var i = 0; i < 15; i++) {
      await press(tester, _up);
    }
    await press(tester, _ok);
    await tester.pumpAndSettle();
    expect(find.byType(LicenseTextScreen), findsOneWidget);
    expect(find.text('Párrafo 0.'), findsOneWidget);
    for (var i = 0; i < 40; i++) {
      await press(tester, _down);
    }
    expect(find.text('Segunda licencia.'), findsOneWidget);
    for (var i = 0; i < 40; i++) {
      await press(tester, _up);
    }
    expect(find.text('Párrafo 0.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cargando y error con reintento', (tester) async {
    var ok = false;
    await pumpDesign(
      tester,
      LicensesScreen(load: () async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (!ok) throw StateError('sin datos');
        return [_long];
      }),
      raw: true,
    );
    expect(find.byType(RensiLoadingDots), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    expect(find.byType(RensiStateView), findsOneWidget);
    ok = true;
    await press(tester, _ok);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    expect(find.text('FFmpeg'), findsOneWidget);
  });

  testWidgets('teléfono: tocar una fila abre su texto', (tester) async {
    await pumpDesign(tester, LicensesScreen(load: () async => [_long]),
        surface: phoneSurface, raw: true);
    await tester.pump();
    await tester.tap(find.text('FFmpeg'));
    await tester.pumpAndSettle();
    expect(find.text('Párrafo 0.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
