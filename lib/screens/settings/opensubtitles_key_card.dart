import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_settings.dart';
import 'package:rensi_iptv/services/subtitles/opensubtitles_credentials.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Clave propia de OpenSubtitles: sin ella, «Buscar en línea» no aparece en el
/// selector de subtítulos del reproductor. La clave guardada nunca se enseña.
class OpenSubtitlesKeyCard extends StatefulWidget {
  const OpenSubtitlesKeyCard({super.key});

  @override
  State<OpenSubtitlesKeyCard> createState() => _OpenSubtitlesKeyCardState();
}

class _OpenSubtitlesKeyCardState extends State<OpenSubtitlesKeyCard> {
  final TextEditingController _field = TextEditingController();
  bool _hasKey = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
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
    final messenger = ScaffoldMessenger.maybeOf(context);
    final saved = context.loc.rep_os_saved;
    final failed = context.loc.error_occurred_title;
    try {
      await OpenSubtitlesCredentials.save(value);
      _field.clear();
      if (value.trim().isNotEmpty) {
        messenger?.showSnackBar(SnackBar(content: Text(saved)));
      }
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text(failed)));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final theme = Theme.of(context);
    return RensiSettingsCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(RensiIcons.subtitles, size: 24),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(loc.rep_os_title, style: theme.textTheme.titleSmall)),
              if (_hasKey)
                Text(loc.rep_os_saved,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.primary)),
            ]),
            const SizedBox(height: 6),
            Text(loc.rep_os_hint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 10),
            TvFieldTraversal.editOnOk(
              builder: (context, field) => TextField(
                key: const ValueKey('opensubtitles_key_field'),
                controller: _field,
                focusNode: field.focusNode,
                readOnly: field.readOnly,
                onTap: field.onTap,
                onEditingComplete: field.onEditingComplete,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  labelText: loc.rep_os_field,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                if (_hasKey)
                  TextButton(
                      onPressed: () => _save(''),
                      child: Text(loc.rep_os_remove)),
                FilledButton(
                  onPressed: () {
                    if (_field.text.trim().isNotEmpty) _save(_field.text);
                  },
                  child: Text(loc.save),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
