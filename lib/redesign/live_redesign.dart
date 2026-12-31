import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/focus_edge.dart';
import 'package:rensi_iptv/navigation/section_back.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/services/epg_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/epg_guide_sheet.dart';
import 'package:rensi_iptv/widgets/live/live_channel_pager.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';
import 'package:rensi_iptv/widgets/live/live_guide.dart';
import 'package:rensi_iptv/widgets/live/remote_list.dart';
import 'package:rensi_iptv/widgets/tv/tv_keyboard.dart';

/// «TV en vivo»: grupos → canales → ficha del canal.
///
/// Lee la base de datos por páginas ([LiveChannelSource]): cualquier grupo se
/// ve ENTERO, tenga 10 canales o 2.900. En TV son tres columnas; en el
/// teléfono, chips de grupo y una lista.
///
/// Cruceta: IZQUIERDA/DERECHA cambian de columna y cada una recuerda su sitio;
/// ATRÁS vuelve canal → grupo → raíl. Enfocar un grupo lo abre a los 150 ms;
/// enfocar un canal NUNCA reproduce: solo OK.
class LiveRedesign extends StatefulWidget {
  const LiveRedesign({
    super.key,
    required this.playlist,
    required this.onPlay,
    this.epgService,
    this.source,
  });

  final Playlist playlist;
  final void Function(ContentItem) onPlay;

  /// Null en M3U: no hay panel al que preguntar (queda la guía guardada).
  final EpgService? epgService;

  @visibleForTesting
  final LiveChannelSource? source;

  static const Duration groupDelay = Duration(milliseconds: 150);
  static const Duration detailDelay = Duration(milliseconds: 200);

  @override
  State<LiveRedesign> createState() => LiveRedesignState();
}

class LiveRedesignState extends State<LiveRedesign> {
  late final LiveChannelSource _source =
      widget.source ?? LiveChannelSource(widget.playlist);
  late final LiveGuide _guide =
      LiveGuide(playlistId: widget.playlist.id, service: widget.epgService);

  final RemoteListController _groupList = RemoteListController();
  final RemoteListController _channelList = RemoteListController();
  final FocusScopeNode _sideScope = FocusScopeNode(debugLabel: 'live:side');
  final FocusScopeNode _channelScope =
      FocusScopeNode(debugLabel: 'live:channels');
  final FocusScopeNode _detailScope = FocusScopeNode(debugLabel: 'live:detail');
  final FocusNode _filterButton = FocusNode(debugLabel: 'live:filter');
  final TextEditingController _filterField = TextEditingController();

  List<LiveGroup>? _groups;
  LiveGroup? _group;
  LiveChannelPager? _pager;
  Set<String> _favorites = const {};

  /// Fila recordada en cada grupo.
  final Map<String, int> _remembered = {};

  /// Grupo al que se vuelve al cerrar el filtro.
  String? _beforeFilter;
  bool _filtering = false;
  String _query = '';
  int _searchToken = 0;
  int _reloadToken = 0;

  ContentItem? _detail;
  Timer? _groupTimer, _detailTimer, _searchTimer;
  bool _active = true;

  /// El foco ya ha entrado alguna vez: abrir otro grupo no lo arrastra.
  bool _entered = false;
  final List<StreamSubscription<dynamic>> _subs = [];

  @visibleForTesting
  LiveChannelPager? get pager => _pager;

  @override
  void initState() {
    super.initState();
    _reload();
    for (final e in ['favorites_changed', 'history_changed']) {
      _subs.add(EventBus().on<dynamic>(e).listen((_) => _reload()));
    }
    _subs.add(EventBus()
        .on<dynamic>('catalogue_changed')
        .listen((_) => _reload(content: true)));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // El armazón apaga los tickers de las secciones ocultas: al volver se
    // releen los grupos (categorías ocultas o bloqueadas desde Ajustes).
    final active = TickerMode.of(context);
    if (active && !_active) _reload();
    _active = active;
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _groupTimer?.cancel();
    _detailTimer?.cancel();
    _searchTimer?.cancel();
    _pager?.dispose();
    _sideScope.dispose();
    _channelScope.dispose();
    _detailScope.dispose();
    _filterButton.dispose();
    _filterField.dispose();
    super.dispose();
  }

  // --- Datos ----------------------------------------------------------------

  Future<void> _reload({bool content = false}) async {
    final token = ++_reloadToken;
    List<LiveGroup> groups;
    try {
      groups = await _source.groups();
    } catch (_) {
      groups = const [];
    }
    if (!mounted || token != _reloadToken) return;
    final favorites =
        groups.where((g) => g.kind == LiveGroupKind.favorites).firstOrNull;
    final hadFocus = _channelScope.hasFocus;
    setState(() {
      _groups = groups;
      _favorites = {...?favorites?.ids};
      final current = _group;
      if (current == null) {
        _open(_initial(groups));
        return;
      }
      if (current.kind == LiveGroupKind.search) {
        if (content) unawaited(_runSearch());
        return;
      }
      final same = groups.where((g) => g.id == current.id).firstOrNull;
      if (same == null) {
        _open(_initial(groups));
      } else if (content || !_equivalent(same, current)) {
        // Conserva la ficha: quien acaba de quitar un favorito desde ella sigue
        // teniendo delante el botón para volver a ponerlo.
        _open(same, detail: _detail);
      }
    });
    if (hadFocus && (_pager?.length ?? 0) == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toSide();
      });
    }
  }

  static bool _equivalent(LiveGroup a, LiveGroup b) =>
      a.count == b.count &&
      a.locked == b.locked &&
      (a.ids ?? const []).join('\n') == (b.ids ?? const []).join('\n');

  /// Favoritos si hay alguno; si no, todos.
  static LiveGroup? _initial(List<LiveGroup> groups) =>
      groups
          .where((g) => g.kind == LiveGroupKind.favorites && g.count > 0)
          .firstOrNull ??
      groups.where((g) => g.kind == LiveGroupKind.all).firstOrNull;

  /// Dentro de un `setState`.
  void _open(LiveGroup? group, {ContentItem? detail}) {
    _groupTimer?.cancel();
    final old = _pager;
    old?.removeListener(_onPage);
    // Tras el fotograma: la lista que sale aún lo está leyendo.
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _group = group;
    _detail = detail;
    _pager = group == null || group.locked
        ? null
        : (LiveChannelPager(_source, group)..addListener(_onPage));
  }

  void _onPage() {
    if (!mounted) return;
    setState(() {
      _detail ??= _pager?.at(_remembered[_group?.id] ?? 0);
    });
  }

  void _selectGroup(LiveGroup group) {
    if (group.id == _group?.id) return;
    setState(() => _open(group));
  }

  /// Enfocar un grupo lo abre, pero no al pasar de largo.
  void _onGroupFocus(LiveGroup group) {
    _entered = true;
    _groupTimer?.cancel();
    _groupTimer = Timer(LiveRedesign.groupDelay, () {
      if (mounted) _selectGroup(group);
    });
  }

  Future<void> _enterGroup(LiveGroup group) async {
    if (group.locked) {
      if (!await parentalAllowsCategory(context, group.id.substring(2))) return;
      if (!mounted) return;
      await _reload();
      if (!mounted) return;
      group = _groups!.where((g) => g.id == group.id).firstOrNull ?? group;
    }
    _selectGroup(group);
    _toChannels();
  }

  void _onChannelFocus(int index) {
    final group = _group;
    if (group == null) return;
    _entered = true;
    _remembered[group.id] = index;
    _detailTimer?.cancel();
    _detailTimer = Timer(LiveRedesign.detailDelay, () {
      if (mounted) setState(() => _detail = _pager?.at(index));
    });
  }

  Future<void> _toggleFavorite(ContentItem item) async {
    final key = _key(item);
    final saved = await FavoritesRepository().toggleFavorite(item);
    if (!mounted) return;
    // Sin esperar a releer: la estrella responde a la pulsación.
    setState(() => _favorites = saved
        ? {..._favorites, key}
        : _favorites.where((id) => id != key).toSet());
  }

  static String _key(ContentItem item) => item.m3uItem?.id ?? item.id;

  bool _isFavorite(ContentItem item) => _favorites.contains(_key(item));

  void _openGuide(ContentItem item) {
    final live = item.liveStream;
    final channel = LiveGuide.guideId(item);
    if (channel == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EpgGuideSheet(
        channelId: channel,
        playlistId: widget.playlist.id,
        channelName: item.name,
        streamId: live?.streamId,
        hasArchive: live?.hasArchive ?? false,
        archiveDays: live?.tvArchiveDuration ?? 0,
        categoryId: live?.categoryId ?? item.m3uItem?.categoryId,
      ),
    );
  }

  // --- Filtro ---------------------------------------------------------------

  void _startFilter() {
    if (_filtering) return;
    setState(() {
      _filtering = true;
      _beforeFilter = _group?.id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sideScope.requestFocus();
    });
  }

  void _setQuery(String value) {
    setState(() => _query = value);
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 200), _runSearch);
  }

  Future<void> _runSearch() async {
    final token = ++_searchToken;
    if (_query.trim().isEmpty) {
      _restoreGroup();
      return;
    }
    final LiveGroup result;
    try {
      result = await _source.search(_query);
    } catch (_) {
      return;
    }
    if (!mounted || token != _searchToken) return;
    if (_group?.kind != LiveGroupKind.search) _beforeFilter = _group?.id;
    setState(() => _open(result));
  }

  void _restoreGroup() {
    if (_group?.kind != LiveGroupKind.search) return;
    final groups = _groups ?? const <LiveGroup>[];
    setState(() => _open(
        groups.where((g) => g.id == _beforeFilter).firstOrNull ??
            _initial(groups)));
  }

  void _closeFilter() {
    _searchTimer?.cancel();
    _searchToken++;
    _filterField.clear();
    setState(() {
      _filtering = false;
      _query = '';
    });
    _restoreGroup();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _filterButton.context != null) {
        _filterButton.requestFocus();
      }
    });
  }

  // --- Foco -----------------------------------------------------------------

  void _toChannels() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if ((_pager?.length ?? 0) > 0) {
        _channelList.focus();
      } else if (_channelScope.traversalDescendants.isNotEmpty) {
        // Grupo bloqueado: su botón de PIN.
        _channelScope.traversalDescendants.first.requestFocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _toSide() {
    if (_filtering) {
      _sideScope.requestFocus();
      return;
    }
    final i = _groups?.indexWhere((g) => g.id == _group?.id) ?? -1;
    if (i < 0) {
      _filterButton.requestFocus();
    } else {
      _groupList.focusIndex(i);
    }
  }

  void _toDetail() {
    if (_detail == null || _detailScope.traversalDescendants.isEmpty) return;
    _detailScope.requestFocus();
    if (_detailScope.focusedChild == null) {
      _detailScope.traversalDescendants.first.requestFocus();
    }
  }

  bool _onBack() {
    if (_detailScope.hasFocus) {
      _toChannels();
      return true;
    }
    if (_channelScope.hasFocus && ResponsiveHelper.isTenFoot(context)) {
      _toSide();
      return true;
    }
    if (_filtering || _query.isNotEmpty) {
      _closeFilter();
      return true;
    }
    return false;
  }

  /// Teclas hacia los lados en el borde de una columna sin [RemoteList].
  KeyEventResult _edgeKeys(KeyEvent event,
      {VoidCallback? onStart, VoidCallback? onEnd}) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final right = event.logicalKey == LogicalKeyboardKey.arrowRight;
    if (!right && event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final go = right != rtl ? onEnd : onStart;
    final focused = FocusManager.instance.primaryFocus;
    if (go == null || focused == null) return KeyEventResult.ignored;
    if (focusEdge(focused, toRight: right) is FocusEdgeNeighbour) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) go();
    return KeyEventResult.handled;
  }

  // --- Rótulos --------------------------------------------------------------

  String _name(LiveGroup g) => switch (g.kind) {
        LiveGroupKind.favorites => context.loc.nav_live_favorites,
        LiveGroupKind.recents => context.loc.nav_live_recents,
        LiveGroupKind.all => context.loc.nav_live_all,
        LiveGroupKind.search => context.loc.nav_live_results,
        LiveGroupKind.category => g.name,
      };

  static IconData? _icon(LiveGroup g) => switch (g.kind) {
        LiveGroupKind.favorites => RensiIcons.favoriteOn,
        LiveGroupKind.recents => RensiIcons.history,
        LiveGroupKind.all => RensiIcons.viewGrid,
        LiveGroupKind.search => RensiIcons.search,
        LiveGroupKind.category => g.locked ? RensiIcons.lock : null,
      };

  // --- Construcción ---------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return SectionBack(
      onBack: _onBack,
      child: RensiScreen(
        resizeToAvoidBottomInset: false,
        child: Builder(builder: (context) {
          if (_groups == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return LayoutBuilder(
            builder: (context, box) => ResponsiveHelper.useNavigationRail(context)
                ? _columns(context, box.maxWidth)
                : _phone(context),
          );
        }),
      ),
    );
  }

  Widget _columns(BuildContext context, double width) {
    final tv = ResponsiveHelper.isTenFoot(context);
    final m = RensiMetrics.of(context);
    final vertical = m.marginV;
    final detail = width >= 860;
    return SafeArea(
      left: false,
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: 16, end: m.marginH),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 208,
              child: FocusScope(
                node: _sideScope,
                child: _filtering && tv
                    ? _keyboardPanel(context, vertical)
                    : _groupsPanel(context, vertical, tv),
              ),
            ),
            const SizedBox(width: RensiSpace.s4),
            Expanded(
              flex: 320,
              child: FocusScope(
                node: _channelScope,
                child: _channelsPanel(
                  context,
                  EdgeInsets.symmetric(vertical: vertical),
                  touch: !tv,
                  onEnd: detail ? _toDetail : null,
                ),
              ),
            ),
            if (detail) ...[
              const SizedBox(width: RensiSpace.s4),
              Expanded(
                flex: 288,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: vertical),
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, e) => _edgeKeys(e, onStart: _toChannels),
                    child: FocusScope(
                      node: _detailScope,
                      child: _detail == null
                          ? const SizedBox.shrink()
                          : _ChannelDetail(
                              item: _detail!,
                              guide: _guide,
                              favorite: _isFavorite(_detail!),
                              onPlay: () => widget.onPlay(_detail!),
                              onFavorite: () => _toggleFavorite(_detail!),
                              onGuide: LiveGuide.guideId(_detail!) == null
                                  ? null
                                  : () => _openGuide(_detail!),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _groupsPanel(BuildContext context, double vertical, bool tv) {
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final groups = _groups!;
    final active = groups.indexWhere((g) => g.id == _group?.id);
    return Column(
      children: [
        SizedBox(height: vertical),
        if (tv)
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, e) {
              if (e is KeyUpEvent) return KeyEventResult.ignored;
              if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
                if (e is KeyDownEvent) _groupList.focusIndex(0);
                return KeyEventResult.handled;
              }
              if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
                return KeyEventResult.handled;
              }
              return _edgeKeys(e, onEnd: _toChannels);
            },
            child: RensiFocusable(
              key: const ValueKey('f:live:filter'),
              focusNode: _filterButton,
              reveal: const RensiReveal.none(),
              onPressed: _startFilter,
              fill: RensiColors.of(context).surface2,
              child: SizedBox(
                height: m.rowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: [
                    Icon(RensiIcons.search, size: m.iconSize),
                    const SizedBox(width: RensiSpace.s2),
                    Expanded(
                      child: Text(context.loc.nav_live_filter,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.body),
                    ),
                  ]),
                ),
              ),
            ),
          )
        else
          _filterTextField(context),
        const SizedBox(height: RensiSpace.s2),
        Expanded(
          child: RemoteList(
            controller: _groupList,
            initialIndex: active < 0 ? 0 : active,
            itemCount: groups.length,
            itemExtent: m.rowHeight,
            padding: EdgeInsets.only(bottom: vertical),
            onFocusIndex: tv ? (i) => _onGroupFocus(groups[i]) : null,
            onTop: tv ? _filterButton.requestFocus : null,
            onEnd: _toChannels,
            itemBuilder: (context, i, node) {
              final g = groups[i];
              final icon = _icon(g);
              return RensiFocusable(
                key: ValueKey('f:live:group:${g.id}'),
                focusNode: node,
                reveal: const RensiReveal.none(),
                selected: g.id == _group?.id,
                onPressed: () =>
                    tv ? unawaited(_enterGroup(g)) : unawaited(_tapGroup(g)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Builder(builder: (context) {
                    final tone = RensiTone.of(context);
                    return Row(children: [
                      if (icon != null) ...[
                        Icon(icon, size: 18, color: tone.secondary),
                        const SizedBox(width: RensiSpace.s2),
                      ],
                      Expanded(
                        child: Text(
                          _name(g),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: (g.id == _group?.id ? t.bodyStrong : t.body)
                              .copyWith(color: tone.primary),
                        ),
                      ),
                      const SizedBox(width: RensiSpace.s2),
                      Text('${g.count}',
                          style: t.label.copyWith(color: tone.tertiary)),
                    ]);
                  }),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Al tacto no hay foco que mover: solo se abre.
  Future<void> _tapGroup(LiveGroup group) async {
    if (group.locked) {
      await _enterGroup(group);
    } else {
      _selectGroup(group);
    }
  }

  Widget _keyboardPanel(BuildContext context, double vertical) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) => _edgeKeys(e, onEnd: _toChannels),
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(vertical: vertical),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 44,
              alignment: AlignmentDirectional.centerStart,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: RensiRadius.controlAll,
              ),
              child: Text(
                _query.isEmpty ? context.loc.nav_live_filter : _query,
                key: const ValueKey('live_query'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyLarge
                    .copyWith(color: _query.isEmpty ? c.text3 : c.text),
              ),
            ),
            const SizedBox(height: RensiSpace.s3),
            TvKeyboard(
              columns: 5,
              keyExtent: 33,
              onKey: (k) => _setQuery(_query + k),
              onBackspace: () => _query.isEmpty
                  ? _closeFilter()
                  : _setQuery(_query.substring(0, _query.length - 1)),
              onClear: () => _setQuery(''),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterTextField(BuildContext context) {
    final c = RensiColors.of(context);
    return SizedBox(
      height: 48,
      child: TextField(
        key: const ValueKey('live_filter_field'),
        controller: _filterField,
        onChanged: _setQuery,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: context.loc.nav_live_filter,
          prefixIcon: Icon(RensiIcons.search, color: c.text3),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(RensiIcons.close),
                  tooltip: context.loc.clear,
                  onPressed: () {
                    _filterField.clear();
                    _setQuery('');
                  },
                ),
          filled: true,
          fillColor: c.surface2,
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: RensiRadius.controlAll,
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  Widget _channelsPanel(BuildContext context, EdgeInsets padding,
      {required bool touch, VoidCallback? onEnd, double extent = 56}) {
    final group = _group;
    if (group != null && group.locked) return _lockedPanel(context, group);
    final pager = _pager;
    if (group == null || pager == null || pager.length == 0) {
      return _emptyPanel(context, group);
    }
    return RemoteList(
      key: ValueKey('channels:${group.id}'),
      controller: _channelList,
      initialIndex:
          (_remembered[group.id] ?? 0).clamp(0, pager.length - 1),
      autofocus: !touch && !_entered,
      itemCount: pager.length,
      itemExtent: extent,
      padding: padding,
      onFocusIndex: _onChannelFocus,
      onStart: touch && !ResponsiveHelper.useNavigationRail(context)
          ? null
          : _toSide,
      onEnd: onEnd,
      itemBuilder: (context, i, node) => _ChannelRow(
        key: ValueKey('f:live:channel:$i'),
        node: node,
        number: i + 1,
        item: pager.at(i),
        guide: _guide,
        touch: touch,
        favorite: pager.at(i) != null && _isFavorite(pager.at(i)!),
        onPlay: widget.onPlay,
        onFavorite: _toggleFavorite,
      ),
    );
  }

  Widget _lockedPanel(BuildContext context, LiveGroup group) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) => _edgeKeys(e, onStart: _toSide, onEnd: () {}),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(RensiIcons.lock, size: 40, color: c.text3),
            const SizedBox(height: RensiSpace.s3),
            Text(context.loc.nav_live_locked,
                textAlign: TextAlign.center,
                style: t.bodyLarge.copyWith(color: c.text2)),
            const SizedBox(height: RensiSpace.s4),
            RensiFocusable(
              key: const ValueKey('f:live:unlock'),
              onPressed: () => unawaited(_enterGroup(group)),
              fill: c.surface2,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Text(context.loc.nav_live_unlock, style: t.bodyStrong),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyPanel(BuildContext context, LiveGroup? group) {
    final loc = context.loc;
    final text = switch (group?.kind) {
      LiveGroupKind.favorites => loc.nav_live_fav_empty,
      LiveGroupKind.search => loc.nav_live_no_match(_query.trim()),
      _ => loc.no_channels,
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(RensiSpace.s5),
        child: Text(text,
            textAlign: TextAlign.center,
            style: RensiType.of(context)
                .bodyLarge
                .copyWith(color: RensiColors.of(context).text2)),
      ),
    );
  }

  // --- Teléfono -------------------------------------------------------------

  Widget _phone(BuildContext context) {
    final m = RensiMetrics.of(context);
    final groups = _groups!;
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(m.marginH, 4, m.marginH, 8),
          child: _filterTextField(context),
        ),
        SizedBox(
          height: 48,
          child: Row(children: [
            IconButton(
              icon: const Icon(RensiIcons.filter),
              tooltip: context.loc.categories,
              onPressed: () => _pickGroup(context),
            ),
            Expanded(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsetsDirectional.only(end: m.marginH),
                itemCount: groups.length,
                separatorBuilder: (_, __) => SizedBox(width: m.cardGap),
                itemBuilder: (context, i) {
                  final g = groups[i];
                  final icon = _icon(g);
                  final c = RensiColors.of(context);
                  final color = g.id == _group?.id ? c.onAccent : c.text2;
                  return ChoiceChip(
                    key: ValueKey('live_chip:${g.id}'),
                    avatar: icon == null
                        ? null
                        : Icon(icon, size: 18, color: color),
                    selectedColor: c.accentInk,
                    labelStyle: RensiType.of(context)
                        .label
                        .weight(600)
                        .copyWith(color: color),
                    showCheckmark: false,
                    label: Text(_name(g)),
                    selected: g.id == _group?.id,
                    onSelected: (_) {
                      if (_query.isNotEmpty) {
                        _filterField.clear();
                        _query = '';
                      }
                      unawaited(_tapGroup(g));
                    },
                  );
                },
              ),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: FocusScope(
            node: _channelScope,
            child: _channelsPanel(
              context,
              EdgeInsets.fromLTRB(m.marginH - 8, 0, m.marginH - 8, 16),
              touch: true,
              extent: 64,
            ),
          ),
        ),
      ],
    );
  }

  /// Lista de todos los grupos: con 60 categorías, los chips no bastan.
  Future<void> _pickGroup(BuildContext context) async {
    final groups = _groups!;
    final picked = await showModalBottomSheet<LiveGroup>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (context, scroll) => ListView.builder(
          controller: scroll,
          itemCount: groups.length,
          itemBuilder: (context, i) {
            final g = groups[i];
            return ListTile(
              leading: Icon(_icon(g) ?? RensiIcons.chevronEnd),
              title: Text(_name(g)),
              trailing: Text('${g.count}'),
              selected: g.id == _group?.id,
              onTap: () => Navigator.of(context).pop(g),
            );
          },
        ),
      ),
    );
    if (picked != null && mounted) await _tapGroup(picked);
  }
}

class _ChannelLogo extends StatelessWidget {
  const _ChannelLogo({required this.url, required this.size});
  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final empty = Icon(RensiIcons.liveOn, size: size * 0.5, color: c.text3);
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      padding: EdgeInsets.all(size * 0.05),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: RensiRadius.imageAll,
      ),
      child: url.isEmpty
          ? empty
          : CachedNetworkImage(
              imageUrl: url,
              // `contain`: un logo recortado deja de ser un logo.
              fit: BoxFit.contain,
              memCacheWidth:
                  (size * MediaQuery.devicePixelRatioOf(context)).round(),
              fadeInDuration: RensiMotion.image,
              placeholder: (_, __) => const SizedBox.shrink(),
              errorWidget: (_, __, ___) => empty,
            ),
    );
  }
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({
    super.key,
    required this.node,
    required this.number,
    required this.item,
    required this.guide,
    required this.favorite,
    required this.touch,
    required this.onPlay,
    required this.onFavorite,
  });

  final FocusNode node;
  final int number;

  /// Null mientras llega su página: la fila ya ocupa su sitio y recibe foco.
  final ContentItem? item;
  final LiveGuide guide;
  final bool favorite, touch;
  final void Function(ContentItem) onPlay;
  final void Function(ContentItem) onFavorite;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final item = this.item;
    final row = RensiFocusable(
      focusNode: node,
      reveal: const RensiReveal.none(),
      onPressed: item == null ? null : () => onPlay(item),
      onLongPress: item == null ? null : () => onFavorite(item),
      child: Builder(builder: (context) {
        final tone = RensiTone.of(context);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            SizedBox(
              width: 36,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('$number',
                    style: t.label.copyWith(color: tone.tertiary)),
              ),
            ),
            const SizedBox(width: RensiSpace.s2),
            _ChannelLogo(url: item?.imagePath ?? '', size: 40),
            const SizedBox(width: RensiSpace.s3),
            Expanded(
              child: item == null
                  ? Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                          width: 120,
                          height: 10,
                          decoration: BoxDecoration(
                              color: c.surface3,
                              borderRadius: BorderRadius.circular(3))),
                    )
                  : LiveGuideBuilder(
                      item: item,
                      guide: guide,
                      builder: (context, now, _, __) => Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  t.bodyStrong.copyWith(color: tone.primary)),
                          if (now != null)
                            Row(children: [
                              Expanded(
                                child: Text(now.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.label
                                        .copyWith(color: tone.secondary)),
                              ),
                              const SizedBox(width: RensiSpace.s2),
                              LiveProgressBar(
                                  value: now.progressAt(DateTime.now()),
                                  width: 48),
                            ]),
                        ],
                      ),
                    ),
            ),
            if (favorite && !touch)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Icon(RensiIcons.favoriteOn,
                    size: 16,
                    color: tone.gold,
                    semanticLabel: context.loc.nav_live_favorites),
              ),
            if (touch) const SizedBox(width: 48),
          ]),
        );
      }),
    );
    if (!touch || item == null) return row;
    // La estrella va fuera del enfocable: es otro botón, no parte de la fila.
    return Stack(children: [
      Positioned.fill(child: row),
      PositionedDirectional(
        end: 0,
        top: 0,
        bottom: 0,
        child: ExcludeFocus(
          child: IconButton(
            icon: Icon(
              favorite ? RensiIcons.favoriteOn : RensiIcons.favorite,
              color: favorite ? c.gold : c.text3,
            ),
            tooltip: favorite
                ? context.loc.nav_live_fav_remove
                : context.loc.nav_live_fav_add,
            onPressed: () => onFavorite(item),
          ),
        ),
      ),
    ]);
  }
}

/// Tercera columna: el canal enfocado, qué dan y qué se puede hacer.
class _ChannelDetail extends StatelessWidget {
  const _ChannelDetail({
    required this.item,
    required this.guide,
    required this.favorite,
    required this.onPlay,
    required this.onFavorite,
    required this.onGuide,
  });

  final ContentItem item;
  final LiveGuide guide;
  final bool favorite;
  final VoidCallback onPlay, onFavorite;
  final VoidCallback? onGuide;

  static String _time(BuildContext context, DateTime at) =>
      MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(at),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final loc = context.loc;

    Widget action(String id, IconData icon, String label, VoidCallback onTap) =>
        Padding(
          padding: const EdgeInsets.only(top: RensiSpace.s2),
          child: RensiFocusable(
            key: ValueKey('f:live:$id'),
            reveal: const RensiReveal.none(),
            onPressed: onTap,
            fill: c.surface2,
            child: SizedBox(
              height: m.buttonHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  Icon(icon, size: m.iconSize),
                  const SizedBox(width: RensiSpace.s3),
                  Expanded(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodyStrong),
                  ),
                ]),
              ),
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ClipRect(
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ChannelLogo(url: item.imagePath, size: 72),
                  const SizedBox(height: RensiSpace.s3),
                  Text(item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t.title.copyWith(color: c.text)),
                  const SizedBox(height: RensiSpace.s3),
                  LiveGuideBuilder(
                    item: item,
                    guide: guide,
                    // Se suma a `detailDelay`: pasar páginas deprisa no pide la
                    // guía de cada canal en el que se para un instante.
                    delay: const Duration(milliseconds: 150),
                    builder: (context, now, next, loaded) =>
                        _programmes(context, now, next, loaded),
                  ),
                ],
              ),
            ),
          ),
        ),
        action('watch', RensiIcons.play, loc.nav_live_watch, onPlay),
        action(
          'favorite',
          favorite ? RensiIcons.favoriteOn : RensiIcons.favorite,
          favorite ? loc.nav_live_fav_remove : loc.nav_live_fav_add,
          onFavorite,
        ),
        if (onGuide != null)
          action('guide', RensiIcons.guide, loc.epg_guide,
              onGuide!),
      ],
    );
  }

  Widget _programmes(
      BuildContext context, EpgEntry? now, EpgEntry? next, bool loaded) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final loc = context.loc;
    if (now == null && next == null) {
      return Text(loaded ? loc.nav_live_no_guide : '',
          style: t.body.copyWith(color: c.text3));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (now != null) ...[
          Text(
            '${loc.nav_live_now} · ${_time(context, now.start)} – ${_time(context, now.end)}',
            style: t.label.copyWith(color: c.text2),
          ),
          Text(now.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.bodyStrong.copyWith(color: c.text)),
          const SizedBox(height: 6),
          LiveProgressBar(value: now.progressAt(DateTime.now())),
          if (now.description.trim().isNotEmpty) ...[
            const SizedBox(height: RensiSpace.s2),
            Text(now.description.trim(),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(color: c.text2)),
          ],
        ],
        if (next != null) ...[
          const SizedBox(height: RensiSpace.s3),
          Text('${loc.nav_live_next} · ${_time(context, next.start)}',
              style: t.label.copyWith(color: c.text2)),
          Text(next.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.body.copyWith(color: c.text)),
        ],
      ],
    );
  }
}
