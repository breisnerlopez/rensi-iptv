import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/guia_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/epg/epg_actions.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/reminder_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

/// «Mis recordatorios» en un panel.
Future<void> showEpgReminders(BuildContext context) => remoteNavigable(context, () => showRensiPanel<void>(
      context,
      title: context.loc.epg_my_reminders,
      builder: (context) => const EpgRemindersList(),
    ));

/// Recordatorios pendientes, por hora. OK quita el enfocado, y la misma fila
/// ofrece deshacerlo. Sirve suelta (p. ej. como pestaña de Mi lista).
class EpgRemindersList extends StatefulWidget {
  const EpgRemindersList({super.key, this.shrinkWrap = true, this.clock});
  final bool shrinkWrap;
  final DateTime Function()? clock;

  @override
  State<EpgRemindersList> createState() => _EpgRemindersListState();
}

class _EpgRemindersListState extends State<EpgRemindersList> {
  final ReminderService _service = ReminderService(getIt<AppDatabase>());
  List<ReminderData>? _all;
  Map<String, String> _names = const {};
  final Set<String> _removed = {};

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await _service.pending(now: _now);
    final names = <String, String>{};
    final db = getIt<AppDatabase>();
    for (final id in {for (final r in all) r.playlistId}) {
      final p = await db.getPlaylistById(id);
      if (p == null) continue;
      final channels = await EpgChannels(db).load(p.id, p.type);
      for (final r in all.where((r) => r.playlistId == id)) {
        final c = EpgChannels.find(channels, r.channelId);
        if (c != null) names[r.id] = c.name;
      }
    }
    if (mounted) {
      setState(() {
        _all = all;
        _names = names;
      });
    }
  }

  Future<void> _toggle(ReminderData r) async {
    if (_removed.contains(r.id)) {
      final ok = await _service.schedule(
        playlistId: r.playlistId,
        channelId: r.channelId,
        title: r.title,
        start: r.start,
        channelName: _names[r.id],
      );
      if (ok && mounted) setState(() => _removed.remove(r.id));
      return;
    }
    await _service.remove(r);
    if (mounted) setState(() => _removed.add(r.id));
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final all = _all;
    if (all == null) {
      return const Padding(
        padding: EdgeInsets.all(RensiSpace.s5),
        child: Center(child: RensiLoadingDots()),
      );
    }
    if (all.isEmpty) {
      return ListView(
        shrinkWrap: widget.shrinkWrap,
        padding: EdgeInsets.zero,
        children: [
          RensiListRow(
            title: loc.epg_no_reminders,
            subtitle: loc.epg_no_reminders_hint,
            icon: GuiaIcons.reminder,
            autofocus: true,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      );
    }
    return ListView.builder(
      shrinkWrap: widget.shrinkWrap,
      padding: EdgeInsets.zero,
      itemCount: all.length,
      itemBuilder: (context, i) {
        final r = all[i];
        final removed = _removed.contains(r.id);
        final when =
            '${epgDay(context, r.start, _now)} ${epgClock(epgSeconds(r.start))}';
        final name = _names[r.id];
        return RensiListRow(
          key: ValueKey('f:recordatorio:$i'),
          title: removed ? loc.epg_undo : r.title,
          subtitle: removed ? r.title : '$when${name == null ? '' : ' · $name'}',
          icon: removed ? GuiaIcons.reminder : GuiaIcons.reminderOn,
          autofocus: i == 0,
          onPressed: () => _toggle(r),
        );
      },
    );
  }
}

/// Avisa en pantalla, sobre lo que haya, cuando va a empezar un programa con
/// recordatorio. Solo en TV: en el teléfono ya lo hace la notificación.
///
/// Se arranca una vez, con la app abierta: `EpgReminderAlerts.start();`
abstract final class EpgReminderAlerts {
  static ReminderWatcher? _watcher;

  static void start() {
    if (_watcher != null) return;
    final service = ReminderService(getIt<AppDatabase>());
    if (!ResponsiveHelper.isTelevisionDevice) {
      unawaited(service.rearm().catchError((Object _) {}));
      return;
    }
    _watcher = ReminderWatcher(service, (r) {
      final context = appNavigatorKey.currentContext;
      if (context != null && context.mounted) unawaited(show(context, r));
    })
      ..start();
  }

  static void stop() {
    _watcher?.stop();
    _watcher = null;
  }

  /// El aviso. Se quita solo al minuto; el foco empieza en «Ahora no» para que
  /// un OK dado a la película no cambie de canal.
  @visibleForTesting
  static Future<void> show(BuildContext context, ReminderData r) async {
    final loc = context.loc;
    final db = getIt<AppDatabase>();
    final playlist = AppState.currentPlaylist;
    EpgChannelRef? channel;
    if (playlist != null && playlist.id == r.playlistId) {
      channel = EpgChannels.find(
          await EpgChannels(db).load(playlist.id, playlist.type), r.channelId);
    }
    if (!context.mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    ModalRoute<Object?>? route;
    final timeout = Timer(const Duration(minutes: 1), () {
      // Su propia ruta, no la de arriba: puede haber algo abierto encima.
      final r = route;
      if (r != null && r.isActive) navigator.removeRoute(r);
    });
    final minutes =
        (r.start.difference(DateTime.now()).inSeconds / 60).ceil();
    final watch = await remoteNavigable(context, () => showRensiDialog<bool>(
      context,
      title: r.title,
      message: [
        minutes > 0 ? loc.epg_starts_in(minutes) : loc.epg_starts_now,
        if (channel != null) channel.name,
      ].join(' · '),
      overVideo: true,
      content: Builder(builder: (context) {
        route = ModalRoute.of(context);
        return const SizedBox.shrink();
      }),
      actions: [
        RensiDialogAction(
            label: loc.epg_not_now, value: false, autofocus: true),
        if (channel != null)
          RensiDialogAction(
              label: loc.epg_watch_channel,
              value: true,
              style: RensiButtonStyle.primary),
      ],
    ));
    timeout.cancel();
    await ReminderService(db).remove(r);
    if (watch == true && channel != null && context.mounted) {
      await _watch(context, playlist!, channel);
    }
  }

  static Future<void> _watch(BuildContext context, Playlist playlist,
      EpgChannelRef channel) async {
    await closeActivePlayer(Navigator.of(context, rootNavigator: true));
    if (context.mounted) await epgTune(context, playlist, channel);
  }

  /// Cierra lo que se esté reproduciendo (y lo que tenga abierto encima) antes de
  /// abrir otro canal: dos reproductores a la vez son dos descodificadores, dos
  /// audios y dos conexiones con el proveedor. Lo de debajo se conserva: ATRÁS
  /// vuelve a la ficha desde la que se veía la película.
  static Future<void> closeActivePlayer(NavigatorState navigator,
      {bool Function(Widget w)? isPlayer}) async {
    if (!PlayerState.isPlayerActive) return;
    // La ruta del reproductor, esté o no debajo de otras.
    ModalRoute<Object?>? route;
    void visit(Element e) {
      if (isPlayer?.call(e.widget) ?? e.widget is PlayerWidget) {
        route = ModalRoute.of(e);
      } else {
        e.visitChildElements(visit);
      }
    }

    navigator.context.visitChildElements(visit);
    final r = route;
    if (r == null || r.isFirst || r.navigator != navigator) return;
    navigator
      ..popUntil((x) => x == r)
      ..pop();
    // Se da de baja al terminar la transición; en una TV lenta, más tarde.
    for (var i = 0; i < 100 && PlayerState.isPlayerActive; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}
