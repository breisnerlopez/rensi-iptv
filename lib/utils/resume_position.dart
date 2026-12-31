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
