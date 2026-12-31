import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/cine_parts.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/cinema/cinema_session.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/player/controls/track_labels.dart';

/// Retrasos, modo noche y diálogos en el panel táctil del reproductor. Vacío si
/// el reproductor no tiene sesión de cine.
class CinemaTouchSection extends StatelessWidget {
  const CinemaTouchSection({super.key, required this.isLive});

  final bool isLive;
  static const _step = 50;

  @override
  Widget build(BuildContext context) {
    final session = CinemaSession.current;
    if (session == null) return const SizedBox.shrink();
    final audio = session.audio;
    final loc = context.loc;
    return ListenableBuilder(
      listenable: Listenable.merge([
        audio.delayMs,
        audio.night,
        audio.dialogue,
        session.subtitleDelayMs,
      ]),
      builder: (context, _) => Column(children: [
        _stepper(
          loc.cin_delay,
          delayLabel(Duration(milliseconds: audio.delayMs.value)),
          (dir) => audio.setDelay(audio.delayMs.value + dir * _step),
        ),
        if (!isLive)
          _stepper(
            loc.cin_subs_delay,
            delayLabel(Duration(milliseconds: session.subtitleDelayMs.value)),
            (dir) => session
                .setSubtitleDelay(session.subtitleDelayMs.value + dir * _step),
          ),
        _stepper(
          loc.cin_dialogue,
          switch (audio.dialogue.value) {
            0 => loc.rep_off,
            1 => loc.cin_medium,
            _ => loc.cin_high,
          },
          (dir) => audio.setDialogue((audio.dialogue.value + dir).clamp(0, 2)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(loc.cin_night, style: _text),
          value: audio.night.value,
          onChanged: audio.setNight,
        ),
      ]),
    );
  }

  static const _text =
      TextStyle(color: cineOnVideo, fontSize: AppThemes.labelSize);

  Widget _stepper(String label, String value, void Function(int) onStep) {
    Widget button(IconData icon, int dir) => Semantics(
          label: label,
          child: IconButton(
            icon: Icon(icon, color: cineOnVideo),
            onPressed: () => onStep(dir),
          ),
        );
    // En dos líneas: el panel puede medir 200 dp.
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: _text),
      Row(children: [
        button(cineLess, -1),
        Expanded(
            child: Text(value, textAlign: TextAlign.center, style: _text)),
        button(cineMore, 1),
      ]),
    ]);
  }
}
