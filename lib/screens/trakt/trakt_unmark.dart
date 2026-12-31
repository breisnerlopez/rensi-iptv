import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';

bool _preparing = false;

/// Antes de desmarcar [rows]: si también saldrían de Trakt, lo pregunta, porque
/// allí se borran todas las reproducciones del título y no se pueden reponer.
/// Con el envío apagado no pregunta nada. Null = no desmarcar.
///
/// [lead]: qué se va a desmarcar, cuando son varios.
Future<({bool inTrakt, bool asked})?> askTraktUnmark(
  BuildContext context,
  Future<List<WatchHistory>> Function() rows, {
  String? lead,
}) async {
  if (_preparing) return null; // segunda pulsación mientras se mira
  _preparing = true;
  int? plays;
  try {
    final trakt = TraktService.instance;
    // Aún sin cargar cuenta como no conectado: Trakt no se toca.
    if (trakt.isConnected && trakt.settings.sends) {
      plays = await trakt.playsToRemove(await rows());
    }
  } catch (_) {
    // Sin saber qué hay en Trakt, no se toca.
  } finally {
    _preparing = false;
  }
  if (plays == null) return (inTrakt: false, asked: false);
  if (!context.mounted) return null;
  final loc = context.loc;
  final both = await showRensiDialog<bool?>(
    context,
    title: loc.trk_unmark_q,
    message: [?lead, loc.trk_unmark_body(plays)].join('\n\n'),
    actions: [
      RensiDialogAction(
        label: loc.trk_unmark_here,
        value: false,
        autofocus: true,
      ),
      RensiDialogAction(
        label: loc.trk_unmark_both,
        value: true,
        style: RensiButtonStyle.destructive,
      ),
      RensiDialogAction(label: loc.trk_cancel, value: null),
    ],
  );
  return both == null ? null : (inTrakt: both, asked: true);
}
