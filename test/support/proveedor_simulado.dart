// Un PROVEEDOR SIMULADO para probar el directo sin depender de una TV ni de un
// proveedor de verdad: un servidor HTTP local que se porta como lo medido en
// uno real (ver docs/dev/REGRESION-DIRECTO.md). Todo lo que sirve es sintético
// (clips generados con ffmpeg, `tool/fixtures_directo.sh`) y todos los nombres
// y claves son inventados.
//
// No depende de flutter_test: vale igual en una prueba de pantalla que en una
// de consola. Sus temporizadores corren en la zona raíz, así que el reloj
// falso de `testWidgets` no lo para; dentro de una prueba de pantalla hay que
// abrirlo y cerrarlo con `tester.runAsync`.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const _paquete = 188;

/// Un clip MPEG-TS leído de disco, con lo necesario para emitirlo en bucle sin
/// que se note la costura: cuándo va cada paquete, cuánto dura una vuelta y
/// cuántos paquetes con carga lleva cada PID.
class ClipTs {
  ClipTs(String ruta) : bytes = File(ruta).readAsBytesSync() {
    final n = paquetes;
    cuando = Float64List(n);
    ordinal = Uint32List(n);
    double? primero;
    var ultimo = 0.0;
    int? ptsMin, ptsMax, paso;
    final vistos = <int>[];
    for (var i = 0; i < n; i++) {
      final at = i * _paquete;
      final pid = ((bytes[at + 1] & 0x1f) << 8) | bytes[at + 2];
      final campo = (bytes[at + 3] >> 4) & 3;
      final pcr = _pcr(bytes, at);
      if (pcr != null) {
        primero ??= pcr;
        ultimo = pcr - primero;
      }
      cuando[i] = ultimo;
      ordinal[i] = total[pid] ?? 0;
      if (campo & 1 != 0 && pid != 0x1fff) total[pid] = ordinal[i] + 1;
      final pts = _ptsDeVideo(bytes, at);
      if (pts != null) {
        vistos.add(pts);
        if (ptsMin == null || pts < ptsMin) ptsMin = pts;
        if (ptsMax == null || pts > ptsMax) ptsMax = pts;
      }
    }
    vistos.sort();
    for (var i = 1; i < vistos.length; i++) {
      final d = vistos[i] - vistos[i - 1];
      if (d > 0 && (paso == null || d < paso)) paso = d;
    }
    // Una vuelta: del primer cuadro al último, más lo que dura un cuadro.
    duracion = ptsMin != null && ptsMax != null && paso != null
        ? (ptsMax - ptsMin + paso) / 90000
        : ultimo + 0.04;
    if (duracion < ultimo) duracion = ultimo + 0.04;
  }

  final Uint8List bytes;
  int get paquetes => bytes.length ~/ _paquete;

  /// Segundo del clip en que va cada paquete, según el último PCR.
  late final Float64List cuando;

  /// Cuántos paquetes con carga de su mismo PID hay antes de cada uno.
  late final Uint32List ordinal;

  /// Paquetes con carga por PID en una vuelta.
  final Map<int, int> total = {};

  /// Lo que dura una vuelta, en segundos.
  late double duracion;

  /// Caudal medio del clip tal cual, en bits por segundo.
  double get bitsPorSegundo => bytes.length * 8 / duracion;

  /// Paquetes del clip anteriores al segundo [t] (0 ≤ t ≤ [duracion]).
  int antesDe(double t) {
    var a = 0, b = paquetes;
    while (a < b) {
      final m = (a + b) >> 1;
      if (cuando[m] < t) {
        a = m + 1;
      } else {
        b = m;
      }
    }
    return a;
  }

  static double? _pcr(Uint8List b, int i) {
    final campo = (b[i + 3] >> 4) & 3;
    if (campo & 2 == 0 || b[i + 4] == 0 || b[i + 5] & 0x10 == 0) return null;
    final base = (b[i + 6] << 25) |
        (b[i + 7] << 17) |
        (b[i + 8] << 9) |
        (b[i + 9] << 1) |
        (b[i + 10] >> 7);
    return base / 90000;
  }

  final Map<double, Map<int, int>> _repetidas = {};

  /// Para cada paquete que empieza una imagen «repetida» (una de cada
  /// [cada]), lo que hay que restar a su marca para que sea la de la imagen
  /// anterior.
  Map<int, int> repetidas(double cada) => _repetidas[cada] ??= () {
        final m = <int, int>{};
        int? anterior;
        var k = 0;
        for (var n = 0; n < paquetes; n++) {
          final pts = _ptsDeVideo(bytes, n * _paquete);
          if (pts == null) continue;
          if (anterior != null &&
              pts > anterior &&
              (k / cada).floor() != ((k - 1) / cada).floor()) {
            m[n] = pts - anterior;
          }
          anterior = pts;
          k++;
        }
        return m;
      }();

  /// El PTS del paquete si empieza una unidad de vídeo.
  static int? _ptsDeVideo(Uint8List p, int at) {
    final campo = (p[at + 3] >> 4) & 3;
    if (campo & 1 == 0 || p[at + 1] & 0x40 == 0) return null;
    final o = at + 4 + (campo & 2 != 0 ? 1 + p[at + 4] : 0);
    if (o + 14 > at + _paquete) return null;
    if (p[o] != 0 || p[o + 1] != 0 || p[o + 2] != 1) return null;
    if (p[o + 3] < 0xe0 || p[o + 3] > 0xef || p[o + 7] & 0x80 == 0) return null;
    return (((p[o + 9] >> 1) & 7) << 30) |
        (p[o + 10] << 22) |
        ((p[o + 11] >> 1) << 15) |
        (p[o + 12] << 7) |
        (p[o + 13] >> 1);
  }
}

/// Lo que emite un canal: un clip en bucle sin fin, con sus marcas de tiempo
/// (PCR, PTS, DTS) y sus contadores de continuidad corregidos en cada vuelta.
///
/// Es una función pura de la posición: el paquete número N es siempre el
/// mismo, byte a byte. Así una conexión nueva que empieza «en el pasado»
/// repite exactamente lo que ya mandó la anterior, como un proveedor.
///
/// - [previo] y [cambioEn]: los primeros [cambioEn] segundos son de otro clip
///   (otra resolución); después, el principal. Un cambio de formato a mitad.
/// - [mbps]: caudal al que se emite. Si el clip trae menos, se intercalan
///   paquetes de relleno (PID 0x1FFF) hasta llegar: los bytes que pasan por la
///   red, el relevo y el demultiplexor son los de un canal de ese caudal,
///   aunque la imagen sea la del clip.
class Programa {
  Programa(this.principal,
      {this.previo, this.cambioEn = 0, double? mbps, this.marcasRepetidas})
      : assert(previo == null || cambioEn > 0),
        assert(marcasRepetidas == null || marcasRepetidas > 1) {
    final real = principal.bitsPorSegundo;
    relleno = mbps == null || mbps * 1e6 <= real
        ? 0
        : (mbps * 1e6 / real).round() - 1;
    final p = previo;
    if (p != null) {
      final vueltas = cambioEn ~/ p.duracion;
      final resto = p.antesDe(cambioEn - vueltas * p.duracion);
      _delPrevio = vueltas * p.paquetes + resto;
      for (final e in p.total.entries) {
        _base[e.key] = vueltas * e.value;
      }
      for (var i = 0; i < resto; i++) {
        final at = i * _paquete;
        final pid = ((p.bytes[at + 1] & 0x1f) << 8) | p.bytes[at + 2];
        if ((p.bytes[at + 3] >> 4) & 1 != 0 && pid != 0x1fff) {
          _base[pid] = (_base[pid] ?? 0) + 1;
        }
      }
    }
  }

  /// `test/fixtures/directo_720p.ts`: 1280×720 progresivo, 25 c/s.
  factory Programa.p720({double? mbps}) =>
      Programa(ClipTs('test/fixtures/directo_720p.ts'), mbps: mbps);

  /// `test/fixtures/directo_1080i.ts`: 1920×1080 ENTRELAZADO (H.264 con
  /// `frame_mbs_only_flag=0`), 25 c/s.
  factory Programa.i1080({double? mbps}) =>
      Programa(ClipTs('test/fixtures/directo_1080i.ts'), mbps: mbps);

  /// Empieza en 720p y a los [segundos] pasa a 1080 entrelazado.
  factory Programa.cambiaA1080i(double segundos, {double? mbps}) => Programa(
      ClipTs('test/fixtures/directo_1080i.ts'),
      previo: ClipTs('test/fixtures/directo_720p.ts'),
      cambioEn: segundos,
      mbps: mbps);

  /// `test/fixtures/directo_1080p2997.ts`: 1920×1080 PROGRESIVO a 29,97 c/s
  /// (640 imágenes por vuelta, 21,35 s).
  /// Con [marcasRepetidas] (4,6 en las TV medidas), una imagen de cada tantas
  /// sale con la marca de tiempo de la anterior: lo que devuelve el
  /// decodificador por hardware de esas TV. Aquí el decodificador es el de
  /// mpv por software, que respeta las marcas que le llegan, así que el
  /// defecto se pone en el flujo: el reproductor ve lo mismo (imágenes con la
  /// hora repetida) y, si presenta según ellas, una de cada tantas se pisa.
  factory Programa.p1080a2997({double? marcasRepetidas, double? mbps}) =>
      Programa(ClipTs('test/fixtures/directo_1080p2997.ts'),
          mbps: mbps, marcasRepetidas: marcasRepetidas);

  final ClipTs principal;
  final ClipTs? previo;
  final double cambioEn;

  /// Una imagen de cada tantas repite la marca de tiempo de la anterior.
  final double? marcasRepetidas;

  /// Paquetes de relleno tras cada paquete del clip.
  late final int relleno;
  int _delPrevio = 0;
  final Map<int, int> _base = {};

  /// Caudal con el que sale, en Mbps.
  double get mbps => principal.bitsPorSegundo * (relleno + 1) / 1e6;

  /// Paquetes (ya con relleno) emitidos antes del segundo [t] de la emisión.
  int indiceEn(double t) {
    if (t <= 0) return 0;
    int reales;
    final p = previo;
    if (p != null && t < cambioEn) {
      final vueltas = t ~/ p.duracion;
      reales = vueltas * p.paquetes + p.antesDe(t - vueltas * p.duracion);
    } else {
      final local = t - (p == null ? 0 : cambioEn);
      final vueltas = local ~/ principal.duracion;
      reales = _delPrevio +
          vueltas * principal.paquetes +
          principal.antesDe(local - vueltas * principal.duracion);
    }
    return reales * (relleno + 1);
  }

  static final _vacio = Uint8List(_paquete)
    ..fillRange(0, _paquete, 0xff)
    ..setAll(0, const [0x47, 0x1f, 0xff, 0x10]);

  /// Los paquetes [desde]..[hasta) de la emisión.
  Uint8List bytes(int desde, int hasta) {
    if (hasta <= desde) return Uint8List(0);
    final out = Uint8List((hasta - desde) * _paquete);
    for (var w = desde; w < hasta; w++) {
      final at = (w - desde) * _paquete;
      if (relleno > 0 && w % (relleno + 1) != 0) {
        out.setRange(at, at + _paquete, _vacio);
        continue;
      }
      _real(w ~/ (relleno + 1), out, at);
    }
    return out;
  }

  void _real(int r, Uint8List out, int at) {
    final ClipTs clip;
    final int n, vuelta;
    final double desfase;
    final p = previo;
    if (p != null && r < _delPrevio) {
      clip = p;
      vuelta = r ~/ p.paquetes;
      n = r % p.paquetes;
      desfase = vuelta * p.duracion;
    } else {
      clip = principal;
      final j = r - _delPrevio;
      vuelta = j ~/ clip.paquetes;
      n = j % clip.paquetes;
      desfase = (p == null ? 0 : cambioEn) + vuelta * clip.duracion;
    }
    out.setRange(at, at + _paquete, clip.bytes, n * _paquete);
    final pid = ((out[at + 1] & 0x1f) << 8) | out[at + 2];
    final campo = (out[at + 3] >> 4) & 3;
    if (pid != 0x1fff) {
      // Contador de continuidad: seguido de vuelta en vuelta (y tras el clip
      // previo). Un paquete sin carga repite el del anterior.
      final antes = (identical(clip, principal) ? (_base[pid] ?? 0) : 0) +
          vuelta * (clip.total[pid] ?? 0) +
          clip.ordinal[n];
      final c = campo & 1 != 0 ? antes : antes - 1;
      out[at + 3] = (out[at + 3] & 0xf0) | (c & 0x0f);
    }
    final mas = (desfase * 90000).round();
    final atras = marcasRepetidas == null
        ? 0
        : clip.repetidas(marcasRepetidas!)[n] ?? 0;
    if (mas == 0 && atras == 0) return;
    if (mas != 0 &&
        campo & 2 != 0 &&
        out[at + 4] > 0 &&
        out[at + 5] & 0x10 != 0) {
      final base = ((out[at + 6] << 25) |
              (out[at + 7] << 17) |
              (out[at + 8] << 9) |
              (out[at + 9] << 1) |
              (out[at + 10] >> 7)) +
          mas;
      out[at + 6] = (base >> 25) & 0xff;
      out[at + 7] = (base >> 17) & 0xff;
      out[at + 8] = (base >> 9) & 0xff;
      out[at + 9] = (base >> 1) & 0xff;
      out[at + 10] = ((base & 1) << 7) | (out[at + 10] & 0x7f);
    }
    if (campo & 1 == 0 || out[at + 1] & 0x40 == 0) return;
    final o = at + 4 + (campo & 2 != 0 ? 1 + out[at + 4] : 0);
    if (o + 19 > at + _paquete ||
        out[o] != 0 ||
        out[o + 1] != 0 ||
        out[o + 2] != 1) {
      return;
    }
    final id = out[o + 3];
    if (id < 0xc0 || id > 0xef) return;
    final marcas = out[o + 7];
    final video = id >= 0xe0 ? atras : 0;
    if (marcas & 0x80 != 0) _suma(out, o + 9, mas - video);
    if (marcas & 0x40 != 0) _suma(out, o + 14, mas - video);
  }

  static void _suma(Uint8List p, int o, int mas) {
    final t = ((((p[o] >> 1) & 7) << 30) |
            (p[o + 1] << 22) |
            ((p[o + 2] >> 1) << 15) |
            (p[o + 3] << 7) |
            (p[o + 4] >> 1)) +
        mas;
    p[o] = (p[o] & 0xf1) | (((t >> 30) & 7) << 1);
    p[o + 1] = (t >> 22) & 0xff;
    p[o + 2] = (((t >> 15) & 0x7f) << 1) | 1;
    p[o + 3] = (t >> 7) & 0xff;
    p[o + 4] = ((t & 0x7f) << 1) | 1;
  }
}

/// Entrega a tirones: el proveedor manda un rato y calla otro, con la conexión
/// abierta, y al volver suelta de golpe lo atrasado. Medido en uno real: unas
/// 12 pausas por minuto, mediana 3,5 s, máxima entre 6,6 y 7,7 s.
///
/// El patrón es un ciclo de un minuto, siempre el mismo para la misma
/// [semilla]: una prueba que falla se puede repetir.
class Tirones {
  Tirones({
    this.porMinuto = 12,
    this.mediana = 3.5,
    this.maxima = 7.0,
    int semilla = 7,
    double? maximaEn,
  }) {
    final azar = Random(semilla);
    // La forma de lo medido: muchas pausas cerca de la mediana, alguna corta y
    // una cola hasta la máxima.
    const forma = [0.31, 0.46, 0.63, 0.83, 0.94, 1.0, 1.0, 1.09, 1.2, 1.37, 1.6];
    final d = <double>[
      for (var i = 0; i < porMinuto - 1; i++)
        forma[(i * forma.length / (porMinuto - 1)).floor()] * mediana,
      maxima,
    ]..shuffle(azar);
    final suma = d.fold<double>(0, (a, b) => a + b);
    assert(suma < 57, 'no caben $porMinuto pausas así en un minuto');
    final hueco = (60 - suma) / porMinuto;
    final huecos = [for (var i = 0; i < porMinuto; i++) 0.7 + 0.6 * azar.nextDouble()];
    final escala = hueco * porMinuto / huecos.fold<double>(0, (a, b) => a + b);
    var t = 0.0;
    for (var i = 0; i < porMinuto; i++) {
      t += huecos[i] * escala;
      _ciclo.add((t, t + d[i]));
      if (maximaEn != null && d[i] == maxima) _desfase = t - maximaEn;
      t += d[i];
    }
  }

  /// Pausas casi iguales, de [pausaMin] a [pausaMax] segundos, con [entre]
  /// segundos de entrega entre una y otra: un proveedor que va soltando el
  /// canal a golpes cortos. (El ciclo se repite cada minuto.)
  Tirones.regulares({
    double pausaMin = 8,
    double pausaMax = 9,
    double entre = 1,
    int semilla = 7,
    double desde = 0,
  })  : porMinuto = 60 ~/ (entre + (pausaMin + pausaMax) / 2),
        mediana = (pausaMin + pausaMax) / 2,
        maxima = pausaMax {
    final azar = Random(semilla);
    final sobra = 60 - porMinuto * (entre + mediana);
    var t = 0.0;
    for (var i = 0; i < porMinuto; i++) {
      t += entre + sobra / porMinuto;
      final d = pausaMin + (pausaMax - pausaMin) * azar.nextDouble();
      _ciclo.add((t, t + d));
      t += mediana;
    }
    _desfase = -desde;
    _desde = desde;
  }

  /// Segundo del servidor en que empieza el ciclo ([Tirones.regulares] con
  /// `desde`): antes no hay pausas. Así una prueba pone la primera pausa
  /// siempre en el mismo punto del canal.
  double _desde = 0;

  /// Por dónde del ciclo se empieza. Con `maximaEn`, la pausa más larga cae en
  /// ese segundo: una prueba corta también la ve.
  double _desfase = 0;

  final int porMinuto;
  final double mediana, maxima;
  final List<(double, double)> _ciclo = [];

  /// Lo que dura cada pausa del ciclo, en orden.
  List<double> get pausas => [for (final (a, b) in _ciclo) b - a];

  /// ¿Está callado en el segundo [t]?
  bool enPausa(double t) {
    if (t < _desde) return false;
    final m = (t + _desfase) % 60;
    for (final (a, b) in _ciclo) {
      if (m >= a && m < b) return true;
    }
    return false;
  }
}

/// El servidor. Cada petición a un canal (`…/<usuario>/<clave>/<canal>`):
///
///  1. contesta `302` hacia la dirección del flujo ([redirige]; en otro puerto
///     si [otroServidor]);
///  2. ahí contesta `200 video/mp2t` sin longitud y no cierra: primero una
///     RÁFAGA de [rafaga] segundos «del pasado» (lo emitido justo antes) y
///     después a tiempo real, a [tirones] si los hay;
///  3. una conexión nueva vuelve a empezar [rafaga] segundos atrás: REPITE lo
///     que ya había mandado la anterior.
///
/// Con el canal abierto la prueba le hace lo que le pasa a uno de verdad:
/// [corta] (cierre limpio o RST), [enmudece] (conexión abierta sin datos),
/// [pagina] (`200 text/html`), [estado] (403, 404, 5xx) y el límite de
/// conexiones a la vez ([maxConexiones]).
///
/// Y CUENTA: conexiones, cuántas a la vez como máximo, cuántas por minuto,
/// rechazos… ([resumen]).
class ProveedorSimulado {
  ProveedorSimulado({
    Programa? programa,
    this.rafaga = 14,
    this.redirige = true,
    this.otroServidor = true,
    this.maxConexiones = 3,
    this.estadoDeRechazo = HttpStatus.forbidden,
    this.velocidadDeRafaga = 0,
    this.ritmo = 1,
    this.retienePlaza = 0,
    this.erroresEnLaEntrada = false,
    this.tirones,
  }) : programa = programa ?? Programa.p720();

  /// Datos de cuenta INVENTADOS, para comprobar que no acaban en el registro.
  static const usuario = 'usuario77', clave = 'clave_S3creta';

  /// Lo que emite cada canal (el mismo para todos, salvo [programas]).
  final Programa programa;

  /// Por canal (último tramo de la ruta), si alguno emite otra cosa.
  final Map<String, Programa> programas = {};

  /// Segundos ya emitidos que manda de golpe cada conexión al empezar
  /// (10–19 s, medido).
  double rafaga;

  /// A cuántas veces el tiempo real llega la ráfaga; 0 = de golpe.
  double velocidadDeRafaga;

  /// Segundos de emisión que salen por segundo de reloj: 1 es un directo; algo
  /// menos (0,96), un proveedor que no da abasto y entrega más despacio de lo
  /// que se ve.
  final double ritmo;

  /// La primera respuesta es un 302 a la dirección del flujo.
  final bool redirige;

  /// El 302 manda a otro puerto (otro servidor), como un reparto de carga.
  final bool otroServidor;

  /// Conexiones de flujo a la vez que admite la cuenta: la siguiente se
  /// rechaza con [estadoDeRechazo].
  int maxConexiones;
  int estadoDeRechazo;

  /// Segundos que la cuenta sigue ocupando su plaza después de cerrarse una
  /// conexión, como los paneles de verdad (tardan en enterarse). Con 0, la
  /// plaza se libera al momento.
  final double retienePlaza;

  /// Los errores ([estado]) y la página ([pagina]) se contestan ya en la
  /// entrada, sin pasar por el 302 (hay paneles que fallan ahí).
  final bool erroresEnLaEntrada;

  /// Entrega a tirones (null = seguido).
  Tirones? tirones;

  /// Si no es null, todas las peticiones al flujo contestan este estado.
  int? estado;

  /// Contesta `200 text/html` (una página) en vez del canal.
  bool pagina = false;

  /// Parón general: ni las conexiones abiertas ni las nuevas reciben datos
  /// (las nuevas, las cabeceras del 200 y nada más).
  bool mudo = false;

  // ------------------------------------------------------------ cuentas ---

  /// Peticiones HTTP de cualquier clase (también el 302).
  int peticiones = 0;

  /// Respuestas 302.
  int saltos = 0;

  /// Conexiones de flujo aceptadas (200 `video/mp2t`).
  int conexiones = 0;

  /// Rechazadas por el límite de conexiones a la vez.
  int rechazadas = 0;

  /// Páginas (`200 text/html`) y estados de error servidos.
  int paginas = 0, estados = 0;

  /// Cuántas veces se ha contestado cada estado de error.
  final Map<int, int> porEstado = {};

  /// Lo más que ha habido abierto a la vez.
  int maxALaVez = 0;
  int cortesLimpios = 0, cortesRst = 0, parones = 0;
  int bytes = 0;
  final Map<String, int> porCanal = {};

  /// Abiertas ahora mismo.
  int get aLaVez => _abiertas.length;

  /// Plazas de la cuenta ocupadas ahora: las abiertas y las que se cerraron
  /// hace menos de [retienePlaza] segundos.
  int get plazas {
    final t = segundos;
    _retenidas.removeWhere((hasta) => hasta <= t);
    return _abiertas.length + _retenidas.length;
  }

  /// Lo más que ha habido ocupado a la vez, contando las retenidas.
  int maxPlazas = 0;
  final _retenidas = <double>[];

  void _suelta(_Conexion c) {
    if (_abiertas.remove(c) && retienePlaza > 0 && !_cerrado) {
      _retenidas.add(segundos + retienePlaza);
    }
  }

  final _llegadas = <double>[];

  /// Lo más que le ha llegado en un minuto cualquiera: cada petición a la
  /// entrada, se acepte o no y siga o no el 302 (es lo que cuenta un proveedor
  /// para echar a alguien). Ojo en una prueba de pocos segundos: es el máximo
  /// visto en lo que haya durado, no una tasa.
  int get maxPorMinuto {
    var max = 0, desde = 0;
    for (var i = 0; i < _llegadas.length; i++) {
      while (_llegadas[i] - _llegadas[desde] > 60) {
        desde++;
      }
      if (i - desde + 1 > max) max = i - desde + 1;
    }
    return max;
  }

  /// Llegadas al flujo desde el segundo [desde] del servidor ([segundos]).
  int llegadasDesde(double desde) => _llegadas.where((t) => t >= desde).length;

  /// Segundos que lleva abierto el servidor.
  double get segundos => _reloj.elapsedMicroseconds / 1e6;

  Map<String, Object> resumen() => {
        'peticiones': peticiones,
        'saltos_302': saltos,
        'conexiones': conexiones,
        'max_a_la_vez': maxALaVez,
        'max_por_minuto': maxPorMinuto,
        'rechazadas': rechazadas,
        'paginas_html': paginas,
        'estados_error': estados,
        'cortes_limpios': cortesLimpios,
        'cortes_rst': cortesRst,
        'parones': parones,
        'mb_servidos': (bytes / 1048576 * 10).round() / 10,
      };

  // ----------------------------------------------------------- servidor ---

  HttpServer? _entrada, _flujo;
  final _abiertas = <_Conexion>{};
  final _reloj = Stopwatch();

  /// El vicio antiguo, solo para demostrarlo: el reloj corre desde [abre], así
  /// que con una apertura lenta lo programado «en el segundo N» le pilla al
  /// cliente a medias o ya pasado. `RENSI_RELOJ_DESDE_ARRANQUE=1`.
  final bool relojDesdeElArranque =
      Platform.environment['RENSI_RELOJ_DESDE_ARRANQUE'] == '1';
  Timer? _tic;
  bool _cerrado = false;
  int _fichas = 0;
  double _antes = 0;

  /// La emisión empieza con un minuto ya emitido: hay pasado que repetir.
  static const _yaEmitido = 60.0;

  /// Segundo de la emisión que sale ahora mismo en directo.
  double get emitiendo => _yaEmitido + segundos * ritmo;

  int get puerto => _entrada!.port;

  /// La dirección de un canal, como la de un panel: con usuario y clave
  /// (inventados) en la ruta.
  String url([String canal = '1']) =>
      'http://127.0.0.1:$puerto/$usuario/$clave/$canal';

  /// Dentro de `testWidgets`: `await tester.runAsync(proveedor.abre)`.
  Future<void> abre() => Zone.root.run(() async {
        _entrada = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        _entrada!.listen(_atiende);
        if (redirige && otroServidor) {
          _flujo = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          _flujo!.listen(_atiende);
        }
        if (relojDesdeElArranque) _reloj.start();
        _tic = Timer.periodic(const Duration(milliseconds: 20), (_) => _entrega());
      });

  Future<void> cierra() => Zone.root.run(() async {
        _cerrado = true;
        _tic?.cancel();
        for (final c in _abiertas.toList()) {
          c.socket?.destroy();
        }
        _abiertas.clear();
        await _entrada?.close(force: true);
        await _flujo?.close(force: true);
      });

  void _atiende(HttpRequest r) {
    if (_cerrado) {
      r.response.close().ignore();
      return;
    }
    // El reloj del servidor echa a andar con la PRIMERA petición: todo lo que
    // va «en el segundo N» (una pausa, un cambio de formato) queda a N s de
    // que el cliente llegó, tarde lo que tarde en abrir.
    if (!_reloj.isRunning) _reloj.start();
    peticiones++;
    final tramos = r.uri.pathSegments;
    final canal = tramos.isEmpty ? '' : tramos.last;
    final enFlujo = tramos.length == 3 && tramos.first == 'flujo';
    final o = r.response;
    o.persistentConnection = false;
    // Lo que cuenta un proveedor: cada petición que le llega a la entrada,
    // siga o no el 302 (una que muere ahí también cuenta).
    if (!(redirige && enFlujo)) _llegadas.add(segundos);
    if (redirige && !enFlujo && !(erroresEnLaEntrada && _falla)) {
      saltos++;
      final ruta = '/flujo/${++_fichas}/$canal';
      o.statusCode = HttpStatus.found;
      o.headers.set(HttpHeaders.locationHeader,
          otroServidor ? 'http://127.0.0.1:${_flujo!.port}$ruta' : ruta);
      o.close().ignore();
      return;
    }
    if (estado case final codigo?) {
      estados++;
      porEstado[codigo] = (porEstado[codigo] ?? 0) + 1;
      o.statusCode = codigo;
      o.headers.contentType = ContentType.html;
      o.write('<html><body><h1>$codigo</h1><p>user $usuario</p></body></html>');
      o.close().ignore();
      return;
    }
    if (pagina) {
      paginas++;
      o.headers.contentType = ContentType.html;
      o.write(textoDePagina(r));
      o.close().ignore();
      return;
    }
    if (plazas >= maxConexiones) {
      rechazadas++;
      o.statusCode = estadoDeRechazo;
      o.headers.contentType = ContentType.html;
      o.write('<html><body>max connections reached for $usuario</body></html>');
      o.close().ignore();
      return;
    }
    conexiones++;
    porCanal[canal] = (porCanal[canal] ?? 0) + 1;
    final emite = programas[canal] ?? programa;
    final desde = emitiendo - rafaga;
    final c = _Conexion(emite, emite.indiceEn(desde), desde);
    // Cuenta como abierta desde ya, no cuando el bucle se entere.
    _abiertas.add(c);
    if (_abiertas.length > maxALaVez) maxALaVez = _abiertas.length;
    if (plazas > maxPlazas) maxPlazas = plazas;
    unawaited(o.detachSocket(writeHeaders: false).then((socket) {
      void fuera() {
        _suelta(c);
        socket.destroy();
      }

      if (_cerrado || !_abiertas.contains(c)) return fuera();
      c.socket = socket;
      socket.listen((_) {}, onDone: fuera, onError: (_) => fuera());
      socket.done.catchError((_) {}).ignore();
      _cabeceras(c);
      _entrega();
    }, onError: (_) => _suelta(c)));
  }

  /// La página que sirve en vez del canal. Lleva datos de la cuenta, como las
  /// de verdad: quien la apunte tiene que enmascararlos.
  String textoDePagina(HttpRequest r) => '<!DOCTYPE html><html><head><title>'
      'Servicio no disponible</title></head><body><h1>Servicio no disponible'
      '</h1><p>El usuario $usuario ($clave) no puede ver '
      'http://127.0.0.1:$puerto/$usuario/$clave/1 ahora.</p></body></html>';

  bool get _falla => estado != null || pagina;

  void _cabeceras(_Conexion c) {
    if (c.cabeceras) return;
    c.cabeceras = true;
    try {
      c.socket!.write('HTTP/1.1 200 OK\r\nContent-Type: video/mp2t\r\n'
          'Connection: close\r\n\r\n');
    } catch (_) {
      _suelta(c);
    }
  }

  void _entrega() {
    final t = segundos;
    final paso = t - _antes;
    _antes = t;
    if (mudo || _cerrado) return;
    final callado = tirones?.enPausa(t) ?? false;
    final ahora = _yaEmitido + t * ritmo;
    for (final c in _abiertas.toList()) {
      final socket = c.socket;
      if (socket == null || c.ocupada || c.mudaHasta > t) continue;
      _cabeceras(c);
      // La ráfaga sale aunque toque pausa: es lo que el proveedor ya tenía.
      if (callado && c.rafagaHecha) continue;
      var hasta = ahora;
      if (!c.rafagaHecha && velocidadDeRafaga > 0) {
        final tope = c.segundo + velocidadDeRafaga * paso;
        if (tope < hasta) hasta = tope;
      }
      var fin = c.programa.indiceEn(hasta);
      // Como mucho 4 MB de una vez.
      if (fin - c.enviado > _trozo) {
        fin = c.enviado + _trozo;
      } else {
        c.segundo = hasta;
        if (hasta >= ahora) c.rafagaHecha = true;
      }
      if (fin <= c.enviado) continue;
      final datos = c.programa.bytes(c.enviado, fin);
      c.enviado = fin;
      bytes += datos.length;
      c.ocupada = true;
      try {
        socket.add(datos);
        // Hasta que no sale, no se le da más: si el otro lado no lee (una
        // pausa), aquí no se amontona.
        socket.flush().then((_) => c.ocupada = false, onError: (_) {
          _suelta(c);
          socket.destroy();
        });
      } catch (_) {
        _suelta(c);
        socket.destroy();
      }
    }
  }

  static const _trozo = 4 * 1024 * 1024 ~/ _paquete;

  // ------------------------------------------------------------- mandos ---

  /// El proveedor cierra las conexiones abiertas: limpio (FIN) o a las bravas
  /// ([rst]: el otro lado ve «connection reset by peer»).
  void corta({bool rst = false}) {
    if (_abiertas.isEmpty) return;
    rst ? cortesRst++ : cortesLimpios++;
    for (final c in _abiertas.toList()) {
      final socket = c.socket;
      _suelta(c);
      if (socket == null) continue;
      if (rst) {
        try {
          socket.setRawOption(_sinDespedida);
        } catch (_) {}
        socket.destroy();
      } else {
        socket.close().catchError((_) {}).whenComplete(socket.destroy).ignore();
      }
    }
  }

  // SO_LINGER a cero: al cerrar se manda RST en vez de FIN.
  static final _sinDespedida = RawSocketOption(
      Platform.isMacOS || Platform.isIOS ? 0xffff : 1,
      Platform.isMacOS || Platform.isIOS ? 0x80 : 13,
      Uint8List(8)..[0] = 1);

  /// Parón silencioso de [segundos]: las conexiones abiertas AHORA se quedan
  /// abiertas y sin datos (una nueva sí recibe). Para que tampoco reciban las
  /// nuevas, [mudo].
  void enmudece(double segundos) {
    parones++;
    final hasta = this.segundos + segundos;
    for (final c in _abiertas) {
      c.mudaHasta = hasta;
    }
  }
}

class _Conexion {
  _Conexion(this.programa, this.enviado, this.segundo);
  final Programa programa;
  Socket? socket;

  /// Paquetes de la emisión ya mandados, y hasta qué segundo llegan.
  int enviado;
  double segundo;
  double mudaHasta = 0;
  bool cabeceras = false, ocupada = false, rafagaHecha = false;
}
