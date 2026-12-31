import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' show Tracks;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/drive/drive_library_connect_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_stream_proxy.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/services/parental_service.dart';

/// Lo que un vídeo de Drive necesita alrededor del reproductor de siempre: sus
/// subtítulos y el motivo de un fallo. [items] y [videos] van a la par.
class DrivePlayerHost extends StatefulWidget {
  const DrivePlayerHost({
    super.key,
    required this.proxy,
    required this.items,
    required this.videos,
    required this.index,
    required this.child,
  });

  final DriveStreamProxy proxy;
  final List<ContentItem> items;
  final List<DriveVideo> videos;
  final int index;
  final Widget child;

  @override
  State<DrivePlayerHost> createState() => _DrivePlayerHostState();
}

class _DrivePlayerHostState extends State<DrivePlayerHost> {
  final _subs = <StreamSubscription<void>>[];
  late int _index = widget.index;

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _subs
      ..add(widget.proxy.errors.listen((e) {
        if (!mounted || e.fileId != widget.videos[_index].id) return;
        RensiToast.show(context, driveErrorText(context.loc, e.error),
            isError: true);
      }))
      ..add(EventBus().on<ContentItem>('player_content_item').listen((item) {
        final i = widget.items.indexWhere((x) => x.id == item.id);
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
    final video = widget.videos[_index], proxy = widget.proxy;
    // Las listas vacías (solo «auto» y «ninguna») llegan antes de abrir.
    final opened = tracks.video.any((t) => t.id != 'auto' && t.id != 'no');
    if (!opened || _subtitlesFor == video.id) return;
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
  Widget build(BuildContext context) => widget.child;
}

typedef DriveReadyBuilder = Widget Function(
  ContentItem item,
  List<ContentItem>? queue,
);

/// Va delante de cada reproductor del catálogo. Lo que no es de Drive pasa tal
/// cual; con un vídeo de Drive comprueba el permiso, pone la dirección local y
/// lo rodea de [DrivePlayerHost]. Si no se puede abrir dice por qué, y con el
/// permiso perdido deja volver a conectar ahí mismo.
class DrivePlayerGate extends StatefulWidget {
  const DrivePlayerGate({
    super.key,
    required this.item,
    required this.queue,
    required this.builder,
  });

  final ContentItem item;
  final List<ContentItem>? queue;
  final DriveReadyBuilder builder;

  /// Sustituibles en los tests.
  @visibleForTesting
  static Future<DriveService> Function() service = DriveService.instance;
  @visibleForTesting
  static Future<DriveStreamProxy> Function(DriveService service) proxy =
      (s) => DrivePlayback(s).proxy();

  @override
  State<DrivePlayerGate> createState() => _DrivePlayerGateState();
}

class _DrivePlayerGateState extends State<DrivePlayerGate> {
  late final bool _drive = DriveLink.isDrive(widget.item.url);
  DriveService? _service;
  DriveStreamProxy? _proxy;
  List<ContentItem> _items = const [];
  List<DriveVideo> _videos = const [];
  int _index = 0;
  DriveError? _error;

  @override
  void initState() {
    super.initState();
    if (_drive) unawaited(_open());
  }

  Future<void> _open() async {
    if (_error != null) setState(() => _error = null);
    try {
      final link = DriveLink.parse(widget.item.url);
      if (link == null) throw const DriveException(DriveError.notFound);
      final service = _service = await DrivePlayerGate.service();
      if (!link.byLink) {
        // Dice con claridad si hay que reconectar, en vez del error genérico
        // del reproductor. Con el testigo vigente no toca la red.
        await service.auth.accessToken(DriveGrant.library);
      }
      await service.library.load();
      final proxy = await DrivePlayerGate.proxy(service);
      if (!mounted) return;
      final queue = [
        for (final q in widget.queue ?? const <ContentItem>[])
          if (DriveLink.parse(q.url) != null) q,
      ];
      var index = queue.indexWhere((q) => q.id == widget.item.id);
      if (index < 0) {
        queue
          ..clear()
          ..add(widget.item);
        index = 0;
      }
      final links = [for (final q in queue) DriveLink.parse(q.url)!];
      final known = {for (final v in service.library.videos) v.id: v};
      setState(() {
        _proxy = proxy;
        _index = index;
        _items = [for (final q in queue) DrivePlayback.playable(q, proxy)];
        _videos = [
          for (final l in links)
            known[l.fileId] ??
                DriveVideo(
                  id: l.fileId,
                  fileName: l.fileName,
                  title: l.fileName,
                  byLink: l.byLink,
                ),
        ];
      });
    } on DriveException catch (e) {
      if (mounted) setState(() => _error = e.error);
    } catch (_) {
      if (mounted) setState(() => _error = DriveError.server);
    }
  }

  Future<void> _reconnect() async {
    if (!await parentalAllows(context, ParentalScope.sources) || !mounted) {
      return;
    }
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => DriveLibraryConnectScreen(service: _service!),
    ));
    if (ok == true && mounted) await _open();
  }

  @override
  Widget build(BuildContext context) {
    if (!_drive) return widget.builder(widget.item, widget.queue);
    final l = context.loc;
    final error = _error, proxy = _proxy;
    if (error != null) {
      final lost =
          error == DriveError.reconnect || error == DriveError.notConnected;
      return DrivePage(
        title: widget.item.name,
        child: RensiStateView.error(
          message: driveErrorText(l, error),
          actionLabel: lost ? l.drv_reconnect : null,
          onAction: lost ? _reconnect : _open,
          secondaryLabel: l.drv_back,
          onSecondary: () => Navigator.of(context).maybePop(),
        ),
      );
    }
    if (proxy == null) {
      return DrivePage(title: '', child: DriveBusy(label: l.drv_opening));
    }
    return DrivePlayerHost(
      proxy: proxy,
      items: _items,
      videos: _videos,
      index: _index,
      child: widget.builder(
        _items[_index],
        widget.queue == null ? null : _items,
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
