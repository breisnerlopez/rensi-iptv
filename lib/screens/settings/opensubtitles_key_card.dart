import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/settings/settings_dialogs.dart';
import 'package:rensi_iptv/services/subtitles/opensubtitles_credentials.dart';

/// Clave propia de OpenSubtitles: sin ella, «Buscar en línea» no aparece en el
/// selector de subtítulos del reproductor. La clave guardada nunca se enseña.
class OpenSubtitlesKeyCard extends StatefulWidget {
  const OpenSubtitlesKeyCard({super.key});

  @override
  State<OpenSubtitlesKeyCard> createState() => _OpenSubtitlesKeyCardState();
}

class _OpenSubtitlesKeyCardState extends State<OpenSubtitlesKeyCard> {
  bool _hasKey = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    bool has;
    try {
      has = await OpenSubtitlesCredentials.stored() != null;
    } catch (_) {
      has = false; // almacén seguro ilegible: como si no hubiera
    }
    if (mounted) setState(() => _hasKey = has);
  }

  Future<void> _save(String value) async {
    final loc = context.loc;
    var failed = false;
    try {
      await OpenSubtitlesCredentials.save(value);
    } catch (_) {
      failed = true;
    }
    if (mounted && (failed || value.isNotEmpty)) {
      RensiToast.show(
          context, failed ? loc.error_occurred_title : loc.rep_os_saved,
          isError: failed);
    }
    await _load();
  }

  Future<void> _edit() async {
    final loc = context.loc;
    final key = await askSettingText(
      context,
      title: loc.rep_os_title,
      message: loc.rep_os_hint,
      hint: loc.rep_os_field,
      secret: true,
    );
    if (key != null && key.isNotEmpty && mounted) await _save(key);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return RensiRowGroup(
      flat: true,
      children: [
        RensiListRow(
          key: const ValueKey('f:ajustes:opensubtitles'),
          title: loc.rep_os_title,
          value: _hasKey ? loc.rep_os_saved : loc.aju_not_set,
          onPressed: _edit,
        ),
        if (_hasKey)
          RensiListRow(
            key: const ValueKey('f:ajustes:opensubtitles-quitar'),
            title: loc.rep_os_remove,
            destructive: true,
            onPressed: () => _save(''),
          ),
      ],
    );
  }
}
