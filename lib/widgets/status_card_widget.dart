import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/api_response.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/playlist_problem.dart';
import 'package:rensi_iptv/utils/subscription_utils.dart';

/// Si el panel contesta AHORA, y lo que le queda a la cuenta.
///
/// [serverInfo] sale de la base de datos: dice cuándo caduca la cuenta, no que
/// haya conexión. Eso se pregunta al panel cada vez que la tarjeta se ve.
class StatusCardWidget extends StatefulWidget {
  const StatusCardWidget({
    super.key,
    required this.serverInfo,
    required this.playlist,
  });

  final ApiResponse? serverInfo;
  final Playlist playlist;

  @override
  State<StatusCardWidget> createState() => _StatusCardWidgetState();
}

class _StatusCardWidgetState extends State<StatusCardWidget> {
  bool _visible = false;
  bool _checking = true;
  int _turn = 0;
  String? _problem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Ajustes sigue montado detrás de las demás secciones, sin animaciones.
    final visible = TickerMode.of(context);
    if (visible && !_visible) unawaited(_check());
    _visible = visible;
  }

  @override
  void didUpdateWidget(StatusCardWidget old) {
    super.didUpdateWidget(old);
    if (old.playlist.id != widget.playlist.id) unawaited(_check());
  }

  Future<void> _check() async {
    final turn = ++_turn;
    _checking = true;
    final problem = await playlistProblem(context.loc, widget.playlist);
    if (!mounted || turn != _turn) return;
    setState(() {
      _checking = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final info = widget.serverInfo;
    final scheme = Theme.of(context).colorScheme;
    final account = SubscriptionUtils.getStatusColor(info, context);
    final (icon, color, title) = _checking
        ? (Icons.sync, scheme.onSurfaceVariant, loc.foc_checking_server)
        : _problem != null
            ? (Icons.error, scheme.error, loc.no_connection)
            : (
                account == Colors.orange
                    ? Icons.warning
                    : account == Colors.red
                        ? Icons.error
                        : Icons.check_circle,
                account == Colors.grey ? Colors.green : account,
                loc.connected,
              );
    final details = [
      if (!_checking && _problem != null) _problem!,
      if (info != null)
        loc.subscription_remaining_day(
            SubscriptionUtils.getRemainingDays(info, context)),
    ];
    return Card(
      child: ListTile(
        leading: Icon(icon, color: color, size: 36),
        title: Text(title, style: TextStyle(color: color)),
        subtitle: details.isEmpty ? null : Text(details.join('\n')),
      ),
    );
  }
}
