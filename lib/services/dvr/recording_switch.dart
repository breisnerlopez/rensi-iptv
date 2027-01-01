// Grabando un canal, ver otra cosa abre una SEGUNDA conexión con el proveedor.
// La cuenta tiene un tope (y pasarse puede bloquearla, o dejar sin imagen a
// otra pantalla de casa): esa segunda conexión no se abre nunca sin preguntar,
// y solo se ofrece si se sabe que cabe.
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/live/live_connections.dart';
import 'package:rensi_iptv/services/player_state.dart';

/// Lo que se contesta a «Estás grabando…».
enum RecordingSwitchChoice {
  /// Parar la grabación (queda guardada) y abrir lo otro.
  stop,

  /// Seguir grabando y abrir lo otro: dos conexiones.
  keep,

  /// Ni lo uno ni lo otro: quedarse donde se está.
  stay,
}

/// Qué cabe en la cuenta si se sigue grabando y además se ve otra cosa.
class RecordingSwitchPlan {
  const RecordingSwitchPlan({required this.max, required this.needed});

  /// Conexiones a la vez que deja la cuenta; null si la lista no lo dice.
  final int? max;

  /// Las que tendría abiertas esta app: la grabación, lo que se va a ver y
  /// las descargas en curso.
  final int needed;

  /// Solo se ofrece «Seguir grabando» si se SABE que cabe.
  bool get canKeep => max != null && needed <= max!;

  /// El tope de la cuenta; las pruebas ponen el suyo.
  static Future<int?> Function(Playlist? playlist) maxOf = _maxOf;

  static Future<int?> _maxOf(Playlist? playlist) async =>
      playlist == null ? null : LiveConnections.max(playlist);

  /// Conexiones de la app que no son ni el reproductor ni la grabación (las
  /// descargas en curso).
  static Future<int> Function() others = _others;

  static Future<int> _others() async {
    final dvr = DvrService.instance;
    final all = await LiveConnections.inUse();
    final player = PlayerState.isPlayerActive || PlayerState.replacing ? 1 : 0;
    final apart = dvr.outlivesPlayer && dvr.presenter.value == null ? 1 : 0;
    final rest = all - player - apart;
    return rest < 0 ? 0 : rest;
  }

  static Future<RecordingSwitchPlan> of(Playlist? playlist) async {
    return RecordingSwitchPlan(
        max: await maxOf(playlist), needed: 2 + await others());
  }
}
