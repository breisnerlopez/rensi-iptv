// Pestaña Mando: cruceta, OK, Atrás y Menú, para lo que no tenga botón propio.
// Botones de verdad (no gestos), grandes y con nombre para el lector.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/companion_controller.dart';
import '../../l10n/localization_extension.dart';
import '../../services/commands/areas/companion_commands.dart';
import 'companion_parts.dart';
import 'companion_texts.dart';

class CompanionRemoteTab extends StatelessWidget {
  const CompanionRemoteTab(this.controller, {super.key});
  final CompanionController controller;

  Future<void> _press(BuildContext context, String key) async {
    HapticFeedback.selectionClick();
    final loc = context.loc;
    final r = await controller.key(key);
    if (r.ok || !context.mounted) return;
    companionSay(
        context, companionError(loc, r.error, forBack: key == NavCommands.back),
        error: true);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    Widget key(String k, String label, IconData? icon, {bool primary = false}) =>
        _Key(
          id: k,
          label: label,
          icon: icon,
          primary: primary,
          onPressed: () => _press(context, k),
        );
    return LayoutBuilder(builder: (context, box) {
      // Tres botones por fila, nunca por debajo de 56.
      final size = ((box.maxWidth - 2 * RensiSpace.s4 - 2 * RensiSpace.s3) / 3)
          .clamp(56.0, 88.0);
      return SingleChildScrollView(
        padding: const EdgeInsets.all(RensiSpace.s4),
        child: Column(
          children: [
            Text(loc.mtv_remote_help,
                textAlign: TextAlign.center,
                style: t.caption.copyWith(color: c.text2)),
            const SizedBox(height: RensiSpace.s4),
            // Una cruceta no se da la vuelta en los idiomas que se escriben de
            // derecha a izquierda: «izquierda» sigue a la izquierda.
            Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox(
                width: size * 3 + 2 * RensiSpace.s3,
                child: Column(
                  children: [
                    SizedBox.square(
                        dimension: size,
                        child: key(NavCommands.up, loc.mtv_key_up,
                            Icons.keyboard_arrow_up_rounded)),
                    const SizedBox(height: RensiSpace.s3),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        SizedBox.square(
                            dimension: size,
                            child: key(NavCommands.left, loc.mtv_key_left,
                                Icons.keyboard_arrow_left_rounded)),
                        SizedBox.square(
                            dimension: size,
                            child: key(NavCommands.ok, loc.mtv_key_ok, null,
                                primary: true)),
                        SizedBox.square(
                            dimension: size,
                            child: key(NavCommands.right, loc.mtv_key_right,
                                Icons.keyboard_arrow_right_rounded)),
                      ],
                    ),
                    const SizedBox(height: RensiSpace.s3),
                    SizedBox.square(
                        dimension: size,
                        child: key(NavCommands.down, loc.mtv_key_down,
                            Icons.keyboard_arrow_down_rounded)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: RensiSpace.s5),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: RensiSpace.s3,
              runSpacing: RensiSpace.s3,
              children: [
                _WideKey(
                  id: NavCommands.back,
                  label: loc.mtv_key_back,
                  icon: RensiIcons.back,
                  onPressed: () => _press(context, NavCommands.back),
                ),
                _WideKey(
                  id: NavCommands.menu,
                  label: loc.mtv_key_menu,
                  icon: RensiIcons.more,
                  onPressed: () => _press(context, NavCommands.menu),
                ),
              ],
            ),
          ],
        ),
      );
    });
  }
}

class _Key extends StatelessWidget {
  const _Key({
    required this.id,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.primary = false,
  });
  final String id;
  final String label;
  final IconData? icon;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        key: ValueKey('companion:key:$id'),
        color: primary ? c.accentInk : c.surface3,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Center(
            child: icon == null
                ? Padding(
                    padding: const EdgeInsets.all(RensiSpace.s2),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label,
                          maxLines: 1,
                          style: t.bodyStrong.copyWith(color: c.onAccent)),
                    ),
                  )
                : Icon(icon, size: 36, color: c.text),
          ),
        ),
      ),
    );
  }
}

class _WideKey extends StatelessWidget {
  const _WideKey({
    required this.id,
    required this.label,
    required this.icon,
    required this.onPressed,
  });
  final String id;
  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.tonalIcon(
        key: ValueKey('companion:key:$id'),
        style: FilledButton.styleFrom(
            minimumSize: const Size(120, kCompanionTap)),
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label),
      );
}
