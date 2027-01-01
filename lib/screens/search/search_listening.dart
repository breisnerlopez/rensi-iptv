import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';

/// Ocupa el sitio de los resultados mientras se dicta: dice cuándo hablar y
/// enseña las palabras según se entienden.
class SearchListening extends StatelessWidget {
  const SearchListening({super.key, required this.heard});

  final VoiceListening heard;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final l = context.loc;
    final status =
        heard.ready ? l.nav_voice_listening : l.nav_voice_opening;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(RensiSpace.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: heard.ready ? c.accent : c.surface2,
                shape: BoxShape.circle,
              ),
              child: Icon(RensiIcons.mic,
                  size: 32, color: heard.ready ? c.onAccent : c.text3),
            ),
            const SizedBox(height: RensiSpace.s4),
            Semantics(
              liveRegion: true,
              child: Text(
                heard.text.isEmpty ? status : heard.text,
                key: const ValueKey('search_heard'),
                textAlign: TextAlign.center,
                style: t.title.copyWith(color: c.text),
              ),
            ),
            const SizedBox(height: RensiSpace.s2),
            Text(
              heard.text.isEmpty ? l.nav_voice_hint : status,
              textAlign: TextAlign.center,
              style: t.body.copyWith(color: c.text2),
            ),
          ],
        ),
      ),
    );
  }
}
