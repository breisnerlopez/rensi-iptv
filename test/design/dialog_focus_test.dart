import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/redesign/rensi_settings.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';

import '../screens/settings/settings_harness.dart';

/// A tres metros se tiene que ver QUÉ botón o fila va a pulsar OK, tenga el
/// color que tenga (visto en una TV real de 55").
void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  final focus = RensiColors.dark().focus;

  /// Color de la placa de un botón del sistema de diseño.
  Color plate(WidgetTester tester, String key) {
    final button = find.byKey(ValueKey(key));
    final boxes = find.descendant(of: button, matching: find.byType(DecoratedBox));
    return [
      for (final e in boxes.evaluate())
        if ((e.widget as DecoratedBox).decoration case BoxDecoration(:final color?))
          color,
    ].last;
  }

  testWidgets('«¿Salir de la app?»: la placa va con el foco, no con el color',
      (tester) async {
    await pumpTv(tester, const ConfirmExitScope(child: Scaffold(body: Text('x'))));
    await systemBack(tester);
    await shot(tester, 'dialogo_salir_tv.png');
    expect(focusedLabel(), 'Cancelar');
    expect(plate(tester, 'f:dialogo:0'), focus);
    expect(plate(tester, 'f:dialogo:1'), isNot(focus));
    await right(tester);
    expect(focusedLabel(), 'Salir');
    expect(plate(tester, 'f:dialogo:0'), isNot(focus));
    expect(plate(tester, 'f:dialogo:1'), focus);
  });

  testWidgets('diálogos de Material: el anillo sigue al foco', (tester) async {
    await pumpTv(
      tester,
      Builder(
        builder: (context) => Theme(
          data: AppThemes.applyTvOverrides(Theme.of(context)),
          child: AlertDialog(actions: [
            TextButton(
                autofocus: true, onPressed: () {}, child: const Text('Uno')),
            FilledButton(onPressed: () {}, child: const Text('Dos')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () {},
                child: const Text('Tres')),
            OutlinedButton(onPressed: () {}, child: const Text('Cuatro')),
          ]),
        ),
      ),
    );
    BorderSide side(String label) {
      final material = tester.widget<Material>(find
          .ancestor(of: find.text(label), matching: find.byType(Material))
          .first);
      return (material.shape! as OutlinedBorder).side;
    }

    const labels = ['Uno', 'Dos', 'Tres', 'Cuatro'];
    for (final now in labels) {
      expect(focusedLabel(), now);
      for (final l in labels) {
        final ring = side(l).color == focus && side(l).width >= 3;
        expect(ring, l == now, reason: '$l con el foco en $now');
      }
      if (now != labels.last) await right(tester);
    }
  });

  testWidgets('tarjetas antiguas de Ajustes: anillo en la fila enfocada',
      (tester) async {
    await pumpTv(
      tester,
      Scaffold(
        body: Column(children: [
          RensiSettingsCard(
            child: Column(children: [
              ListTile(
                  autofocus: true, title: const Text('Uno'), onTap: () {}),
              ListTile(title: const Text('Dos'), onTap: () {}),
            ]),
          ),
          RensiSettingsCard(
              child: ListTile(title: const Text('Tres'), onTap: () {})),
        ]),
      ),
    );
    Finder card(String text) => find.descendant(
        of: find.ancestor(
            of: find.text(text), matching: find.byType(RensiSettingsCard)),
        matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.foregroundPainter != null));
    dynamic ring() => paints
      ..something((method, args) =>
          method == #drawRRect && (args[1] as Paint).color.toARGB32() == focus.toARGB32());
    expect(card('Uno').first, ring());
    expect(card('Tres').first, isNot(ring() as Matcher));
    await down(tester);
    await down(tester);
    await shot(tester, 'ajustes_anillo_tv.png');
    expect(card('Uno').first, isNot(ring() as Matcher));
    expect(card('Tres').first, ring());
  });
}
