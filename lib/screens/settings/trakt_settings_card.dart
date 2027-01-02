import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/trakt/trakt_connect_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_review_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_unmatched_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import '../../widgets/tv_only_guard.dart';

/// Ajustes → Trakt: cuenta, estado y qué se sincroniza.
class TraktSettingsCard extends StatefulWidget {
  const TraktSettingsCard({super.key, this.service});

  final TraktService? service;

  @override
  State<TraktSettingsCard> createState() => _TraktSettingsCardState();
}

class _TraktSettingsCardState extends State<TraktSettingsCard> {
  late final TraktService _service = widget.service ?? TraktService.instance;
  String _ownId = '';

  @override
  void initState() {
    super.initState();
    _service.load();
    _loadOwnId();
  }

  Future<void> _loadOwnId() async {
    final id = await UserPreferences.getTraktClientIdCustom();
    if (mounted) setState(() => _ownId = id);
  }

  Future<void> _push(Widget screen) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => screen));

  Future<void> _editOwnId() async {
    final loc = context.loc;
    final v = await askTraktText(
      context,
      title: loc.trk_client_id,
      hint: loc.trk_client_id_hint,
      initial: _ownId,
    );
    if (v == null) return;
    await _service.setCustomClientId(v);
    await _loadOwnId();
  }

  Future<void> _disconnect() async {
    final loc = context.loc;
    // Desconectar la cuenta: solo con el mando de este aparato.
    final ok = await TvOnlyGuard.during('desconectar Trakt', () => showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.trk_disconnect_q),
        content: Text(loc.trk_disconnect_body),
        actions: [
          TraktButton(
            key: const ValueKey('f:trakt:no_desconectar'),
            label: loc.trk_cancel,
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
          ),
          TraktButton(
            key: const ValueKey('f:trakt:si_desconectar'),
            label: loc.trk_disconnect,
            primary: true,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    ));
    if (ok == true) await _service.disconnect();
  }

  Future<void> _undo() async {
    final messenger = ScaffoldMessenger.of(context);
    final done = context.loc.trk_undone;
    if (await _service.undoLastUpload()) {
      messenger.showSnackBar(SnackBar(content: Text(done)));
    }
  }

  String _lastSync() {
    final loc = context.loc;
    if (_service.syncing) return loc.trk_syncing;
    final error = _service.lastError;
    final at = _service.lastSyncAt;
    if (at == null) {
      return error == null
          ? loc.trk_never_synced
          : traktErrorText(context, error);
    }
    final m = MaterialLocalizations.of(context);
    final hour = m.formatTimeOfDay(
      TimeOfDay.fromDateTime(at),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final when = DateUtils.isSameDay(at, DateTime.now())
        ? hour
        : '${m.formatShortDate(at)}, $hour';
    final n = _service.received ?? 0;
    final here = _service.matched ?? 0;
    return [
      if (error != null) traktErrorText(context, error),
      loc.trk_last_sync(when, n),
      // Recibir sin que nada case con las listas es justo lo que hay que ver.
      if (n > 0) loc.trk_last_sync_in_lists(here),
    ].join(' · ');
  }

  Widget _tile(
    String id,
    String title, {
    String? subtitle,
    VoidCallback? onTap,
    bool opens = false,
    bool destructive = false,
  }) =>
      RensiListRow(
        key: ValueKey('f:trakt:$id'),
        title: title,
        subtitle: subtitle,
        // El motivo de un fallo de sincronización no puede salir cortado.
        subtitleLines: 3,
        chevron: opens,
        destructive: destructive,
        onPressed: onTap,
      );

  Widget _switch(
    String id,
    String title,
    bool value,
    Future<void> Function(bool) save, {
    String? subtitle,
    bool enabled = true,
  }) =>
      RensiListRow.toggle(
        key: ValueKey('f:trakt:$id'),
        title: title,
        subtitle: subtitle,
        subtitleLines: 2,
        on: value,
        onChanged: enabled
            ? (v) => _service.updateSettings(() => save(v))
            : null,
      );

  List<Widget> _rows() {
    final loc = context.loc;
    final s = _service.settings;
    final own = _tile(
      'id_propio',
      loc.trk_client_id,
      subtitle: _ownId.isEmpty ? loc.trk_client_id_sub : loc.trk_client_id_set,
      onTap: _editOwnId,
    );
    switch (_service.status) {
      case TraktStatus.loading:
        return const [];
      case TraktStatus.notConfigured:
        return [
          _tile('sin_configurar', loc.trk_not_configured,
              subtitle: loc.trk_not_configured_sub),
          own,
        ];
      case TraktStatus.disconnected:
        return [
          _tile('conectar', loc.trk_connect,
              subtitle: loc.trk_intro,
              opens: true,
                onTap: () => _push(TraktConnectScreen(service: _service))),
          own,
        ];
      case TraktStatus.needsReconnect:
        return [
          _tile('reconectar', loc.trk_reconnect,
              subtitle: loc.trk_reconnect_sub,
              opens: true,
                onTap: () => _push(TraktConnectScreen(service: _service))),
          _tile('desconectar', loc.trk_disconnect,
              destructive: true, onTap: _disconnect),
        ];
      case TraktStatus.connected:
        final on = s.enabled;
        final undoable = _service.undoable;
        return [
          if (_service.asksSendOff)
            _tile('envio_apagado', loc.trk_send_off_q,
                onTap: () => askTraktSendOff(context, _service)),
          if (_service.heldCount > 0)
            _tile('pendientes',
                loc.trk_held_q(_service.heldCount),
                onTap: () => askTraktHeld(context, _service)),
          if (!_service.plan.isEmpty)
            _tile('vista_previa', loc.trk_review_tile,
                opens: true,
                onTap: () => _push(TraktReviewScreen(service: _service))),
          _tile(
            'sincronizar',
            _service.username.isEmpty
                ? loc.trk_connected
                : loc.trk_connected_as(_service.username),
            subtitle: [
              _lastSync(),
              if (_service.pendingCount > 0)
                loc.trk_pending(_service.pendingCount),
              if (on && !_service.syncing) loc.trk_sync_now,
            ].join(' · '),
            onTap: on ? () => _service.syncNow(force: true) : null,
          ),
          if (_service.store.accountLimitHit)
            _tile('limite', loc.trk_limit),
          _switch('activo', loc.trk_opt_enabled,
              s.enabled, UserPreferences.setTraktEnabled,
              subtitle: loc.trk_opt_enabled_sub),
          _switch('enviar_lo_visto', loc.trk_opt_send, s.send,
              UserPreferences.setTraktSend,
              subtitle: loc.trk_opt_send_sub, enabled: on),
          _switch('registrar', loc.trk_opt_scrobble, s.scrobble,
              UserPreferences.setTraktSyncScrobble,
              subtitle: loc.trk_opt_scrobble_sub, enabled: s.sends),
          _switch('vistos', loc.trk_opt_history,
              s.history, UserPreferences.setTraktSyncHistory,
              enabled: on),
          _switch('posiciones', loc.trk_opt_progress,
              s.progress, UserPreferences.setTraktSyncProgress,
              enabled: on),
          _switch('deseos', loc.trk_opt_watchlist,
              s.watchlist, UserPreferences.setTraktSyncWatchlist,
              subtitle: loc.trk_opt_watchlist_sub, enabled: on),
          if (_service.unmatched.isNotEmpty)
            _tile('sin_emparejar', loc.trk_unmatched(_service.unmatched.length),
                subtitle: loc.trk_unmatched_sub,
                opens: true,
                onTap: () => _push(TraktUnmatchedScreen(service: _service))),
          if (undoable > 0)
            _tile('deshacer', loc.trk_undo,
                subtitle: loc.trk_undo_sub(undoable), onTap: _undo),
          _tile('desconectar', loc.trk_disconnect,
              destructive: true, onTap: _disconnect),
        ];
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          final rows = _rows();
          if (rows.isEmpty) return const SizedBox.shrink();
          final m = RensiMetrics.of(context);
          return RensiRowGroup(
            title: context.loc.trk_title,
            flat: true,
            children: [
              ...rows,
              Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: m.rowPadding, vertical: RensiSpace.s2),
                child: Text(
                  context.loc.trk_attribution,
                  style: RensiType.of(context)
                      .caption
                      .copyWith(color: RensiColors.of(context).text2),
                ),
              ),
            ],
          );
        },
      );
}
