import 'live_cut_support.dart';

void main() {
  pruebaHls('HLS con `.m3u8` y `Content-Length`: abre y no repone nada',
      ruta: 'c.m3u8', conLongitud: true);
}
