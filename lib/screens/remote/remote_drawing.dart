import 'package:flutter/material.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

/// Dibujo del mando de referencia. Los botones de [seen] se encienden y [last]
/// se destaca. Decorativo: la misma información va siempre en texto al lado.
class RemoteDrawing extends StatelessWidget {
  const RemoteDrawing({super.key, this.seen = const {}, this.last});

  final Set<RemoteKey> seen;
  final RemoteKey? last;

  static const Size _size = Size(168, 500);

  // Centro de cada botón y su rótulo, tomados de la foto del mando.
  static const List<(RemoteKey, Offset, double, Object)> _buttons = [
    (RemoteKeys.power, Offset(34, 28), 30, Icons.power_settings_new),
    (RemoteKeys.input, Offset(134, 28), 30, Icons.input),
    (RemoteKeys.netflix, Offset(34, 72), 36, 'N'),
    (RemoteKeys.youtube, Offset(84, 72), 36, 'YT'),
    (RemoteKeys.primeVideo, Offset(134, 72), 36, 'PV'),
    (RemoteKeys.disneyPlus, Offset(34, 116), 36, 'D+'),
    (RemoteKeys.allApps, Offset(84, 116), 36, Icons.apps),
    (RemoteKeys.star, Offset(134, 116), 36, Icons.star),
    (RemoteKeys.profile, Offset(34, 172), 30, Icons.person),
    (RemoteKeys.assistant, Offset(84, 160), 36, Icons.mic),
    (RemoteKeys.settings, Offset(134, 172), 30, Icons.settings),
    (RemoteKeys.up, Offset(84, 212), 32, Icons.keyboard_arrow_up),
    (RemoteKeys.left, Offset(38, 252), 32, Icons.keyboard_arrow_left),
    (RemoteKeys.ok, Offset(84, 252), 48, 'OK'),
    (RemoteKeys.right, Offset(130, 252), 32, Icons.keyboard_arrow_right),
    (RemoteKeys.down, Offset(84, 292), 32, Icons.keyboard_arrow_down),
    (RemoteKeys.back, Offset(34, 336), 32, Icons.arrow_back),
    (RemoteKeys.home, Offset(84, 344), 36, Icons.home),
    (RemoteKeys.guide, Offset(134, 336), 32, Icons.live_tv),
    (RemoteKeys.volumeUp, Offset(34, 384), 30, Icons.add),
    (RemoteKeys.volumeDown, Offset(34, 422), 30, Icons.remove),
    (RemoteKeys.liveTv, Offset(84, 403), 36, 'Live TV'),
    (RemoteKeys.channelUp, Offset(134, 384), 30, Icons.expand_less),
    (RemoteKeys.channelDown, Offset(134, 422), 30, Icons.expand_more),
    (RemoteKeys.menu, Offset(34, 468), 34, 'MENU'),
    (RemoteKeys.keypad, Offset(84, 468), 34, '123'),
    (RemoteKeys.mute, Offset(134, 468), 34, Icons.volume_off),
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
              borderRadius: BorderRadius.circular(28),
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
        border: isLast ? Border.all(color: Colors.white, width: 3) : null,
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
