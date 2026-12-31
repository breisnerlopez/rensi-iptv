import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiListRow;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/widgets/video_decoder_dropdown.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/design_harness.dart';

const _channel = MethodChannel('info.breisner.rensi.iptv/pip');

void main() {
  setUpAll(loadDesignFonts);
  setUp(VideoDecoderService.resetForTests);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(WidgetTester tester, Map<String, Object>? info,
      {String value = 'auto', Locale locale = const Locale('es'), Size size = const Size(960, 540), ValueChanged<String?>? onChanged}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel,
        (call) async => call.method == 'deviceInfo' ? info : null);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, app) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            navigationMode: size.width > 900
                ? NavigationMode.directional
                : NavigationMode.traditional),
        child: app!,
      ),
      // En TV, el ancho del panel de Ajustes.
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: size.width > 900 ? 560 : null,
            child: VideoDecoderDropdown(value: value, onChanged: onChanged ?? (_) {}),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  const mtkTv = {
    'isTelevision': true,
    'hardware': 'mt5896',
    'platform': 'merak',
  };

  testWidgets('TV MediaTek: Automático (hardware directo)', (tester) async {
    await pump(tester, mtkTv);
    expect(find.text('Automático (hardware directo)'), findsOneWidget);
  });

  testWidgets('MediaTek con la salida de fábrica: «Software» sin avisos',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final chosen = <String?>[];
    await pump(tester, mtkTv, onChanged: chosen.add);
    await tester.tap(find.byType(RensiListRow).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('no recomendado'), findsNothing);
    await tester.tap(find.text('Software').last);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(chosen, ['software']);
  });

  testWidgets('MediaTek con «Textura»: no ofrece lo que sale en negro',
      (tester) async {
    SharedPreferences.setMockInitialValues({'video_surface': 'textura'});
    await pump(tester, mtkTv, value: 'software');
    expect(find.text('Automático (hardware directo)'), findsOneWidget,
        reason: 'lo guardado no vale aquí');
    expect(find.textContaining('solo da imagen con el hardware directo'),
        findsOneWidget);
    await tester.tap(find.byType(RensiListRow).first);
    await tester.pumpAndSettle();
    expect(find.text('Software'), findsNothing);
    expect(find.textContaining('copia'), findsNothing);
  });

  testWidgets('TV que solo lo parece: «Software» pide confirmación',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'video_decoder_software_ok': true});
    final chosen = <String?>[];
    await pump(tester, const {
      'isTelevision': true,
      'hardware': 'otro',
      'decoders': ['c2.mtk.avc.decoder|video/avc|1'],
    }, onChanged: chosen.add);
    Future<void> pick() async {
      await tester.tap(find.byType(RensiListRow).first);
      await tester.pumpAndSettle();
      await tester
          .tap(find.text('Software (no recomendado en esta TV)').last);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    }

    await pick();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter); // el foco, en Cancelar
    await tester.pumpAndSettle();
    expect(chosen, isEmpty);
    await pick();
    await tester.tap(find.text('Usar de todos modos'));
    await tester.pumpAndSettle();
    expect(chosen, ['software']);
    expect(await UserPreferences.getSoftwareDecoderOk(), isFalse,
        reason: 'se vuelve a preguntar en el primer vídeo');
  });

  testWidgets('teléfono: Automático (hardware)', (tester) async {
    await pump(tester, {'isTelevision': false, 'hardware': 'qcom'});
    expect(find.text('Automático (hardware)'), findsOneWidget);
  });

  testWidgets('sin datos del equipo: Automático a secas', (tester) async {
    await pump(tester, null);
    expect(find.text('Automático'), findsOneWidget);
  });

  // "hardware directo" solo se resuelve en TV; en teléfono, la corta.
  testWidgets('la etiqueta cabe en todos los idiomas, TV y teléfono',
      (tester) async {
    for (final tv in const [true, false]) {
      final size = tv ? const Size(960, 540) : const Size(360, 640);
      for (final locale in AppLocalizations.supportedLocales) {
        VideoDecoderService.resetForTests();
        await tester.pumpWidget(const SizedBox());
        await pump(tester, {...mtkTv, 'isTelevision': tv},
            locale: locale, size: size);
        final loc = lookupAppLocalizations(locale);
        final p = tester.renderObject<RenderParagraph>(find.text(
            loc.dec_auto_resolved(tv
                ? loc.dec_mode_direct
                : loc.dec_mode_copy)));
        expect(p.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(p.constraints.maxWidth),
            reason: '$locale $size');
      }
    }
  });
}
