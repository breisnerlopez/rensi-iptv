import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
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

  /// El botón va sobre la placa crema: su texto pasa a tinta oscura.
  bool plate(WidgetTester tester, String label) =>
      tester
          .renderObject<RenderParagraph>(find.text(label))
          .text
          .style!
          .color ==
      RensiColors.dark().onFocus;

  testWidgets('«¿Salir de la app?»: la placa va con el foco, no con el color',
      (tester) async {
    await pumpTv(tester, const ConfirmExitScope(child: Scaffold(body: Text('x'))));
    await systemBack(tester);
    await shot(tester, 'dialogo_salir_tv.png');
    expect(focusedLabel(), 'Cancelar');
    expect(plate(tester, 'Cancelar'), isTrue);
    expect(plate(tester, 'Salir'), isFalse);
    await right(tester);
    expect(focusedLabel(), 'Salir');
    expect(plate(tester, 'Cancelar'), isFalse);
    expect(plate(tester, 'Salir'), isTrue);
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
}
