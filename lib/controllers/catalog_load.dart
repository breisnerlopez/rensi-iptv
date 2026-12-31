import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/progress_step.dart';

/// Carga del catálogo de una lista, paso a paso, sea Xtream o M3U.
abstract interface class CatalogLoad implements Listenable {
  ProgressStep get currentStep;
  String? get errorMessage;
  String? get errorKey;

  /// Títulos ya guardados de [step], o null si ese paso no ha terminado.
  int? countOf(ProgressStep step);

  /// Verdadero si se cargó todo.
  Future<bool> loadAllData();
  void dispose();
}

extension CatalogLoadState on CatalogLoad {
  /// Ya hay algo que ver, aunque falte el resto.
  bool get canExplore => const [
    ProgressStep.liveChannels,
    ProgressStep.movies,
    ProgressStep.series,
  ].any((s) => (countOf(s) ?? 0) > 0);
}
