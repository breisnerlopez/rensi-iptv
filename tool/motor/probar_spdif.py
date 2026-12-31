#!/usr/bin/env python3
"""Comprueba en Linux que la libmpv de Rensi empaqueta AC3, E-AC3 y DTS sin tocarlos.

  tool/motor/probar_spdif.py <libmpv.so de «host»> <carpeta de muestras.py>

Manda el sonido a un archivo en vez de a un AudioTrack y mira que cada ráfaga
IEC 61937 lleve dentro una trama del formato original. No prueba que un receptor
la acepte.
"""
import ctypes
import os
import struct
import sys
import tempfile

SYNC = {'ac3': (b'\x0b\x77', 1), 'eac3': (b'\x0b\x77', 21),
        'dca': (b'\x7f\xfe\x80\x01', 11)}


def reproduce(lib, archivo, salida):
    mpv = ctypes.CDLL(lib)
    mpv.mpv_create.restype = ctypes.c_void_p
    mpv.mpv_wait_event.restype = ctypes.POINTER(ctypes.c_int)
    mpv.mpv_wait_event.argtypes = [ctypes.c_void_p, ctypes.c_double]
    h = ctypes.c_void_p(mpv.mpv_create())
    for k, v in {'vid': 'no', 'ao': 'pcm', 'ao-pcm-file': salida,
                 'ao-pcm-waveheader': 'no', 'audio-spdif': 'ac3,eac3,dts'}.items():
        if mpv.mpv_set_option_string(h, k.encode(), v.encode()) < 0:
            sys.exit(f'mpv no admite {k}={v}')
    mpv.mpv_initialize(h)
    args = (ctypes.c_char_p * 3)(b'loadfile', archivo.encode(), None)
    mpv.mpv_command(h, args)
    while mpv.mpv_wait_event(h, 30)[0] not in (0, 7):  # nada en 30 s, o final
        pass
    mpv.mpv_terminate_destroy(h)


def main():
    lib, muestras = map(os.path.abspath, sys.argv[1:3])
    mal = False
    for nombre, (sync, tipo) in SYNC.items():
        with tempfile.TemporaryDirectory() as tmp:
            salida = os.path.join(tmp, 'a')
            reproduce(lib, os.path.join(muestras, f'sonido-{nombre}.mkv'), salida)
            datos = open(salida, 'rb').read() if os.path.exists(salida) else b''
        buenas = total = 0
        i = datos.find(b'\x72\xf8\x1f\x4e')
        while i >= 0:
            total += 1
            pc, = struct.unpack_from('<H', datos, i + 4)
            carga = datos[i + 8:i + 16]
            carga = b''.join(carga[n + 1:n + 2] + carga[n:n + 1] for n in range(0, 8, 2))
            buenas += pc & 0x1f == tipo and carga.startswith(sync)
            i = datos.find(b'\x72\xf8\x1f\x4e', i + 8)
        bien = total > 100 and buenas == total
        mal |= not bien
        print(f'{nombre}: {buenas} de {total} ráfagas correctas'
              f'{"" if bien else "  <- MAL"}')
    sys.exit(mal)


if __name__ == '__main__':
    main()
