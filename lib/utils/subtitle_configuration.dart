import 'dart:math' as math;

import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:flutter/cupertino.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// El estilo elegido. Lo usan igual la textura (`SubtitleView`) y el plano
/// (`PlaneSubtitles`): lo que se añada aquí vale para los dos.
Future<SubtitleViewConfiguration> getSubtitleConfiguration() async {
  final margin = await UserPreferences.getSubtitlePadding();
  final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
  final height =
      view == null ? 0.0 : view.physicalSize.shortestSide / view.devicePixelRatio;
  final rise = height * await subtitlePositionPref.read() / 100;
  return SubtitleViewConfiguration(
    style: TextStyle(
      height: await UserPreferences.getSubtitleHeight(),
      fontSize: await UserPreferences.getSubtitleFontSize(),
      letterSpacing: await UserPreferences.getSubtitleLetterSpacing(),
      wordSpacing: await UserPreferences.getSubtitleWordSpacing(),
      color: await UserPreferences.getSubtitleTextColor(),
      fontWeight: await UserPreferences.getSubtitleFontWeight(),
      backgroundColor: await UserPreferences.getSubtitleBackgroundColor(),
      shadows: subtitleOutline(await subtitleOutlinePref.read(),
          await UserPreferences.getSubtitleTextColor()),
    ),
    textAlign: await UserPreferences.getSubtitleTextAlign(),
    padding: EdgeInsets.all(margin) + EdgeInsets.only(bottom: rise),
  );
}

/// Borde de las letras hecho con sombras alrededor: un `Text` no admite relleno y
/// trazo a la vez. Negro, o blanco si la letra es oscura.
List<Shadow>? subtitleOutline(int level, Color text) {
  if (level <= 0) return null;
  final color = text.computeLuminance() < .2
      ? const Color(0xffffffff)
      : const Color(0xff000000);
  final width = level == 1 ? 1.0 : 2.0;
  final steps = level == 1 ? 8 : 12;
  return [
    for (var i = 0; i < steps; i++)
      Shadow(
        color: color,
        offset: Offset.fromDirection(2 * math.pi * i / steps, width),
      ),
  ];
}
