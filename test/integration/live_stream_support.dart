// Una emisión sin fin para las pruebas con el libmpv de verdad: como la de un
// proveedor, manda una RÁFAGA al conectar y después entrega a tiempo real.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// El clip de 60 s en bucle, con sus marcas de tiempo (PTS, DTS, PCR) y sus
/// contadores de continuidad corregidos en cada vuelta: para mpv es un canal
/// que no termina nunca.
class Emision {
  Emision([String clip = 'test/fixtures/directo_dos_pistas.ts'])
      : _clip = File(clip).readAsBytesSync() {
    var ultimo = 0.0;
    double? primero;
    for (var i = 0; i + _paquete <= _clip.length; i += _paquete) {
      final pcr = _pcr(_clip, i);
      if (pcr != null) {
        primero ??= pcr;
        ultimo = pcr - primero;
      }
      _cuando.add(ultimo);
    }
  }

  static const _paquete = 188;
  static const _vuelta = 60;
  final Uint8List _clip;

  /// Segundo del clip en el que va cada paquete, según el último PCR.
  final List<double> _cuando = [];
  final Map<int, int> _continuidad = {};
  int _siguiente = 0;

  /// Segundos de emisión ya entregados.
  double get entregado =>
      (_siguiente ~/ _cuando.length) * _vuelta +
      _cuando[_siguiente % _cuando.length];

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

  /// Los paquetes que faltan hasta el segundo [hasta] de la emisión.
  Uint8List hasta(double hasta) {
    final out = BytesBuilder(copy: false);
    while (entregado < hasta) {
      final n = _siguiente % _cuando.length;
      final p = Uint8List.fromList(
          Uint8List.sublistView(_clip, n * _paquete, (n + 1) * _paquete));
      _corrige(p, (_siguiente ~/ _cuando.length) * _vuelta * 90000);
      out.add(p);
      _siguiente++;
    }
    return out.toBytes();
  }

  void _corrige(Uint8List p, int mas) {
    final pid = ((p[1] & 0x1f) << 8) | p[2];
    final campo = (p[3] >> 4) & 3;
    if (campo & 1 != 0 && pid != 0x1fff) {
      final c = _continuidad[pid] = ((_continuidad[pid] ?? -1) + 1) & 0xf;
      p[3] = (p[3] & 0xf0) | c;
    }
    if (mas == 0) return;
    if (campo & 2 != 0 && p[4] > 0 && p[5] & 0x10 != 0) {
      final base = ((p[6] << 25) |
              (p[7] << 17) |
              (p[8] << 9) |
              (p[9] << 1) |
              (p[10] >> 7)) +
          mas;
      p[6] = (base >> 25) & 0xff;
      p[7] = (base >> 17) & 0xff;
      p[8] = (base >> 9) & 0xff;
      p[9] = (base >> 1) & 0xff;
      p[10] = ((base & 1) << 7) | (p[10] & 0x7f);
    }
    if (campo & 1 == 0 || p[1] & 0x40 == 0) return;
    final o = 4 + (campo & 2 != 0 ? 1 + p[4] : 0);
    if (o + 19 > _paquete || p[o] != 0 || p[o + 1] != 0 || p[o + 2] != 1) {
      return;
    }
    final id = p[o + 3];
    if (id < 0xc0 || id > 0xef) return;
    final marcas = p[o + 7];
    if (marcas & 0x80 != 0) _suma(p, o + 9, mas);
    if (marcas & 0x40 != 0) _suma(p, o + 14, mas);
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

/// Sirve una [Emision] por HTTP como un proveedor: [rafaga] segundos de golpe al
/// conectar y después a [ritmo] segundos de emisión por segundo de reloj (1 = a
/// tiempo real; menos, entrega lenta; 0, calla). Una conexión nueva sigue por
/// donde iba la anterior, sin ráfaga.
class Proveedor {
  Proveedor({this.rafaga = 10, String? clip})
      : emision = clip == null ? Emision() : Emision(clip);

  final double rafaga;
  double ritmo = 1;

  /// La ráfaga no llega de golpe: tarda estos segundos (un proveedor de verdad
  /// la manda en 2–6 s). 0 = de golpe.
  double rafagaEn = 0;

  /// A tirones: cada [cada] segundos el proveedor calla los segundos que toque
  /// de [tirones] (por turno) y después manda de golpe lo atrasado. Vacío =
  /// entrega continua.
  List<double> tirones = const [];
  double cada = 10;
  final Emision emision;
  HttpServer? _srv;
  HttpServer get _server => _srv!;
  set _server(HttpServer v) => _srv = v;
  final _abiertas = <_Conexion>{};
  int conexiones = 0, maxALaVez = 0;
  bool _fin = false;
  double _credito = 0, _pendiente = 0;
  Timer? _tic;
  final _reloj = Stopwatch();
  int _antes = 0, _mudoHasta = 0;

  String get url => 'http://127.0.0.1:${_server.port}/c.ts';

  Future<void> abre() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(atiende);
  }

  /// Una ráfaga más (la de un servidor que vuelve).
  void empuja(double segundos) => _credito += segundos;

  void atiende(HttpRequest r) {
    if (_fin) {
      r.response.close().ignore();
      return;
    }
    // Fuera de la zona de la prueba: con el reloj falso de flutter_test este
    // temporizador no correría.
    _tic ??= Zone.root.run(() =>
        Timer.periodic(const Duration(milliseconds: 50), (_) => _entrega()));
    conexiones++;
    if (!_reloj.isRunning) {
      _reloj.start();
      if (rafagaEn > 0) {
        _pendiente = rafaga;
      } else {
        _credito = rafaga;
      }
    }
    // Con el socket en la mano: así se sabe al momento cuándo cuelga el
    // cliente, aunque no se le esté mandando nada.
    unawaited(r.response.detachSocket(writeHeaders: false).then((socket) {
      final c = _Conexion(socket);
      _abiertas.add(c);
      if (_abiertas.length > maxALaVez) maxALaVez = _abiertas.length;
      void fuera() {
        _abiertas.remove(c);
        socket.destroy();
      }

      socket.listen((_) {}, onDone: fuera, onError: (_) => fuera());
      socket.done.catchError((_) {}).ignore();
      _entrega();
    }));
  }

  void _entrega() {
    if (!_reloj.isRunning) return;
    final ahora = _reloj.elapsedMicroseconds;
    _credito += (ahora - _antes) / 1e6 * ritmo;
    if (_pendiente > 0) {
      final trozo = rafaga * (ahora - _antes) / 1e6 / rafagaEn;
      final da = trozo < _pendiente ? trozo : _pendiente;
      _pendiente -= da;
      _credito += da;
    }
    _antes = ahora;
    if (_abiertas.isEmpty || ahora < _mudoHasta) return;
    if (tirones.isNotEmpty && emision.entregado > 0) {
      final t = ahora / 1e6;
      if (t % cada < tirones[(t ~/ cada) % tirones.length]) return;
    }
    final datos = emision.hasta(_credito);
    if (datos.isEmpty) return;
    for (final c in _abiertas.toList()) {
      try {
        // Las cabeceras, con el primer dato: un servidor que calla no contesta
        // ni eso.
        if (!c.cabeceras) {
          c.cabeceras = true;
          c.socket.write('HTTP/1.1 200 OK\r\nContent-Type: video/mp2t\r\n'
              'Connection: close\r\n\r\n');
        }
        c.socket.add(datos);
      } catch (_) {
        _abiertas.remove(c);
      }
    }
  }

  /// Conexiones abiertas ahora mismo.
  int get aLaVez => _abiertas.length;

  /// Corta en seco y tarda [mudo] segundos en volver a mandar (el empalme
  /// lento); al volver manda de golpe lo de ese hueco.
  void tira({double mudo = 0}) {
    _mudoHasta = _reloj.elapsedMicroseconds + (mudo * 1e6).round();
    for (final c in _abiertas.toList()) {
      c.socket.destroy();
    }
    _abiertas.clear();
  }

  /// El servidor cierra la conexión (el corte de cada pocos minutos).
  Future<void> corta() async {
    for (final c in _abiertas.toList()) {
      await c.socket.close().catchError((_) {});
      c.socket.destroy();
    }
    _abiertas.clear();
  }

  Future<void> para() async {
    _fin = true;
    _tic?.cancel();
    await corta();
    await _srv?.close(force: true);
  }
}

class _Conexion {
  _Conexion(this.socket);
  final Socket socket;
  bool cabeceras = false;
}
