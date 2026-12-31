#!/usr/bin/env python3
"""Genera vídeos de prueba con subtítulos de imagen (PGS, DVB y VobSub).

  FFMPEG=/ruta/ffmpeg tool/motor/muestras.py <carpeta>

FFmpeg no sabe escribir PGS, así que el .sup se arma aquí. Las imágenes son
rectángulos de color: lo que se espera ver está en EVENTOS.
"""
import os
import struct
import subprocess
import sys

LIENZO = (1920, 1080)
# (inicio, fin, [(x, y, ancho, alto, color)]) en segundos y píxeles del lienzo.
# El primero cae en la franja negra de abajo de una película 1920x804.
EVENTOS = [
    (1.0, 2.0, [(660, 960, 600, 80, 1)]),
    (3.0, 4.0, [(660, 800, 600, 80, 2), (100, 40, 300, 60, 3)]),
    (5.0, 7.5, [(400, 900, 1120, 120, 3)]),
]
# índice: (Y, Cr, Cb, alfa). 4 es el borde semitransparente.
PALETA = {1: (235, 128, 128, 255), 2: (81, 240, 90, 255),
          3: (145, 34, 54, 255), 4: (16, 128, 128, 128)}


def tramo(color, n):
    """RLE de PGS para n píxeles iguales."""
    out = b''
    while n:
        k = min(n, 16383)
        n -= k
        if color == 0:
            out += bytes([0, k]) if k < 64 else bytes([0, 0x40 | k >> 8, k & 255])
        elif k < 64:
            out += bytes([0, 0x80 | k, color])
        else:
            out += bytes([0, 0xC0 | k >> 8, k & 255, color])
    return out


def objeto(w, h, color):
    """Rectángulo de `color` con 4 píxeles de borde semitransparente."""
    lleno = tramo(4, w) + b'\0\0'
    medio = tramo(4, 4) + tramo(color, w - 8) + tramo(4, 4) + b'\0\0'
    return lleno * 4 + medio * (h - 8) + lleno * 4


def segmento(t, tipo, datos):
    return b'PG' + struct.pack('>IIBH', round(t * 90000), 0, tipo, len(datos)) + datos


def sup():
    out = b''
    n = 0
    for inicio, fin, partes in EVENTOS:
        pcs = struct.pack('>HHBHBBBB', *LIENZO, 0x10, n, 0x80, 0, 0, len(partes))
        wds = bytes([len(partes)])
        ods = b''
        for i, (x, y, w, h, color) in enumerate(partes):
            pcs += struct.pack('>HBBHH', i, i, 0, x, y)
            wds += struct.pack('>BHHHH', i, x, y, w, h)
            rle = objeto(w, h, color)
            ods += segmento(inicio, 0x15, struct.pack('>HBB', i, 0, 0xC0)
                            + (len(rle) + 4).to_bytes(3, 'big')
                            + struct.pack('>HH', w, h) + rle)
        pds = bytes([0, 0]) + b''.join(bytes([i, *c]) for i, c in PALETA.items())
        out += (segmento(inicio, 0x16, pcs) + segmento(inicio, 0x17, wds)
                + segmento(inicio, 0x14, pds) + ods + segmento(inicio, 0x80, b''))
        vacio = struct.pack('>HHBHBBBB', *LIENZO, 0x10, n + 1, 0, 0, 0, 0)
        out += (segmento(fin, 0x16, vacio) + segmento(fin, 0x17, wds)
                + segmento(fin, 0x80, b''))
        n += 2
    return out


def main():
    carpeta = sys.argv[1]
    os.makedirs(carpeta, exist_ok=True)
    ffmpeg = os.environ.get('FFMPEG', 'ffmpeg')

    def ff(*args):
        # -copyts: si no, FFmpeg adelanta el .sup hasta que el primero sale en 0.
        subprocess.run([ffmpeg, '-hide_banner', '-loglevel', 'error', '-y',
                        '-copyts', *args],
                       check=True, cwd=carpeta)

    with open(os.path.join(carpeta, 'pgs.sup'), 'wb') as f:
        f.write(sup())

    def video(tamano):
        return ('-f', 'lavfi', '-i', f'testsrc2=size={tamano}:rate=24:duration=10')

    x264 = ('-c:v', 'libx264', '-preset', 'veryfast', '-pix_fmt', 'yuv420p', '-g', '24')
    # Seis tonos distintos, uno por canal.
    sonido = ('-f', 'lavfi', '-i', 'aevalsrc=' + '|'.join(
        f'0.1*sin({f}*2*PI*t)' for f in (300, 400, 500, 60, 600, 700))
        + ':c=5.1:s=48000:d=10')
    # Cine: 2.39:1, PGS en el lienzo completo y AC3 5.1.
    ff(*video('1920x804'), *sonido, '-i', 'pgs.sup', '-map', '0:v', '-map', '1:a',
       '-map', '2:s', '-map', '2:s', *x264, '-c:a', 'ac3', '-b:a', '448k',
       '-c:s', 'copy', '-metadata:s:s:0', 'language=spa',
       '-metadata:s:s:1', 'language=eng', 'cine-pgs.mkv')
    # Los tres formatos de paso directo, sin vídeo.
    for codec, extra in (('ac3', ()), ('eac3', ()), ('dca', ('-strict', '-2'))):
        ff(*sonido, '-c:a', codec, *extra, f'sonido-{codec}.mkv')
    # Directo: TS con DVB, en 16:9 y en 4:3.
    for nombre, tamano in (('dvb-16x9.ts', '1280x720'), ('dvb-4x3.ts', '768x576')):
        ff('-canvas_size', '1920x1080', '-i', 'pgs.sup', *video(tamano), '-map', '1:v',
           '-map', '0:s', *x264, '-c:s', 'dvbsub', '-s:s', '1920x1080', nombre)
    ff('-canvas_size', '1920x1080', '-i', 'pgs.sup', *video('1920x1080'), '-map', '1:v',
       '-map', '0:s', *x264, '-c:s', 'dvdsub', '-s:s', '1920x1080', 'vobsub.mkv')


if __name__ == '__main__':
    main()
