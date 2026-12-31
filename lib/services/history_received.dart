import 'package:rensi_iptv/services/event_bus.dart';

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
