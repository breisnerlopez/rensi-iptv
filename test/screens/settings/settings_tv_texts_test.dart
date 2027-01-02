import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/playback/timeshift/live_store.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';

import 'settings_harness.dart';

// Textos del ajuste «Retroceso en directo» en la TV (960×540 dp).

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() => tearDownHarness());

  testWidgets('las ayudas del retroceso y del búfer caben enteras, en los 10 idiomas',
      (tester) async {
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Reproducción');
    await downTo(tester, 'Retroceso en directo');

    final shown = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.byKey(const ValueKey('ajustes:ayuda')),
        matching: find.byType(RichText)));
    expect(shown.text.toPlainText(),
        lookupAppLocalizations(const Locale('es')).ret_setting_help);
    expect(shown.didExceedMaxLines, isFalse, reason: 'cortada en español');

    // En la TV la letra real es algo más ancha que la de las pruebas, y el
    // margen de la imagen (overscan) estrecha el panel: se exige holgura.
    final width = shown.constraints.maxWidth * 0.82;
    expect(shown.maxLines, 3, reason: 'la ayuda puede ocupar tres líneas');
    final cut = <String>[];
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      for (final (name, text) in [
        ('retroceso', l.ret_setting_help),
        ('búfer', l.buf_live_hint),
      ]) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: shown.text.style),
          maxLines: shown.maxLines,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: width);
        if (painter.didExceedMaxLines) cut.add('$name $locale');
        painter.dispose();
      }
    }
    expect(cut, isEmpty, reason: 'ayuda cortada');
  });

  testWidgets('«Dónde guardar…»: la línea dice dónde se guarda de verdad y '
      'por qué, cambia al elegir y cabe entera en los 10 idiomas',
      (tester) async {
    addTearDown(LiveStore.debugReset);
    LiveStore.status.value = const StoreStatus(
        kind: StoreKind.internal, why: StoreWhy.noUsb);
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Reproducción');
    await downTo(tester, 'Dónde guardar el retroceso');
    expectFocused();

    RenderParagraph help() => tester.renderObject<RenderParagraph>(
        find.descendant(
            of: find.byKey(const ValueKey('ajustes:ayuda')),
            matching: find.byType(RichText)));
    expect(help().text.toPlainText(),
        'Guardando en: memoria interna. No hay ningún USB conectado.');
    expect(find.text('Automático'), findsWidgets, reason: 'de fábrica');

    // El nombre del ajuste y el valor se leen con el lector de pantalla.
    final handle = tester.ensureSemantics();
    expect(
        find.bySemanticsLabel(
            RegExp('Dónde guardar el retroceso')),
        findsWidgets);
    handle.dispose();

    final shown = help();
    final width = shown.constraints.maxWidth * 0.82;
    const gb = 1024 * 1024 * 1024;
    final cut = <String>[];
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      final texts = [
        l.alm_help,
        for (final status in [
          // Un nombre de unidad largo, como los que pone Android.
          const StoreStatus(
              kind: StoreKind.usb,
              label: 'Unidad USB de SanDisk',
              freeBytes: 58 * gb,
              holes: false),
          for (final why in StoreWhy.values) ...[
            StoreStatus(kind: StoreKind.internal, why: why),
            StoreStatus(kind: StoreKind.memory, why: why),
          ],
          const StoreStatus(kind: StoreKind.internal, adopted: true),
          const StoreStatus(
              kind: StoreKind.internal, why: StoreWhy.usbSlow, probing: true),
          const StoreStatus(
              kind: StoreKind.memory, why: StoreWhy.usbSlow, probing: true),
          const StoreStatus(kind: StoreKind.internal, usbNext: true),
          const StoreStatus(kind: StoreKind.memory, usbNext: true),
          const StoreStatus(
              kind: StoreKind.internal, adopted: true, usbNext: true),
        ])
          storeStatusLabel(l, status),
      ];
      for (final text in texts) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: shown.text.style),
          maxLines: shown.maxLines,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: width);
        if (painter.didExceedMaxLines) cut.add('$locale «$text»');
        painter.dispose();
      }
    }
    expect(cut, isEmpty, reason: 'línea cortada');
  });

  testWidgets('«Dónde guardar…» con Ajustes abierto: «Comprobando la '
      'velocidad del USB…» pasa solo al texto final cuando se acaba de medir, '
      'sin reentrar y sin mover el foco', (tester) async {
    addTearDown(LiveStore.debugReset);
    LiveStore.status.value = const StoreStatus(
        kind: StoreKind.internal, why: StoreWhy.usbSlow, probing: true);
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Reproducción');
    await downTo(tester, 'Dónde guardar el retroceso');
    String help() => tester
        .renderObject<RenderParagraph>(find.descendant(
            of: find.byKey(const ValueKey('ajustes:ayuda')),
            matching: find.byType(RichText)))
        .text
        .toPlainText();
    expect(help(),
        'Guardando en: memoria interna. Comprobando la velocidad del USB…');
    final focus = FocusManager.instance.primaryFocus;

    // Veredicto: era una racha. Nadie toca el mando.
    LiveStore.status.value =
        const StoreStatus(kind: StoreKind.internal, usbNext: true);
    await tester.pump();
    expect(help(), isNot(contains('Comprobando')));
    expect(help(), contains('memoria interna'));
    expect(help(), contains('se usará en el siguiente canal'));
    expect(FocusManager.instance.primaryFocus, same(focus));
    expect(focusedLabel(), 'Dónde guardar el retroceso');
    expectFocused();

    // Y el otro final: lento de verdad.
    LiveStore.status.value = const StoreStatus(
        kind: StoreKind.internal, why: StoreWhy.usbSlow, probing: true);
    await tester.pump();
    expect(help(), contains('Comprobando'));
    LiveStore.status.value =
        const StoreStatus(kind: StoreKind.internal, why: StoreWhy.usbSlow);
    await tester.pump();
    expect(help(), contains('demasiado despacio'));
    expect(FocusManager.instance.primaryFocus, same(focus));
  });

  test('el tamaño usa el separador decimal del idioma', () {
    final options = liveShiftLevel.setting!.options;
    String label(String code) =>
        options[1].label(lookupAppLocalizations(Locale(code)));
    expect(label('es'), contains(RegExp(r'\d,\d GB')));
    expect(label('es'), isNot(contains('.')));
    expect(label('en'), contains(RegExp(r'\d\.\d GB')));
    expect(label('de'), contains(RegExp(r'\d,\d GB')));
  });

  testWidgets('Drive: «Añadir con enlace (vista previa)» sale entero en el '
      'panel estrecho de la TV', (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      final label = lookupAppLocalizations(locale).drv_link_action;
      await pumpTv(
        tester,
        Scaffold(
          body: Align(
            alignment: AlignmentDirectional.topStart,
            child: SizedBox(
              width: RensiPanelWidth.categories,
              child: RensiListRow(
                  title: label,
                  titleLines: 2,
                  icon: RensiIcons.add,
                  onPressed: () {}),
            ),
          ),
        ),
        locale: locale,
      );
      final p = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.text(label), matching: find.byType(RichText)));
      expect(p.didExceedMaxLines, isFalse, reason: '$locale');
      expect(tester.takeException(), isNull, reason: '$locale');
    }
  });
}
