import 'live_cut_support.dart';

void main() {
  pruebaHls(
    'HLS sin extensión (con parámetros): la red de seguridad la saca del bucle enseguida y abre',
    ruta: 'canal/7?tipo=x',
    conLongitud: true,
    red: true,
  );
}
