/// ¿Se está atrasando ESTA conexión con el proveedor? (Experimento de la app
/// de pruebas, apagado de fábrica: `qa_relay_reopen`.)
///
/// Lleva la cuenta de cuánta emisión se ha entregado (por el reloj del flujo,
/// PCR) frente a cuánto reloj de pared ha pasado. Un canal sano va a la par; a
/// ráfagas, sube y baja lo que duran sus pausas. Si cae de su máximo más de
/// [threshold], la conexión entrega menos de 1 s de emisión por segundo de
/// forma sostenida y el colchón del reproductor se está gastando.
///
/// Desde una sola conexión no se distingue si la atrasada es ella (otra traería
/// de golpe lo que falta) o la fuente del proveedor (otra traería lo mismo).
/// Por eso cada reapertura se JUZGA: si no recupera [worth] ms, no servía y
/// no se vuelve a intentar en la sesión.
///
/// Sin reloj ni red propios: se le dan las horas en milisegundos.
class RelayLag {
  RelayLag({
    this.floor = 8000,
    this.gap = 60000,
    this.most = 3,
    this.worth = 3000,
    this.judgeAfter = 3000,
    this.judgeLimit = 10000,
  });

  /// Atraso mínimo para reabrir; nunca menos de 1,5 × la pausa normal más
  /// larga vista (un canal a ráfagas baja eso en cada pausa sin atrasarse).
  final int floor;

  /// Entre dos reaperturas, al menos esto.
  final int gap;

  /// Reaperturas por sesión de canal.
  final int most;

  /// Lo que tiene que recuperar una reapertura para haber servido.
  final int worth;

  /// Cuánto después de que la conexión nueva empiece a entregar se juzga, y
  /// cuánto se espera como mucho a que entregue algo.
  final int judgeAfter, judgeLimit;

  static const _wrap = 1 << 33;

  /// Un salto de reloj mayor que esto es otra emisión: no cuenta.
  static const _jump = 60 * 90000;

  int? _pcr, _wall0, _peak;
  int _content = 0; // en 1/90000 s
  int _gap = 0; // saltado por descontar, en 1/90000 s
  int _cutGap = 0; // saltado desde el último corte, en ms

  final _reopens = <int>[];
  bool off = false;

  // La reapertura por juzgar: lo entregado al cortar, cuándo, y cuándo empezó
  // a entregar la conexión nueva.
  int? _cutContent, _cutAt, _backAt;

  int get reopens => _reopens.length;
  bool get judging => _cutAt != null;

  /// Emisión entregada menos reloj transcurrido, en ms (desde el primer reloj).
  int? ahead(int now) {
    final w0 = _wall0;
    return w0 == null ? null : _content ~/ 90 - (now - w0);
  }

  /// Cuánto ha caído del máximo, en ms.
  int lag(int now) {
    final a = ahead(now), peak = _peak;
    return a == null || peak == null || a >= peak ? 0 : peak - a;
  }

  int threshold(int longestPause) {
    final byPause = longestPause * 3 ~/ 2;
    return byPause > floor ? byPause : floor;
  }

  /// Se ha entregado emisión hasta el reloj [pcr] (null: no se sabe).
  void delivered(int? pcr, int now) {
    if (pcr == null) return;
    final last = _pcr;
    _pcr = pcr;
    if (last == null) {
      _wall0 ??= now;
    } else {
      var d = (pcr - last) % _wrap;
      if (d > _wrap ~/ 2) d -= _wrap;
      if (d > 0 && d < _jump) {
        // Lo que el empalme se saltó no se ha entregado: no es emisión ganada.
        final gap = _gap < d ? _gap : d;
        _gap -= gap;
        d -= gap;
        _content += d;
        // La conexión nueva ya entrega emisión que no se tenía.
        if (d > 0 && _cutAt != null) _backAt ??= now;
      }
    }
    final a = ahead(now)!;
    if (_peak == null || a > _peak!) _peak = a;
  }

  /// Durante [ms] no se leyó al proveedor porque quien no leía era el
  /// reproductor (una pausa con lo guardado lleno): ese rato no es atraso de
  /// la conexión. El reloj no lo cuenta y, si fue largo, lo perdido mientras
  /// tanto tampoco: se mide de nuevo desde aquí.
  void blocked(int ms, int now) {
    final w0 = _wall0;
    if (w0 == null || ms <= 0) return;
    _wall0 = w0 + ms;
    if (ms >= longBlock) _peak = ahead(now);
  }

  /// Una escritura bloqueada al menos esto reinicia la medida.
  static const longBlock = 1000;

  /// El empalme ha seguido [ms] más adelante de lo último entregado: emisión
  /// que se ha SALTADO, no que se haya recuperado.
  void skipped(int ms) {
    if (ms <= 0) return;
    _gap += ms * 90;
    if (_cutAt != null) _cutGap += ms;
  }

  /// ¿Toca reabrir ya? No cambia nada: [cut] lo apunta.
  bool due(int now, {required int longestPause}) {
    if (off || judging || _reopens.length >= most) return false;
    if (_reopens.isNotEmpty && now - _reopens.last < gap) return false;
    return lag(now) >= threshold(longestPause);
  }

  /// Se corta para reabrir.
  void cut(int now) {
    _reopens.add(now);
    _cutContent = _content;
    _cutGap = 0;
    _cutAt = now;
    _backAt = null;
  }

  /// El veredicto de la última reapertura, cuando ya se puede dar (una vez):
  /// la emisión nueva que ha entregado la conexión nueva ([fresh], ms), cuánta
  /// de ella es ráfaga, o sea por encima de ir a 1× desde que empezó a
  /// entregar ([burst], ms), lo que tardó en empezar ([tookMs]) y si sirvió
  /// ([burst] ≥ [worth]). Lo que el empalme se saltó ([gap], ms) no cuenta
  /// como emisión nueva. Si no sirvió, [off] queda puesto.
  ({int fresh, int burst, int tookMs, int gap, bool worthIt})? verdict(
      int now) {
    final at = _cutAt, before = _cutContent;
    if (at == null || before == null) return null;
    final back = _backAt;
    if (back == null ? now - at < judgeLimit : now - back < judgeAfter) {
      return null;
    }
    final fresh = (_content - before) ~/ 90;
    final burst = back == null ? 0 : fresh - (now - back);
    final ok = burst >= worth;
    _cutAt = _cutContent = _backAt = null;
    // Desde aquí se mide de nuevo: lo perdido antes ya no se recupera.
    _peak = ahead(now);
    if (!ok) off = true;
    return (
      fresh: fresh,
      burst: burst,
      tookMs: (back ?? now) - at,
      gap: _cutGap,
      worthIt: ok,
    );
  }
}
