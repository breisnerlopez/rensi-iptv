import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../controllers/playlist_controller.dart';
import '../../models/playlist_model.dart';
import '../../services/app_state.dart';
import '../../services/backup_service.dart';
import '../../repositories/user_preferences.dart';
import '../../utils/backup_import_flow.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import '../../utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import '../../widgets/confirm_exit_scope.dart';
import '../../widgets/playlist_card.dart';
import '../../widgets/playlist_states.dart';
import 'playlist_form_support.dart';
import 'playlist_access_gate.dart';
import 'playlist_type_screen.dart';

class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key});

  @override
  PlaylistScreenState createState() => PlaylistScreenState();
}

class PlaylistScreenState extends State<PlaylistScreen> {
  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => PlaylistController(),
      child: _PlaylistScreenBody(),
    );
  }
}

class _PlaylistScreenBody extends StatelessWidget {
  // Single source of truth for the "create playlist" affordance. It surfaces in
  // two platform-gated places that are NEVER shown together: an AppBar action on
  // TV/desktop (no FAB there — a FAB sits in the overscan corner) and a
  // FloatingActionButton on touch. Both must read identically — same icon, same
  // localized label/semantics, same handler — so the action feels like one
  // control wherever the platform chooses to place it. Do not fork these.
  static const IconData _createPlaylistIcon = RensiIcons.add;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializePlaylistsIfNeeded(context);
    });

    // Abierta desde Ajustes, ATRÁS vuelve allí; salvo que se haya borrado la
    // lista que se estaba viendo: debajo ya no queda nada que enseñar.
    final over = !(ModalRoute.of(context)?.isFirst ?? true);
    final canReturn = over &&
        context.select<PlaylistController, bool>((c) =>
            !c.hasInitialized ||
            c.playlists.any((p) => p.id == AppState.currentPlaylist?.id));
    return ConfirmExitScope(
      always: over,
      enabled: !canReturn,
      child: RensiScreen(
        // La TV lleva su cabecera dentro de la zona segura; el móvil, la barra.
        appBar: RensiFormFactor.of(context).isTv ? null : _buildAppBar(context),
        // En TV no hay botón flotante: es un gesto táctil y cae en la esquina
        // que un televisor recorta.
        floatingActionButton: ResponsiveHelper.isDesktopOrTV(context)
            ? null
            : _buildFloatingActionButton(context),
        child: Consumer<PlaylistController>(
          builder: (context, controller, child) =>
              _buildBodyFromState(context, controller),
        ),
      ),
    );
  }

  void _initializePlaylistsIfNeeded(BuildContext context) {
    final controller = context.read<PlaylistController>();
    if (!controller.isLoading &&
        controller.playlists.isEmpty &&
        controller.error == null) {
      controller.loadPlaylists(context);
    }
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    return AppBar(
      title: Text(
        context.loc.my_playlists,
        style: RensiType.of(context).title,
      ),
      // TV has no FAB (a touch affordance sitting in the overscan corner), and
      // the "create" call to action only exists in the empty state. Without
      // this, a TV user with one playlist already saved has no way left to add
      // a second one.
      actions: ResponsiveHelper.isDesktopOrTV(context)
          ? [
              // TV/desktop placement of the shared create-playlist control.
              IconButton(
                icon: const Icon(_createPlaylistIcon),
                tooltip: context.loc.create_new_playlist,
                onPressed: () => _navigateToCreatePlaylist(context),
              ),
            ]
          : null,
    );
  }

  Widget _buildBodyFromState(
    BuildContext context,
    PlaylistController controller,
  ) {
    if (controller.isLoading) {
      return const PlaylistLoadingState();
    }

    if (controller.error != null) {
      return PlaylistErrorState(
        error: playlistErrorMessage(
            context.loc, controller.errorKey, controller.errorDetail),
        onRetry: () => controller.loadPlaylists(context),
      );
    }

    if (controller.playlists.isEmpty) {
      return PlaylistEmptyState(
        onCreatePlaylist: () => _navigateToCreatePlaylist(context),
        onImportBackup: () => _importBackup(context, controller),
      );
    }

    return _buildPlaylistList(context, controller);
  }

  Widget _buildPlaylistList(
    BuildContext context,
    PlaylistController controller,
  ) {
    final m = RensiMetrics.of(context);
    final list = RefreshIndicator(
      onRefresh: () => controller.loadPlaylists(context),
      child: ListView.builder(
        padding: m.isTv
            ? EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV)
            : m.screenPadding,
        itemCount: controller.playlists.length,
        itemBuilder: (context, index) {
          final playlist = controller.playlists[index];
          return PlaylistCard(
            key: ValueKey('f:listas:${playlist.id}'),
            playlist: playlist,
            autofocus: index == 0 && m.isTv,
            onTap: () async {
              if (!await parentalAllows(context, ParentalScope.sources)) return;
              if (context.mounted) {
                await controller.openPlaylist(context, playlist);
              }
            },
            onEdit: () => _edit(context, controller, playlist),
            onDelete: () => _confirmDelete(context, controller, playlist),
          );
        },
      ),
    );
    if (!m.isTv) return list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
              m.marginH, m.marginV, m.marginH, RensiSpace.s4),
          child: Row(
            children: [
              Expanded(
                child: Text(context.loc.my_playlists,
                    style: RensiType.of(context).title),
              ),
              RensiButton(
                key: const ValueKey('f:listas:nueva'),
                label: context.loc.create_new_playlist,
                icon: _createPlaylistIcon,
                onPressed: () => _navigateToCreatePlaylist(context),
              ),
            ],
          ),
        ),
        Expanded(child: list),
      ],
    );
  }

  Widget _buildFloatingActionButton(BuildContext context) {
    // Touch placement of the shared create-playlist control — same icon,
    // label/semantics and handler as the AppBar action on TV/desktop.
    return FloatingActionButton(
      onPressed: () => _navigateToCreatePlaylist(context),
      tooltip: context.loc.create_new_playlist,
      child: const Icon(_createPlaylistIcon),
    );
  }

  Future<void> _navigateToCreatePlaylist(BuildContext context) async {
    if (!await parentalAllows(context, ParentalScope.sources)) return;
    if (!context.mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (context) => const PlaylistTypeScreen()),
    );
  }

  Future<void> _importBackup(
    BuildContext context,
    PlaylistController controller,
  ) async {
    // Onboarding-style sheet: the user just installed the app and we
    // can't assume they want a local file vs a hosted URL. Both are
    // first-class entry points; settings keeps the two as separate
    // tiles since users there usually know what they want.
    final source = await showRensiPanel<_ImportSource>(
      context,
      title: context.loc.import_playlists_and_settings,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          RensiListRow(
            autofocus: true,
            icon: RensiIcons.source,
            title: context.loc.import_playlists_and_settings,
            subtitle: context.loc.import_subtitle,
            onPressed: () => Navigator.pop(context, _ImportSource.file),
          ),
          RensiListRow(
            icon: RensiIcons.download,
            title: context.loc.import_from_url,
            subtitle: context.loc.import_url_subtitle,
            onPressed: () => Navigator.pop(context, _ImportSource.url),
          ),
        ],
      ),
    );
    if (source == null || !context.mounted) return;

    final BackupImportResult? result;
    if (source == _ImportSource.file) {
      result = await runBackupImportFlow(context);
    } else {
      // ignore: use_build_context_synchronously
      result = await runBackupImportFromUrlFlow(context);
    }
    if (result != null && result.total > 0 && context.mounted) {
      await controller.loadPlaylists(context);
    }
  }

  Future<void> _edit(
    BuildContext context,
    PlaylistController controller,
    Playlist playlist,
  ) async {
    if (!await parentalAllows(context, ParentalScope.sources)) return;
    if (!context.mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => playlistEditor(playlist)),
    );
    if (context.mounted) await controller.loadPlaylists(context);
  }

  Future<void> _confirmDelete(
    BuildContext context,
    PlaylistController controller,
    Playlist playlist,
  ) async {
    final confirmed = await showRensiDialog<bool>(
      context,
      title: context.loc.playlist_delete_confirmation_title,
      message: context.loc.playlist_delete_confirmation_message(playlist.name),
      actions: [
        RensiDialogAction(label: context.loc.cancel, value: false),
        RensiDialogAction(
          label: context.loc.delete,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (confirmed != true || !context.mounted) return;
    if (!await parentalAllows(context, ParentalScope.sources)) return;
    final success = await controller.deletePlaylist(playlist.id);
    if (success && playlist.id == AppState.currentPlaylist?.id) {
      await UserPreferences.removeLastPlaylist();
    }
    if (success && context.mounted) {
      RensiToast.show(context, context.loc.playlist_deleted(playlist.name),
          icon: RensiIcons.check);
    }
  }
}

enum _ImportSource { file, url }
