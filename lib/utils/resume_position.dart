/// Con menos de esto por ver también está visto: en un episodio de doce minutos
/// el 95 % deja fuera unos créditos que nadie termina.
const int kFinishedRemainingMs = 60000;

/// Regla única de «terminado»: el 95 %, o menos de un minuto por ver con al
/// menos la mitad vista (que un clip de un minuto no nazca visto). El SQL de
/// `CatalogRepository` la repite.
bool isFinished(int watchedMs, int totalMs) =>
    totalMs > 0 &&
    (watchedMs * 100 >= totalMs * 95 ||
        (watchedMs * 2 >= totalMs &&
            totalMs - watchedMs < kFinishedRemainingMs));

/// Posición de inicio (ms) de un título con [watchedMs] vistos de [totalMs].
///
/// Lo terminado empieza de cero: reanudar cerca del final acaba al instante y
/// salta al episodio siguiente, o se queda en el último fotograma. Sin duración
/// conocida, se reanuda donde estaba.
int resumeStartMs(int watchedMs, int totalMs) =>
    isFinished(watchedMs, totalMs) ? 0 : watchedMs;

/// Duración simbólica que «Marcar vista» escribe cuando no se conoce la real:
/// un minuto desde el catálogo, una hora desde la ficha de película. El
/// reproductor la sustituye por la real en su primer guardado.
const int kUnknownDurationCatalogMs = 60000;
const Duration kUnknownDurationDetail = Duration(hours: 1);

/// La de un episodio marcado desde la ficha de serie, cuando la serie no da
/// su duración habitual (`episodeRunTime`).
const Duration kUnknownEpisodeDuration = Duration(minutes: 45);

/// [total] es exactamente una de las simbólicas: no vale para calcular horas.
/// Para un episodio, [episode] es true y [runTimeMinutes] la duración
/// habitual de su serie, que es la que se escribe al marcarlo si se conoce.
bool isSymbolicDuration(
  Duration total, {
  bool episode = false,
  int? runTimeMinutes,
}) {
  if (total.inMilliseconds == kUnknownDurationCatalogMs) return true;
  if (!episode) return total == kUnknownDurationDetail;
  return total == kUnknownEpisodeDuration ||
      (runTimeMinutes != null && total == Duration(minutes: runTimeMinutes));
}
