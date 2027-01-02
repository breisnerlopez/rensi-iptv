/// La caché de mpv para cine y series (películas y episodios).
///
/// Qué limita de verdad cada opción, con `cache=yes`:
/// - Por delante mpv lee hasta el MAYOR de `cache-secs` y
///   `demuxer-readahead-secs`, o hasta `demuxer-max-bytes`, lo que llegue
///   antes. `cache-secs` vale una hora de fábrica: sin fijarlo, una película de
///   5 Mbit/s llenaba los 64 MiB enteros (más de un minuto) nada más abrir, a
///   toda la velocidad de la red, en un proceso de 32 bits.
/// - Lo ya visto se guarda hasta `demuxer-max-back-bytes`… más lo que no se use
///   por delante, que mpv le presta de fábrica (`demuxer-donate-buffer=yes`): a
///   los minutos la caché volvía a 64 + 16 MiB. Sin préstamo queda en
///   [cacheSeconds] por delante y 16 MiB por detrás.
///
/// El precio de [cacheSeconds]: es también lo que aguanta un corte de red sin
/// verse (`cache-pause=no`: al agotarse, la imagen va a tirones).
abstract final class VodCache {
  /// Segundos que mpv lee por delante en cine y series.
  static const cacheSeconds = 30;

  /// Lo que admite el interruptor de pruebas `qa_vod_cache_secs`.
  static const minSeconds = 5, maxSeconds = 600;

  /// Con el arranque retenido (`qa_vod_hold`), segundos que se juntan antes de
  /// pintar y tras quedarse sin datos.
  static const holdSeconds = 3;

  /// Los segundos que valen: [qaSeconds] (solo la app de pruebas) dentro de sus
  /// límites, o los de fábrica.
  static int seconds([int? qaSeconds]) =>
      qaSeconds == null || qaSeconds <= 0
          ? cacheSeconds
          : qaSeconds.clamp(minSeconds, maxSeconds);

  /// Opciones de mpv. Nada de esto es de fábrica, es para medir en la app de
  /// pruebas: [hold], arranque retenido (no pinta hasta tener [holdSeconds] y,
  /// si se queda sin datos, para en vez de ir a tirones); [donate], lo que no
  /// se usa por delante se presta otra vez a lo ya visto.
  static Map<String, String> options(
          {int? qaSeconds, bool hold = false, bool donate = false}) =>
      {
        'cache': 'yes',
        // media_kit guarda en DISCO de fábrica; en una memoria lenta eso da
        // parones periódicos. En RAM.
        'cache-on-disk': 'no',
        // Tope en bytes por delante: solo manda con tasas altas (30 s a
        // 17 Mbit/s ≈ 64 MiB).
        'demuxer-max-bytes': '64MiB',
        // Lo ya visto, para retroceder sin volver a pedirlo.
        'demuxer-max-back-bytes': '16MiB',
        'demuxer-donate-buffer': donate ? 'yes' : 'no',
        // Lo que se lee por delante.
        'cache-secs': '${seconds(qaSeconds)}',
        // Inerte mientras sea menor que `cache-secs`; queda por si la caché
        // se apaga.
        'demuxer-readahead-secs': '10',
        if (hold) ...{
          'cache-pause': 'yes',
          'cache-pause-initial': 'yes',
          'cache-pause-wait': '$holdSeconds',
        } else
          // No congelarse por un hipo breve de la red.
          'cache-pause': 'no',
      };

  /// Línea de registro al abrir, sin nada del título.
  static String logLine(
      {int? qaSeconds, bool hold = false, bool donate = false}) {
    final o = options(qaSeconds: qaSeconds, hold: hold, donate: donate);
    final qa = qaSeconds != null && qaSeconds > 0 || hold || donate;
    return 'RENSI_CINE cache segundos=${o['cache-secs']}'
        ' tope=${o['demuxer-max-bytes']} atras=${o['demuxer-max-back-bytes']}'
        ' prestamo=${donate ? 1 : 0} retenido=${hold ? holdSeconds : 0}'
        ' origen=${qa ? 'qa' : 'fabrica'}';
  }
}
