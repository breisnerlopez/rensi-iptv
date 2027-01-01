import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/screens/drive/drive_folder_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_library_connect_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_link_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_player_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_title_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_source.dart';
import 'package:rensi_iptv/services/event_bus.dart';

/// Lo mismo cuando aún no se tiene el servicio a mano: dar de alta la lista de
/// Drive, gestionarla o abrirla sin nada dentro todavía.
class DriveSourceScreen extends StatefulWidget {
  const DriveSourceScreen({super.key});

  @override
  State<DriveSourceScreen> createState() => _DriveSourceScreenState();
}

class _DriveSourceScreenState extends State<DriveSourceScreen> {
  final Future<DriveService> _service = DriveService.instance();

  @override
  Widget build(BuildContext context) => FutureBuilder<DriveService>(
        future: _service,
        builder: (context, s) => s.data == null
            ? DrivePage(title: '', child: DriveBusy(label: context.loc.drv_opening))
            : DriveLibraryScreen(service: s.data!),
      );
}

enum _Section { resume, movies, series, others }

/// «Google Drive» como fuente: seguir viendo, películas, series, otros vídeos
/// y explorador de carpetas.
class DriveLibraryScreen extends StatefulWidget {
  const DriveLibraryScreen({
    super.key,
    required this.service,
    this.onPlay,
    this.connectScreen,
  });

  final DriveService service;

  /// Sustituibles en los tests.
  final void Function(BuildContext context, DriveVideo video)? onPlay;
  final Widget Function(bool fullOnly)? connectScreen;

  @override
  State<DriveLibraryScreen> createState() => _DriveLibraryScreenState();
}

class _DriveLibraryScreenState extends State<DriveLibraryScreen> {
  _Section? _picked;
  List<WatchHistory> _resume = const [];
  StreamSubscription<void>? _historySub;

  DriveService get _service => widget.service;
  DriveLibrary get _library => _service.library;

  @override
  void initState() {
    super.initState();
    _service.addListener(_changed);
    _library.addListener(_changed);
    _historySub = EventBus()
        .on<Object?>('history_changed')
        .listen((_) => unawaited(_loadResume()));
    unawaited(_start());
  }

  @override
  void dispose() {
    _service.removeListener(_changed);
    _library.removeListener(_changed);
    _historySub?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    await _library.load();
    await _loadResume();
    if (_service.libraryReady &&
        _library.folders.isNotEmpty &&
        _library.isStale &&
        !_library.isIndexing) {
      unawaited(_library.reindex());
    }
  }

  Future<void> _loadResume() async {
    final rows = await DrivePlayback.continueWatching();
    if (mounted) setState(() => _resume = rows);
  }

  /// Con [all] se pide, en un paso, la lectura de todo el Drive: lo que hace
  /// falta para ver carpetas enteras.
  Future<void> _connect({bool all = false}) async {
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) =>
          widget.connectScreen?.call(all) ??
          DriveLibraryConnectScreen(service: _service, fullOnly: all),
    ));
    if (ok == true && mounted) {
      final links = _library.folders.where((f) => f.byLink);
      if (_service.picksFiles) {
        // Quien tenía carpetas enteras las conserva (el permiso mínimo no las
        // abre; vuelven al dar lectura de todo el Drive), y a su lado entra
        // «lo elegido en Google», que es lo que ahora sí se ve.
        await _library.setFolders([
          DriveFolderRef.picked,
          ..._library.wholeFolders,
          ...links,
        ]);
      } else if (!await _library.adoptPickedFolders()) {
        // Ya se lee todo: las carpetas marcadas en Google se recorren enteras;
        // si no había ninguna, se eligen aquí con el mando.
        if (mounted) await _chooseFolders();
      }
    }
  }

  /// El permiso mínimo no deja abrir carpetas: hay carpetas marcadas en
  /// Google, o no salió ni un vídeo de la cuenta.
  bool get _needsAll =>
      _service.picksFiles &&
      !_library.isIndexing &&
      (_blockedFolders.isNotEmpty || !_library.hasAccountVideos);

  /// Carpetas que el permiso mínimo no abre: las marcadas en Google y las que
  /// se eligieron cuando se leía todo el Drive.
  List<String> get _blockedFolders => !_service.picksFiles
      ? const []
      : [
          for (final f in _library.pickedFolders) f.name,
          for (final f in _library.wholeFolders) f.name,
        ];

  /// Leer el Drive entero solo se puede pedir con el cliente de escritorio:
  /// una compilación sin él no debe ofrecerlo.
  bool get _canGrantAll => _service.config.desktopClient.isConfigured;

  void _grantAll() => unawaited(_connect(all: true));

  Future<void> _addLink() async {
    await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => DriveLinkScreen(service: _service),
    ));
  }

  Future<void> _chooseFolders() async {
    // Con el permiso mínimo se elige en Google, no aquí.
    if (!_service.libraryConnected || _service.picksFiles) return _connect();
    // Con lectura de todo el Drive ya no vale «lo elegido en Google»: antes de
    // enseñar el explorador se cambia por lo que había detrás.
    await _library.dropPicked();
    if (!mounted) return;
    final chosen =
        await Navigator.of(context).push<DriveFolderChoice>(MaterialPageRoute(
      builder: (_) => DriveFolderScreen(service: _service, pick: true),
    ));
    if (chosen != null) {
      await _library.chooseFolders(chosen.folders,
          keepLooseFiles: chosen.keepLoose);
    }
  }

  /// Fuera de aquí Drive es una lista más: Inicio, Películas, Series y búsqueda.
  bool get _canOpenAsSource =>
      _library.videos.isNotEmpty && !DriveLink.isSource(AppState.currentPlaylist);

  Future<void> _openAsSource() async {
    final playlist = await DriveSource.ensure();
    if (!mounted) return;
    await context.read<PlaylistController>().openPlaylist(context, playlist);
  }

  void _browse() => !_service.libraryConnected
      ? unawaited(_connect())
      : unawaited(Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              DriveFolderScreen(service: _service, onPlay: widget.onPlay),
        ),
      ));

  void _play(DriveVideo v) {
    final play = widget.onPlay;
    if (play != null) return play(context, v);
    unawaited(openDriveVideo(context, _service, v));
  }

  void _openHistory(WatchHistory h) {
    final id = DrivePlayback.fileIdOf(h.streamId);
    final known = id == null ? null : _library.byId(id);
    if (known != null) return _play(known);
    unawaited(openDriveHistory(context, h));
  }

  void _openTitle(DriveVideo v, {DriveSeries? series}) =>
      unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => DriveTitleScreen(
          service: _service,
          video: v,
          series: series,
          onPlay: widget.onPlay,
        ),
      )));

  @override
  Widget build(BuildContext context) =>
      DrivePage(title: context.loc.drv_library_title, child: _body(context));

  Widget _body(BuildContext context) {
    final l = context.loc;
    if (!_library.isLoaded) return const SizedBox.shrink();
    if (!_service.libraryReady) {
      final again = _library.folders.isNotEmpty;
      return RensiStateView.empty(
        icon: RensiIcons.movies,
        title: again ? l.drv_reconnect : l.drv_library_title,
        message: again ? l.drv_err_reconnect : l.drv_library_intro,
        actionLabel: again ? l.drv_reconnect : l.drv_connect_action,
        onAction: _connect,
        secondaryLabel:
            _service.config.linksAvailable ? l.drv_link_action : null,
        onSecondary: _service.config.linksAvailable ? _addLink : null,
      );
    }
    if (_library.folders.isEmpty) {
      return RensiStateView.empty(
        icon: DriveIcons.folder,
        title: l.drv_choose_folders,
        message: l.drv_choose_folders_help,
        actionLabel: l.drv_choose_folders,
        onAction: _chooseFolders,
        secondaryLabel: l.drv_browse,
        onSecondary: _browse,
      );
    }
    if (_library.videos.isEmpty && _resume.isEmpty) {
      final p = _library.progress;
      if (p != null) return DriveBusy(label: _indexingText(context, p));
      final error = _library.error;
      if (error != null) {
        return RensiStateView.error(
          message: driveErrorText(l, error.error),
          onAction: _library.reindex,
          secondaryLabel: l.drv_choose_folders,
          onSecondary: _chooseFolders,
        );
      }
      if (_needsAll && !_canGrantAll) {
        final names = _blockedFolders;
        return RensiStateView.empty(
          icon: DriveIcons.folder,
          title: l.drv_pick_only_title,
          message: [
            if (names.isNotEmpty) l.drv_folders_blocked(names.join(', ')),
            l.drv_pick_only_body,
          ].join('\n'),
          actionLabel: l.drv_src_pick_more,
          onAction: _chooseFolders,
          secondaryLabel: l.drv_reindex,
          onSecondary: _library.reindex,
          messageLines: 7,
        );
      }
      if (_needsAll) {
        final names = _blockedFolders;
        return RensiStateView.empty(
          icon: DriveIcons.folder,
          title: l.drv_need_all_title,
          message: [
            if (names.isNotEmpty) names.join(', '),
            l.drv_need_all_body,
          ].join('\n'),
          actionLabel: l.drv_src_all,
          onAction: _grantAll,
          secondaryLabel: l.drv_src_pick_more,
          onSecondary: _chooseFolders,
          messageLines: 7,
        );
      }
      return RensiStateView.empty(
        title: l.drv_no_videos_title,
        message: _missingText(context) ?? l.drv_no_videos_body,
        actionLabel: l.drv_choose_folders,
        onAction: _chooseFolders,
        secondaryLabel: l.drv_reindex,
        onSecondary: _library.reindex,
      );
    }
    return _catalog(context);
  }

  Widget _catalog(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final movies = _library.movies;
    final series = _library.series;
    final others = _library.others;
    final sections = [
      if (_resume.isNotEmpty)
        (_Section.resume, l.drv_continue_watching, _resume.length),
      if (movies.isNotEmpty) (_Section.movies, l.drv_movies, movies.length),
      if (series.isNotEmpty) (_Section.series, l.drv_series, series.length),
      if (others.isNotEmpty) (_Section.others, l.drv_others, others.length),
    ];
    if (sections.isEmpty) return const SizedBox.shrink();
    final current = sections.any((s) => s.$1 == _picked)
        ? _picked!
        : sections.first.$1;

    final content = switch (current) {
      _Section.resume => _grid(context, 'resume', [
          for (final h in _resume)
            _Tile(
              id: h.streamId,
              title: h.title,
              poster: h.imagePath ?? '',
              progress: _progress(h),
              onPressed: () => _openHistory(h),
            ),
        ]),
      _Section.movies => _grid(context, 'movies', [
          for (final v in movies)
            _Tile(
              id: v.id,
              title: v.displayTitle,
              poster: v.poster,
              onPressed: () => _openTitle(v),
            ),
        ]),
      _Section.series => _grid(context, 'series', [
          for (final s in series)
            _Tile(
              id: s.key,
              title: s.title,
              poster: s.poster,
              onPressed: () => _openTitle(s.episodes.first, series: s),
            ),
        ]),
      _Section.others => _othersList(context, others),
    };

    final status = _library.isIndexing
        ? _indexingText(context, _library.progress!)
        : _library.error != null
            ? driveErrorText(l, _library.error!.error)
            : _blockedFolders.isNotEmpty &&
                    (_library.hasWholeFolders || !_canGrantAll)
                // Cuáles son; la salida está al lado («Dar lectura de todo mi
                // Drive» si esta compilación puede, «Elegir más en Google»).
                ? l.drv_folders_blocked(_blockedFolders.join(', '))
                : _needsAll && _canGrantAll
                    ? l.drv_need_all_title
                    : _needsAll
                        ? null
                        : _missingText(context);

    if (m.isTv) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: RensiPanelWidth.categories + m.marginH,
          child: RensiFocusZone(
            exits: const {TraversalDirection.right},
            child: RensiFocusMemory(
              id: 'drive:secciones',
              child: ListView(
                padding: EdgeInsets.fromLTRB(m.marginH, 0, 0, m.marginV),
                children: [
                  for (final (i, s) in sections.indexed)
                    RensiFocusMemorySlot(
                      itemId: s.$1,
                      child: RensiListRow(
                        key: ValueKey('f:drive:${s.$1.name}'),
                        title: s.$2,
                        value: '${s.$3}',
                        selected: s.$1 == current,
                        autofocus: i == 0,
                        onPressed: () => setState(() => _picked = s.$1),
                        onFocusChange: (f) {
                          if (f && _picked != s.$1) {
                            setState(() => _picked = s.$1);
                          }
                        },
                      ),
                    ),
                  const SizedBox(height: RensiSpace.s4),
                  for (final (id, icon, label, action) in _actions(context))
                    RensiFocusMemorySlot(
                      itemId: id,
                      child: RensiListRow(
                        key: ValueKey('f:drive:$id'),
                        title: label,
                        // El panel es estrecho: entero en dos líneas, no «…».
                        titleLines: 2,
                        icon: icon,
                        onPressed: action,
                      ),
                    ),
                  if (status != null) _statusLine(context, status),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: RensiSpace.s4),
        Expanded(
          child: RensiFocusZone(
            exits: const {TraversalDirection.left},
            child: content,
          ),
        ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: m.minTarget,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: m.marginH),
          itemCount: sections.length,
          separatorBuilder: (_, __) => const SizedBox(width: RensiSpace.s2),
          itemBuilder: (_, i) => RensiPill(
            key: ValueKey('f:drive:${sections[i].$1.name}'),
            label: sections[i].$2,
            count: '${sections[i].$3}',
            selected: sections[i].$1 == current,
            onPressed: () => setState(() => _picked = sections[i].$1),
          ),
        ),
      ),
      if (status != null)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: m.marginH),
          child: _statusLine(context, status),
        ),
      const SizedBox(height: RensiSpace.s3),
      Expanded(child: content),
      Padding(
        padding: EdgeInsets.fromLTRB(
            m.marginH, RensiSpace.s2, m.marginH, RensiSpace.s2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final (id, icon, label, action) in _actions(context))
              RensiIconButton(
                key: ValueKey('f:drive:$id'),
                icon: icon,
                label: label,
                onPressed: action,
              ),
          ],
        ),
      ),
    ]);
  }

  List<(String, IconData, String, VoidCallback)> _actions(
          BuildContext context) =>
      [
        if (_canOpenAsSource)
          (
            'abrir',
            RensiIcons.source,
            context.loc.drv_src_open,
            () => unawaited(_openAsSource())
          ),
        if (_needsAll && _canGrantAll)
          ('todo', DriveIcons.folderOpen, context.loc.drv_src_all, _grantAll),
        if (!_service.picksFiles)
          (
            'explorar',
            DriveIcons.folderOpen,
            context.loc.drv_browse,
            _browse
          ),
        (
          'carpetas',
          RensiIcons.edit,
          _service.picksFiles
              ? context.loc.drv_src_pick_more
              : context.loc.drv_choose_folders,
          () => unawaited(_chooseFolders())
        ),
        (
          'indexar',
          RensiIcons.refresh,
          context.loc.drv_reindex,
          () => unawaited(_library.reindex())
        ),
        if (_service.config.linksAvailable)
          (
            'enlace',
            RensiIcons.add,
            context.loc.drv_link_action,
            () => unawaited(_addLink())
          ),
      ];

  /// Antes de la primera respuesta de Google no hay nada que contar: «0
  /// carpetas, 0 vídeos» parecería el resultado.
  static String _indexingText(BuildContext context, DriveIndexProgress p) =>
      p.folders == 0 && p.videos == 0
          ? context.loc.drv_opening
          : context.loc.drv_indexing(p.folders, p.videos);

  /// Qué carpetas elegidas ya no existen, o null.
  String? _missingText(BuildContext context) {
    final names = [for (final f in _library.missingFolders) f.name];
    return names.isEmpty
        ? null
        : context.loc.drv_src_folders_gone(names.join(', '));
  }

  Widget _statusLine(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.all(RensiSpace.s3),
        child: Text(
          text,
          style: RensiType.of(context)
              .label
              .copyWith(color: RensiColors.of(context).text2),
        ),
      );

  static double? _progress(WatchHistory h) {
    final total = h.totalDuration?.inMilliseconds ?? 0;
    return total <= 0 ? null : (h.watchDuration?.inMilliseconds ?? 0) / total;
  }

  Widget _grid(BuildContext context, String id, List<_Tile> tiles) {
    final m = RensiMetrics.of(context);
    final reserve = 2 * RensiFocusSpec.reserveOf(context);
    final gap = m.cardGap - reserve;
    return RensiFocusMemory(
      id: 'drive:$id',
      child: LayoutBuilder(builder: (context, box) {
        final side = m.isTv ? 0.0 : m.marginH;
        final usable = box.maxWidth - side - m.marginH;
        final base = RensiPosterCard.sizeOf(context).width;
        final columns = ((usable + gap) / (base + gap)).floor().clamp(2, 12);
        final cell = (usable - gap * (columns - 1)) / columns;
        final width = cell - reserve;
        final size = RensiPosterCard.sizeOf(context, width: width);
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(side, 0, m.marginH, m.marginV),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: m.cardGap,
            mainAxisExtent: size.height,
          ),
          itemCount: tiles.length,
          itemBuilder: (context, i) {
            final t = tiles[i];
            return RensiFocusMemorySlot(
              itemId: t.id,
              child: RensiPosterCard(
                key: ValueKey('f:drive-titulo:${t.id}'),
                title: t.title,
                imageUrl: t.poster,
                width: width,
                progress: t.progress,
                onPressed: t.onPressed,
              ),
            );
          },
        );
      }),
    );
  }

  Widget _othersList(BuildContext context, List<DriveVideo> videos) {
    final m = RensiMetrics.of(context);
    return RensiFocusMemory(
      id: 'drive:others',
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(
            m.isTv ? 0 : m.marginH, 0, m.marginH, m.marginV),
        itemCount: videos.length,
        itemBuilder: (context, i) => RensiFocusMemorySlot(
          itemId: videos[i].id,
          child: RensiListRow(
            key: ValueKey('f:drive-titulo:${videos[i].id}'),
            icon: RensiIcons.movies,
            title: videos[i].title,
            subtitle: driveVideoFacts(context, videos[i]),
            onPressed: () => _play(videos[i]),
          ),
        ),
      ),
    );
  }
}

class _Tile {
  const _Tile({
    required this.id,
    required this.title,
    required this.poster,
    required this.onPressed,
    this.progress,
  });
  final Object id;
  final String title;
  final String poster;
  final double? progress;
  final VoidCallback onPressed;
}
