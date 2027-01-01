// «Grabaciones»: lo grabado de los canales en directo, para verlo o borrarlo.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/downloads/play_download.dart'
    show offlinePlaylistId;
import 'package:rensi_iptv/screens/settings/settings_actions.dart';
import 'package:rensi_iptv/screens/settings/settings_dialogs.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

/// «1,4 GB», «320 MB».
String recordingSize(int bytes) {
  const mb = 1024 * 1024;
  if (bytes >= 1024 * mb) return '${(bytes / (1024 * mb)).toStringAsFixed(1)} GB';
  return '${(bytes / mb).ceil()} MB';
}

/// Abre el reproductor con una grabación; las pruebas lo sustituyen.
@visibleForTesting
Widget Function(ContentItem item) recordingPlayer = (item) => Scaffold(
      backgroundColor: RensiColors.dark().bg,
      body: PlayerWidget(contentItem: item, queue: [item]),
    );

class RecordingsScreen extends StatefulWidget {
  const RecordingsScreen({super.key});

  @override
  State<RecordingsScreen> createState() => _RecordingsScreenState();
}

class _RecordingsScreenState extends State<RecordingsScreen> {
  List<Recording>? _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await DvrService.instance.list();
    if (mounted) setState(() => _items = items);
  }

  String _when(BuildContext context, DateTime at) {
    final m = MaterialLocalizations.of(context);
    final time = m.formatTimeOfDay(TimeOfDay.fromDateTime(at),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
    return '${m.formatShortDate(at)} · $time';
  }

  Future<void> _open(Recording r) async {
    final loc = context.loc;
    final choice = await askSettingChoice<String>(
      context,
      title: r.title,
      options: [('play', loc.ret_play), ('delete', loc.ret_delete)],
      current: 'play',
    );
    if (!mounted || choice == null) return;
    if (choice == 'play') return _play(r);
    final sure = await confirmDestructive(
      context,
      title: loc.ret_delete_confirm(r.title),
      message: '${_when(context, r.startedAt)} · ${recordingSize(r.bytes)}',
      action: loc.ret_delete,
    );
    if (!sure || !mounted) return;
    await DvrService.instance.delete(r);
    if (mounted) RensiToast.show(context, loc.ret_deleted);
    await _load();
  }

  Future<void> _play(Recording r) async {
    if (!File(r.path).existsSync()) {
      RensiToast.show(context, context.loc.ret_rec_missing, isError: true);
      return _load();
    }
    // Sin lista: el reproductor abre el archivo tal cual.
    final saved = AppState.currentPlaylist;
    AppState.currentPlaylist = Playlist(
      id: offlinePlaylistId,
      name: context.loc.ret_recordings,
      type: PlaylistType.m3u,
      createdAt: DateTime(2026),
    );
    try {
      // Después de cambiar de lista: con una lista Xtream activa, la dirección
      // se montaría como la de una película del proveedor.
      final item = ContentItem(
        r.path,
        r.title,
        '',
        ContentType.vod,
        containerExtension: 'ts',
        m3uItem: M3uItem(
          id: r.path,
          playlistId: offlinePlaylistId,
          url: r.path,
          contentType: ContentType.vod,
          name: r.title,
        ),
      );
      await Navigator.of(context).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'grabacion'),
        builder: (_) => recordingPlayer(item),
      ));
    } finally {
      AppState.currentPlaylist = saved;
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: Text(loc.ret_recordings)),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(loc.ret_recordings_empty,
                        textAlign: TextAlign.center),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    for (final (i, r) in items.indexed)
                      RensiListRow(
                        key: ValueKey('recording:${r.path}'),
                        title: r.title,
                        subtitle: _when(context, r.startedAt),
                        value: recordingSize(r.bytes),
                        autofocus: i == 0,
                        chevron: true,
                        onPressed: () => _open(r),
                      ),
                  ],
                ),
    );
  }
}
