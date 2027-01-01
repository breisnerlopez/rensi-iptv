// Verificación tras integrar las marcas: una confirmación del diseño
// (`showRensiDialog`: borrar datos, quitar una lista, desconectar una cuenta,
// restaurar una copia) no se contesta con las teclas del móvil ni de la
// página, y ninguna ventana de esas pantallas está dada por «navegable».
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_tv_host.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';

import '../../design/design_harness.dart';
import '../../screens/companion/remote_popups_guard_test.dart' show decisions;
import '../../services/commands/areas/companion_fakes.dart';

const _phone = CommandContext(
    role: CommandRole.device, face: CommandFace.app, deviceName: 'Pixel');
const _web = CommandContext(role: CommandRole.web, face: CommandFace.web);

void main() {
  setUpAll(loadDesignFonts);
  tearDown(TvOnlyPrompts.reset);

  testWidgets('«¿Borrar?» abierto: `nav.key` (ok, derecha, atrás) contesta '
      'busy al móvil y a la página, y el diálogo sigue ahí sin contestar',
      (tester) async {
    final registry = AppCommands()..registerAll(FakeTv().commands);
    bool? answer;
    var answered = false;
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            autofocus: true,
            onPressed: () async {
              answer = await showRensiDialog<bool>(
                context,
                title: '¿Borrar todos los datos?',
                actions: const [
                  RensiDialogAction(label: 'Cancelar', value: false),
                  RensiDialogAction(
                      label: 'Borrar',
                      value: true,
                      style: RensiButtonStyle.destructive),
                ],
              );
              answered = true;
            },
            child: const Text('borrar'),
          ),
        ),
      ),
    );
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    // La comprobación de la app, con el navegador de la prueba.
    TvOnlyPrompts.checks.add(() => tvDialogOnTop(nav));
    await tester.tap(find.text('borrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('¿Borrar todos los datos?'), findsOneWidget);
    for (final who in [_phone, _web]) {
      for (final k in [NavCommands.ok, NavCommands.right, NavCommands.back]) {
        final r = (await registry.dispatch(who, NavCommands.key, {'key': k}))
            .toJson();
        expect(r, {'ok': false, 'e': 'busy'}, reason: '${who.role.name} $k');
      }
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('¿Borrar todos los datos?'), findsOneWidget);
    expect(answered, isFalse);
    expect(answer, isNull);
  });

  test('en listas, borrar datos, cuentas y copia ninguna ventana está dada '
      'por navegable desde fuera', () {
    final sensitive = decisions.entries.where((e) =>
        e.key.contains('/backup/') ||
        e.key.contains('playlist_screen') ||
        e.key.contains('playlist_card') ||
        e.key.contains('settings_actions') ||
        e.key.contains('trakt_settings_card') ||
        e.key.contains('drive_settings_card') ||
        e.key.contains('/trakt/'));
    expect(sensitive, isNotEmpty);
    for (final e in sensitive) {
      expect(e.value, isNot(contains('N')), reason: e.key);
    }
  });
}
