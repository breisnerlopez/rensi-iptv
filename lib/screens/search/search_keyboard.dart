import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/widgets/tv/tv_keyboard.dart';

/// Columna izquierda de Buscar en TV: lo escrito, Voz y teclado del sistema,
/// las letras ([TvKeyboard]) y «Resultados».
///
/// Todo cabe sin desplazar en 960×540: así los resultados no se mueven mientras
/// se escribe y la columna nunca pierde de vista la fila del foco.
class SearchKeyboard extends StatelessWidget {
  const SearchKeyboard({
    super.key,
    required this.query,
    required this.onKey,
    required this.onBackspace,
    required this.onClear,
    required this.onVoice,
    required this.voiceBusy,
    required this.onSystemKeyboard,
    required this.onResults,
    this.onAssistant,
    this.editor,
  });

  final String query;
  final ValueChanged<String> onKey;
  final VoidCallback onBackspace, onClear, onSystemKeyboard;

  /// Null si el equipo no tiene dictado: la tecla no existe.
  final VoidCallback? onVoice;
  final bool voiceBusy;

  /// Null mientras no haya nada a lo que ir.
  final VoidCallback? onResults;

  /// Pasa lo escrito al asistente. Null si no tiene clave: la tecla no existe.
  final VoidCallback? onAssistant;

  /// Campo de texto real, mientras se usa el teclado del sistema.
  final Widget? editor;

  /// Lado de la tecla para que seis columnas midan los 260 dp del panel.
  static const double _keyExtent = 36;
  static const double width = 6 * (_keyExtent + 8);

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          editor ?? SearchQueryBox(query: query),
          const SizedBox(height: RensiSpace.s2),
          Row(
            children: [
              if (onVoice != null || voiceBusy) ...[
                Expanded(
                  child: RensiButton(
                    key: const ValueKey('f:buscar:voz'),
                    icon: RensiIcons.mic,
                    label: l.bus_key_voice,
                    compact: true,
                    expand: true,
                    loading: voiceBusy,
                    onPressed: onVoice ?? () {},
                  ),
                ),
                const SizedBox(width: RensiSpace.s2),
              ],
              Expanded(
                flex: 2,
                child: RensiButton(
                  key: const ValueKey('f:buscar:sistema'),
                  icon: RensiIcons.keyboard,
                  label: l.bus_key_system,
                  compact: true,
                  expand: true,
                  onPressed: onSystemKeyboard,
                ),
              ),
            ],
          ),
          const SizedBox(height: RensiSpace.s2),
          TvKeyboard(
            keyExtent: _keyExtent,
            onKey: onKey,
            onBackspace: onBackspace,
            onClear: onClear,
          ),
          if (onAssistant != null) ...[
            const SizedBox(height: RensiSpace.s2),
            RensiButton(
              key: const ValueKey('f:buscar:asistente'),
              icon: RensiIcons.assistant,
              label: l.asi_title,
              compact: true,
              expand: true,
              onPressed: onAssistant,
            ),
          ],
          const SizedBox(height: RensiSpace.s2),
          RensiButton(
            key: const ValueKey('f:buscar:resultados'),
            label: l.bus_key_results,
            trailingIcon: RensiIcons.chevronEnd,
            compact: true,
            expand: true,
            onPressed: onResults,
          ),
        ],
      ),
    );
  }
}

/// Lo escrito hasta ahora. En TV no es un campo: recibir el foco no debe abrir
/// el teclado del sistema.
class SearchQueryBox extends StatelessWidget {
  const SearchQueryBox({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s3),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: RensiRadius.controlAll,
        border: Border.all(color: c.hairline2),
      ),
      child: Row(
        children: [
          Icon(RensiIcons.search, size: 20, color: c.text3),
          const SizedBox(width: RensiSpace.s2),
          Expanded(
            child: query.isEmpty
                ? Text(
                    context.loc.dat_search_hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(color: c.text3),
                  )
                // El final es lo que se está escribiendo: se recorta el inicio.
                : Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      physics: const NeverScrollableScrollPhysics(),
                      child: Text(
                        query,
                        key: const ValueKey('search_query'),
                        style: t.bodyLarge.weight(600).copyWith(color: c.text),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
