import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

/// Lo que mpv pinta en una textura sale azul o negro en las TV MediaTek medidas, y mpv no se entera: la posición avanza y no hay error. Lo único que
/// lo sabe es quien mira, así que la primera vez se le pregunta y, si nadie
/// contesta, se vuelve a «Automático».
class SoftwareTrial {
  SoftwareTrial({
    required this.playing,
    required this.ask,
    required this.revert,
  });

  /// Cuánto vídeo se deja ver antes de preguntar.
  static const seconds = 8;

  /// La posición avanza y no hay nada que lo impida ahora mismo.
  final Duration? Function() playing;
  final Future<bool> Function() ask;
  final Future<void> Function() revert;

  Timer? _timer;
  Duration? _last;
  int _seen = 0;

  /// ¿Hace falta con [preference] en este aparato? En una TV MediaTek reconocida
  /// no: ahí va por el plano. Sí en las que solo lo parecen ([softwareMayBeBlack]).
  static Future<bool> isNeeded(String preference) async =>
      preference == 'software' &&
      softwareMayBeBlack(await VideoDecoderService.deviceFacts()) &&
      !await UserPreferences.getSoftwareDecoderOk();

  void start() => _timer ??=
      Timer.periodic(const Duration(seconds: 1), (_) => _tick());

  void _tick() {
    final now = playing();
    if (now == null) return;
    if (_last != null && now != _last) _seen++;
    _last = now;
    if (_seen < seconds) return;
    cancel();
    unawaited(_finish());
  }

  Future<void> _finish() async {
    if (await ask()) {
      await UserPreferences.setSoftwareDecoderOk(true);
    } else {
      await revert();
    }
  }

  void cancel() => _timer?.cancel();
}

/// «¿Se ve bien el vídeo?». Sin respuesta, o con ATRÁS, es que no.
Future<bool> askIfPictureIsFine(BuildContext context) async =>
    await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _PictureDialog()) ??
    false;

class _PictureDialog extends StatefulWidget {
  const _PictureDialog();

  @override
  State<_PictureDialog> createState() => _PictureDialogState();
}

class _PictureDialogState extends State<_PictureDialog> {
  int _left = 15;
  late final Timer _timer =
      Timer.periodic(const Duration(seconds: 1), (_) => _tick());

  @override
  void initState() {
    super.initState();
    _timer;
  }

  void _tick() {
    if (_left > 1) return setState(() => _left--);
    _timer.cancel();
    Navigator.pop(context, false);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(context.loc.son_software_check),
        content: Text(context.loc.son_software_check_help(_left)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.loc.son_software_check_yes)),
          // Con la pantalla negra se pulsa OK a ciegas: que vuelva la imagen.
          FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.loc.son_software_check_no)),
        ],
      );
}
