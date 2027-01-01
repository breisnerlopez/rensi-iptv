import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

/// Ajuste "Decodificación de video". "Automático" dice en qué modo resuelve en
/// este equipo; sin datos del equipo se queda en "Automático" a secas.
class VideoDecoderDropdown extends StatefulWidget {
  const VideoDecoderDropdown({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final String value;
  final ValueChanged<String?> onChanged;

  @override
  State<VideoDecoderDropdown> createState() => _VideoDecoderDropdownState();
}

class _VideoDecoderDropdownState extends State<VideoDecoderDropdown> {
  VideoDecoderMode? _resolved;
  bool _softwareBroken = false;

  /// Con «Textura» en una TV MediaTek solo se ve el hardware directo: lo demás no se
  /// ofrece.
  bool _onlyDirect = false;

  static const _paintedByMpv = {'hw_copy', 'software'};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// La salida de vídeo se cambia en esta misma pantalla.
  @override
  void didUpdateWidget(VideoDecoderDropdown old) {
    super.didUpdateWidget(old);
    unawaited(_load());
  }

  Future<void> _load() async {
    final facts = await VideoDecoderService.deviceFacts();
    final onlyDirect = !mpvPaintsOnTexture(facts) &&
        await loadVideoSurfaceMode() == VideoSurfaceMode.textura;
    if (!mounted || facts == null) return;
    setState(() {
      _resolved = chooseDecoder(facts: facts).mode;
      _softwareBroken = softwareMayBeBlack(facts);
      _onlyDirect = onlyDirect;
    });
  }

  Future<void> _pick(String? value) async {
    if (value == 'software' && _softwareBroken) {
      final loc = context.loc;
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(loc.son_software_discouraged),
          content: Text(loc.son_software_warning),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(loc.son_software_use_anyway)),
            FilledButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context, false),
                child: Text(loc.cancel)),
          ],
        ),
      );
      if (!(sure ?? false)) return;
      await UserPreferences.setSoftwareDecoderOk(false);
    }
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final auto = switch (_resolved) {
      null => loc.video_decoding_auto,
      VideoDecoderMode.direct =>
        loc.dec_auto_resolved(loc.dec_mode_direct),
      VideoDecoderMode.copy =>
        loc.dec_auto_resolved(loc.dec_mode_copy),
      VideoDecoderMode.software =>
        loc.dec_auto_resolved(loc.dec_mode_software),
    };
    final options = [
      ('auto', auto),
      ('hw_direct', loc.video_decoding_hw),
      if (!_onlyDirect) ...[
        ('hw_copy', loc.dec_hw_copy),
        (
          'software',
          _softwareBroken
              ? loc.son_software_discouraged
              : loc.video_decoding_software
        ),
      ],
    ];
    // Un valor que no se ofrece se enseña como «Automático».
    final value =
        options.any((o) => o.$1 == widget.value) ? widget.value : 'auto';
    final label = options.firstWhere((o) => o.$1 == value).$2;
    // En el teléfono no cabe al lado del nombre: va debajo.
    final tv = RensiFormFactor.of(context).isTv;
    return RensiListRow(
      title: loc.video_decoding_label,
      value: tv ? label : null,
      subtitle: !tv
          ? label
          : _onlyDirect
              ? loc.son_texture_only_direct
              : null,
      subtitleLines: 3,
      onPressed: () async {
        final chosen = await remoteNavigable(context, () => showRensiChoice<String>(context,
            title: loc.video_decoding_label, options: options, current: value));
        if (chosen != null && mounted) await _pick(chosen);
      },
    );
  }
}
