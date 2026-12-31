import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

class PlaylistLoadingState extends StatelessWidget {
  const PlaylistLoadingState({super.key});

  @override
  Widget build(BuildContext context) {
    return RensiTextScale(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const RensiProgressBar(value: null, width: 160, height: 4),
            const SizedBox(height: RensiSpace.s4),
            Builder(
              builder: (context) => Text(
                context.loc.loading_playlists,
                style: RensiType.of(context)
                    .bodyLarge
                    .copyWith(color: RensiColors.of(context).text2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PlaylistErrorState extends StatelessWidget {
  final String error;
  final VoidCallback onRetry;

  const PlaylistErrorState({
    super.key,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) => RensiTextScale(
        child: RensiStateView.error(
          title: context.loc.error_occurred,
          message: scrubCredentials(error),
          actionLabel: context.loc.dis_retry,
          onAction: onRetry,
          autofocus: RensiFormFactor.of(context).isTv,
        ),
      );
}

/// Sin listas: crear, restaurar o, como aquí no hay raíl, entrar en Ajustes.
class PlaylistEmptyState extends StatelessWidget {
  final VoidCallback onCreatePlaylist;
  final VoidCallback? onImportBackup;

  /// Nulo si ya se viene de Ajustes.
  final VoidCallback? onSettings;

  const PlaylistEmptyState({
    super.key,
    required this.onCreatePlaylist,
    this.onImportBackup,
    this.onSettings,
  });

  @override
  Widget build(BuildContext context) =>
      RensiTextScale(child: Builder(builder: _content));

  Widget _content(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: m.screenPadding,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                    color: c.accentSoft,
                    borderRadius: RensiRadius.containerAll),
                child:
                    Icon(RensiIcons.moviesOn, size: 48, color: c.accent),
              ),
              const SizedBox(height: RensiSpace.s5),
              Text(
                context.loc.empty_playlist_title,
                textAlign: TextAlign.center,
                style: t.display.copyWith(color: c.text),
              ),
              const SizedBox(height: RensiSpace.s2),
              Text(
                context.loc.empty_playlist_message,
                textAlign: TextAlign.center,
                style: t.bodyLarge.copyWith(color: c.text2),
              ),
              const SizedBox(height: RensiSpace.s3),
              // Qué hará falta, ANTES de entrar en un formulario donde hay que
              // teclear una URL con el mando.
              Text(
                context.loc.onboarding_requirements_hint,
                textAlign: TextAlign.center,
                style: t.label.copyWith(color: c.text3),
              ),
              const SizedBox(height: RensiSpace.s5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RensiButton.primary(
                      key: const ValueKey('f:listas:crear'),
                      label: context.loc.empty_playlist_button,
                      icon: RensiIcons.add,
                      expand: true,
                      autofocus: m.isTv,
                      onPressed: onCreatePlaylist,
                    ),
                    if (onImportBackup != null) ...[
                      const SizedBox(height: RensiSpace.s2),
                      RensiButton(
                        key: const ValueKey('f:listas:restaurar'),
                        label: context.loc.dia_restore,
                        icon: RensiIcons.backup,
                        expand: true,
                        onPressed: onImportBackup,
                      ),
                    ],
                    if (onSettings != null) ...[
                      const SizedBox(height: RensiSpace.s2),
                      RensiButton(
                        key: const ValueKey('f:listas:ajustes'),
                        label: context.loc.nav_settings,
                        icon: RensiIcons.settings,
                        expand: true,
                        onPressed: onSettings,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
