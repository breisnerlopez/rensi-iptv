import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/redesign/rensi_settings.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/trakt/trakt_connect_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_review_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_unmatched_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/widgets/section_title_widget.dart';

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
    final ok = await showDialog<bool>(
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
    );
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
    IconData icon,
    String title, {
    String? subtitle,
    VoidCallback? onTap,
  }) =>
      ListTile(
        key: ValueKey('f:trakt:$id'),
        leading: Icon(icon),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        onTap: onTap,
      );

  Widget _switch(
    String id,
    IconData icon,
    String title,
    bool value,
    Future<void> Function(bool) save, {
    String? subtitle,
    bool enabled = true,
  }) =>
      SwitchListTile(
        key: ValueKey('f:trakt:$id'),
        secondary: Icon(icon),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        value: value,
        onChanged: enabled
            ? (v) => _service.updateSettings(() => save(v))
            : null,
      );

  List<Widget> _rows() {
    final loc = context.loc;
    final s = _service.settings;
    final own = _tile(
      'id_propio',
      Icons.key_outlined,
      loc.trk_client_id,
      subtitle: _ownId.isEmpty ? loc.trk_client_id_sub : loc.trk_client_id_set,
      onTap: _editOwnId,
    );
    switch (_service.status) {
      case TraktStatus.loading:
        return const [];
      case TraktStatus.notConfigured:
        return [
          _tile('sin_configurar', Icons.sync_disabled, loc.trk_not_configured,
              subtitle: loc.trk_not_configured_sub),
          own,
        ];
      case TraktStatus.disconnected:
        return [
          _tile('conectar', Icons.link, loc.trk_connect,
              subtitle: loc.trk_intro,
              onTap: () => _push(TraktConnectScreen(service: _service))),
          own,
        ];
      case TraktStatus.needsReconnect:
        return [
          _tile('reconectar', Icons.link_off, loc.trk_reconnect,
              subtitle: loc.trk_reconnect_sub,
              onTap: () => _push(TraktConnectScreen(service: _service))),
          _tile('desconectar', Icons.logout, loc.trk_disconnect,
              onTap: _disconnect),
        ];
      case TraktStatus.connected:
        final on = s.enabled;
        final undoable = _service.undoable;
        return [
          if (_service.heldCount > 0)
            _tile('pendientes', RensiIcons.outbox,
                loc.trk_held_q(_service.heldCount),
                onTap: () => askTraktHeld(context, _service)),
          if (!_service.plan.isEmpty)
            _tile('vista_previa', RensiIcons.send,
                loc.trk_review_tile,
                onTap: () => _push(TraktReviewScreen(service: _service))),
          _tile(
            'sincronizar',
            Icons.sync,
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
            _tile('limite', Icons.info_outline, loc.trk_limit),
          _switch('activo', Icons.power_settings_new, loc.trk_opt_enabled,
              s.enabled, UserPreferences.setTraktEnabled,
              subtitle: loc.trk_opt_enabled_sub),
          _switch('enviar_lo_visto', RensiIcons.send,
              loc.trk_opt_send, s.send, UserPreferences.setTraktSend,
              subtitle: loc.trk_opt_send_sub, enabled: on),
          _switch('registrar', Icons.play_circle_outline,
              loc.trk_opt_scrobble, s.scrobble,
              UserPreferences.setTraktSyncScrobble,
              subtitle: loc.trk_opt_scrobble_sub, enabled: s.sends),
          _switch('vistos', Icons.check_circle_outline, loc.trk_opt_history,
              s.history, UserPreferences.setTraktSyncHistory,
              enabled: on),
          _switch('posiciones', Icons.timelapse, loc.trk_opt_progress,
              s.progress, UserPreferences.setTraktSyncProgress,
              enabled: on),
          _switch('deseos', Icons.bookmark_border, loc.trk_opt_watchlist,
              s.watchlist, UserPreferences.setTraktSyncWatchlist,
              subtitle: loc.trk_opt_watchlist_sub, enabled: on),
          if (_service.unmatched.isNotEmpty)
            _tile('sin_emparejar', Icons.help_outline,
                loc.trk_unmatched(_service.unmatched.length),
                subtitle: loc.trk_unmatched_sub,
                onTap: () => _push(TraktUnmatchedScreen(service: _service))),
          if (undoable > 0)
            _tile('deshacer', Icons.undo, loc.trk_undo,
                subtitle: loc.trk_undo_sub(undoable), onTap: _undo),
          _tile('desconectar', Icons.logout, loc.trk_disconnect,
              onTap: _disconnect),
        ];
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          final rows = _rows();
          if (rows.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionTitleWidget(title: context.loc.trk_title),
              RensiSettingsCard(
                child: Column(
                  children: [
                    for (final (i, row) in rows.indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      row,
                    ],
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          context.loc.trk_attribution,
                          style: TextStyle(
                            fontSize: 12,
                            color: rensi(context).text2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          );
        },
      );
}
