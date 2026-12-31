import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Un botón del mando y lo que hace.
@immutable
class RemoteButtonHelp {
  const RemoteButtonHelp(this.keyLabel, this.action, {this.icon});
  final String keyLabel, action;

  /// Dibujo de la tecla cuando lo tiene; si no, se escribe [keyLabel].
  final IconData? icon;
}

/// Los que bastan para usar toda la app: cruceta, OK y ATRÁS.
List<RemoteButtonHelp> essentialButtons(AppLocalizations loc) => [
  RemoteButtonHelp(
    loc.dia_key_arrows,
    loc.dia_do_arrows,
    icon: RensiIcons.viewGrid,
  ),
  RemoteButtonHelp('OK', loc.dia_do_ok),
  RemoteButtonHelp(loc.dia_key_ok_hold, loc.dia_do_ok_hold),
  RemoteButtonHelp(loc.dia_key_back, loc.dia_do_back, icon: RensiIcons.back),
];

/// Atajos de otros botones, con su valor por defecto. Todos hacen algo que
/// también se alcanza con [essentialButtons].
List<RemoteButtonHelp> shortcutButtons(AppLocalizations loc) => [
  RemoteButtonHelp('MENU', loc.dia_do_menu),
  RemoteButtonHelp(loc.dia_key_menu_hold, loc.dia_do_menu_hold),
  RemoteButtonHelp(loc.dia_key_back_hold, loc.dia_do_back_hold),
  RemoteButtonHelp('CH ▲ ▼', loc.dia_do_channel),
  RemoteButtonHelp(loc.dia_key_guide, loc.dia_do_guide),
  RemoteButtonHelp('LIVE TV', loc.dia_do_live),
  RemoteButtonHelp('★', loc.dia_do_star),
  RemoteButtonHelp('123', loc.dia_do_numbers),
];

/// Los mismos botones con una película o un episodio en marcha.
List<RemoteButtonHelp> playerButtons(AppLocalizations loc) => [
  RemoteButtonHelp('OK', loc.dia_play_ok),
  RemoteButtonHelp('◀ ▶', loc.dia_play_seek),
  RemoteButtonHelp('▲', loc.dia_play_up),
  RemoteButtonHelp('▼', loc.dia_play_down),
  RemoteButtonHelp('CH ▲ ▼', loc.dia_play_channel),
  RemoteButtonHelp(loc.dia_key_guide, loc.dia_play_guide),
  RemoteButtonHelp(loc.dia_key_back, loc.dia_play_back, icon: RensiIcons.back),
];

/// Tecla dibujada y su explicación.
class RemoteButtonLine extends StatelessWidget {
  const RemoteButtonLine(this.button, {super.key});
  final RemoteButtonHelp button;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Semantics(
      label: '${button.keyLabel}: ${button.action}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: RensiSpace.s1),
        child: Row(
          children: [
            Container(
              width: 116,
              constraints: const BoxConstraints(minHeight: 36),
              padding: const EdgeInsets.symmetric(
                horizontal: RensiSpace.s2,
                vertical: RensiSpace.s1,
              ),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: RensiRadius.controlAll,
                border: Border.all(color: c.hairline2),
              ),
              child: button.icon != null
                  ? Icon(button.icon, size: 20, color: c.text)
                  : Text(
                      button.keyLabel,
                      textAlign: TextAlign.center,
                      style: t.label.weight(700).copyWith(color: c.text),
                    ),
            ),
            const SizedBox(width: RensiSpace.s4),
            Expanded(
              child: Text(
                button.action,
                style: t.bodyLarge.copyWith(color: c.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
