// «Manejar la TV» con la letra al doble, en un teléfono estrecho y en los diez
// idiomas: nada se desborda, todo lo que se pulsa tiene nombre y tamaño, y en
// árabe la pantalla se da la vuelta sin dársela a la cruceta.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_controller.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';

import 'companion_harness.dart';

const languages = ['ar', 'de', 'en', 'es', 'fr', 'hi', 'pt', 'ru', 'tr', 'zh'];

/// Nombres largos a propósito: son los que rompen las filas.
const longTv = 'Televisor del salón de la planta de arriba';

void main() {
  /// Recorre todos los estados con [rig] y devuelve los que dieron error de
  /// pintado (desbordes incluidos), con su nombre.
  Future<List<String>> walk(WidgetTester tester, String lang, double scale,
      {Size size = phone}) async {
    final failures = <String>[];
    void check(String state) {
      Object? e;
      while ((e = tester.takeException()) != null) {
        failures.add('$lang · $state: ${'$e'.split('\n').first}');
      }
    }

    Future<Rig> open({
      void Function(Rig)? before,
      bool known = true,
      bool two = false,
    }) async {
      final rig = Rig(two: two);
      if (known) await rig.known(rig.salon);
      before?.call(rig);
      await rig.open(tester, locale: lang, textScale: scale, size: size);
      return rig;
    }

    // Cierra la hoja de encima como el botón Atrás (tumbado, la hoja ocupa
    // toda la pantalla y no queda fondo que tocar).
    Future<void> closeSheet() async {
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle(tester);
    }

    // Buscando.
    var rig = Rig()..net.discoverTakes = const Duration(seconds: 1);
    await rig.open(tester, locale: lang, textScale: scale, size: size);
    check('buscando');
    await settle(tester, 1200);
    check('elegir TV');
    await tester.tap(k('companion:tv:0'));
    await settle(tester);
    check('código');
    await tester.enterText(k('companion:pin'), '000000');
    await settle(tester);
    check('código equivocado');

    // Problemas.
    rig = await open(known: false, before: (r) => r.net.tvs.clear());
    expect(rig.c.phase, CompanionPhase.problem, reason: 'sin TV');
    check('sin TV');
    rig = await open(known: false, before: (r) => r.net.wifi = false);
    expect(rig.c.phase, CompanionPhase.problem, reason: 'sin wifi');
    check('sin wifi');
    rig = await open(before: (r) => r.salon.asleep = true);
    expect(rig.c.phase, CompanionPhase.problem, reason: 'TV dormida');
    check('TV dormida');
    rig = await open(before: (r) => r.salon.noCommands = true);
    expect(rig.c.phase, CompanionPhase.problem, reason: 'TV antigua');
    check('TV antigua');
    rig = await open(before: (r) => r.salon.app.switchOn = false);
    expect(rig.c.phase, CompanionPhase.problem, reason: 'apagado en la TV');
    check('apagado en la TV');
    rig = await open(before: (r) => r.salon.allowed = {'send'});
    expect(rig.c.problem, CompanionProblem.denied);
    check('sin permiso');
    rig = await open(before: (r) => r.salon.tokens.clear());
    expect(rig.c.phase, CompanionPhase.pin, reason: 'TV olvidó el móvil');
    check('TV olvidó el móvil');

    // Escribir.
    rig = await open();
    expect(rig.c.phase, CompanionPhase.ready, reason: 'escribir');
    check('escribir');
    rig = await open(
        before: (r) => r.salon.app.field = FakeField(
            label: 'Clave del asistente de inteligencia artificial',
            secret: true));
    check('escribir clave');
    rig = await open(
        before: (r) => r.salon.app.field = FakeField(
            label: 'Dirección del servidor de la lista',
            kind: RemoteTextKind.url,
            echo: false));
    expect(k('companion:write:blind'), findsOneWidget);
    check('escribir a ciegas');

    // Buscar.
    rig = await open(before: (r) => r.salon.app.field = null);
    expect(rig.c.phase, CompanionPhase.ready, reason: 'portada');
    check('portada');
    await tester.tap(k('companion:tab:write'));
    await settle(tester, 200);
    check('nada que escribir');
    await tester.tap(k('companion:tab:search'));
    await settle(tester, 200);
    await tester.enterText(k('companion:search:field'), 'dune');
    await settle(tester, 800);
    check('resultados');
    // En un teléfono tumbado solo cabe el primero.
    await tester.tap(find.text('Dune').hitTestable().first);
    await settle(tester);
    expect(k('companion:entry:watch'), findsOneWidget);
    check('opciones de un título');
    await closeSheet();
    await tester.enterText(k('companion:search:field'), 'zzz');
    await settle(tester, 800);
    check('sin resultados');
    rig = await open(before: (r) {
      r.salon.app.field = null;
      r.salon.app.catalog.hasSource = false;
    });
    expect(rig.c.phase, CompanionPhase.ready, reason: 'sin lista');
    check('sin lista');

    // Mando y lo que se ve.
    rig = await open(before: (r) {
      r.salon.app.field = null;
      r.salon.app.player
        ..on = true
        ..nowRef = movieRef();
    });
    await settle(tester, 1200);
    await tester.tap(k('companion:tab:remote'));
    await settle(tester, 200);
    check('mando con barra');
    await tester.tap(k('companion:now:open'));
    await settle(tester);
    check('controles');
    await tester.ensureVisible(k('companion:option:audio'));
    await tester.tap(k('companion:option:audio'));
    await settle(tester);
    check('audio');
    await closeSheet();
    await tester.ensureVisible(k('companion:option:subtitles'));
    await tester.tap(k('companion:option:subtitles'));
    await settle(tester);
    check('subtítulos');
    await closeSheet();
    await tester.ensureVisible(k('companion:option:speed'));
    await tester.tap(k('companion:option:speed'));
    await settle(tester);
    check('velocidad');
    await closeSheet();
    await tester.ensureVisible(k('companion:option:stop'));
    await tester.tap(k('companion:option:stop'));
    await settle(tester);
    check('confirmar detener');
    expect(rig.c.phase, CompanionPhase.ready);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    check('cerrar');
    return failures;
  }

  for (final lang in languages) {
    testWidgets('$lang · 320 dp · letra ×2: nada se desborda', (tester) async {
      expect(await walk(tester, lang, 2), isEmpty);
    });
  }

  testWidgets('letra normal y teléfono apaisado bajo (640×320)',
      (tester) async {
    expect(await walk(tester, 'es', 1, size: const Size(640, 320)), isEmpty);
    expect(await walk(tester, 'de', 1.3, size: const Size(640, 320)), isEmpty);
  });

  group('lector de pantalla y dedos', () {
    late Rig rig;
    setUp(() => rig = Rig());

    Future<void> meets(WidgetTester tester, String state) async {
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline),
          reason: '$state: algo se pulsa con menos de 48 dp');
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline),
          reason: '$state: algo se pulsa y no dice qué es');
    }

    testWidgets('conectar: lista, código y problema', (tester) async {
      final handle = tester.ensureSemantics();
      await rig.open(tester);
      await meets(tester, 'elegir TV');
      await tester.tap(k('companion:tv:0'));
      await settle(tester);
      await meets(tester, 'código');
      handle.dispose();
    });

    testWidgets('sin TV', (tester) async {
      final handle = tester.ensureSemantics();
      rig.net.tvs.clear();
      await rig.open(tester);
      await meets(tester, 'sin TV');
      handle.dispose();
    });

    testWidgets('escribir, buscar, mando y controles', (tester) async {
      final handle = tester.ensureSemantics();
      await rig.known(rig.salon);
      rig.salon.app.player
        ..on = true
        ..nowRef = movieRef();
      await rig.open(tester);
      await settle(tester, 1200);
      await meets(tester, 'escribir');
      await tester.tap(k('companion:tab:search'));
      await settle(tester, 200);
      await meets(tester, 'portada');
      await tester.enterText(k('companion:search:field'), 'dune');
      await settle(tester, 800);
      await meets(tester, 'resultados');
      await tester.tap(k('companion:tab:remote'));
      await settle(tester, 200);
      await meets(tester, 'mando');
      await tester.tap(k('companion:now:open'));
      await settle(tester);
      await meets(tester, 'controles');
      handle.dispose();
    });

    testWidgets('las teclas del mando dicen qué son, no «botón»',
        (tester) async {
      final handle = tester.ensureSemantics();
      await rig.known(rig.salon);
      rig.salon.app.field = null;
      await rig.open(tester);
      await tester.tap(k('companion:tab:remote'));
      await settle(tester, 200);
      for (final name in [
        'Arriba', 'Abajo', 'Izquierda', 'Derecha', 'OK', 'Atrás', 'Menú' //
      ]) {
        expect(find.bySemanticsLabel(name), findsOneWidget, reason: name);
      }
      handle.dispose();
    });

    testWidgets('lo que cambia sin tocar se anuncia', (tester) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility, (message) async {
        final m = message as Map;
        if (m['type'] == 'announce') {
          said.add('${(m['data'] as Map)['message']}');
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility, null));
      final handle = tester.ensureSemantics();
      await rig.known(rig.salon);
      await rig.open(tester);
      expect(said, contains('Conectado a Salón'));
      // Un problema se pinta en una región viva: el lector lo dice solo.
      rig.salon.sleep();
      await settle(tester, 6000);
      expect(rig.c.phase, CompanionPhase.problem);
      final live = find.ancestor(
          of: find.text('La TV no responde'),
          matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.liveRegion == true));
      expect(live, findsWidgets);
      handle.dispose();
    });
  });

  group('derecha a izquierda', () {
    testWidgets('en árabe la pantalla se da la vuelta; el código no',
        (tester) async {
      final rig = Rig();
      await rig.open(tester, locale: 'ar');
      expect(Directionality.of(tester.element(find.byType(Scaffold).first)),
          TextDirection.rtl);
      await tester.tap(k('companion:tv:0'));
      await settle(tester);
      expect(Directionality.of(tester.element(k('companion:pin'))),
          TextDirection.ltr,
          reason: 'las cifras del código se leen de izquierda a derecha');
    });
  });

  group('los textos', () {
    Map<String, String> texts(String lang) {
      final raw = jsonDecode(
              File('lib/l10n/src/companion_app/$lang.arb').readAsStringSync())
          as Map<String, dynamic>;
      return {
        for (final e in raw.entries)
          if (!e.key.startsWith('@')) e.key: e.value as String,
      };
    }

    test('nada de jerga: ni servidor, puerto, IP, token, sesión, certificado '
        'ni emparejar', () {
      final banned = RegExp(
          r'\b(servidor|puerto|ip|token|sesi[oó]n|certificado|emparej\w*|'
          r'socket|http|https|ssl|tls|lan|mdns|server|port|session|'
          r'certificate|pairing|pair)\b',
          caseSensitive: false);
      for (final lang in ['es', 'en']) {
        for (final e in texts(lang).entries) {
          expect(banned.hasMatch(e.value), isFalse,
              reason: '$lang ${e.key}: «${e.value}»');
        }
      }
      // En el resto, lo que se escribe igual en todas partes.
      final latin = RegExp(r'\b(IP|token|SSL|TLS|HTTP|HTTPS|LAN|mDNS)\b');
      for (final lang in languages) {
        for (final e in texts(lang).entries) {
          expect(latin.hasMatch(e.value), isFalse,
              reason: '$lang ${e.key}: «${e.value}»');
        }
      }
    });

    test('siempre «la misma wifi», nunca «la red»', () {
      for (final e in texts('es').entries) {
        expect(RegExp(r'\b(la red|red local|tu red)\b').hasMatch(e.value),
            isFalse,
            reason: e.key);
        if (e.value.toLowerCase().contains('wifi') &&
            e.key != 'mtv_no_wifi_title') {
          expect(e.value, contains('misma wifi'), reason: e.key);
        }
      }
    });

    test('los diez idiomas están traducidos de verdad', () {
      final en = texts('en');
      // Lo que se escribe igual en varios idiomas y es correcto que coincida.
      const same = {
        'mtv_key_ok', 'mtv_pause', 'mtv_kind_movie', 'mtv_audio',
        'mtv_speed_normal', 'mtv_position', 'mtv_key_menu', 'mtv_episode_code',
        'mtv_live', 'mtv_shows',
      };
      for (final lang in languages.where((l) => l != 'en')) {
        final t = texts(lang);
        expect(t.keys.toSet(), en.keys.toSet(), reason: lang);
        final untranslated = [
          for (final k in en.keys)
            if (t[k] == en[k] && !same.contains(k)) k,
        ];
        expect(untranslated, isEmpty, reason: '$lang sin traducir');
      }
    });

    test('ningún texto acaba cortado ni con dobles espacios', () {
      for (final lang in languages) {
        for (final e in texts(lang).entries) {
          expect(e.value.trim(), e.value, reason: '$lang ${e.key}');
          expect(e.value.contains('  '), isFalse, reason: '$lang ${e.key}');
        }
      }
    });

    testWidgets('las formas del plural salen bien en ruso y árabe',
        (tester) async {
      final ru = await AppLocalizations.delegate.load(const Locale('ru'));
      expect(ru.mtv_results_count(1), '1 результат');
      expect(ru.mtv_results_count(3), '3 результата');
      expect(ru.mtv_results_count(5), '5 результатов');
      expect(ru.mtv_results_count(0), 'Ничего не найдено');
      final ar = await AppLocalizations.delegate.load(const Locale('ar'));
      expect(ar.mtv_results_count(2), 'نتيجتان');
      final es = await AppLocalizations.delegate.load(const Locale('es'));
      expect(es.mtv_results_count(1), '1 resultado');
    });
  });
}
