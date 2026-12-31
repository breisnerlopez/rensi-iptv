import 'dart:ffi';

/// QA: quita el aviso con el que mpv recibe el registro de FFmpeg. mpv lo vuelve a
/// poner con cada reproductor nuevo.
void quietFfmpeg() {
  final lib = DynamicLibrary.open('libmpv.so');
  lib.lookupFunction<Void Function(Int32), void Function(int)>('av_log_set_level')(-8);
  lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
      'av_log_set_callback')(lib.lookup('av_log_default_callback'));
}
