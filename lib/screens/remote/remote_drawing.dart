import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/mando_parts.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';

/// Dibujo del mando de referencia. Los botones de [seen] se encienden y [last]
/// se destaca. Decorativo: la misma información va siempre en texto al lado.
class RemoteDrawing extends StatelessWidget {
  const RemoteDrawing({super.key, this.seen = const {}, this.last});

  final Set<RemoteKey> seen;
  final RemoteKey? last;

  static const Size _size = Size(168, 500);

  // Centro de cada botón y su rótulo, tomados de la foto del mando.
  static const List<(RemoteKey, Offset, double, Object)> _buttons = [
    (RemoteKeys.power, Offset(34, 28), 30, MandoIcons.power),
    (RemoteKeys.input, Offset(134, 28), 30, MandoIcons.input),
    (RemoteKeys.netflix, Offset(34, 72), 36, 'N'),
    (RemoteKeys.youtube, Offset(84, 72), 36, 'YT'),
    (RemoteKeys.primeVideo, Offset(134, 72), 36, 'PV'),
    (RemoteKeys.disneyPlus, Offset(34, 116), 36, 'D+'),
    (RemoteKeys.allApps, Offset(84, 116), 36, MandoIcons.apps),
    (RemoteKeys.star, Offset(134, 116), 36, RensiIcons.favoriteOn),
    (RemoteKeys.profile, Offset(34, 172), 30, RensiIcons.person),
    (RemoteKeys.assistant, Offset(84, 160), 36, RensiIcons.mic),
    (RemoteKeys.settings, Offset(134, 172), 30, RensiIcons.settingsOn),
    (RemoteKeys.up, Offset(84, 212), 32, MandoIcons.up),
    (RemoteKeys.left, Offset(38, 252), 32, MandoIcons.left),
    (RemoteKeys.ok, Offset(84, 252), 48, 'OK'),
    (RemoteKeys.right, Offset(130, 252), 32, MandoIcons.right),
    (RemoteKeys.down, Offset(84, 292), 32, MandoIcons.down),
    (RemoteKeys.back, Offset(34, 336), 32, RensiIcons.back),
    (RemoteKeys.home, Offset(84, 344), 36, RensiIcons.homeOn),
    (RemoteKeys.guide, Offset(134, 336), 32, RensiIcons.live),
    (RemoteKeys.volumeUp, Offset(34, 384), 30, RensiIcons.add),
    (RemoteKeys.volumeDown, Offset(34, 422), 30, MandoIcons.minus),
    (RemoteKeys.liveTv, Offset(84, 403), 36, 'Live TV'),
    (RemoteKeys.channelUp, Offset(134, 384), 30, RensiIcons.chevronUp),
    (RemoteKeys.channelDown, Offset(134, 422), 30, RensiIcons.chevronDown),
    (RemoteKeys.menu, Offset(34, 468), 34, 'MENU'),
    (RemoteKeys.keypad, Offset(84, 468), 34, '123'),
    (RemoteKeys.mute, Offset(134, 468), 34, RensiIcons.mute),
  ];

  /// Botones del mando de referencia.
  static final Set<RemoteKey> keys = {for (final b in _buttons) b.$1};

  @override
  Widget build(BuildContext context) {
    final r = rensi(context);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: FittedBox(
          child: Container(
            width: _size.width,
            height: _size.height,
            decoration: BoxDecoration(
              color: r.surface2,
              borderRadius: BorderRadius.circular(RensiRadius.sheetTop),
              border: Border.all(color: r.hairline2),
            ),
            child: Stack(
              children: [
                for (final (key, center, d, label) in _buttons)
                  Positioned(
                    left: center.dx - d / 2,
                    top: center.dy - d / 2,
                    width: d,
                    height: d,
                    child: _button(context, r, key, d, label),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _button(BuildContext context, RensiColors r, RemoteKey key, double d,
      Object label) {
    final isLast = key == last;
    final lit = isLast || seen.contains(key);
    final fg = lit ? r.onAccent : r.text2;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: lit ? r.accentInk : r.surface3,
        border: isLast ? Border.all(color: r.focus, width: 3) : null,
      ),
      child: Center(
        child: label is IconData
            ? Icon(label, size: d * 0.55, color: fg)
            : Padding(
                padding: const EdgeInsets.all(4),
                child: FittedBox(
                  child: Text(
                    '$label',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
      ),
    );
  }
}
