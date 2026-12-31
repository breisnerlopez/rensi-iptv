/// Tiempo transcurrido desde un origen cualquiera, que nunca retrocede.
///
/// Las esperas se miden con esto y no con la hora: una TV que corrige su reloj
/// tres horas hacia atrás dejaría una espera de un segundo en tres horas.
typedef Elapsed = Duration Function();

final Stopwatch _watch = Stopwatch()..start();
Duration monotonic() => _watch.elapsed;
