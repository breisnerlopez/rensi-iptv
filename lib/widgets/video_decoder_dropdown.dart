import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';
import 'package:rensi_iptv/widgets/dropdown_tile_widget.dart';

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

  @override
  void initState() {
    super.initState();
    VideoDecoderService.deviceFacts().then((facts) {
      if (mounted && facts != null) {
        setState(() {
          _resolved = chooseDecoder(facts: facts).mode;
          _softwareBroken = isMediaTekTv(facts);
        });
      }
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
    return DropdownTileWidget<String>(
      icon: RensiIcons.quality,
      label: loc.video_decoding_label,
      description: loc.video_decoding_description,
      // Un valor que esta versión no conoce no debe romper el desplegable.
      value: videoDecoderPreferences.contains(widget.value)
          ? widget.value
          : 'auto',
      items: [
        DropdownMenuItem(value: 'auto', child: Text(auto)),
        DropdownMenuItem(
            value: 'hw_direct', child: Text(loc.video_decoding_hw)),
        DropdownMenuItem(value: 'hw_copy', child: Text(loc.dec_hw_copy)),
        DropdownMenuItem(
            value: 'software',
            child: Text(_softwareBroken
                ? loc.son_software_discouraged
                : loc.video_decoding_software)),
      ],
      onChanged: _pick,
    );
  }
}
