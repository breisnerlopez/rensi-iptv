import 'package:rensi_iptv/services/event_bus.dart';

/// «Mi lista» cambiada en otro aparato y recibida al sincronizar. Quien la
/// refleja en otro servicio (Trakt) no debe tomarlo por hecho aquí.
class SavedReceived {
  const SavedReceived({
    this.favorites = const [],
    this.wishes = const {},
    this.goneFavorites = const {},
    this.goneWishes = const {},
  });

  static const event = 'saved_received';

  /// `lista|tipo|id`, la fecha con la que se guarda y la que tenía si ya estaba.
  final List<({String row, DateTime at, DateTime? had})> favorites;
  final Set<String> goneFavorites;

  /// `603|movie`.
  final Set<String> wishes, goneWishes;

  void emit() => EventBus().emit(event, this);
}

/// Historial que no se vio en este aparato: llega por la sincronización,
/// del otro extremo del casting o dentro de una copia. Quien reenvía lo visto a otro servicio (Trakt) no debe
/// tomarlo por propio.
class HistoryReceived {
  HistoryReceived(this.rows, {this.movedFrom});

  static const event = 'history_received';

  /// La lista de cada fila y la fecha con la que se va a guardar.
  final List<({String playlistId, DateTime at})> rows;

  /// Las filas ya estaban aquí, en esta otra lista: siguen siendo ajenas solo si
  /// allí lo eran.
  final String? movedFrom;

  void emit() {
    if (rows.isNotEmpty) EventBus().emit(event, this);
  }
}
