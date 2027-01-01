import 'live_cut_support.dart';

void main() {
  pruebaHls('HLS sin extensión (con parámetros): el relevo ve que no es un flujo continuo y va directo',
      ruta: 'canal/7?tipo=x', conLongitud: true);
}
