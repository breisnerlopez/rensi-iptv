/// Posición de inicio (ms) de un título con [watchedMs] vistos de [totalMs].
///
/// Lo ya visto empieza de cero: a partir del 95 %, o a menos de un minuto del
/// final (en lo corto llega antes). Sin este tope, reanudar cerca del final
/// termina al instante y salta al episodio siguiente, o se queda en el último
/// fotograma. Sin duración conocida, se reanuda donde estaba.
int resumeStartMs(int watchedMs, int totalMs) {
  if (totalMs > 0 &&
      (watchedMs >= totalMs * 0.95 || totalMs - watchedMs < 60000)) {
    return 0;
  }
  return watchedMs;
}
