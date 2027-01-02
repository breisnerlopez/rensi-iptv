// «Grabaciones»: lo grabado de los canales en directo, para verlo o borrarlo.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/screens/downloads/play_download.dart'
    show offlinePlaylistId;
import 'package:rensi_iptv/screens/settings/settings_actions.dart';
import 'package:rensi_iptv/screens/settings/settings_dialogs.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_server.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/utils/recording_text.dart';
import 'package:rensi_iptv/utils/resume_position.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_recording_mark.dart';
import 'package:rensi_iptv/widgets/recording/recording_bridge.dart';

export 'package:rensi_iptv/utils/recording_text.dart';

/// Por qué terminó, para la fila; null si la paró el usuario (nada que contar).
String? recordingEndText(RecordingEnd? end, AppLocalizations loc) =>
    switch (end) {
      RecordingEnd.space => loc.ret_rec_end_space,
      RecordingEnd.slow => loc.ret_rec_end_slow,
      RecordingEnd.error => loc.ret_rec_end_error,
      RecordingEnd.channel => loc.ret_rec_end_channel,
      RecordingEnd.limit => loc.ret_rec_end_limit,
      RecordingEnd.killed => loc.ret_rec_end_killed,
      RecordingEnd.paused => loc.ret_rec_end_pause,
      RecordingEnd.fileLimit => loc.ret_rec_end_filesize,
      RecordingEnd.provider => loc.ret_rec_end_provider,
      RecordingEnd.storage => loc.ret_rec_end_storage,
      RecordingEnd.stopped || null => null,
    };

/// Lo que le falta de lo ya visto (empezó «desde hace N min»), para la fila;
/// null si nada.
String? recordingMissingText(RecordingCard? card, AppLocalizations loc) =>
    card == null || !(card.gap || card.partial) ? null : loc.ret_rec_end_gap;

/// Es una TV (con mando); las pruebas lo sustituyen.
@visibleForTesting
bool Function() recordingsOnTv = () => ResponsiveHelper.isTelevisionDevice;

/// Abre el reproductor con una grabación, desde [startMs]; las pruebas lo
/// sustituyen.
@visibleForTesting
Widget Function(ContentItem item, int startMs) recordingPlayer =
    (item, startMs) => Scaffold(
          backgroundColor: RensiColors.dark().bg,
          body: PlayerWidget(
              contentItem: item, queue: [item], startPositionMs: startMs),
        );

/// Por dónde se dejó [path] la última vez que se vio, y cuánto dura según el
/// reproductor; las pruebas lo sustituyen. Se lee y se borra: el progreso de
/// una grabación vive en su ficha, no en el historial (no es contenido de
/// ninguna lista, y su identificador es una ruta de este aparato).
@visibleForTesting
Future<(Duration watched, Duration total)?> Function(String path)
    takeRecordingProgress = (path) async {
  final history = WatchHistoryService();
  final row = await history.getWatchHistory(offlinePlaylistId, path);
  if (row == null) return null;
  await history.deleteWatchHistory(offlinePlaylistId, path);
  return (row.watchDuration ?? Duration.zero, row.totalDuration ?? Duration.zero);
};

class RecordingsScreen extends StatefulWidget {
  const RecordingsScreen({super.key});

  /// Pide el PIN para ver una grabación protegida. Verdadero si se puede (o
  /// si no hay PIN puesto: no hay con qué preguntar).
  @visibleForTesting
  static Future<bool> Function(BuildContext context) askPin = _askPin;

  static Future<bool> _askPin(BuildContext context) async {
    try {
      if (!await ParentalService.instance.hasPin()) return true;
    } catch (_) {
      return true;
    }
    if (!context.mounted) return false;
    return showParentalPinDialog(context);
  }

  @override
  State<RecordingsScreen> createState() => _RecordingsScreenState();
}

class _RecordingsScreenState extends State<RecordingsScreen> {
  List<Recording>? _items;
  int? _free;
  final _server = RecordingServer();

  /// Elegidas para borrar; null si no se está eligiendo.
  Set<String>? _picked;

  final Map<String, FocusNode> _nodes = {};

  /// La fila que recibe el foco al pintar (tras borrar: la vecina).
  String? _focusNext;

  @override
  void initState() {
    super.initState();
    DvrService.instance.since.addListener(_onRecordingChanged);
    _onRecordingChanged(reload: false);
    _load();
  }

  /// Segundero de la fila «Grabando ahora» (solo mientras se graba).
  Timer? _nowTick;

  /// Empieza o acaba una grabación con esta pantalla abierta: la fila de
  /// arriba aparece o se va, y la que acaba pasa a la lista.
  void _onRecordingChanged({bool reload = true}) {
    final on = DvrService.instance.since.value != null;
    if (on) {
      _nowTick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _nowTick?.cancel();
      _nowTick = null;
    }
    if (reload && mounted) unawaited(_load());
  }

  /// La fila de lo que se está grabando: OK pregunta si se para.
  Widget _nowRow(BuildContext context) {
    final loc = context.loc;
    final dvr = DvrService.instance;
    final since = dvr.since.value ?? DvrService.instance.clock();
    final elapsed = recordingElapsed(DvrService.instance.clock().difference(since));
    final bytes = dvr.activeBytes;
    final saving = dvr.saving.value;
    return RensiListRow(
      key: const ValueKey('recordings:now'),
      icon: RensiIcons.record,
      title: dvr.recordingLocked
          ? loc.ret_rec_protected
          : dvr.recordingChannel.isEmpty
              ? loc.ret_rec_now
              : dvr.recordingChannel,
      subtitle: saving ? loc.ret_rec_saving : '${loc.ret_rec_now} · $elapsed',
      value: saving ? null : loc.dvr_stop,
      semanticValue: '${loc.ret_rec_sr_recording(DvrService.instance.clock().difference(since).inMinutes)}, '
          '${recordingSize(bytes, loc)}',
      autofocus: true,
      enabled: !saving,
      onPressed: () async {
        if (await askStopRecording(context) && mounted) await _load();
      },
    );
  }

  @override
  void dispose() {
    DvrService.instance.since.removeListener(_onRecordingChanged);
    _nowTick?.cancel();
    unawaited(_server.close());
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// Lleva el foco a una fila. Olvida el camino recorrido con la cruceta: si
  /// no, el primer ABAJO «vuelve» a la fila de la que se vino, que es esta, y
  /// no hace nada.
  void _focusRow(String? path) {
    final node = _nodes[path];
    if (!mounted || node == null) return;
    final context = node.context, scope = node.nearestScope;
    if (context != null && scope != null) {
      FocusTraversalGroup.maybeOf(context)?.invalidateScopeData(scope);
    }
    node.requestFocus();
  }

  FocusNode _node(String path) =>
      _nodes.putIfAbsent(path, () => FocusNode(debugLabel: 'grabación'));

  Future<void> _load() async {
    final dvr = DvrService.instance;
    // Primero la lista (sin abrir ningún vídeo); las duraciones, después.
    final fast = await dvr.listFast();
    final free = await dvr.freeInTarget();
    if (!mounted) return;
    _show(fast, free);
    final items = await dvr.measure(fast);
    if (!mounted) return;
    // Mientras se medía pudo cambiar (un borrado): solo se añade la duración.
    final known = {for (final r in items) r.path: r.duration};
    setState(() => _items = [
          for (final r in _items ?? const <Recording>[])
            r.duration == null ? r.withDuration(known[r.path]) : r,
        ]);
  }

  void _show(List<Recording> items, int? free) {
    final dvr = DvrService.instance;
    setState(() {
      _items = items;
      _free = free;
      final alive = {for (final r in items) r.path};
      _nodes.removeWhere((path, node) {
        if (alive.contains(path)) return false;
        node.dispose();
        return true;
      });
      _picked?.removeWhere((p) => !alive.contains(p));
    });
    final focus = _focusNext;
    _focusNext = null;
    if (focus != null && _nodes.containsKey(focus)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusRow(focus));
    }
    // Lo recuperado tras un cierre a la fuerza se cuenta una vez.
    final recovered = dvr.recovered.value;
    if (recovered > 0) {
      dvr.recovered.value = 0;
      RensiToast.show(context, context.loc.ret_rec_recovered(recovered));
    }
  }

  String _when(BuildContext context, DateTime at) {
    final m = MaterialLocalizations.of(context);
    final time = m.formatTimeOfDay(TimeOfDay.fromDateTime(at),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
    return '${m.formatShortDate(at)} · $time';
  }

  /// Canal (si el nombre es el del programa) · fecha · hora · duración.
  /// Una grabación protegida no dice qué es sin el PIN.
  bool _masked(Recording r) =>
      r.card.locked && !ParentalService.instance.isUnlocked;

  String _name(Recording r) =>
      _masked(r) ? context.loc.ret_rec_protected : r.name;

  String _facts(BuildContext context, Recording r) => [
        if (!_masked(r) && r.name != r.channel) r.channel,
        _when(context, r.startedAt),
        if (r.duration != null) recordingLength(r.duration!),
      ].join(' · ');

  /// Segunda línea: por qué terminó y por dónde se va; null si no hay nada.
  String? _state(AppLocalizations loc, Recording r) {
    final parts = [
      ?recordingEndText(r.card.end, loc),
      ?recordingMissingText(r.card, loc),
      if (r.card.seen)
        loc.ret_rec_seen
      else if (r.card.watched > Duration.zero)
        loc.ret_rec_left_at(recordingLength(r.card.watched)),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// La fila que se queda con el foco si se borran [gone].
  String? _neighbour(Set<String> gone) {
    final items = _items ?? const <Recording>[];
    final first = items.indexWhere((r) => gone.contains(r.path));
    if (first < 0) return null;
    for (var i = first + 1; i < items.length; i++) {
      if (!gone.contains(items[i].path)) return items[i].path;
    }
    for (var i = first - 1; i >= 0; i--) {
      if (!gone.contains(items[i].path)) return items[i].path;
    }
    return null;
  }

  Future<void> _open(Recording r) async {
    final loc = context.loc;
    final resume = !r.card.seen && r.card.watched > Duration.zero;
    final choice = await askSettingChoice<String>(
      context,
      title: _name(r),
      options: [
        if (resume) ...[
          ('resume', loc.ret_rec_resume(recordingLength(r.card.watched))),
          ('play', loc.ret_rec_from_start),
        ] else
          ('play', loc.ret_play),
        // Escribir con el mando no es cómodo: el nombre se cambia en el
        // teléfono o la tableta.
        if (!recordingsOnTv() && !_masked(r)) ('rename', loc.ret_rec_rename),
        ('delete', loc.ret_delete),
      ],
      current: resume ? 'resume' : 'play',
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'resume':
        return _play(r, from: r.card.watched);
      case 'play':
        return _play(r);
      case 'rename':
        return _rename(r);
      case 'delete':
        final sure = await confirmDestructive(
          context,
          title: loc.ret_delete_confirm(_name(r)),
          message: '${_facts(context, r)} · ${recordingSize(r.bytes, loc)}',
          action: loc.ret_delete,
        );
        if (sure && mounted) await _delete({r.path});
    }
  }

  Future<void> _rename(Recording r) async {
    final loc = context.loc;
    final name = await askSettingText(context,
        title: loc.ret_rec_rename, initial: r.name);
    if (name == null || !mounted) return;
    // Vacío: vuelve a llamarse como el programa o el canal.
    r.card.copyWith(title: name.trim()).write(r.path);
    _focusNext = r.path;
    await _load();
  }

  Future<void> _delete(Set<String> paths) async {
    final loc = context.loc;
    final items = _items ?? const <Recording>[];
    _focusNext = _neighbour(paths);
    var done = 0;
    for (final r in items) {
      if (paths.contains(r.path) && await DvrService.instance.delete(r)) done++;
    }
    if (!mounted) return;
    setState(() => _picked = null);
    if (done > 0) {
      RensiToast.show(
          context, done == 1 ? loc.ret_deleted : loc.ret_rec_deleted_n(done));
    }
    await _load();
  }

  /// «Borrar varias»: elegirlas una a una, o todas las ya vistas.
  Future<void> _manage() async {
    final loc = context.loc;
    final items = _items ?? const <Recording>[];
    final seen = {
      for (final r in items)
        if (r.card.seen) r.path,
    };
    final choice = await askSettingChoice<String>(
      context,
      title: loc.ret_rec_manage,
      options: [
        ('pick', loc.ret_rec_pick),
        if (seen.isNotEmpty) ('seen', loc.ret_rec_delete_seen(seen.length)),
      ],
      current: 'pick',
    );
    if (!mounted || choice == null) return;
    if (choice == 'pick') {
      setState(() => _picked = {});
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _focusRow(items.firstOrNull?.path));
      return;
    }
    await _confirmDelete(seen);
  }

  Future<void> _confirmDelete(Set<String> paths) async {
    if (paths.isEmpty) return;
    final loc = context.loc;
    final bytes = (_items ?? const <Recording>[])
        .where((r) => paths.contains(r.path))
        .fold(0, (a, r) => a + r.bytes);
    final sure = await confirmDestructive(
      context,
      title: loc.ret_rec_delete_n_confirm(paths.length),
      message: loc.ret_rec_size_freed(recordingSize(bytes, loc)),
      action: loc.ret_delete,
    );
    if (sure && mounted) await _delete(paths);
  }

  void _toggle(String path) => setState(() {
        final picked = _picked!;
        if (!picked.remove(path)) picked.add(path);
      });

  Future<void> _play(Recording r, {Duration from = Duration.zero}) async {
    // Protegida: hereda el PIN del canal del que salió.
    if (_masked(r)) {
      if (!await RecordingsScreen.askPin(context)) return;
      if (!mounted) return;
      setState(() {}); // ya se pueden enseñar los nombres
    }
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
      // Por `127.0.0.1`, como una película: así la abre el decodificador por
      // hardware igual que cualquier otra (ver [RecordingServer]).
      final String url;
      try {
        // En varias partes se ve de un tirón, como una sola.
        url = await _server.serveAll(r.files);
      } catch (_) {
        if (mounted) {
          RensiToast.show(context, context.loc.ret_rec_open_failed,
              isError: true);
        }
        return;
      }
      if (!mounted) return;
      // Después de cambiar de lista: con una lista Xtream activa, la dirección
      // se montaría como la de una película del proveedor.
      final item = ContentItem(
        r.path,
        _name(r),
        '',
        ContentType.vod,
        containerExtension: 'ts',
        m3uItem: M3uItem(
          id: r.path,
          playlistId: offlinePlaylistId,
          url: url,
          contentType: ContentType.vod,
          name: _name(r),
        ),
      );
      await Navigator.of(context).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'grabacion'),
        builder: (_) => recordingPlayer(item, from.inMilliseconds),
      ));
    } finally {
      AppState.currentPlaylist = saved;
      unawaited(_server.close());
    }
    // Por dónde se dejó pasa a la ficha de la grabación.
    try {
      final progress = await takeRecordingProgress(r.path);
      if (progress != null) {
        final (watched, total) = progress;
        final seen = isFinished(watched.inMilliseconds, total.inMilliseconds);
        (RecordingCard.read(r.path) ?? r.card)
            .copyWith(watched: seen ? Duration.zero : watched, seen: seen)
            .write(r.path);
      }
    } catch (_) {}
    if (!mounted) return;
    _focusNext = r.path;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final items = _items;
    final picked = _picked;
    final recordingNow = DvrService.instance.since.value != null ||
        DvrService.instance.saving.value;
    return PopScope(
      // ATRÁS mientras se eligen: deja de elegir, no sale.
      canPop: picked == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _picked != null) setState(() => _picked = null);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(loc.ret_recordings)),
        body: items == null
            ? const Center(child: CircularProgressIndicator())
            : items.isEmpty && !recordingNow
                ? _empty(context)
                : ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      _summary(context, items),
                      if (recordingNow && picked == null) _nowRow(context),
                      if (picked == null && items.length > 1)
                        RensiListRow(
                          key: const ValueKey('recordings:manage'),
                          icon: RensiIcons.delete,
                          title: loc.ret_rec_manage,
                          chevron: true,
                          onPressed: _manage,
                        ),
                      if (picked != null) ...[
                        RensiListRow(
                          key: const ValueKey('recordings:delete_picked'),
                          icon: RensiIcons.delete,
                          title: loc.ret_rec_delete_n(picked.length),
                          destructive: true,
                          enabled: picked.isNotEmpty,
                          onPressed: () => _confirmDelete({...picked}),
                        ),
                        RensiListRow(
                          key: const ValueKey('recordings:cancel_pick'),
                          title: loc.cancel,
                          onPressed: () => setState(() => _picked = null),
                        ),
                      ],
                      for (final (i, r) in items.indexed) _row(context, r, i),
                    ],
                  ),
      ),
    );
  }

  Widget _summary(BuildContext context, List<Recording> items) {
    final loc = context.loc;
    final used = recordingSize(items.fold(0, (a, r) => a + r.bytes), loc);
    final free = _free;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
      child: Text(
        // Si no se sabe lo libre, no se dice (nada de «?»).
        free == null
            ? loc.ret_rec_summary_used(used)
            : loc.ret_rec_summary(used, gbLabelOf(free, loc.localeName)),
        key: const ValueKey('recordings_summary'),
        style: RensiType.of(context)
            .label
            .copyWith(color: RensiColors.of(context).text2),
      ),
    );
  }

  static String gbLabelOf(int bytes, String locale) =>
      NumberFormat('0.0', locale).format(bytes / (1024 * 1024 * 1024));

  Widget _row(BuildContext context, Recording r, int i) {
    final loc = context.loc;
    final picked = _picked;
    final state = _state(loc, r);
    final facts = _facts(context, r);
    final size = recordingSize(r.bytes, loc);
    final chosen = picked?.contains(r.path) ?? false;
    return RensiListRow(
      key: ValueKey('recording:${r.path}'),
      focusNode: _node(r.path),
      title: _name(r),
      subtitle: state == null ? facts : '$facts\n$state',
      subtitleLines: state == null ? 1 : 2,
      value: size,
      leading: picked == null
          ? null
          : Icon(
              chosen ? Icons.check_box : Icons.check_box_outline_blank,
              key: ValueKey('recording:check:${chosen ? 'on' : 'off'}:${r.path}'),
            ),
      selected: chosen,
      semanticValue: [facts, ?state, size].join(', '),
      autofocus: i == 0 && DvrService.instance.since.value == null,
      chevron: picked == null,
      onPressed: () => picked == null ? _open(r) : _toggle(r.path),
    );
  }

  Widget _empty(BuildContext context) {
    final loc = context.loc;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(loc.ret_recordings_empty, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            RensiButton(
              key: const ValueKey('recordings:go_live'),
              label: loc.ret_rec_go_live,
              icon: RensiIcons.live,
              autofocus: true,
              onPressed: () => AppNavigation.openSection(AppSection.live),
            ),
          ],
        ),
      ),
    );
  }
}
