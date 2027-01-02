import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/recordings_screen.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/focus_edge.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/navigation/guide_bridge.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/navigation/resume_point.dart';
import 'package:rensi_iptv/navigation/mobile/section_categories.dart';
import 'package:rensi_iptv/navigation/section_back.dart';
import 'package:rensi_iptv/repositories/prefs/vivo_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_labels.dart';
import 'package:rensi_iptv/screens/epg/epg_actions.dart';
import 'package:rensi_iptv/screens/epg/epg_assign_screen.dart';
import 'package:rensi_iptv/screens/epg/epg_preview.dart';
import 'package:rensi_iptv/screens/live_stream/live_favorites_order_screen.dart';
import 'package:rensi_iptv/screens/live_stream/live_hidden_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/live/live_archive.dart';
import 'package:rensi_iptv/services/live/live_connections.dart';
import 'package:rensi_iptv/services/live/live_favorites.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/live/live_zap_queue.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/live/channel_number_pad.dart';
import 'package:rensi_iptv/widgets/live/live_channel_pager.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';
import 'package:rensi_iptv/widgets/epg_guide_sheet.dart';
import 'package:rensi_iptv/widgets/live/live_guide.dart';
import 'package:rensi_iptv/widgets/live/live_menus.dart';
import 'package:rensi_iptv/widgets/live/live_multi_source.dart';
import 'package:rensi_iptv/widgets/live/remote_list.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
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
    this.previewPlayer,
    this.playLastChannel = false,
  });

  final Playlist playlist;
  /// Abre el canal; si devuelve un futuro, termina al cerrarse el reproductor.
  final FutureOr<void> Function(ContentItem) onPlay;

  /// Null en M3U: no hay panel al que preguntar (queda la guía guardada).
  final EpgService? epgService;

  @visibleForTesting
  final LiveChannelSource? source;

  @visibleForTesting
  final EpgPreviewPlayer Function()? previewPlayer;

  /// La tecla «Live TV» del mando: lleva al último canal.
  static const String lastChannelEvent = 'live_last_channel';

  /// Pedido antes de que la sección existiera: lo atiende al cargar.
  static bool lastChannelWanted = false;

  static const Duration groupDelay = Duration(milliseconds: 150);
  /// Al abrir la app con «Último canal»: lo pone nada más cargar.
  final bool playLastChannel;

  static const Duration detailDelay = Duration(milliseconds: 200);

  /// Pausa tras la última cifra antes de saltar al canal.
  static const Duration digitsDelay = Duration(milliseconds: 1500);

  @override
  State<LiveRedesign> createState() => LiveRedesignState();
}

class LiveRedesignState extends State<LiveRedesign> {
  /// La de la lista activa o, con «Todas las fuentes», la que las junta.
  late LiveChannelSource _source =
      widget.source ?? LiveChannelSource(widget.playlist);
  late final LiveGuide _guide =
      LiveGuide(playlistId: widget.playlist.id, service: widget.epgService);

  /// Guía de las otras listas: solo la guardada. A sus paneles no se les
  /// pregunta canal a canal.
  final Map<String, LiveGuide> _otherGuides = {};

  List<Playlist> _playlists = const [];
  bool _allSources = false;
  bool _opening = false;

  late final EpgPreviewController _video = EpgPreviewController(
      player: widget.previewPlayer, resolve: _previewUrl);
  bool _previewOn = false;
  bool _covered = false;
  bool _background = false;
  late final AppLifecycleListener _life = AppLifecycleListener(
    onHide: () {
      _background = true;
      _syncPreview();
    },
    onShow: () {
      _background = false;
      _syncPreview();
    },
  );

  /// Enviando a otra TV: esa ya es una conexión.
  bool get _casting {
    try {
      return Provider.of<CastSenderController>(context, listen: false)
          .isCasting;
    } catch (_) {
      return false; // sin casting en el árbol (tests)
    }
  }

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

  /// Columna en la que está el foco, también mientras el reproductor la tapa.
  _Column _column = _Column.channels;

  /// Grupo enfocado que aún no se ha abierto (ver [LiveRedesign.groupDelay]).
  LiveGroup? _pendingGroup;

  /// La ficha es de antes de recargar: se cambia al llegar la página.
  bool _detailStale = false;

  /// Fila actual del grupo, para el contador.
  final ValueNotifier<int> _position = ValueNotifier(0);

  /// Cifras marcadas con el mando.
  final ValueNotifier<String> _digits = ValueNotifier('');
  Timer? _digitsTimer;

  /// Canal en el que se estaba cuando murió la app: «grupo\ncanal».
  late final List<String>? _resume =
      ResumePoint.takeFocus(widget.playlist.id, AppSection.live)?.split('\n');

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
    _life; // se registra una vez
    _reload();
    _loadPreview();
    for (final e in [
      'favorites_changed',
      'history_changed',
      LiveRecents.changedEvent,
    ]) {
      _subs.add(EventBus().on<dynamic>(e).listen((_) => _reload()));
    }
    for (final e in [
      'catalogue_changed',
      'backup_restored',
      LiveRules.changedEvent,
    ]) {
      _subs.add(EventBus()
          .on<dynamic>(e)
          .listen((_) => _reload(content: true)));
    }
    _subs.add(EventBus()
        .on<dynamic>(LiveRedesign.lastChannelEvent)
        .listen((_) => _focusLast()));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // El armazón apaga los tickers de las secciones ocultas: al volver se
    // releen los grupos (categorías ocultas o bloqueadas desde Ajustes).
    final active = TickerMode.of(context);
    if (active && !_active) {
      _reload();
      _loadPreview();
    }
    _active = active;
    _covered = ModalRoute.isCurrentOf(context) == false;
    _syncPreview();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _groupTimer?.cancel();
    _detailTimer?.cancel();
    _searchTimer?.cancel();
    _digitsTimer?.cancel();
    _position.dispose();
    _digits.dispose();
    _life.dispose();
    _video.dispose();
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
    final source = await _pickSource();
    if (!mounted || token != _reloadToken) return;
    // Otra fuente es otra identidad de canales y grupos.
    if (!identical(source, _source)) {
      _remembered.clear();
      content = true;
    }
    try {
      groups = await source.groups();
    } catch (_) {
      groups = const [];
    }
    if (!mounted || token != _reloadToken) return;
    _source = source;
    LiveGroup? resumed;
    if (_group == null) resumed = await _resumeGroup(groups);
    if (!mounted || token != _reloadToken) return;
    final favorites =
        groups.where((g) => g.kind == LiveGroupKind.favorites).firstOrNull;
    final hadFocus = _channelScope.hasFocus;
    setState(() {
      _groups = groups;
      _favorites = {...?favorites?.ids};
      final current = _group;
      if (current == null) {
        _open(resumed ?? _initial(groups));
        if (widget.playLastChannel) unawaited(_playLast(groups));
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
        // teniendo delante el botón para volver a ponerlo. En otro caso es la
        // del canal enfocado, que puede haber cambiado de sitio.
        _open(same, detail: _detail);
        _detailStale = _column != _Column.detail;
      }
    });
    if (LiveRedesign.lastChannelWanted) unawaited(_focusLast());
    if (hadFocus && (_pager?.length ?? 0) == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toSide();
      });
    }
  }

  Future<LiveChannelSource> _pickSource() async {
    if (widget.source != null) return _source;
    try {
      _playlists = await PlaylistService.getPlaylists();
      _allSources = _playlists.length > 1 && await liveAllSources.read();
    } catch (_) {
      _allSources = false;
    }
    final now = _source;
    if (!_allSources) {
      return now is LiveMultiSource ? LiveChannelSource(widget.playlist) : now;
    }
    return now is LiveMultiSource && now.covers(_playlists)
        ? now
        : LiveMultiSource(widget.playlist, _playlists);
  }

  LiveGuide _guideOf(ContentItem item) {
    final id = _source.playlistOf(item).id;
    return id == widget.playlist.id
        ? _guide
        : _otherGuides[id] ??= LiveGuide(playlistId: id);
  }

  static bool _equivalent(LiveGroup a, LiveGroup b) =>
      a.count == b.count &&
      a.locked == b.locked &&
      a.pinned == b.pinned &&
      (a.ids ?? const []).join('\n') == (b.ids ?? const []).join('\n');

  /// Favoritos si hay alguno; si no, todos.
  static LiveGroup? _initial(List<LiveGroup> groups) =>
      groups
          .where((g) => g.kind == LiveGroupKind.favorites && g.count > 0)
          .firstOrNull ??
      groups.where((g) => g.kind == LiveGroupKind.all).firstOrNull;

  Future<void> _playLast(List<LiveGroup> groups) async {
    final recents =
        groups.where((g) => g.kind == LiveGroupKind.recents).firstOrNull;
    if (recents == null) return;
    try {
      final last = (await _source.page(recents, 0, limit: 1)).firstOrNull;
      // Si algo se abrió antes (un enlace del Inicio de Android), manda eso.
      if (last == null ||
          !mounted ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      await _play(last);
    } catch (_) {
      // Queda En vivo, con ese canal el primero de Recientes.
    }
  }

  /// El grupo de la sesión anterior, con su canal ya anotado.
  Future<LiveGroup?> _resumeGroup(List<LiveGroup> groups) async {
    final saved = _resume;
    if (saved == null || saved.length != 2) return null;
    final group = groups.where((g) => g.id == saved.first).firstOrNull;
    if (group == null || group.locked || group.count == 0) return null;
    try {
      _remembered[group.id] =
          await _source.indexOfId(group, saved.last) ?? 0;
    } catch (_) {
      return null;
    }
    return group;
  }

  /// Dentro de un `setState`.
  void _open(LiveGroup? group, {ContentItem? detail}) {
    _groupTimer?.cancel();
    _pendingGroup = null;
    _detailStale = false;
    if (group?.id != _group?.id) {
      _position.value = _remembered[group?.id] ?? 0;
      // La lista que tenía el foco desaparece con su grupo: que no se quede en
      // el aire.
      if (_channelScope.hasFocus) _toChannels();
    }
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
    // Las filas se enteran solas ([_PagedRow]). Rehacer la pantalla entera por
    // cada página se notaba al bajar deprisa.
    if (!mounted || (_detail != null && !_detailStale)) return;
    setState(() {
      final focused = _pager?.at(_remembered[_group?.id] ?? 0);
      if (focused == null) return;
      _detail = focused;
      _detailStale = false;
    });
    _syncPreview();
  }

  void _selectGroup(LiveGroup group) {
    if (group.id == _group?.id) return;
    setState(() => _open(group));
  }

  /// Enfocar un grupo lo abre, pero no al pasar de largo.
  void _onGroupFocus(LiveGroup group) {
    _entered = true;
    _lastGroup ??= _group?.id;
    _column = _Column.side;
    _groupTimer?.cancel();
    _pendingGroup = group;
    _groupTimer = Timer(LiveRedesign.groupDelay, _openPending);
  }

  /// El grupo que había al entrar en la columna. Quien la sube hasta «Filtrar
  /// canales» pasa por los de encima, y no por eso los ha elegido.
  String? _lastGroup;

  void _toFilterButton() {
    _groupTimer?.cancel();
    _pendingGroup = null;
    final before =
        _groups?.where((g) => g.id == _lastGroup && !g.locked).firstOrNull;
    if (before != null) _selectGroup(before);
    _filterButton.requestFocus();
  }

  /// Abre ya el grupo enfocado, sin esperar al reposo.
  void _openPending() {
    _groupTimer?.cancel();
    final group = _pendingGroup;
    _pendingGroup = null;
    if (mounted && group != null) _selectGroup(group);
  }

  Future<void> _enterGroup(LiveGroup group) async {
    if (group.locked) {
      if (!await parentalAllowsCategory(context, group.categoryId)) return;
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
    if (_channelScope.hasFocus) _column = _Column.channels;
    _remembered[group.id] = index;
    _position.value = index;
    _pager?.warm(index);
    _detailTimer?.cancel();
    _detailTimer = Timer(LiveRedesign.detailDelay, () {
      if (!mounted) return;
      final item = _pager?.at(index);
      setState(() {
        _detail = item ?? _detail;
        _detailStale = item == null;
      });
      _syncPreview();
      if (item != null && group.kind != LiveGroupKind.search) {
        ResumePoint.rememberFocus(widget.playlist.id, AppSection.live,
            '${group.id}\n${_key(item)}');
      }
    });
  }

  /// El canal recordado cambió de puesto al recargar el grupo.
  void _onChannelMoved(int index) {
    final id = _group?.id;
    if (id != null) _remembered[id] = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _position.value = index;
    });
  }

  // --- Último canal ---------------------------------------------------------

  LiveGroup? get _recents =>
      _groups?.where((g) => g.kind == LiveGroupKind.recents).firstOrNull;

  /// Foco en el último canal visto, sin reproducirlo.
  Future<void> _focusLast() async {
    // Aún cargando: lo repite `_reload` al terminar.
    if (_groups == null) return;
    LiveRedesign.lastChannelWanted = false;
    final (at, _) = await _lastChannel();
    final recents = _recents;
    if (!mounted || recents == null) return;
    if (_filtering) _closeFilter();
    _remembered[recents.id] = at;
    setState(() => _open(recents));
    _channelList.moveTo(at);
    _toChannels();
  }

  /// El último canal de este aparato y su puesto en «Recientes». Tras restaurar
  /// una copia no lo hay, o no es el primero de la lista que llegó con ella.
  Future<(int, ContentItem?)> _lastChannel() async {
    final recents = _recents;
    if (recents == null) return (0, null);
    try {
      final own = await LiveRecents.last();
      final items = await _source.page(recents, 0, limit: recents.count);
      final at = items.indexWhere((i) =>
          (_source.playlistOf(i).id, LiveRules.keyOf(i)) == own);
      return at < 0 ? (0, items.firstOrNull) : (at, items[at]);
    } catch (_) {
      return (0, null);
    }
  }

  // --- Menús ----------------------------------------------------------------

  Future<void> _channelMenu(ContentItem item, {BuildContext? anchor}) async {
    final rules = _source.rulesOf(item);
    final locked = rules.isLocked(item);
    final days = LiveArchive.daysOf(item);
    // Ya se preguntó para pintar la fila: sale de la guía guardada o de la
    // caché, no cuesta otra petición.
    final now = days == 0 || rules.asksPin(item)
        ? null
        : (await _guideOf(item).upcoming(item, wanted: () => false))
            .where((e) => e.isLiveAt(DateTime.now()))
            .firstOrNull;
    if (!mounted) return;
    final group = _group;
    final action = await showLiveChannelMenu(
      anchor != null && anchor.mounted ? anchor : context,
      name: item.name,
      favorite: _isFavorite(item),
      locked: locked,
      canStartOver: now != null,
      hasArchive: days > 0,
      group: group?.kind,
      canOrder: (group?.count ?? 0) > 1,
    );
    if (action == null || !mounted) return;
    final playlist = _source.playlistOf(item);
    final key = LiveRules.keyOf(item);
    switch (action) {
      case LiveChannelAction.watch:
        await _play(item);
      case LiveChannelAction.favorite:
        await _toggleFavorite(item);
      case LiveChannelAction.fromStart:
        await _playArchive(item, EpgProgramme.fromEntry(now!));
      case LiveChannelAction.rewind:
        final minutes = await chooseLiveRewind(context, days);
        if (minutes == null || !mounted) return;
        final at = epgSeconds(DateTime.now());
        await _playArchive(
            item,
            EpgProgramme(
                start: at - minutes * 60, end: at, title: item.name));
      case LiveChannelAction.schedule:
        await _schedule(item);
      case LiveChannelAction.orderFavorites:
        await _orderFavorites(playlist);
      case LiveChannelAction.removeRecent:
        await _removeRecent(item);
      case LiveChannelAction.assignGuide:
        final m3u = item.m3uItem;
        await openEpgAssign(
            context,
            playlist,
            EpgChannelRef(
              id: LiveFavorites.idOf(item),
              key: key,
              name: item.name,
              guideId: item.liveStream?.epgChannelId ?? m3u?.tvgId ?? '',
              logo: item.imagePath,
              category: item.liveStream?.categoryId ?? m3u?.categoryId,
            ));
      case LiveChannelAction.lock:
        if (locked) {
          if (!await showParentalPinDialog(context)) return;
        } else if (!await preparePinForLock(context)) {
          return;
        }
        await LiveRules.setLocked(playlist.id, [key], !locked);
        _afterLock(!locked, playlist.id);
      case LiveChannelAction.hide:
        await LiveRules.setHidden(playlist.id, [key], true);
        if (mounted) {
          RensiToast.show(context, context.loc.vivo_channel_hidden,
              icon: RensiIcons.hide);
        }
    }
  }

  void _afterLock(bool locked, String playlistId) {
    // Un candado recién puesto cierra ya, no en el próximo arranque.
    if (locked) ParentalService.instance.relock();
    EventBus().emit(LiveRules.changedEvent, playlistId);
    if (!mounted) return;
    RensiToast.show(
        context,
        locked
            ? context.loc.vivo_locked_done
            : context.loc.vivo_unlocked_done,
        icon: locked ? RensiIcons.lock : RensiIcons.unlock);
  }

  Future<void> _removeRecent(ContentItem item) async {
    final playlist = _source.playlistOf(item);
    // La primera vez «Recientes» sale del historial: se copia antes de quitar.
    if (await LiveRecents.read(playlist.id) == null) {
      final recents = _recents;
      if (recents == null) return;
      final all = await _source.page(recents, 0, limit: recents.count);
      for (final other in all.reversed) {
        await LiveRecents.add(_source.playlistOf(other).id, other);
      }
    }
    await LiveRecents.remove(playlist.id, LiveRules.keyOf(item));
  }

  Future<void> _schedule(ContentItem item) async {
    final playlist = _source.playlistOf(item);
    final m3u = item.m3uItem;
    final days = LiveArchive.daysOf(item);
    final tv = ResponsiveHelper.isTenFoot(context);
    if (!await _allowed(item) || !mounted) return;
    await _onPlaylistOf(
      item,
      () => remoteNavigable(context, () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        constraints: BoxConstraints(
          maxWidth: RensiPanelWidth.tabletSheet +
              (tv ? 2 * RensiMetrics.tv.marginH : 0),
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        builder: (sheet) => EpgGuideSheet(
          channelId: item.liveStream?.epgChannelId ?? m3u?.tvgId ?? '',
          channelKey: EpgChannels.keyOf(item),
          playlistId: playlist.id,
          channelName: item.name,
          streamId: item.liveStream?.streamId,
          archiveId: LiveFavorites.idOf(item),
          hasArchive: days > 0,
          archiveDays: days,
          categoryId: item.liveStream?.categoryId ?? m3u?.categoryId,
          onWatch: () {
            Navigator.of(sheet).pop();
            unawaited(_play(item));
          },
        ),
      )),
    );
  }

  /// PIN del canal, para lo que enseña qué emite sin abrirlo.
  Future<bool> _allowed(ContentItem item) async =>
      !_source.rulesOf(item).asksPin(item) || await showParentalPinDialog(context);

  Future<void> _orderFavorites(Playlist playlist) async {
    final favorites = _groups
        ?.where((g) => g.kind == LiveGroupKind.favorites)
        .firstOrNull;
    if (favorites == null) return;
    final items = [
      for (final i
          in await _source.page(favorites, 0, limit: favorites.count))
        if (_source.playlistOf(i).id == playlist.id) i,
    ];
    if (!mounted || items.length < 2) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) =>
            LiveFavoritesOrderScreen(playlist: playlist, items: items)));
  }

  Future<void> _groupMenu([LiveGroup? on, BuildContext? anchor]) async {
    final group = on ?? _group;
    final (_, last) = await _lastChannel();
    final lockedNow = await UserPreferences.getLockedCategories();
    if (!mounted) return;
    final category = group?.categoryId;
    final locked = lockedNow.contains(category);
    final playlist = group?.playlist ?? widget.playlist;
    final favorites = _groups
        ?.where((g) => g.kind == LiveGroupKind.favorites)
        .firstOrNull;
    final wide = ResponsiveHelper.isTenFoot(context);
    final action = await showLiveGroupMenu(
      anchor != null && anchor.mounted ? anchor : context,
      title: category == null ? context.loc.vivo_options : group!.name,
      group: group,
      locked: locked,
      lastChannel: last?.name,
      canOrderFavorites: (favorites?.count ?? 0) > 1,
      preview: wide ? _previewOn : null,
      allSources: _playlists.length > 1 ? _allSources : null,
      recordings: DvrService.instance.offered,
    );
    if (action == null || !mounted) return;
    switch (action) {
      case LiveGroupAction.recordings:
        await Navigator.of(context).push<void>(MaterialPageRoute(
            settings: const RouteSettings(name: 'grabaciones'),
            builder: (_) => const RecordingsScreen()));
      case LiveGroupAction.lastChannel:
        await _play(last!);
      case LiveGroupAction.pin:
        await LiveRules.setPinned(playlist.id, category!, !group!.pinned);
      case LiveGroupAction.lock:
        if (locked) {
          if (!await showParentalPinDialog(context)) return;
        } else if (!await preparePinForLock(context)) {
          return;
        }
        await UserPreferences.setLockedCategories([
          for (final id in lockedNow)
            if (id != category) id,
          if (!locked) category!,
        ]);
        _afterLock(!locked, playlist.id);
      case LiveGroupAction.hide:
        await UserPreferences.setHiddenCategories(
            {...await UserPreferences.getHiddenCategories(), category!}
                .toList());
        EventBus().emit(LiveRules.changedEvent, playlist.id);
        if (mounted) {
          RensiToast.show(context, context.loc.vivo_group_hidden,
              icon: RensiIcons.hide);
        }
      case LiveGroupAction.sortChannels:
        final rules = await LiveRules.load(playlist.id);
        if (!mounted) return;
        final numbers = await LiveChannelSource(playlist).hasNumbers();
        if (!mounted) return;
        final v = await chooseLiveChannelOrder(context, rules.channelOrder,
            numbers: numbers);
        if (v != null) await LiveRules.setChannelOrder(playlist.id, v);
      case LiveGroupAction.sortGroups:
        final rules = await LiveRules.load(playlist.id);
        if (!mounted) return;
        final v = await chooseLiveGroupOrder(context, rules.groupOrder);
        if (v != null) await LiveRules.setGroupOrder(playlist.id, v);
      case LiveGroupAction.orderFavorites:
        await _orderFavorites(playlist);
      case LiveGroupAction.hidden:
        final source = _source;
        await Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => LiveHiddenScreen(source: source, playlistIds: {
                  if (_allSources)
                    for (final p in _playlists) p.id
                  else
                    widget.playlist.id,
                })));
      case LiveGroupAction.preview:
        final on = !_previewOn;
        await UserPreferences.setEpgPreview(on);
        final max = await LiveConnections.max(widget.playlist);
        if (!mounted) return;
        setState(() => _previewOn = on);
        _syncPreview();
        if (on && (max ?? 1) == 1) {
          RensiToast.show(context, context.loc.vivo_preview_single,
              icon: RensiIcons.info);
        }
      case LiveGroupAction.allSources:
        await liveAllSources.write(!_allSources);
        await _reload(content: true);
    }
  }

  // --- Ir a un canal --------------------------------------------------------

  void _page(int direction) {
    final now = _channelList.current;
    if (now != null) {
      _channelList.moveTo(now + direction * _channelList.pageRows);
    }
  }

  Future<void> _goToNumber(int number) async {
    final group = _group;
    if (group == null) return;
    int? at;
    try {
      at = await _source.indexOfNumber(group, number);
    } catch (_) {
      return;
    }
    if (!mounted || group.id != _group?.id) return;
    if (at == null) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(context.loc.nav_live_no_number(number))));
      return;
    }
    _channelList.moveTo(at);
    _toChannels();
  }

  Future<void> _askNumber() async {
    final group = _group;
    if (group == null) return;
    final number = await showChannelNumberPad(context);
    if (number != null && mounted) await _goToNumber(number);
  }

  static final Map<LogicalKeyboardKey, int> _digitKeys = {
    for (final (i, k) in const [
      LogicalKeyboardKey.digit0, LogicalKeyboardKey.digit1, //
      LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
    ].indexed)
      k: i,
    for (final (i, k) in const [
      LogicalKeyboardKey.numpad0, LogicalKeyboardKey.numpad1, //
      LogicalKeyboardKey.numpad2, LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4, LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6, LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8, LogicalKeyboardKey.numpad9,
    ].indexed)
      k: i,
  };

  /// Cifras del mando («123» o teclas propias): atajo de «Ir al número». Y MENÚ.
  KeyEventResult _onDigit(FocusNode _, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.contextMenu &&
        ResponsiveHelper.isTenFoot(context)) {
      // Una fila enfocada ya la ha usado; aquí llega desde la ficha y desde
      // los botones.
      if (event is KeyDownEvent) {
        final item = _detail;
        unawaited(_detailScope.hasFocus && item != null
            ? _channelMenu(item)
            : _groupMenu());
      }
      return KeyEventResult.handled;
    }
    // Tecla GUÍA: en el canal que se está mirando, no en el primero.
    if (event.logicalKey == LogicalKeyboardKey.guide) {
      if (event is KeyDownEvent) _openGuide(_detail);
      return KeyEventResult.handled;
    }
    final digit = _digitKeys[event.logicalKey];
    if (digit == null || _filtering || !ResponsiveHelper.isTenFoot(context)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && _digits.value.length < 5) {
      _digits.value += '$digit';
      _digitsTimer?.cancel();
      _digitsTimer = Timer(LiveRedesign.digitsDelay, () {
        final number = int.tryParse(_digits.value);
        _digits.value = '';
        if (mounted && number != null) unawaited(_goToNumber(number));
      });
    }
    return KeyEventResult.handled;
  }

  Future<void> _toggleFavorite(ContentItem item) async {
    final key = _key(item);
    final saved = await _source.toggleFavorite(item);
    if (!mounted) return;
    // Sin esperar a releer: la estrella responde a la pulsación.
    setState(() => _favorites = saved
        ? {..._favorites, key}
        : _favorites.where((id) => id != key).toSet());
  }

  final Map<String, GlobalKey> _touchLists = {};

  String _key(ContentItem item) => _source.idOf(item);

  bool _isFavorite(ContentItem item) => _favorites.contains(_key(item));

  void _openGuide([ContentItem? item]) => unawaited(_onPlaylistOf(
      item, () => GuideBridge.open(context, channel: item)));

  // --- Reproducir -----------------------------------------------------------

  /// [run] con la lista de [item] como activa; al terminar vuelve la de antes.
  /// Lo que se guarde mientras (historial, favoritos) es de la lista correcta.
  Future<void> _onPlaylistOf(
      ContentItem? item, FutureOr<void> Function() run) async {
    final previous = AppState.currentPlaylist;
    final own = item == null ? null : _source.playlistOf(item);
    if (own == null || previous == null || own.id == previous.id) {
      await run();
      return;
    }
    final service = GlobalSearchService()..repointTo(own);
    try {
      await run();
    } finally {
      service.repointTo(previous);
    }
  }

  Future<void> _play(ContentItem item) => _launch(item, () {
        LiveZapQueue.openingFrom(_source, _group);
        return widget.onPlay(item);
      });

  /// Todo lo que abre un reproductor pasa por aquí: suelta antes la vista
  /// previa, que es la misma conexión y el mismo descodificador.
  Future<void> _launch(
      ContentItem item, FutureOr<void> Function() run) async {
    if (_opening) return;
    _opening = true;
    try {
      // También si ya no se ve: puede estar aún cerrándose.
      if (_previewOn) {
        final max = await LiveConnections.max(_source.playlistOf(item)) ?? 1;
        // Con una sola conexión hay que esperar a que la suelte de verdad: si
        // no, el panel rechaza la segunda (o castiga la cuenta).
        await _video.release(within: Duration(seconds: max > 1 ? 2 : 6));
        if (!mounted) return;
        if (max <= 1 && _video.isOpen) {
          RensiToast.show(context, context.loc.vivo_preview_busy,
              isError: true);
          return;
        }
      }
      await _onPlaylistOf(item, run);
    } finally {
      LiveZapQueue.openingFrom(null);
      _opening = false;
      if (mounted) _syncPreview();
    }
  }

  Future<void> _playArchive(ContentItem item, EpgProgramme programme) =>
      _launch(
          item,
          () => epgPlayArchive(
                context,
                streamId: LiveFavorites.idOf(item),
                programme: programme,
                categoryId:
                    item.liveStream?.categoryId ?? item.m3uItem?.categoryId,
                playlist: _source.playlistOf(item),
                channelKey: EpgChannels.keyOf(item),
              ));

  // --- Vista previa ---------------------------------------------------------

  Future<void> _loadPreview() async {
    final on = await UserPreferences.getEpgPreview();
    if (!mounted || on == _previewOn) return;
    setState(() => _previewOn = on);
    _syncPreview();
  }

  void _syncPreview() {
    if (!mounted) return;
    final item = _detail;
    final show = _previewOn &&
        !_opening &&
        _active &&
        !_covered &&
        !_background &&
        !_casting &&
        !_filtering &&
        !_detailStale &&
        item != null &&
        ResponsiveHelper.isTenFoot(context) &&
        !_source.rulesOf(item).asksPin(item);
    _video.want(show ? _key(item) : null);
  }

  Future<String?> _previewUrl(String key) async {
    final item = _detail;
    if (item == null || _key(item) != key) return null;
    return await LiveConnections.mayPreview(_source.playlistOf(item))
        ? item.url
        : null;
  }

  // --- Filtro ---------------------------------------------------------------

  void _startFilter() {
    if (_filtering) return;
    unawaited(_video.release());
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
    _lastGroup = null;
    // DERECHA antes de que el grupo enfocado se abra: se abre ya. Si no, el
    // foco entraba en los canales del grupo anterior y se perdía con ellos.
    _openPending();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if ((_pager?.length ?? 0) > 0) {
        _channelList.focus();
      } else if (_channelScope.traversalDescendants.isNotEmpty) {
        // Grupo bloqueado: su botón de PIN.
        _channelScope.traversalDescendants.first.requestFocus();
      } else if (_channelScope.hasFocus) {
        _toSide();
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
    _column = _Column.detail;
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
        LiveGroupKind.all =>
          g.playlist == null ? context.loc.nav_live_all : g.name,
        LiveGroupKind.search => context.loc.nav_live_results,
        LiveGroupKind.category => g.name,
      };

  static IconData? _icon(LiveGroup g) => switch (g.kind) {
        LiveGroupKind.favorites => RensiIcons.favoriteOn,
        LiveGroupKind.recents => RensiIcons.history,
        LiveGroupKind.all =>
          g.playlist == null ? RensiIcons.viewGrid : RensiIcons.source,
        LiveGroupKind.search => RensiIcons.search,
        LiveGroupKind.category => g.locked
            ? RensiIcons.lock
            : g.pinned
                ? RensiIcons.chevronUp
                : null,
      };

  // --- Botones del mando ----------------------------------------------------

  late final Map<RensiAction, RemoteActionHandler> _remoteActions = {
    RensiAction.listStart: (_) => _remoteJump(0),
    RensiAction.listEnd: (_) => _remoteJump((_pager?.length ?? 0) - 1),
    RensiAction.toggleMyList: (_) {
      // La ficha tarda un instante en seguir al foco: manda la fila.
      final item = _channelScope.hasFocus
          ? _pager?.at(_channelList.current ?? 0)
          : _detailScope.hasFocus
              ? _detail
              : null;
      if (item == null) return false;
      unawaited(_toggleFavorite(item));
      return true;
    },
  };

  bool _remoteJump(int index) {
    if (!_channelScope.hasFocus || index < 0) return false;
    _channelList.moveTo(index);
    return true;
  }

  // --- Construcción ---------------------------------------------------------

  @override
  Widget build(BuildContext context) => RemoteActionScope(
        actions: _remoteActions,
        onlyWithFocus: true,
        child: _section(context),
      );

  Widget _section(BuildContext context) {
    return SectionBack(
      onBack: _onBack,
      child: SectionCategories(
        onOpen: () {
          // Con columnas, los grupos ya están a la vista.
          if (_groups != null && !ResponsiveHelper.useNavigationRail(context)) {
            unawaited(_pickGroup(context));
          }
        },
        child: RensiScreen(
        resizeToAvoidBottomInset: false,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onDigit,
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
      ),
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
                child: Column(children: [
                  _channelsHeader(context, vertical),
                  Expanded(
                    child: _channelsPanel(
                      context,
                      EdgeInsets.only(bottom: vertical),
                      touch: !tv,
                      onEnd: detail ? _toDetail : null,
                    ),
                  ),
                ]),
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
                              guide: _guideOf(_detail!),
                              locked: _source
                                  .rulesOf(_detail!)
                                  .asksPin(_detail!),
                              preview: _previewOn ? _video : null,
                              favorite: _isFavorite(_detail!),
                              onPlay: () => unawaited(_play(_detail!)),
                              onStartOver: (now) => unawaited(_playArchive(
                                  _detail!, EpgProgramme.fromEntry(now))),
                              onMenu: (context) => unawaited(
                                  _channelMenu(_detail!, anchor: context)),
                              onFavorite: () => _toggleFavorite(_detail!),
                              onGuide: () => _openGuide(_detail!),
                              onPage: _page,
                              onNumber: () => unawaited(_askNumber()),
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

  static String _count(BuildContext context, int n) =>
      CatalogLabels(context, series: false).number(n);

  /// Dónde se está dentro del grupo: «144 / 2.900», o las cifras marcadas.
  Widget _channelsHeader(BuildContext context, double vertical) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final total = _pager?.length ?? 0;
    return SizedBox(
      height: vertical + 28,
      child: Padding(
        padding: EdgeInsetsDirectional.only(top: vertical, start: 8, end: 8),
        child: Row(children: [
          const Spacer(),
          ListenableBuilder(
            listenable: Listenable.merge([_position, _digits]),
            builder: (context, _) {
              if (_digits.value.isNotEmpty) {
                return Text('${_digits.value}_',
                    key: const ValueKey('live_digits'),
                    style: t.heading.copyWith(color: c.accentText));
              }
              if (total == 0) return const SizedBox.shrink();
              final at = (_position.value + 1).clamp(1, total);
              return Text(
                  '${_count(context, at)} / ${_count(context, total)}',
                  key: const ValueKey('live_counter'),
                  style: t.label.copyWith(color: c.text2));
            },
          ),
        ]),
      ),
    );
  }

  Widget _groupsPanel(BuildContext context, double vertical, bool tv) {
    final groups = _groups!;
    final active = groups.indexWhere((g) => g.id == _group?.id);
    return Column(
      children: [
        SizedBox(height: vertical),
        Row(children: [
          Expanded(
            child: tv ? _filterButtonTile(context) : _filterTextField(context),
          ),
          const SizedBox(width: RensiSpace.s2),
          _optionsButton(context, tv),
        ]),
        const SizedBox(height: RensiSpace.s2),
        Expanded(
          child: _groupRows(context, vertical, tv, groups, active),
        ),
      ],
    );
  }

  /// Lo mismo que OK mantenido o MENÚ sobre un grupo, para quien no lo sepa.
  Widget _optionsButton(BuildContext context, bool tv) {
    if (!tv) {
      return IconButton(
        key: const ValueKey('live_options'),
        icon: const Icon(RensiIcons.more),
        tooltip: context.loc.vivo_options,
        onPressed: () => unawaited(_groupMenu()),
      );
    }
    final m = RensiMetrics.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) => _aboveGroups(e, onEnd: _toChannels),
      child: Builder(
        builder: (context) => RensiFocusable(
          key: const ValueKey('f:live:options'),
          reveal: const RensiReveal.none(),
          onPressed: () => unawaited(_groupMenu(null, context)),
          fill: RensiColors.of(context).surface2,
          semanticLabel: context.loc.vivo_options,
          child: SizedBox(
            width: m.rowHeight,
            height: m.rowHeight,
            child: Icon(RensiIcons.more, size: m.iconSize),
          ),
        ),
      ),
    );
  }

  /// ARRIBA y ABAJO en la línea del filtro, y salida hacia los lados.
  KeyEventResult _aboveGroups(KeyEvent e, {VoidCallback? onEnd}) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
      // Al grupo abierto: ir al primero lo cambiaría.
      if (e is KeyDownEvent) {
        final open =
            _groups?.indexWhere((g) => g.id == _group?.id) ?? -1;
        _groupList.focusIndex(open < 0 ? 0 : open);
      }
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.handled;
    }
    return _edgeKeys(e, onEnd: onEnd);
  }

  Widget _filterButtonTile(BuildContext context) {
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    return Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, e) => _aboveGroups(e, onEnd: _toChannels),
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
          );
  }

  Widget _groupRows(BuildContext context, double vertical, bool tv,
      List<LiveGroup> groups, int active) {
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    return RemoteList(
            controller: _groupList,
            initialIndex: active < 0 ? 0 : active,
            // Si se reordenan (fijar, ordenar), el foco sigue a su grupo.
            itemKey: (i) => groups[i].id,
            itemCount: groups.length,
            itemExtent: m.rowHeight,
            padding: EdgeInsets.only(bottom: vertical),
            onFocusIndex: tv ? (i) => _onGroupFocus(groups[i]) : null,
            onTop: tv ? _toFilterButton : null,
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
                onLongPress: () => unawaited(_groupMenu(g, node.context)),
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
                        child: RensiMarquee(
                          _name(g),
                          active: tone.focused,
                          style: (g.id == _group?.id ? t.bodyStrong : t.body)
                              .copyWith(color: tone.primary),
                        ),
                      ),
                      const SizedBox(width: RensiSpace.s2),
                      Text(_count(context, g.count),
                          style: t.label.copyWith(color: tone.tertiary)),
                    ]);
                  }),
                ),
              );
            },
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
    final list = RemoteList(
      // Al tacto la fila de arriba solo la sabe la propia lista: se conserva
      // entera al pasar de una columna a tres (girar, plegar).
      key: touch
          ? _touchLists.putIfAbsent(
              group.id, () => GlobalKey(debugLabel: 'channels:${group.id}'))
          : ValueKey('channels:${group.id}'),
      controller: _channelList,
      itemKey: group.ids == null ? null : (i) => group.ids![i],
      onMoved: _onChannelMoved,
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
      itemBuilder: (context, i, node) => _PagedRow(
        pager: pager,
        index: i,
        builder: (context, item) => _ChannelRow(
          // Con identidad propia (favoritos, recientes), la fila la conserva al
          // cambiar de puesto; así su foco no se queda sin pintar.
          key: ValueKey('f:live:channel:${group.ids?[i] ?? i}'),
          node: node,
          number: item == null ? null : _source.numberOf(item),
          item: item,
          guide: item == null ? _guide : _guideOf(item),
          rules: item == null ? const LiveRules() : _source.rulesOf(item),
          touch: touch,
          favorite: item != null && _isFavorite(item),
          onPlay: (item) => unawaited(_play(item)),
          onFavorite: _toggleFavorite,
          onMenu: (item) => unawaited(_channelMenu(item, anchor: node.context)),
        ),
      ),
    );
    if (!touch) return list;
    // Al tacto no hay canal enfocado: el contador dice por dónde se va.
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (n) {
        _position.value =
            (n.metrics.pixels / extent).round().clamp(0, pager.length - 1);
        return false;
      },
      child: list,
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
    final kind = group?.kind;
    final all = _groups
        ?.where((g) => g.kind == LiveGroupKind.all && g.count > 0)
        .firstOrNull;
    void showAll() {
      if (all != null) _selectGroup(all);
      _toChannels();
    }

    final (icon, title, message) = switch (kind) {
      LiveGroupKind.favorites => (
          RensiIcons.favorite,
          loc.nav_live_favorites,
          loc.vivo_fav_empty,
        ),
      LiveGroupKind.recents => (
          RensiIcons.history,
          loc.nav_live_recents,
          loc.dat_live_no_recents,
        ),
      LiveGroupKind.search => (
          RensiIcons.search,
          loc.nav_live_results,
          loc.nav_live_no_match(_query.trim()),
        ),
      _ => (RensiIcons.live, loc.epg_no_channels, loc.dat_live_empty_hint),
    };
    final search = kind == LiveGroupKind.search;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) => _edgeKeys(e, onStart: _toSide, onEnd: () {}),
      child: RensiStateView.empty(
        key: ValueKey('live_empty:${kind?.name}'),
        icon: icon,
        title: title,
        message: message,
        autofocus: false,
        actionLabel: search
            ? loc.clear
            : all != null
                ? loc.nav_live_all
                : loc.dis_retry,
        onAction: search
            ? () {
                _filterField.clear();
                _setQuery('');
                _toSide();
              }
            : all != null
                ? showAll
                : () => unawaited(_reload(content: true)),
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
          child: Row(children: [
            Expanded(child: _filterTextField(context)),
            _optionsButton(context, false),
          ]),
        ),
        SizedBox(
          height: 48,
          child: Row(children: [
            IconButton(
              icon: const Icon(RensiIcons.filter),
              tooltip: context.loc.categories,
              onPressed: () => _pickGroup(context),
            ),
            IconButton(
              key: const ValueKey('live_phone_guide'),
              icon: const Icon(RensiIcons.guide),
              tooltip: context.loc.epg_guide,
              onPressed: _openGuide,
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
    final picked = await remoteNavigable(context, () => showModalBottomSheet<LiveGroup>(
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
              trailing: Text(_count(context, g.count)),
              selected: g.id == _group?.id,
              onTap: () => Navigator.of(context).pop(g),
            );
          },
        ),
      ),
    ));
    if (picked != null && mounted) await _tapGroup(picked);
  }
}

/// Columnas de TV en vivo.
enum _Column { side, channels, detail }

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

/// Fila de una lista paginada: mientras no llega su página escucha; después, las
/// páginas de otras filas no la rehacen.
class _PagedRow extends StatefulWidget {
  const _PagedRow(
      {required this.pager, required this.index, required this.builder});
  final LiveChannelPager pager;
  final int index;
  final Widget Function(BuildContext context, ContentItem? item) builder;

  @override
  State<_PagedRow> createState() => _PagedRowState();
}

class _PagedRowState extends State<_PagedRow> {
  bool _waiting = false;

  void _wait(bool on) {
    if (on == _waiting) return;
    _waiting = on;
    on
        ? widget.pager.addListener(_arrived)
        : widget.pager.removeListener(_arrived);
  }

  void _arrived() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(_PagedRow old) {
    super.didUpdateWidget(old);
    if (old.pager != widget.pager && _waiting) {
      old.pager.removeListener(_arrived);
      _waiting = false;
    }
  }

  @override
  void dispose() {
    _wait(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.pager.at(widget.index);
    _wait(item == null);
    return widget.builder(context, item);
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
    required this.rules,
    required this.onPlay,
    required this.onFavorite,
    required this.onMenu,
  });

  final FocusNode node;
  final int? number;

  /// Null mientras llega su página: la fila ya ocupa su sitio y recibe foco.
  final ContentItem? item;
  final LiveGuide guide;
  final bool favorite, touch;
  final void Function(ContentItem) onPlay;
  final void Function(ContentItem) onFavorite;
  final void Function(ContentItem) onMenu;
  final LiveRules rules;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final item = this.item;
    final locked = item != null && rules.isLocked(item);
    final secret = item != null && rules.asksPin(item);
    final row = RensiFocusable(
      focusNode: node,
      reveal: const RensiReveal.none(),
      onPressed: item == null ? null : () => onPlay(item),
      onLongPress: item == null ? null : () => onMenu(item),
      child: Builder(builder: (context) {
        final tone = RensiTone.of(context);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            SizedBox(
              width: 36,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(number == null ? '' : '$number',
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
                  : secret
                  // De un canal con candado no se dice qué emite.
                  ? RensiMarquee(item.name,
                      active: tone.focused,
                      style: t.bodyStrong.copyWith(color: tone.primary))
                  : LiveGuideBuilder(
                      item: item,
                      guide: guide,
                      builder: (context, now, _, __) => Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RensiMarquee(item.name,
                              active: tone.focused,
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
            if (item != null && LiveArchive.daysOf(item) > 0)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Icon(RensiIcons.history,
                    size: 14,
                    color: tone.tertiary,
                    semanticLabel: context.loc.vivo_archive),
              ),
            if (locked)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Icon(RensiIcons.lock,
                    size: 14,
                    color: tone.tertiary,
                    semanticLabel: context.loc.vivo_locked),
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
    required this.locked,
    required this.preview,
    required this.onPlay,
    required this.onStartOver,
    required this.onFavorite,
    required this.onGuide,
    required this.onMenu,
    required this.onPage,
    required this.onNumber,
  });

  final ContentItem item;
  final LiveGuide guide;
  final bool favorite;


  /// Pide el PIN: ni imagen ni programación hasta entonces.
  final bool locked;

  /// Null = apagada: se ve el logo.
  final EpgPreviewController? preview;
  final VoidCallback onPlay, onFavorite, onNumber;
  final VoidCallback onGuide;

  /// «Desde el principio» lo que se emite ahora.
  final ValueChanged<EpgEntry> onStartOver;
  final ValueChanged<BuildContext> onMenu;

  /// -1 = pantalla anterior de canales; 1 = siguiente.
  final ValueChanged<int> onPage;

  static String _time(BuildContext context, DateTime at) =>
      // Como en la guía: «06:12», no «6:12» aquí y «06:12» allí.
      epgClock(at.millisecondsSinceEpoch ~/ 1000);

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

    // Pasar pantallas y saltar a un número sin teclas especiales: el mando
    // puede no tener CANAL ± ni cifras.
    Widget small(String id, Widget child, String label, VoidCallback onTap) =>
        Expanded(
          child: RensiFocusable(
            key: ValueKey('f:live:$id'),
            reveal: const RensiReveal.none(),
            onPressed: onTap,
            fill: c.surface2,
            semanticLabel: label,
            child: SizedBox(
              height: m.buttonHeight,
              child: Center(child: ExcludeSemantics(child: child)),
            ),
          ),
        );

    Widget half(String id, IconData icon, Color? color, String text,
            String label, ValueChanged<BuildContext> onTap) =>
        Expanded(
          child: Builder(
            builder: (context) => RensiFocusable(
              key: ValueKey('f:live:$id'),
              reveal: const RensiReveal.none(),
              onPressed: () => onTap(context),
              fill: c.surface2,
              semanticLabel: label,
              child: SizedBox(
                height: m.buttonHeight,
                child: ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, size: 18, color: color),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.label.weight(600)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    final video = locked ? null : preview;
    final archive = !locked && LiveArchive.daysOf(item) > 0;
    final name = Text(item.name,
        key: const ValueKey('live_detail_name'),
        maxLines: video == null ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        style: t.title.copyWith(color: c.text));
    return LiveGuideBuilder(
      item: item,
      guide: guide,
      enabled: !locked,
      builder: (context, now, next, loaded) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRect(
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (video != null) ...[
                      // 224×126: textura pequeña, la misma que en la guía.
                      SizedBox(
                        width: 224,
                        height: 126,
                        child: EpgPreviewBox(
                          controller: video,
                          logo: Center(
                              child:
                                  _ChannelLogo(url: item.imagePath, size: 96)),
                        ),
                      ),
                      const SizedBox(height: RensiSpace.s2),
                      name,
                    ] else
                      Row(children: [
                        _ChannelLogo(url: item.imagePath, size: 64),
                        const SizedBox(width: RensiSpace.s3),
                        Expanded(child: name),
                      ]),
                    SizedBox(
                        height: video == null ? RensiSpace.s3 : RensiSpace.s1),
                    if (locked)
                      Text(loc.vivo_locked,
                          style: t.body.copyWith(color: c.text2))
                    else
                      _programmes(context, now, next, loaded),
                  ],
                ),
              ),
            ),
          ),
          action('watch', RensiIcons.play, loc.nav_live_watch, onPlay),
          if (archive && now != null)
            action('start_over', RensiIcons.restart, loc.epg_from_start,
                () => onStartOver(now)),
          const SizedBox(height: RensiSpace.s2),
          Row(children: [
            half(
              'favorite',
              favorite ? RensiIcons.favoriteOn : RensiIcons.favorite,
              null,
              loc.vivo_favorite,
              favorite ? loc.nav_live_fav_remove : loc.nav_live_fav_add,
              (_) => onFavorite(),
            ),
            const SizedBox(width: RensiSpace.s2),
            half('guide', RensiIcons.guide, null, loc.epg_guide, loc.epg_guide,
                (_) => onGuide()),
          ]),
          const SizedBox(height: RensiSpace.s2),
          Row(children: [
            small('page_up', Icon(RensiIcons.chevronUp, size: m.iconSize),
                loc.nav_live_page_up, () => onPage(-1)),
            const SizedBox(width: RensiSpace.s2),
            small(
              'number',
              Text(loc.nav_live_number,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.label.weight(600)),
              loc.nav_live_jump,
              onNumber,
            ),
            const SizedBox(width: RensiSpace.s2),
            small('page_down', Icon(RensiIcons.chevronDown, size: m.iconSize),
                loc.nav_live_page_down, () => onPage(1)),
            const SizedBox(width: RensiSpace.s2),
            Builder(
              builder: (context) => small(
                  'more',
                  Icon(RensiIcons.more, size: m.iconSize),
                  loc.vivo_more,
                  () => onMenu(context)),
            ),
          ]),
        ],
      ),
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
