// En el teléfono, Ajustes › Enviar a la TV tiene la fila «Manejar la TV»: se
// llega tocando y con teclado, y abre la pantalla del compañero.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiListRow;
import 'package:rensi_iptv/screens/companion/companion_screen.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/cast/cast_settings_section.dart';

import '../../integration/harness.dart';

const _row = ValueKey('cast_companion');

void main() {
  late int opened;

  setUp(() async {
    await setUpHarness(tv: false);
    await ResponsiveHelper.initTelevisionFlag();
    opened = 0;
    CastSettingsSection.openCompanionScreen = (_) async => opened++;
  });
  tearDown(() async {
    CastSettingsSection.openCompanionScreen = openCompanion;
    await tearDownHarness();
  });

  Future<void> mount(WidgetTester tester) => pumpScreen(
      tester,
      const Scaffold(
          body: SingleChildScrollView(child: CastSettingsSection())),
      size: const Size(360, 720));

  testWidgets('la fila está, con su explicación, y tocarla abre «Manejar la '
      'TV»', (tester) async {
    expect(ResponsiveHelper.isTelevisionDevice, isFalse);
    await mount(tester);
    expect(find.byKey(_row), findsOneWidget);
    expect(find.text('Manejar la TV'), findsOneWidget);
    expect(find.text('Escribe, busca y maneja la TV desde el móvil'),
        findsOneWidget);
    expect(tester.getSize(find.byKey(_row)).height, greaterThanOrEqualTo(48));
    await tester.tap(find.byKey(_row));
    await tester.pump();
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('con teclado: Tab llega a la fila e Intro la abre',
      (tester) async {
    await mount(tester);
    bool onRow() {
      final focused = FocusManager.instance.primaryFocus?.context;
      return focused?.findAncestorWidgetOfExactType<RensiListRow>()?.key ==
          _row;
    }

    for (var i = 0; i < 8 && !onRow(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(onRow(), isTrue, reason: 'se llega con Tab');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('en la TV esa fila no sale (allí está «Conectar el móvil»)',
      (tester) async {
    await tearDownHarness();
    await setUpHarness(tv: true);
    await ResponsiveHelper.initTelevisionFlag();
    await pumpScreen(tester,
        const Scaffold(body: SingleChildScrollView(child: CastSettingsSection())));
    expect(find.byKey(_row), findsNothing);
    expect(find.byKey(const ValueKey('cast_connect_phone')), findsOneWidget);
  });
}
