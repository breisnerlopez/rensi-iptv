import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/screens/groups/group_create_screen.dart';
import 'package:rensi_iptv/screens/groups/group_home_screen.dart';
import 'package:rensi_iptv/screens/groups/group_invite_screen.dart';
import 'package:rensi_iptv/screens/groups/group_join_screen.dart';
import 'package:rensi_iptv/screens/groups/group_links.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';

import 'group_screen_support.dart';

const _languages = ['es', 'en', 'de', 'fr', 'pt', 'ru', 'tr', 'hi', 'ar', 'zh'];

void main() {
  groupScreenSetUp();

  late GroupWorld world;
  late Person ana, beto, caro;

  setUp(() async {
    world = GroupWorld();
    ana = await world.person('Ana');
    beto = await world.person('Beto');
    caro = await world.person('Caro');
    await ana.device.use();
  });

  tearDown(() => world.close());

  group('textos', () {
    test('toda clave grupos_* existe, con texto, en los 10 idiomas', () {
      Map<String, dynamic> read(String lang) => jsonDecode(
              File('lib/l10n/src/grupos/$lang.arb').readAsStringSync())
          as Map<String, dynamic>;
      final keys = read('en').keys.where((k) => !k.startsWith('@')).toSet();
      expect(keys.length, greaterThan(100));
      expect(keys.every((k) => k.startsWith('grupos_')), isTrue);
      for (final lang in _languages) {
        final own = read(lang);
        expect(own.keys.where((k) => !k.startsWith('@')).toSet(), keys,
            reason: lang);
        for (final k in keys) {
          expect('${own[k]}'.trim(), isNotEmpty, reason: '$lang · $k');
        }
      }
    });

    test('los ocho idiomas traducidos no se han quedado en inglés', () {
      Map<String, dynamic> read(String lang) => jsonDecode(
              File('lib/l10n/src/grupos/$lang.arb').readAsStringSync())
          as Map<String, dynamic>;
      final en = read('en');
      for (final lang in _languages.where((l) => l != 'en')) {
        final own = read(lang);
        final same = [
          for (final k in en.keys)
            if (!k.startsWith('@') && own[k] == en[k]) k,
        ];
        // Solo lo que de verdad se escribe igual («{n}/{max}», «Code: …»).
        expect(same.length, lessThan(4), reason: '$lang: $same');
      }
    });

    test('nunca se nombra el servicio ni el cifrado, ni se promete de más',
        () {
      for (final lang in _languages) {
        final text =
            File('lib/l10n/src/grupos/$lang.arb').readAsStringSync();
        for (final banned in ['Firebase', 'Firestore', 'Google']) {
          expect(text.contains(banned), isFalse, reason: '$lang: $banned');
        }
      }
      final es = File('lib/l10n/src/grupos/es.arb').readAsStringSync();
      expect(es.contains('cifrad'), isFalse);
      expect(es.contains('ya no puede ver'), isFalse);
      expect(es.contains('no recibirá nada nuevo'), isTrue);
    });

    testWidgets('plurales y antigüedad en los 10 idiomas', (tester) async {
      for (final lang in _languages) {
        final l = await AppLocalizations.delegate.load(Locale(lang));
        for (final n in [1, 2, 3, 5, 11, 21, 100]) {
          expect(l.grupos_member_devices(n), contains(RegExp(r'\S')));
          expect(l.grupos_card_summary('Casa', n), contains('Casa'));
          expect(l.grupos_expires_hours(n), isNot(contains('{')));
          expect(l.grupos_delete_body(n), isNot(contains('{')));
          expect(groupAge(l, Duration(minutes: n)), isNot(contains('{')));
          expect(groupAge(l, Duration(hours: n)), isNot(contains('{')));
          expect(groupAge(l, Duration(days: n)), isNot(contains('{')));
        }
        expect(groupAge(l, Duration.zero), l.grupos_age_now);
      }
      final es = await AppLocalizations.delegate.load(const Locale('es'));
      expect(es.grupos_member_devices(1), '1 aparato');
      expect(es.grupos_member_devices(2), '2 aparatos');
      expect(groupAge(es, const Duration(hours: 2, minutes: 40)), 'hace 2 h');
      expect(groupExpiry(es, const Duration(hours: 47, minutes: 59)),
          'Caduca en 47 horas');
      expect(groupExpiry(es, const Duration(seconds: 20)),
          'Caduca en 1 minuto');
      final ru = await AppLocalizations.delegate.load(const Locale('ru'));
      expect(ru.grupos_member_devices(1), '1 устройство');
      expect(ru.grupos_member_devices(3), '3 устройства');
      expect(ru.grupos_member_devices(5), '5 устройств');
      final ar = await AppLocalizations.delegate.load(const Locale('ar'));
      expect(ar.grupos_member_devices(2), 'جهازان');
    });

    testWidgets('cada motivo de fallo tiene su frase, distinta, en cada tarea',
        (tester) async {
      late BuildContext context;
      await show(tester, Builder(builder: (c) {
        context = c;
        return const SizedBox();
      }), tvSurface);
      final seen = <String>{};
      for (final e in GroupError.values) {
        final text = groupErrorText(context, e);
        expect(text.trim(), isNotEmpty, reason: e.name);
        expect(text.endsWith('.'), isTrue, reason: e.name);
        seen.add(text);
      }
      // Solo «servicio caído» y «respuesta rara» comparten frase.
      expect(seen.length, GroupError.values.length - 1);
      expect(groupErrorText(context, GroupError.quota, task: GroupTask.signUp),
          'Hoy no se pueden crear ni unir grupos. Prueba mañana.');
      expect(
          groupErrorText(context, GroupError.quota,
              now: DateTime.utc(2027, 1, 10, 20).toLocal()),
          contains(groupTime(
              context, DateTime.utc(2027, 1, 11, 8).toLocal())));
      expect(groupErrorText(context, GroupError.expelled, task: GroupTask.join),
          isNot(groupErrorText(context, GroupError.expelled)));
    });
  });

  /// Cada pantalla en su peor caso de texto: grupo lleno de nombres largos.
  Future<void> fullGroup() async {
    await ana.device.use();
    await ana.service.create(
        name: 'Los del cine de los viernes ya', nick: 'Ana María Fernández X');
    final code = (await ana.service.invite()).code;
    for (final p in [beto, caro]) {
      await p.device.use();
      await p.service.join(code: code, nick: 'Maximiliano Westerberg');
    }
    await beto.service.setShare(false);
    await beto.device.use();
    world.clock.advance(const Duration(seconds: 2));
    await beto.service.sync();
    await ana.device.use();
    world.clock.advance(const Duration(seconds: 2));
    await ana.service.sync(full: true);
  }

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    final tv = surface == tvSurface;
    group('nada cortado a 1,3× · $name', () {
      for (final lang in _languages) {
        testWidgets(lang, (tester) async {
          final locale = Locale(lang);
          await fullGroup();
          Future<void> check(Widget screen, String what) async {
            await show(tester, screen, surface,
                locale: locale, textScale: 1.3);
            expect(tester.takeException(), isNull, reason: '$lang · $what');
            // Hay algo enfocado: nunca un foco muerto.
            expect(FocusManager.instance.primaryFocus?.context, isNotNull,
                reason: '$lang · $what');
          }

          ana.net.fail = GroupError.offline;
          world.clock.advance(const Duration(hours: 3));
          await check(
              GroupHomeScreen(service: ana.service, now: () => ana.device.now),
              'mi grupo sin red');
          ana.net.fail = GroupError.quota;
          await check(
              GroupHomeScreen(service: ana.service, now: () => ana.device.now),
              'mi grupo con el límite agotado');
          ana.net.fail = null;
          await check(
              GroupInviteScreen(
                service: ana.service,
                now: () => ana.device.now,
                links: const GroupInviteLinks('https://ejemplo.org/grupo/'),
              ),
              'invitar');
          // El diálogo más largo: borrar.
          await show(
              tester,
              GroupHomeScreen(service: ana.service, now: () => ana.device.now),
              surface,
              locale: locale,
              textScale: 1.3);
          await tapKey(tester, 'f:grupo:borrar');
          expect(tester.takeException(), isNull, reason: '$lang · borrar');
          expect(focused(), 'f:dialogo:0');

          final dora = await world.person('Dora');
          await dora.device.use();
          await check(
              GroupHomeScreen(
                  service: dora.service, now: () => dora.device.now),
              'sin grupo');
          await check(GroupCreateScreen(service: dora.service), 'crear');
          await check(
              GroupJoinScreen(service: dora.service, page: FakeJoinPage()),
              'unirse');
          dora.net.fail = GroupError.quota;
          await show(
              tester,
              GroupJoinScreen(service: dora.service, initialCode: 'K7QM2XRD'),
              surface,
              locale: locale,
              textScale: 1.3);
          await tapKey(tester, 'f:grupo-unirse:unirme');
          expect(tester.takeException(), isNull, reason: '$lang · unirse mal');
          expect(find.byKey(const ValueKey('f:grupo-unirse:error')),
              findsOneWidget);
          await finish(tester);
        });
      }
    });

    group('lector de pantalla · $name', () {
      testWidgets('ningún control sin nombre y todos con tamaño de sobra',
          (tester) async {
        final handle = tester.ensureSemantics();
        await fullGroup();
        for (final screen in [
          GroupHomeScreen(service: ana.service, now: () => ana.device.now),
          GroupInviteScreen(service: ana.service, now: () => ana.device.now),
        ]) {
          await show(tester, screen, surface);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          if (!tv) {
            await expectLater(
                tester, meetsGuideline(androidTapTargetGuideline));
          }
        }
        final dora = await world.person('Dora');
        await dora.device.use();
        for (final screen in [
          GroupHomeScreen(service: dora.service),
          GroupCreateScreen(service: dora.service),
          GroupJoinScreen(service: dora.service),
        ]) {
          await show(tester, screen, surface);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          if (!tv) {
            await expectLater(
                tester, meetsGuideline(androidTapTargetGuideline));
          }
        }
        handle.dispose();
        await finish(tester);
      });

      testWidgets('el título de cada pantalla es un encabezado y los avisos '
          'se leen solos', (tester) async {
        final handle = tester.ensureSemantics();
        await fullGroup();
        ana.net.fail = GroupError.offline;
        await show(tester,
            GroupHomeScreen(service: ana.service, now: () => ana.device.now),
            surface);
        expect(
            tester
                .getSemantics(find.text('Los del cine de los viernes ya'))
                .getSemanticsData()
                .flagsCollection
                .isHeader,
            isTrue);
        final notice = tester.getSemantics(
            find.byKey(const ValueKey('f:grupo:estado')));
        expect(notice.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
        handle.dispose();
        await finish(tester);
      });
    });
  }

  group('TV · código a tres metros', () {
    testWidgets('el código mide al menos 40 dp, también mientras se escribe',
        (tester) async {
      await ana.service.create(name: 'Casa', nick: 'Ana');
      await show(tester, GroupInviteScreen(service: ana.service), tvSurface);
      double glyph() => tester
          .widgetList<Text>(find.descendant(
              of: find.byType(GroupCodeView), matching: find.byType(Text)))
          .map((t) => t.style!.fontSize!)
          .reduce((a, b) => a < b ? a : b);
      expect(glyph(), greaterThanOrEqualTo(40));
      final box = tester.getSize(find.byType(GroupCodeView));
      expect(box.height, greaterThanOrEqualTo(40));
      await beto.device.use();
      await show(tester, GroupJoinScreen(service: beto.service), tvSurface);
      expect(glyph(), greaterThanOrEqualTo(40));
      await finish(tester);
    });

    testWidgets('las teclas miden 48 dp o más y el teclado cabe entero',
        (tester) async {
      await show(tester, GroupJoinScreen(service: beto.service), tvSurface,
          textScale: 1.3);
      for (final c in ['0', 'Z']) {
        final size =
            tester.getSize(find.byKey(ValueKey('f:grupo-teclado:$c')));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      final last =
          tester.getRect(find.byKey(const ValueKey('f:grupo-teclado:vaciar')));
      expect(last.bottom, lessThanOrEqualTo(tvSurface.height));
      expect(last.right, lessThanOrEqualTo(tvSurface.width));
      await finish(tester);
    });

    testWidgets('en árabe el teclado y el código siguen de izquierda a '
        'derecha; las filas de la pantalla se invierten', (tester) async {
      await show(tester, GroupJoinScreen(service: beto.service), tvSurface,
          locale: const Locale('ar'));
      final zero =
          tester.getCenter(find.byKey(const ValueKey('f:grupo-teclado:0')));
      final seven =
          tester.getCenter(find.byKey(const ValueKey('f:grupo-teclado:7')));
      expect(zero.dx, lessThan(seven.dx));
      await key(tester, right);
      expect(focused(), 'f:grupo-teclado:1');
      await fullGroup();
      await show(tester,
          GroupHomeScreen(service: ana.service, now: () => ana.device.now),
          tvSurface,
          locale: const Locale('ar'));
      final row = find.byKey(const ValueKey('f:grupo:apodo'));
      final title = find.descendant(
          of: row, matching: find.byType(RichText)).first;
      expect(tester.getCenter(title).dx,
          greaterThan(tester.getCenter(row).dx));
      expect(tester.takeException(), isNull);
      await finish(tester);
    });
  });
}
