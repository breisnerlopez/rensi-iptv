import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' show Tracks;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_stream_proxy.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

/// Reproduce un vídeo de Drive. Se completa al volver del reproductor.
Future<void> openDriveVideo(
  BuildContext context,
  DriveService service,
  DriveVideo video, {
  bool startOver = false,
}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => DrivePlayerScreen(
        service: service,
        load: () async => video,
        startOver: startOver,
      ),
    ));

/// Reanuda desde una fila del historial (`playlistId == '__drive__'`). Para
/// «Seguir viendo» del Inicio y la fila de Google TV.
Future<void> openDriveHistory(BuildContext context, WatchHistory h) async {
  final fileId = DrivePlayback.fileIdOf(h.streamId);
  if (fileId == null) return;
  final service = await DriveService.instance();
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => DrivePlayerScreen(
      service: service,
      load: () => DrivePlayback(service).resolve(fileId),
    ),
  ));
}

typedef DrivePlayerBuilder = Widget Function(
  ContentItem item,
  List<ContentItem>? queue,
  int? startPositionMs,
);

class DrivePlayerScreen extends StatefulWidget {
  const DrivePlayerScreen({
    super.key,
    required this.service,
    required this.load,
    this.startOver = false,
    this.playerBuilder,
    this.startProxy,
  });

  final DriveService service;
  final Future<DriveVideo> Function() load;
  final bool startOver;

  /// Sustituibles en los tests: el reproductor real necesita libmpv.
  final DrivePlayerBuilder? playerBuilder;
  final Future<DriveStreamProxy> Function()? startProxy;

  @override
  State<DrivePlayerScreen> createState() => _DrivePlayerScreenState();
}

class _DrivePlayerScreenState extends State<DrivePlayerScreen> {
  late final DrivePlayback _playback = DrivePlayback(widget.service);
  final _subs = <StreamSubscription<void>>[];
  final Playlist? _previous = AppState.currentPlaylist;
  late Playlist _mine;

  List<DriveVideo> _videos = const [];
  List<ContentItem> _items = const [];
  int _index = 0;
  DriveError? _error;
  DriveStreamProxy? _proxy;

  @override
  void initState() {
    super.initState();
    _mine = DrivePlayback.playlist;
    unawaited(_open());
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    // Aquí y no al volver de la ruta: el reproductor guarda la última posición
    // en su propio dispose, que va antes que este, y la guarda en la lista
    // activa. Restaurar antes metería la fila en la lista equivocada.
    if (identical(AppState.currentPlaylist, _mine)) {
      AppState.currentPlaylist = _previous;
    }
    super.dispose();
  }

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      final video = await widget.load();
      final proxy =
          await (widget.startProxy?.call() ?? _playback.proxy());
      // Una petición de token ahora dice con claridad si hay que reconectar,
      // en vez de un error genérico del reproductor.
      if (!video.byLink && !widget.service.libraryConnected) {
        throw const DriveException(DriveError.notConnected);
      }
      if (!mounted) return;
      final videos = _playback.queueFor(video);
      AppState.currentPlaylist = _mine;
      setState(() {
        _proxy = proxy;
        _videos = videos;
        _items = [for (final v in videos) _playback.itemFor(v, proxy)];
        _index = videos.indexWhere((v) => v.id == video.id);
      });
      _listen(proxy);
    } on DriveException catch (e) {
      if (mounted) setState(() => _error = e.error);
    } catch (_) {
      if (mounted) setState(() => _error = DriveError.server);
    }
  }

  void _listen(DriveStreamProxy proxy) {
    if (_subs.isNotEmpty) return;
    _subs
      ..add(proxy.errors.listen((e) {
        if (!mounted || e.fileId != _videos[_index].id) return;
        RensiToast.show(context, driveErrorText(context.loc, e.error),
            isError: true);
      }))
      ..add(EventBus().on<ContentItem>('player_content_item').listen((item) {
        final i = _items.indexWhere((x) => x.id == item.id);
        if (i < 0 || i == _index) return;
        _index = i;
        _subtitlesFor = null;
      }))
      ..add(EventBus().on<Tracks>('player_tracks').listen(_onTracks));
  }

  // ── Subtítulos junto al archivo ──────────────────────────────────────────

  String? _subtitlesFor;

  /// El reproductor avisa de sus pistas al abrir cada archivo. Entonces, una
  /// sola vez por vídeo, se le añaden los subtítulos que lo acompañan.
  Future<void> _onTracks(Tracks tracks) async {
    final video = _videos[_index], proxy = _proxy;
    // Las listas vacías (solo «auto» y «ninguna») llegan antes de abrir.
    final opened = tracks.video.any((t) => t.id != 'auto' && t.id != 'no');
    if (!opened || proxy == null || _subtitlesFor == video.id) return;
    _subtitlesFor = video.id;
    if (video.subtitles.isEmpty) return;
    final wanted = await UserPreferences.getSubtitleTrack();
    final before = {for (final s in PlayerState.subtitles) s.id};
    // El reproductor aplica sus preferencias tras este mismo aviso; se le deja
    // terminar para no pisarse.
    bool stillHere() => mounted && _subtitlesFor == video.id;
    await Future<void>.delayed(const Duration(milliseconds: 700));
    for (final s in orderDriveSubtitles(video.subtitles, wanted).reversed) {
      if (!stillHere()) return;
      EventBus()
          .emit('load_external_subtitle_uri', proxy.urlFor(s.id, s.name, byLink: video.byLink));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    // 'off'/'null': la persona apagó los subtítulos. Quedan en el selector.
    if (wanted == 'off' || wanted == 'null') return;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!stillHere()) return;
    final added = PlayerState.subtitles
        .where((s) => !before.contains(s.id) && s.id != 'auto' && s.id != 'no')
        .lastOrNull;
    if (added == null) return;
    EventBus().emit('subtitle_track_changed', added);
    // Activarlo así apunta su idioma como preferencia general; no lo es.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await UserPreferences.setSubtitleTrack(wanted);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final error = _error;
    if (error != null) {
      return DrivePage(
        title: l.drv_library_title,
        child: RensiStateView.error(
          message: driveErrorText(l, error),
          onAction: _open,
          secondaryLabel: l.drv_back,
          onSecondary: () => Navigator.of(context).pop(),
        ),
      );
    }
    if (_items.isEmpty) {
      return DrivePage(title: '', child: DriveBusy(label: l.drv_opening));
    }
    final start = widget.startOver ? 0 : null;
    final queue = _items.length > 1 ? _items : null;
    final build = widget.playerBuilder;
    return Scaffold(
      backgroundColor: driveVideoBackground,
      body: SafeArea(
        child: build != null
            ? build(_items[_index], queue, start)
            : PlayerWidget(
                contentItem: _items[_index],
                queue: queue,
                startPositionMs: start,
              ),
      ),
    );
  }
}

/// Primero el subtítulo del idioma preferido (`Peli.es.srt`), luego el que se
/// llama igual que el vídeo. Como mucho cuatro.
@visibleForTesting
List<DriveSubtitle> orderDriveSubtitles(
  List<DriveSubtitle> subtitles,
  String preferredLanguage,
) {
  bool preferred(DriveSubtitle s) {
    final parts = s.name.toLowerCase().split('.');
    return preferredLanguage.isNotEmpty &&
        parts.length > 2 &&
        parts[parts.length - 2] == preferredLanguage.toLowerCase();
  }

  return [
    ...subtitles.where(preferred),
    ...subtitles.where((s) => !preferred(s)),
  ].take(4).toList();
}
