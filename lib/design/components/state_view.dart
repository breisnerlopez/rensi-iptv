import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/components/buttons.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Estado vacío o de error, centrado y SIEMPRE con una acción enfocable: una
/// pantalla sin nada que pulsar deja atrapado a quien usa un mando.
class RensiStateView extends StatelessWidget {
  const RensiStateView.empty({
    super.key,
    this.icon = RensiIcons.empty,
    required String this.title,
    required this.message,
    required String this.actionLabel,
    required this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.autofocus = true,
    this.messageLines = 4,
  }) : isError = false;

  /// [message] dice la causa en una frase. Acción por defecto: «Reintentar».
  const RensiStateView.error({
    super.key,
    this.icon = RensiIcons.error,
    this.title,
    required this.message,
    this.actionLabel,
    required this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.autofocus = true,
  })  : isError = true,
        messageLines = 4;

  final IconData icon;
  final String? title, actionLabel, secondaryLabel;
  final String message;
  final VoidCallback onAction;
  final VoidCallback? onSecondary;
  final bool isError, autofocus;

  /// Líneas que caben antes de cortar [message].
  final int messageLines;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    final l10n = AppLocalizations.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: m.screenPadding,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                    color: c.surface2, borderRadius: RensiRadius.containerAll),
                child:
                    Icon(icon, size: 48, color: isError ? c.error : c.text2),
              ),
              const SizedBox(height: RensiSpace.s5),
              Semantics(
                header: true,
                // El foco salta al botón: sin esto nadie oiría qué ha pasado.
                liveRegion: true,
                child: Text(title ?? l10n?.dis_error_title ?? '',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.title.copyWith(color: c.text)),
              ),
              const SizedBox(height: RensiSpace.s2),
              Text(message,
                  textAlign: TextAlign.center,
                  maxLines: messageLines,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyLarge.copyWith(color: c.text2)),
              const SizedBox(height: RensiSpace.s5),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: RensiSpace.s2,
                runSpacing: RensiSpace.s2,
                children: [
                  RensiButton.primary(
                    label: actionLabel ?? l10n?.dis_retry ?? '',
                    icon: isError && actionLabel == null
                        ? RensiIcons.refresh
                        : null,
                    autofocus: autofocus,
                    onPressed: onAction,
                  ),
                  if (onSecondary != null)
                    RensiButton(
                      label: secondaryLabel ?? l10n?.dis_details ?? '',
                      onPressed: onSecondary,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
