import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/widgets/video_decoder_dropdown.dart';

import '../design/design_harness.dart';

const _channel = MethodChannel('info.breisner.rensi.iptv/pip');

void main() {
  setUpAll(loadDesignFonts);
  setUp(VideoDecoderService.resetForTests);

  Future<void> pump(WidgetTester tester, Map<String, Object>? info,
      {Locale locale = const Locale('es'), Size size = const Size(960, 540)}) async {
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
            child: VideoDecoderDropdown(value: 'auto', onChanged: (_) {}),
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
