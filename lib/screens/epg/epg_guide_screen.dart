import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/services/live/live_zap_queue.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/guia_icons.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/epg/epg_actions.dart';
import 'package:rensi_iptv/screens/epg/epg_assign_screen.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/screens/epg/epg_grid.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_controller.dart';
import 'package:rensi_iptv/screens/epg/epg_mini_guide.dart';
import 'package:rensi_iptv/screens/epg/epg_number_pad.dart';
import 'package:rensi_iptv/screens/epg/epg_preview.dart';
import 'package:rensi_iptv/screens/epg/epg_reminders.dart';
import 'package:rensi_iptv/screens/epg/epg_search_screen.dart';
import 'package:rensi_iptv/screens/epg/epg_sources_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/channel_number_buffer.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/live/live_connections.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_panel.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';
import 'package:rensi_iptv/services/reminder_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/widgets/epg_guide_sheet.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// Abre la guía a pantalla completa con el foco en [channelId] (el `streamId`,
/// el `id` del M3U o el identificador de la guía). Termina al cerrarla.
///
/// [tune] sustituye a «abrir el reproductor de directo»: quien la abra desde un
/// reproductor en marcha puede cerrar la guía y cambiar de canal.
Future<void> openEpgGuide(
  BuildContext context, {
  String? channelId,
  EpgTune? tune,
  WidgetBuilder? preview,
}) async {
  if (AppState.currentPlaylist == null) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    settings: const RouteSettings(name: 'epg'),
    builder: (_) =>
        EpgGuideScreen(channelId: channelId, tune: tune, preview: preview),
  ));
}

/// Guía en rejilla: canales en filas, tiempo en columnas.
///
/// Teclas (mando): flechas = programas y canales · OK = ver / recordar /
/// archivo · OK mantenido o MENÚ = opciones · CH▲▼ = una pantalla · GUIDE o
/// IZQUIERDA en el canal = grupos · dígitos = ir al canal · ATRÁS = cerrar
/// grupos, volver a «ahora» y salir, en ese orden.
class EpgGuideScreen extends StatefulWidget {
  const EpgGuideScreen({
    super.key,
    this.channelId,
    this.playlist,
    this.tune,
    this.preview,
    this.previewPlayer,
    this.beforeArchive,
    this.search,
    this.store,
    this.panel,
    this.clock,
    this.autoRefresh = true,
  });

  final String? channelId;

  /// Por defecto, la lista activa.
  final Playlist? playlist;
  final EpgTune? tune;

  /// Sustituye a la vista previa (224×126 en TV), p. ej. por el vídeo que ya
  /// está en marcha. Sin él, la guía enseña el logo del canal enfocado y, al
  /// parar en él, su imagen (ver [EpgPreviewController]).
  final WidgetBuilder? preview;

  /// Reproductor de la vista previa (tests).
  final EpgPreviewPlayer Function()? previewPlayer;

  /// La guía está encima de un reproductor en marcha: no abre vídeo propio y
  /// espera a esto (cerrarlo) antes de poner algo del archivo.
  final Future<void> Function()? beforeArchive;

  /// Búsqueda de programas (tests); por defecto, la guía guardada.
  final EpgSearch? search;

  final EpgStore? store;
  final EpgPanel? panel;
  final DateTime Function()? clock;

  /// Actualizar la guía al abrir si toca.
  final bool autoRefresh;

  @override
  State<EpgGuideScreen> createState() => _EpgGuideScreenState();
}

class _EpgGuideScreenState extends State<EpgGuideScreen> {
  late final Playlist _playlist = widget.playlist ?? AppState.currentPlaylist!;
  late final EpgGuideController _c = EpgGuideController(
    playlist: _playlist,
    database: getIt<AppDatabase>(),
    store: widget.store ?? EpgRepository.instance,
    panel: widget.panel ??
        (widget.store == null ? EpgPanel.of(_playlist) : null),
    clock: widget.clock,
  );

  /// En los tests con datos inventados no se abre vídeo salvo que lo pidan.
  late final EpgPreviewController? _video = widget.preview != null ||
          widget.beforeArchive != null ||
          (widget.store != null && widget.previewPlayer == null)
      ? null
      : EpgPreviewController(
          player: widget.previewPlayer,
          resolve: (id) async {
            // Ni con candado ni si la cuenta no admite otra conexión.
            final item = await EpgChannels(getIt<AppDatabase>())
                .resolve(_playlist.id, _playlist.type, id);
            return item == null ||
                    await LiveRules.asksPinFor(_playlist.id, item) ||
                    !await LiveConnections.mayPreview(_playlist)
                ? null
                : item.url;
          },
        );
  bool _previewOn = false;

  late final EpgSearch? _search = widget.search ??
      (widget.store != null
          ? null
          : (q) => EpgRepository.instance
              .search(q, playlistId: _playlist.id, limit: 600)); // luego se quitan ocultos y bloqueados

  final FocusNode _grid = FocusNode(debugLabel: 'epg:rejilla');
  final FocusScopeNode _groups = FocusScopeNode(debugLabel: 'epg:grupos');
  final ChannelNumberBuffer _digits = ChannelNumberBuffer();
  StreamSubscription<int>? _digitsSub;

  bool _showGroups = false;
  bool _phoneList = false;
  Timer? _groupTimer;

  bool get _tv => RensiFormFactor.of(context).isTv;

  @override
  void initState() {
    super.initState();
    _digitsSub = _digits.onCommit.listen(_goToNumber);
    ReminderService.changes.addListener(_c.loadReminders);
    _c.focus.addListener(_updatePreview);
    _start();
  }

  Future<void> _start() async {
    _c.futureDays = await UserPreferences.getEpgFutureDays();
    _c.retentionDays = await UserPreferences.getEpgRetentionDays();
    _phoneList = await UserPreferences.getEpgPhoneList();
    _previewOn = await UserPreferences.getEpgPreview();
    if (!mounted) return;
    await _c.load(channelId: widget.channelId);
    _updatePreview();
    if (!mounted || widget.store != null || !widget.autoRefresh) return;
    try {
      final service = EpgRefreshService.instance;
      await service.ensureLinked(_playlist);
      final failure = await service.refreshDue(_playlist);
      if (mounted && (failure == 'empty' || failure == 'storage')) {
        RensiToast.show(context, epgProblem(context.loc, failure!),
            isError: true);
      }
    } catch (_) {
      // La guía funciona con lo que haya; el estado de cada fuente lo cuenta.
    }
  }

  /// Solo en la TV, con la guía delante y nadie más reproduciendo o enviando.
  void _updatePreview() {
    final video = _video;
    if (video == null || !mounted) return;
    final on = _previewOn &&
        _tv &&
        _visible &&
        _c.status == EpgGuideStatus.ready &&
        !_casting;
    video.want(on ? _c.focusedChannel?.id : null);
  }

  /// Nada abierto encima y la app en primer plano.
  bool _visible = true;
  late final AppLifecycleListener _life = AppLifecycleListener(
    onHide: () => _video?.want(null),
    onShow: _updatePreview,
  );

  bool get _casting {
    try {
      return Provider.of<CastSenderController>(context, listen: false)
          .isCasting;
    } catch (_) {
      return false; // sin casting en el árbol (tests)
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _life; // se registra una vez
    _visible = ModalRoute.isCurrentOf(context) ?? true;
    // Tras este fotograma: la ruta de encima puede estar aún entrando.
    WidgetsBinding.instance.addPostFrameCallback((_) => _updatePreview());
  }

  @override
  void dispose() {
    _life.dispose();
    _c.focus.removeListener(_updatePreview);
    _video?.dispose();
    ReminderService.changes.removeListener(_c.loadReminders);
    _hold?.cancel();
    _groupTimer?.cancel();
    _digitsSub?.cancel();
    _digits.dispose();
    _grid.dispose();
    _groups.dispose();
    _c.dispose();
    super.dispose();
  }

  // --- Teclas ----------------------------------------------------------------------------

  static final Set<LogicalKeyboardKey> _ok = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
    LogicalKeyboardKey.space,
  };

  static final Map<LogicalKeyboardKey, int> _digitKeys = {
    for (var i = 0; i <= 9; i++) ...{
      LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + i): i,
      LogicalKeyboardKey(LogicalKeyboardKey.numpad0.keyId + i): i,
    },
  };

  Timer? _hold;
  bool _down = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!node.hasPrimaryFocus || _c.status != EpgGuideStatus.ready) {
      return KeyEventResult.ignored;
    }
    final key = e.logicalKey;
    if (_ok.contains(key)) return _onOk(e);
    if (e is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final digit = _digitKeys[key];
    if (digit != null) {
      if (e is KeyDownEvent) _digits.appendDigit(digit);
      return KeyEventResult.handled;
    }
    void once(VoidCallback f) {
      if (e is KeyDownEvent) f();
    }

    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        if (!RensiKeyPace.tooSoon(e)) _c.moveRows(-1);
      case LogicalKeyboardKey.arrowDown:
        if (!RensiKeyPace.tooSoon(e)) _c.moveRows(1);
      case LogicalKeyboardKey.arrowLeft:
        if (!RensiKeyPace.tooSoon(e)) rtl ? _c.forward() : _back(e);
      case LogicalKeyboardKey.arrowRight:
        if (!RensiKeyPace.tooSoon(e)) rtl ? _back(e) : _c.forward();
      case LogicalKeyboardKey.channelUp:
      case LogicalKeyboardKey.pageUp:
        if (!RensiKeyPace.tooSoon(e)) _c.moveRows(-_c.rows);
      case LogicalKeyboardKey.channelDown:
      case LogicalKeyboardKey.pageDown:
        if (!RensiKeyPace.tooSoon(e)) _c.moveRows(_c.rows);
      case LogicalKeyboardKey.contextMenu:
        once(_menu);
      case LogicalKeyboardKey.guide:
      case LogicalKeyboardKey.colorF3Blue:
        once(_openGroups);
      case LogicalKeyboardKey.colorF0Red:
        once(_c.goHome);
      case LogicalKeyboardKey.colorF1Green:
      case LogicalKeyboardKey.mediaFastForward:
        once(() => _c.shiftDays(1));
      case LogicalKeyboardKey.mediaRewind:
        once(() => _c.shiftDays(-1));
      case LogicalKeyboardKey.colorF2Yellow:
        once(_favorite);
      case LogicalKeyboardKey.mediaPlay:
      case LogicalKeyboardKey.mediaPlayPause:
        once(_tune);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Hacia atrás en el tiempo; en la columna del canal, los grupos. Con la tecla
  /// mantenida no se abre nada: se llega al canal y ahí se para.
  void _back(KeyEvent e) {
    if (!_c.backward() && e is KeyDownEvent) _openGroups();
  }

  KeyEventResult _onOk(KeyEvent e) {
    if (e is KeyDownEvent) {
      if (_digits.isActive) {
        _digits.commit();
        return KeyEventResult.handled;
      }
      _down = true;
      _hold?.cancel();
      _hold = Timer(RensiMotion.longPress, () {
        if (!mounted || !_down) return;
        _down = false;
        _menu();
      });
    } else if (e is KeyUpEvent) {
      _hold?.cancel();
      if (_down) {
        _down = false;
        _press();
      }
    }
    return KeyEventResult.handled;
  }

  bool _onBack() {
    if (_digits.isActive) {
      _digits.clear();
      return true;
    }
    if (_showGroups) {
      _closeGroups();
      return true;
    }
    if (_c.status == EpgGuideStatus.ready && !_listMode && !_c.isHome) {
      _c.goHome();
      return true;
    }
    return false;
  }

  // --- Acciones ----------------------------------------------------------------------------

  Future<void> _press() async {
    final f = _c.focus.value;
    final channel = _c.focusedChannel;
    final cell = _c.focusedCell;
    if (channel == null || cell == null) return;
    if (f.onChannel) return _menu();
    await _openCell(channel, cell, direct: true);
  }

  /// [direct]: con el mando, OK sobre lo que se emite lo pone sin preguntar.
  Future<void> _openCell(EpgChannelRef channel, EpgCell cell,
      {required bool direct}) async {
    final now = _c.now.value;
    final known = cell.programme;
    if (known == null) {
      if (cell.contains(now) || cell.loading) return _tuneTo(channel);
      return _menu();
    }
    if (direct && known.isLiveAt(now)) return _tuneTo(channel);
    if (direct && epgInArchive(known.start, channel.archiveDays, now)) {
      return _playArchive(channel, known);
    }
    var p = known;
    try {
      p = await _c.store.details(p);
    } catch (_) {}
    if (!mounted) return;
    final action = await showEpgProgramme(
      context,
      channel: channel,
      programme: p,
      now: now,
      hasReminder: _c.hasReminder(channel, p),
    );
    if (!mounted) return;
    switch (action) {
      case EpgSheetAction.watch:
        await _tuneTo(channel);
      case EpgSheetAction.archive:
        await _playArchive(channel, p);
      case EpgSheetAction.reminder:
        await _toggleReminder(channel, p);
      case EpgSheetAction.assign:
        await _assign(channel);
      case null:
        break;
    }
  }

  Future<void> _tune() async {
    final c = _c.focusedChannel;
    if (c != null) await _tuneTo(c);
  }

  Future<void> _tuneTo(EpgChannelRef channel) async {
    await _video?.release(); // antes: es la misma conexión y el mismo chip
    if (!mounted) return;
    // CH± sigue por las filas de la guía. Con miles basta con las cercanas.
    final rows = _c.channels;
    final at = rows.indexWhere((c) => c.id == channel.id);
    LiveZapQueue.openingFromChannels([
      if (at >= 0)
        for (final c in rows.sublist(
            math.max(0, at - 500), math.min(rows.length, at + 500)))
          (_playlist, c.id),
    ]);
    try {
      await epgTune(context, _playlist, channel, tune: widget.tune);
    } finally {
      LiveZapQueue.openingFrom(null);
    }
    if (mounted) _c.refreshClock();
  }

  Future<void> _playArchive(EpgChannelRef channel, EpgProgramme p) async {
    await _video?.release();
    await widget.beforeArchive?.call();
    if (!mounted) return;
    await epgPlayArchive(context,
        streamId: channel.id,
        programme: p,
        categoryId: channel.category,
        playlist: _playlist,
        channelKey: channel.key);
  }

  Future<void> _findProgramme() async {
    final all = _c.groups.where((g) => g.kind == EpgGroupKind.all).firstOrNull;
    final hit = await openEpgSearch(context,
        channels: all?.channels ?? const [],
        search: _search!,
        clock: widget.clock);
    if (hit == null || !mounted) return;
    final (channel, p) = hit;
    final at = math.max(p.start, p.isLiveAt(_c.now.value) ? _c.now.value : 0);
    if (!_c.show(channel.key, at)) return;
    await _openCell(channel, EpgCell(p.start, p.end, p), direct: false);
  }

  Future<void> _togglePreview() async {
    _previewOn = !_previewOn;
    _updatePreview();
    RensiToast.show(context,
        _previewOn ? context.loc.epg_preview_on : context.loc.epg_preview_off,
        icon: GuiaIcons.preview);
    await UserPreferences.setEpgPreview(_previewOn);
  }

  Future<void> _toggleReminder(EpgChannelRef channel, EpgProgramme p) =>
      epgToggleReminder(
        context,
        playlistId: _playlist.id,
        channelKey: channel.key,
        channelName: channel.name,
        programme: p,
      );

  Future<void> _favorite() async {
    final channel = _c.focusedChannel;
    if (channel == null) return;
    final on = await epgToggleFavorite(context, _playlist, channel);
    if (mounted && on != null) _c.setFavorite(channel, on);
  }

  Future<void> _assign(EpgChannelRef channel) =>
      openEpgAssign(context, _playlist, channel);

  void _schedule(EpgChannelRef channel) {
    remoteNavigable(context, () => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: BoxConstraints(
        maxWidth: RensiPanelWidth.tabletSheet +
            (_tv ? 2 * RensiMetrics.tv.marginH : 0),
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      builder: (sheet) => EpgGuideSheet(
        channelId: channel.guideId,
        channelKey: channel.key,
        playlistId: _playlist.id,
        channelName: channel.name,
        streamId: _playlist.type == PlaylistType.xtream ? channel.id : null,
        archiveId: channel.id,
        hasArchive: channel.hasArchive,
        archiveDays: channel.archiveDays,
        categoryId: channel.category,
        store: widget.store,
        panel: _c.panel,
        clock: widget.clock,
        onWatch: () {
          Navigator.of(sheet).pop();
          _tuneTo(channel);
        },
      ),
    ));
  }

  Future<void> _goToNumberPad() async {
    final n = await showEpgNumberPad(context, max: _c.channels.length);
    if (n != null && mounted) _goToNumber(n);
  }

  void _goToNumber(int number) {
    if (!mounted || _c.channels.isEmpty) return;
    var row = _c.channels.indexWhere((c) => c.number == number);
    if (row < 0) {
      // No está en este grupo: se busca en todos.
      final all =
          _c.groups.where((g) => g.kind == EpgGroupKind.all).firstOrNull;
      final i = all?.channels.indexWhere((c) => c.number == number) ?? -1;
      if (all == null || i < 0) {
        RensiToast.show(context, context.loc.epg_no_channel_number(number));
        return;
      }
      _c.selectGroup(all);
      row = i;
    }
    _c.focusAt(row);
  }

  Future<void> _pickDay() async {
    final days = _c.days();
    final view =
        DateTime.fromMillisecondsSinceEpoch(_c.viewStart.value.round() * 1000);
    final today = (widget.clock ?? DateTime.now)();
    final d = await remoteNavigable(context, () => showRensiChoice<DateTime>(
      context,
      title: context.loc.epg_pick_day,
      options: [for (final d in days) (d, epgDay(context, d, today))],
      current: DateTime(view.year, view.month, view.day),
    ));
    if (d == null || !mounted) return;
    if (d == DateTime(today.year, today.month, today.day)) {
      _c.goHome();
    } else {
      // La misma hora de ese día: se compara la noche con la noche.
      _c.goTo(epgSeconds(DateTime(
          d.year, d.month, d.day, today.hour, today.minute < 30 ? 0 : 30)));
    }
  }

  /// Opciones: del programa, del canal y de la guía.
  Future<void> _menu() async {
    final channel = _c.focusedChannel;
    if (channel == null) return;
    final cell = _c.focus.value.onChannel ? null : _c.focusedCell;
    await _menuFor(channel, cell);
  }

  Future<void> _menuFor(EpgChannelRef channel, EpgCell? cell) async {
    final loc = context.loc;
    final now = _c.now.value;
    final p = cell?.programme;
    final favorite = _c.favorites.contains(channel.id);
    final items = <(IconData, String, FutureOr<void> Function())>[
      if (p != null)
        (
          RensiIcons.info,
          loc.epg_details,
          () => _openCell(channel, cell!, direct: false)
        ),
      if (p != null && p.start > now)
        (
          GuiaIcons.reminder,
          _c.hasReminder(channel, p)
              ? loc.epg_remove_reminder
              : loc.epg_remind,
          () => _toggleReminder(channel, p)
        ),
      if (p != null && epgInArchive(p.start, channel.archiveDays, now))
        (
          RensiIcons.restart,
          loc.epg_from_start,
          () => _playArchive(channel, p)
        ),
      (RensiIcons.play, loc.epg_watch_channel, () => _tuneTo(channel)),
      (
        favorite ? RensiIcons.favoriteOn : RensiIcons.favorite,
        favorite ? loc.epg_favorite_remove : loc.epg_favorite_add,
        () async {
          final on = await epgToggleFavorite(context, _playlist, channel);
          if (mounted && on != null) _c.setFavorite(channel, on);
        }
      ),
      (RensiIcons.guide, loc.epg_channel_schedule, () => _schedule(channel)),
      (GuiaIcons.link, loc.epg_assign, () => _assign(channel)),
      ..._guideItems(),
    ];
    await _run(p?.title ?? channel.name, items);
  }

  List<(IconData, String, FutureOr<void> Function())> _guideItems(
      {bool groups = true}) {
    final loc = context.loc;
    return [
      if (!_c.isHome) (GuiaIcons.now, loc.epg_go_now, _c.goHome),
      if (!_listMode) (GuiaIcons.day, loc.epg_pick_day, _pickDay),
      if (groups) (RensiIcons.filter, loc.epg_groups, _openGroups),
      (GuiaIcons.number, loc.epg_go_number, _goToNumberPad),
      if (_search != null) (RensiIcons.search, loc.epg_search, _findProgramme),
      (
        GuiaIcons.reminderOn,
        loc.epg_my_reminders,
        () => showEpgReminders(context)
      ),
      (
        RensiIcons.settings,
        loc.epg_sources,
        () => openEpgSources(context)
      ),
      if (_tv && _video != null)
        (GuiaIcons.preview, loc.epg_preview, _togglePreview),
    ];
  }

  Future<void> _run(String title,
      List<(IconData, String, FutureOr<void> Function())> items) async {
    final chosen = await remoteNavigable(context, () => showRensiPanel<int>(
      context,
      title: title,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          for (final (i, (icon, label, _)) in items.indexed)
            RensiListRow(
              key: ValueKey('f:guia:menu:$i'),
              title: label,
              icon: icon,
              autofocus: i == 0,
              onPressed: () => Navigator.of(context).pop(i),
            ),
        ],
      ),
    ));
    if (chosen != null && mounted) await items[chosen].$3();
  }

  // --- Grupos -----------------------------------------------------------------------------------

  void _openGroups() {
    if (_showGroups) return;
    if (!_tv) {
      unawaited(_pickGroupTouch());
      return;
    }
    setState(() => _showGroups = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _groups.requestFocus();
    });
  }

  void _closeGroups() {
    _groupTimer?.cancel();
    setState(() => _showGroups = false);
    _grid.requestFocus();
  }

  /// La rejilla se filtra al pasar por los grupos, sin OK.
  void _previewGroup(EpgGroup g) {
    _groupTimer?.cancel();
    if (g.locked) return;
    _groupTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) _c.selectGroup(g);
    });
  }

  Future<void> _chooseGroup(EpgGroup g) async {
    _groupTimer?.cancel();
    if (g.locked) {
      if (!await showParentalPinDialog(context) || !mounted) return;
      await _c.load(groupId: g.id);
    } else {
      _c.selectGroup(g);
    }
    if (mounted && _showGroups) _closeGroups();
  }

  Future<void> _pickGroupTouch() async {
    final g = await remoteNavigable(context, () => showRensiPanel<EpgGroup>(
      context,
      title: context.loc.epg_groups,
      builder: (context) => ListView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: _c.groups.length,
        itemBuilder: (context, i) =>
            _groupRow(context, _c.groups[i], (g) => Navigator.pop(context, g)),
      ),
    ));
    if (g != null && mounted) await _chooseGroup(g);
  }

  Widget _groupRow(
          BuildContext context, EpgGroup g, ValueChanged<EpgGroup> onPressed,
          {ValueChanged<bool>? onFocusChange, bool autofocus = false}) =>
      RensiListRow(
        key: ValueKey('f:guia:grupo:${g.id}'),
        title: epgGroupName(context, g),
        icon: switch (g.kind) {
          EpgGroupKind.favorites => RensiIcons.favorite,
          EpgGroupKind.recents => RensiIcons.history,
          EpgGroupKind.all => RensiIcons.live,
          EpgGroupKind.category => g.locked ? RensiIcons.lock : null,
        },
        value: '${g.channels.length}',
        selected: g.id == _c.group?.id,
        autofocus: autofocus,
        onFocusChange: onFocusChange,
        onPressed: () => onPressed(g),
      );

  // --- Vista ----------------------------------------------------------------------------------------

  /// Teléfono con la vista «ahora y después».
  bool get _listMode =>
      _phoneList && RensiFormFactor.of(context) == RensiFormFactor.phone;

  /// Botones del mando reasignados.
  late final Map<RensiAction, RemoteActionHandler> _remoteActions = {
    RensiAction.channelGroups:
        _remote(() => _showGroups ? _closeGroups() : _openGroups()),
    RensiAction.guideNow: _remote(_c.goHome),
    RensiAction.guideNextDay: _remote(() => _c.shiftDays(1)),
    RensiAction.guidePreviousDay: _remote(() => _c.shiftDays(-1)),
    RensiAction.toggleMyList: _remote(_favorite),
  };

  RemoteActionHandler _remote(VoidCallback action) => (_) {
        if (_c.status != EpgGuideStatus.ready) return false;
        action();
        return true;
      };

  @override
  Widget build(BuildContext context) => RemoteContextScope(
        remoteContext: RemoteContext.guide,
        controls: _showGroups,
        child: RemoteActionScope(
          actions: _remoteActions,
          onlyWithFocus: true,
          child: _screen(context),
        ),
      );

  Widget _screen(BuildContext context) {
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _onBack()) return;
        Navigator.of(context).pop();
      },
      child: RensiScreen(
        child: Builder(
          builder: (context) => ListenableBuilder(
            listenable: _c,
            builder: (context, _) => _body(context),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final loc = context.loc;
    switch (_c.status) {
      case EpgGuideStatus.loading:
        return const Center(child: RensiLoadingDots());
      case EpgGuideStatus.error:
        return RensiStateView.error(
          message: loc.epg_load_error,
          onAction: () => _c.load(channelId: widget.channelId),
        );
      case EpgGuideStatus.empty:
        return RensiStateView.empty(
          icon: RensiIcons.live,
          title: loc.epg_no_channels,
          message: loc.epg_no_channels_hint,
          actionLabel: loc.epg_back,
          onAction: () => Navigator.of(context).pop(),
        );
      case EpgGuideStatus.ready:
        return _tv ? _tvBody(context) : _touchBody(context);
    }
  }

  Widget _gridView(BuildContext context, {required bool touch, Widget? leading}) =>
      _c.channels.isEmpty
          ? _emptyGroup(context)
          : ListenableBuilder(
              listenable: _grid,
              builder: (context, _) => EpgGrid(
                controller: _c,
                metrics: EpgGridMetrics.of(context),
                focused: _grid.hasPrimaryFocus &&
                    (!touch ||
                        FocusManager.instance.highlightMode ==
                            FocusHighlightMode.traditional),
                touch: touch,
                leading: leading,
                onTapCell: (row, cell) {
                  _c.focusAt(row,
                      time: cell.contains(_c.now.value)
                          ? _c.now.value
                          : cell.start,
                      reveal: false);
                  _openCell(_c.channels[row], cell, direct: false);
                },
                onTapChannel: (row) {
                  _c.focusAt(row, reveal: false);
                  _tuneTo(_c.channels[row]);
                },
                onLongPress: (row, cell) => _menuFor(_c.channels[row], cell),
              ),
            );

  Widget _emptyGroup(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final favorites = _c.group?.kind == EpgGroupKind.favorites;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(favorites ? RensiIcons.favorite : RensiIcons.empty,
              size: 48, color: c.text3),
          const SizedBox(height: RensiSpace.s3),
          Text(
            favorites ? context.loc.epg_no_favorites : context.loc.epg_no_channels,
            textAlign: TextAlign.center,
            style: t.bodyLarge.copyWith(color: c.text2),
          ),
        ]),
      ),
    );
  }

  Widget _tvBody(BuildContext context) {
    const m = RensiMetrics.tv;
    const metrics = EpgGridMetrics.tv;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Stack(children: [
      Positioned.fill(
        child: Focus(
          focusNode: _grid,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
                start: 32, top: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 126,
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(end: m.marginH),
                    child: _Header(
                        controller: _c,
                        preview: widget.preview,
                        video: _video),
                  ),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: _gridView(
                    context,
                    touch: false,
                    leading: _DayLabel(controller: _c, clock: widget.clock),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      if (_showGroups)
        PositionedDirectional(
          start: 0,
          top: 0,
          bottom: 0,
          width: m.marginH + metrics.channelWidth + 40,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.surface,
              border: BorderDirectional(end: BorderSide(color: c.hairline)),
            ),
            child: FocusScope(
              node: _groups,
              onKeyEvent: _onGroupsKey,
              child: Padding(
                padding: EdgeInsetsDirectional.only(
                    start: m.marginH - 12, end: 12, top: m.marginV),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Text(context.loc.epg_guide,
                          style: t.title.copyWith(color: c.text)),
                    ),
                    Expanded(child: _GroupList(state: this)),
                  ],
                ),
              ),
            ),
          ),
        ),
      Positioned(
        top: m.marginV,
        right: m.marginH,
        child: ValueListenableBuilder(
          valueListenable: _digits.buffer,
          builder: (context, value, _) => value.isEmpty
              ? const SizedBox.shrink()
              : DecoratedBox(
                  decoration: BoxDecoration(
                      color: c.surface3, borderRadius: RensiRadius.controlAll),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: RensiSpace.s4, vertical: RensiSpace.s2),
                    child: Text(value,
                        style: t.heading.copyWith(color: c.text)),
                  ),
                ),
        ),
      ),
    ]);
  }

  KeyEventResult _onGroupsKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final out =
        rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight;
    if (e.logicalKey == out || e.logicalKey == LogicalKeyboardKey.guide) {
      if (e is KeyDownEvent) _closeGroups();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _touchBody(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final phone = m.formFactor == RensiFormFactor.phone;
    return SafeArea(
      bottom: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: RensiSpace.s2, vertical: RensiSpace.s1),
          child: Row(children: [
            RensiIconButton(
              icon: RensiIcons.back,
              label: loc.epg_back,
              filled: false,
              onPressed: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: RensiSpace.s1),
            Expanded(
              child: Text(loc.epg_guide,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.title.copyWith(color: c.text)),
            ),
            if (phone)
              RensiIconButton(
                icon: _phoneList ? RensiIcons.guide : RensiIcons.viewDetail,
                label: _phoneList ? loc.epg_view_grid : loc.epg_view_list,
                filled: false,
                onPressed: () {
                  setState(() => _phoneList = !_phoneList);
                  UserPreferences.setEpgPhoneList(_phoneList);
                },
              ),
            RensiIconButton(
              icon: RensiIcons.more,
              label: loc.epg_options,
              filled: false,
              onPressed: () => _run(loc.epg_guide, _guideItems(groups: false)),
            ),
          ]),
        ),
        SizedBox(
          height: m.minTarget,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: m.marginH),
            children: [
              for (final (icon, label, onPressed) in [
                (
                  RensiIcons.filter,
                  epgGroupName(context, _c.group!),
                  _openGroups,
                ),
                if (!_listMode) ...[
                  (GuiaIcons.now, loc.epg_now, _c.goHome),
                  (GuiaIcons.day, loc.epg_pick_day, () => _pickDay()),
                ],
              ])
                Padding(
                  padding:
                      const EdgeInsetsDirectional.only(end: RensiSpace.s2),
                  child: Center(
                    child: RensiPill(
                        label: label, icon: icon, onPressed: onPressed),
                  ),
                ),
            ],
          ),
        ),
        const _RefreshLine(),
        const SizedBox(height: RensiSpace.s1),
        Expanded(
          child: _listMode
              ? _nowList(context)
              : Focus(
                  focusNode: _grid,
                  autofocus: true,
                  onKeyEvent: _onKey,
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                        start: phone ? RensiSpace.s2 : m.marginH),
                    child: _gridView(
                      context,
                      touch: true,
                      leading: _DayLabel(controller: _c, clock: widget.clock),
                    ),
                  ),
                ),
        ),
      ]),
    );
  }

  /// Teléfono: por canal, lo de ahora y lo de después; al tocar, su
  /// programación.
  Widget _nowList(BuildContext context) {
    if (_c.channels.isEmpty) return _emptyGroup(context);
    final m = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
          m.marginH, 0, m.marginH, MediaQuery.paddingOf(context).bottom + 16),
      itemCount: _c.channels.length,
      itemBuilder: (context, i) {
        final channel = _c.channels[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s2),
          child: RensiFocusable(
            key: ValueKey('f:guia:canal:${channel.id}'),
            fill: c.surface,
            onPressed: () => _schedule(channel),
            onLongPress: () => _menuFor(channel, null),
            child: Padding(
              padding: const EdgeInsets.all(RensiSpace.s3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox.square(
                    dimension: 48,
                    child: RensiArtwork(
                        url: channel.logo, title: channel.name, logo: true),
                  ),
                  const SizedBox(width: RensiSpace.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('${channel.number} · ${channel.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.bodyStrong.copyWith(color: c.text)),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 52),
                          child: EpgMiniGuide(
                            playlist: _playlist,
                            channelKey: channel.key,
                            streamId: _playlist.type == PlaylistType.xtream
                                ? channel.id
                                : null,
                            store: widget.store,
                            panel: _c.panel,
                            clock: widget.clock,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Panel de grupos de la TV: arriba las acciones de la guía (toda función de
/// tecla especial tiene aquí su control visible) y debajo los grupos.
class _GroupList extends StatefulWidget {
  const _GroupList({required this.state});
  final _EpgGuideScreenState state;

  @override
  State<_GroupList> createState() => _GroupListState();
}

class _GroupListState extends State<_GroupList> {
  late final List<(IconData, String, FutureOr<void> Function())> _actions =
      widget.state._guideItems(groups: false);
  late final List<EpgGroup> _groups = widget.state._c.groups;
  late final int _current =
      math.max(0, _groups.indexWhere((g) => g.id == widget.state._c.group?.id));
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: math.max(
        0,
        (_actions.length + _current - 3) * RensiMetrics.tv.rowHeight + 17),
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.only(bottom: RensiMetrics.tv.marginV),
      itemCount: _actions.length + 1 + _groups.length,
      itemBuilder: (context, i) {
        if (i < _actions.length) {
          final (icon, label, run) = _actions[i];
          return RensiListRow(
            key: ValueKey('f:guia:accion:$i'),
            title: label,
            icon: icon,
            onPressed: () {
              s._closeGroups();
              run();
            },
          );
        }
        if (i == _actions.length) {
          return Divider(
              height: 17,
              indent: 12,
              endIndent: 12,
              color: RensiColors.of(context).hairline2);
        }
        final n = i - _actions.length - 1;
        final g = _groups[n];
        return s._groupRow(
          context,
          g,
          s._chooseGroup,
          autofocus: n == _current,
          onFocusChange: (on) {
            if (on) s._previewGroup(g);
          },
        );
      },
    );
  }
}

/// «Todos · Hoy»: qué grupo y qué día se están mirando.
class _DayLabel extends StatelessWidget {
  const _DayLabel({required this.controller, this.clock});
  final EpgGuideController controller;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final phone = RensiFormFactor.of(context) == RensiFormFactor.phone;
    return ValueListenableBuilder(
      valueListenable: controller.viewStart,
      builder: (context, view, _) {
        final day = epgDay(
            context,
            DateTime.fromMillisecondsSinceEpoch(view.round() * 1000),
            (clock ?? DateTime.now)());
        final g = controller.group;
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            phone || g == null ? day : '$day · ${epgGroupName(context, g)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RensiType.of(context)
                .label
                .weight(700)
                .copyWith(color: c.accentText),
          ),
        );
      },
    );
  }
}

/// Cabecera de la TV: vista previa o logo, y el programa enfocado.
class _Header extends StatelessWidget {
  const _Header({required this.controller, this.preview, this.video});
  final EpgPreviewController? video;
  final EpgGuideController controller;
  final WidgetBuilder? preview;

  Widget _withVideo(Widget logo) =>
      video == null ? logo : EpgPreviewBox(controller: video!, logo: logo);

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final loc = context.loc;
    return ValueListenableBuilder(
      valueListenable: controller.detail,
      builder: (context, detail, _) {
        if (detail == null) return const SizedBox.expand();
        final channel = detail.channel;
        final cell = detail.cell;
        final p = cell.programme;
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 224,
            child: preview != null
                ? ClipRRect(
                    borderRadius: RensiRadius.controlAll,
                    child: Builder(builder: preview!),
                  )
                : _withVideo(DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: RensiRadius.controlAll,
                    ),
                    child: Center(
                      child: SizedBox(
                        width: 128,
                        height: 72,
                        child: RensiArtwork(
                            url: channel.logo,
                            title: channel.name,
                            logo: true),
                      ),
                    ),
                  )),
          ),
          const SizedBox(width: RensiSpace.s4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p?.title ?? channel.name,
                  key: const ValueKey('epg:titulo'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.title.copyWith(color: c.text),
                ),
                const SizedBox(height: RensiSpace.s1),
                ValueListenableBuilder(
                  valueListenable: controller.now,
                  builder: (context, now, _) => Row(children: [
                    Text(
                      p == null
                          ? '${channel.number}'
                          : epgRange(p.start, p.end),
                      style: t.label.copyWith(color: c.text2),
                    ),
                    if (p != null && p.isLiveAt(now)) ...[
                      const SizedBox(width: RensiSpace.s3),
                      RensiProgressBar(value: p.progressAt(now), width: 64),
                      const SizedBox(width: RensiSpace.s3),
                      Text(
                        loc.epg_minutes_left(
                            math.max(1, ((p.end - now) / 60).ceil())),
                        style: t.label.copyWith(color: c.text2),
                      ),
                    ],
                    const SizedBox(width: RensiSpace.s3),
                    Expanded(
                      child: Text(
                        p == null ? '' : channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: t.label.copyWith(color: c.text2),
                      ),
                    ),
                    if (controller.favorites.contains(channel.id))
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                            start: RensiSpace.s1),
                        child: Icon(RensiIcons.favoriteOn,
                            size: 16, color: c.gold),
                      ),
                  ]),
                ),
                const SizedBox(height: RensiSpace.s1),
                Expanded(
                  child: Text(
                    p == null
                        ? (cell.loading ? '' : loc.epg_no_info_hint)
                        : [
                            if (p.subtitle != null) p.subtitle!,
                            if (p.description != null) p.description!,
                          ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(color: c.text2),
                  ),
                ),
                const _RefreshLine(hint: true),
              ],
            ),
          ),
        ]);
      },
    );
  }
}

/// Al pie de la cabecera: «Actualizando la guía… 40 %» o, en la TV, qué hacen
/// las teclas.
class _RefreshLine extends StatelessWidget {
  const _RefreshLine({this.hint = false});
  final bool hint;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final loc = context.loc;
    return ValueListenableBuilder(
      valueListenable: EpgRefreshService.state,
      builder: (context, state, _) {
        if (!state.running && !hint) return const SizedBox.shrink();
        final f = state.progress?.fraction;
        return Padding(
          padding: EdgeInsets.symmetric(
              horizontal: hint ? 0 : RensiMetrics.of(context).marginH),
          child: Text(
            state.running
                ? '${loc.epg_updating}${f == null ? '' : ' ${(f * 100).round()} %'}'
                : loc.epg_keys_hint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.caption.copyWith(color: c.text3),
          ),
        );
      },
    );
  }
}
