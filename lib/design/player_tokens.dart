// Tokens de las capas del reproductor de TV (PLAN-MAESTRO §3.2–§3.5).
//
// El reproductor pinta SIEMPRE sobre vídeo con la rampa oscura, sea cual sea el
// tema de la app, y en dp reales del lienzo de TV (960×540). Colores, medidas y
// letra salen del sistema de diseño; aquí solo se fija qué papel cumple cada
// uno en el reproductor y lo que el sistema no cubre (velos, pista, botones).
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';

abstract final class PlayerTokens {
  static final RensiColors _c = RensiColors.dark();
  static final RensiType _t = RensiType.tv;

  // Color
  static final Color text = _c.text;
  static final Color text2 = _c.text2;
  static final Color textDisabled = _c.textDisabled;
  static final Color overVideo = _c.overVideo;
  static final Color control = _c.controlOverVideo;
  static final Color controlDisabled = _c.controlOverVideo.withValues(alpha: 0.55);
  static final Color placeholder = _c.surface3;
  static final Color hairline = _c.hairline2;
  static final Color focus = _c.focus;
  static final Color onFocus = _c.onFocus;
  static final Color onFocus2 = _c.onFocus2;
  static final Color live = _c.liveInk;
  static final Color gold = _c.gold;
  static final Color scrimDialog = _c.scrimDialog;
  static const Color trackRest = Color(0x47FFFFFF);
  static const Color trackBuffer = Color(0x73FFFFFF);

  /// Pausa larga: casi negro, para no marcar el panel.
  static const Color dimmed = Color(0xF2000000);

  // Lo único que sale del tema: el acento que eligió el usuario.
  static Color accent(BuildContext context) => RensiColors.of(context).accent;

  /// El acento cuando es texto: siempre el claro, porque va sobre vídeo.
  static Color accentText(BuildContext context) =>
      RensiColors.of(context).accent2;
  static Color onFocusAccent(BuildContext context) =>
      RensiColors.of(context).onFocusAccent;

  // Medidas
  static final double safeX = RensiMetrics.tv.marginH;
  static final double safeY = RensiMetrics.tv.marginV;
  static const double radius = RensiRadius.control;
  static const double panelRadius = RensiRadius.container;
  static const double panelWidth = RensiPanelWidth.playerSelector;
  static const double listWidth = RensiPanelWidth.side;
  static const double buttonSize = 44;
  static const double playSize = 52;
  static const double chipWidth = 132;

  /// Lo más estrecha que puede quedar una ficha sin que su rótulo se apriete.
  static const double chipMinWidth = 112;
  static const double chipHeight = 52;

  static const Duration fade = RensiMotion.fade;

  // Tipografía. Las cifras que cambian van tabulares para que no bailen.
  static const List<FontFeature> _tabular = [FontFeature.tabularFigures()];
  static final TextStyle heading = _ink(_t.heading, text).copyWith(fontFeatures: _tabular);
  static final TextStyle body = _ink(_t.body, text);
  static final TextStyle bodyStrong = _ink(_t.bodyStrong, text);
  static final TextStyle label = _ink(_t.label, text).copyWith(fontFeatures: _tabular);
  static final TextStyle labelStrong = label.weight(700);
  static final TextStyle caption = _ink(_t.caption, text2);
  static final TextStyle badge = _ink(_t.badge, text);

  /// Cifras grandes: destino del salto, teclado numérico y número de canal.
  static final TextStyle seekTarget = heading.copyWith(fontSize: 20);
  static final TextStyle keypadValue = heading.copyWith(fontSize: 32, height: 1.25);
  static final TextStyle channelNumber = heading.copyWith(fontSize: 40, height: 1.1);

  /// Títulos: con la letra de marca si cubre el alfabeto del idioma.
  static TextStyle title(BuildContext context) =>
      _ink(RensiType.of(context).title, text);

  static TextStyle _ink(TextStyle s, Color c) => s.copyWith(color: c);

  /// Velo inferior: 80 % donde empieza el texto, 90 % bajo la línea de tiempo.
  static const LinearGradient bottomScrim = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00000000), Color(0xCC000000), Color(0xE6000000), Color(0xE6000000)],
    stops: [0, 0.38, 0.5, 1],
  );
  static const double bottomScrimHeight = 240;
  static const LinearGradient topScrim = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xD9000000), Color(0xCC000000), Color(0x00000000)],
    stops: [0, 0.62, 1],
  );
  static const double topScrimHeight = 136;
}

/// Iconos que solo usa el reproductor de TV.
abstract final class PlayerIcons {
  static const IconData radioOn = Icons.radio_button_checked_rounded;
  static const IconData radioOff = Icons.radio_button_off_rounded;
  static const IconData skipIntro = Icons.fast_forward_rounded;
  static const IconData channelList = Icons.list_rounded;

  // Teclas en las ayudas. Son iconos y no «◀ ▶» porque Android puede pintar
  // esos caracteres como emoji.
  static const IconData keyUp = Icons.keyboard_arrow_up_rounded;
  static const IconData keyDown = Icons.keyboard_arrow_down_rounded;
  static const IconData keyLeft = Icons.keyboard_arrow_left_rounded;
  static const IconData keyRight = Icons.keyboard_arrow_right_rounded;
  static const IconData keyBack = Icons.keyboard_return_rounded;

  static const IconData episodes = RensiIcons.series;
}
