import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

/// Pantalla de Ajustes del mando: título, zona segura y lista.
class RemoteScaffold extends StatelessWidget {
  const RemoteScaffold({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(top: false, child: child),
      );
}

/// Margen lateral que deja el anillo de foco fuera del recorte de la TV.
EdgeInsets remoteListPadding(BuildContext context) => EdgeInsets.fromLTRB(
      ResponsiveHelper.safeInset(context),
      8,
      ResponsiveHelper.safeInset(context),
      32,
    );

/// Fila enfocable: texto a la izquierda, valor a la derecha.
class RemoteRow extends StatelessWidget {
  const RemoteRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.subtitleLines = 2,
    this.value,
    this.valueEmphasis = false,
    this.selected = false,
    this.autofocus = false,
    this.dimmed = false,
    this.focusNode,
    required this.onTap,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final int subtitleLines;
  final String? value;

  /// El usuario cambió este valor.
  final bool valueEmphasis;
  final bool selected;
  final bool autofocus;
  final bool dimmed;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = rensi(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: FocusHighlight(
        child: Material(
          color: r.surface2,
          borderRadius: RensiRadius.controlAll,
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            autofocus: autofocus,
            focusNode: focusNode,
            selected: selected,
            // Velo suave: el del tema deja el texto secundario sin contraste.
            focusColor: RensiColors.of(context).text.withValues(alpha: 0.08),
            leading: icon == null ? null : Icon(icon, color: r.text2),
            title: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: dimmed
                  ? text.bodyLarge?.copyWith(color: r.text2)
                  : text.bodyLarge,
            ),
            subtitle: subtitle == null
                ? null
                : Text(
                    subtitle!,
                    maxLines: subtitleLines,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: r.text2),
                  ),
            trailing: value == null
                ? (selected ? Icon(RensiIcons.check, color: r.accent2) : null)
                : ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.42,
                    ),
                    child: Text(
                      value!,
                      maxLines: 2,
                      textAlign: TextAlign.end,
                      overflow: TextOverflow.ellipsis,
                      style: valueEmphasis
                          ? text.bodyMedium?.weight(700).copyWith(color: r.accent2)
                          : text.bodyMedium?.copyWith(color: r.text2),
                    ),
                  ),
            onTap: onTap,
          ),
        ),
      ),
    );
  }
}

class RemoteHeader extends StatelessWidget {
  const RemoteHeader(this.title, {super.key, this.note});
  final String title;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final r = rensi(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: text.titleMedium),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(note!,
                  style: text.bodySmall?.copyWith(color: r.text2)),
            ),
        ],
      ),
    );
  }
}

/// Mensaje con un botón, con el foco puesto en él.
Future<void> showRemoteMessage(BuildContext context, String message) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(message),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: Text(context.loc.map_close),
          ),
        ],
      ),
    );

/// Confirmación con el foco en Cancelar.
Future<bool> confirmRemoteReset(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(context.loc.map_reset_all_confirm),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.loc.map_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.loc.map_reset),
          ),
        ],
      ),
    ) ??
    false;
