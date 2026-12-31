import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/playlist_utils.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

/// Una lista guardada: OK la abre; el botón «⋮», OK largo o MENU ofrecen
/// editarla o borrarla.
class PlaylistCard extends StatelessWidget {
  final Playlist playlist;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final bool autofocus;

  const PlaylistCard({
    super.key,
    required this.playlist,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    this.autofocus = false,
  });

  Future<void> _menu(BuildContext context) async {
    final choice = await showRensiMenu<String>(
      context,
      title: playlist.name,
      items: [
        RensiMenuItem(
            label: context.loc.aju_list_edit,
            value: 'edit',
            icon: RensiIcons.edit),
        RensiMenuItem(
            label: context.loc.delete,
            value: 'delete',
            icon: RensiIcons.delete,
            destructive: true),
      ],
    );
    if (choice == 'edit') onEdit();
    if (choice == 'delete') onDelete();
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: RensiSpace.s2),
      child: Row(
        children: [
          Expanded(
            child: Builder(
              builder: (context) => RensiFocusable(
                autofocus: autofocus,
                onPressed: onTap,
                onLongPress: () => _menu(context),
                radius: RensiRadius.container,
                fill: c.surface2,
                child: Padding(
                  padding: const EdgeInsets.all(RensiSpace.s4),
                  child: Builder(builder: (context) {
                    final tone = RensiTone.of(context);
                    // La URL de una M3U lleva usuario y contraseña: nunca se
                    // pinta entera.
                    final drive = DriveLink.isSource(playlist);
                    final url = playlist.url == null || drive
                        ? null
                        : scrubUrlForDisplay(playlist.url);
                    return Row(
                      children: [
                        Icon(PlaylistUtils.getPlaylistIcon(playlist.type),
                            size: 28, color: tone.accent),
                        const SizedBox(width: RensiSpace.s4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(playlist.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.heading
                                      .copyWith(color: tone.primary)),
                              const SizedBox(height: RensiSpace.s0),
                              Text(
                                [
                                  drive
                                      ? PlaylistUtils.typeName(playlist)
                                      : playlist.type.name.toUpperCase(),
                                  if (playlist.lacksAccess)
                                    context.loc.aju_list_no_access
                                  else ...[
                                    PlaylistUtils.formatDate(
                                        context, playlist.createdAt),
                                    ?url,
                                  ],
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.label
                                    .copyWith(color: tone.secondary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
          ),
          const SizedBox(width: RensiSpace.s2),
          Builder(
            builder: (context) => RensiIconButton(
              icon: RensiIcons.more,
              label: '${playlist.name}: ${context.loc.aju_list_edit}, '
                  '${context.loc.delete}',
              onPressed: () => _menu(context),
            ),
          ),
        ],
      ),
    );
  }
}
