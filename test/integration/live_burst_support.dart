import 'dart:io';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart' hide PlayerState;

import 'live_server_support.dart';
import 'live_stream_support.dart';

/// El canal de un proveedor de TS continuo: ráfaga al conectar y, después, a
/// tiempo real.
class ConRafaga extends DirectoDePrueba {
  ConRafaga(super.tester, {required double rafaga})
      : proveedor = Proveedor(rafaga: rafaga);

  final Proveedor proveedor;

  @override
  Future<void> sirve(HttpRequest r, Uint8List _) async {
    peticiones++;
    proveedor.atiende(r);
  }

  Future<double> lee(String propiedad) async {
    final mpv = sonido.motor!.platform as NativePlayer;
    final v = await tester.runAsync(() => mpv.getProperty(propiedad));
    return double.tryParse(v ?? '') ?? -1;
  }
}
