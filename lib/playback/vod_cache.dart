/// La caché de mpv para cine y series (películas y episodios).
///
/// Con `cache=yes` mpv NO se para en `demuxer-readahead-secs`: lee por delante
/// hasta `cache-secs` (de fábrica, una hora) o hasta `demuxer-max-bytes`, lo que
/// llegue antes. Sin [cacheSeconds], una película de 5 Mbit/s llenaba los 64 MiB
/// enteros (más de un minuto) nada más abrir, a toda la velocidad de la red, en
/// un proceso de 32 bits. Con él guarda [cacheSeconds] segundos; los 64 MiB
/// quedan de tope para el 4K de tasa alta.
abstract final class VodCache {
  /// Segundos que mpv lee por delante en cine y series.
  static const cacheSeconds = 20;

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

  /// Opciones de mpv. [hold]: arranque retenido (no de fábrica): no pinta hasta
  /// tener [holdSeconds] y, si se queda sin datos, para en vez de ir a tirones.
  static Map<String, String> options({int? qaSeconds, bool hold = false}) => {
        'cache': 'yes',
        // media_kit guarda en DISCO de fábrica; en una memoria lenta eso da
        // parones periódicos. En RAM.
        'cache-on-disk': 'no',
        // Tope en bytes: solo manda con tasas altas (20 s a 25 Mbit/s ≈ 60 MiB).
        'demuxer-max-bytes': '64MiB',
        'demuxer-max-back-bytes': '16MiB',
        // Lo que de verdad limita lo que se lee por delante con la caché puesta.
        'cache-secs': '${seconds(qaSeconds)}',
        // Solo cuenta si la caché se apaga; con ella, manda `cache-secs`.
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
  static String logLine({int? qaSeconds, bool hold = false}) {
    final o = options(qaSeconds: qaSeconds, hold: hold);
    return 'RENSI_CINE cache segundos=${o['cache-secs']}'
        ' tope=${o['demuxer-max-bytes']} atras=${o['demuxer-max-back-bytes']}'
        ' retenido=${hold ? holdSeconds : 0}'
        ' origen=${qaSeconds != null && qaSeconds > 0 || hold ? 'qa' : 'fabrica'}';
  }
}
