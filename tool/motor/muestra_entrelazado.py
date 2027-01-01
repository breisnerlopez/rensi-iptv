#!/usr/bin/env python3
"""Genera un directo de prueba 1080i con la marca de entrelazado mezclada.

  FFMPEG=/ruta/ffmpeg tool/motor/muestra_entrelazado.py <carpeta> [segundos] [cada] [b]

Sale `1080i-marca-mezclada.ts`: H.264 1920x1080 entrelazado (MBAFF, campo superior
primero) a 29,97 con sonido. Cada 2 s, tres fotogramas seguidos llevan en el SEI de
temporización pic_struct = 0 (progresivo) en vez de 3 (dos campos): lo que hace que
la cadena de imagen de algunas TV se reinicie. x264 no sabe mezclarlo, así que se
cambia aquí el byte del SEI. Con él salen `1080i-uniforme.ts` (el mismo sin tocar),
`1080p.ts` y `1080p-hevc.ts`, que ningún filtro debe cambiar.

[cada] es cada cuántos fotogramas llega la ráfaga (60) y [b] cuántos fotogramas B
seguidos lleva el vídeo (2). Para provocar el fallo en una TV, a voluntad y espaciado:

  tool/motor/muestra_entrelazado.py <carpeta> 300 300 0
  (cd <carpeta> && python3 -m http.server 8799)
  rensi://qa/play?url=http%3A%2F%2F<ip>%3A8799%2F1080i-marca-mezclada.ts&live=1

Son 5 min con una ráfaga de tres fotogramas (100 ms) cada 10 s; sin fotogramas B la
ráfaga sale seguida también en pantalla. Tiene que abrirse como directo (`live=1`):
el filtro solo se pone ahí. `1080i-uniforme.ts` es el mismo vídeo sin ráfagas: con
él no debe haber ningún reinicio.
"""
import os
import subprocess
import sys

SEGUIDOS = 3  # fotogramas de cada ráfaga
# El SEI de temporización de x264, entero: pic_struct 3 (dos campos) y 0.
ENTRELAZADO = bytes.fromhex('0000010601013280')
PROGRESIVO = bytes.fromhex('0000010601010480')


def mezcla(ts, cada=60):
    """Devuelve el TS con la marca cambiada y cuántos fotogramas cambió.

    El SEI va al principio de cada fotograma, detrás de la cabecera del PES: cae
    siempre entero en un paquete del TS.
    """
    ts, imagen, cambiados, p = bytearray(ts), 0, 0, 0
    while (p := ts.find(ENTRELAZADO, p)) >= 0:
        if imagen >= cada and imagen % cada < SEGUIDOS:
            ts[p:p + len(PROGRESIVO)] = PROGRESIVO
            cambiados += 1
        imagen += 1
        p += len(ENTRELAZADO)
    return bytes(ts), cambiados, imagen


def main():
    carpeta = sys.argv[1]
    segundos = sys.argv[2] if len(sys.argv) > 2 else '12'
    cada = int(sys.argv[3]) if len(sys.argv) > 3 else 60
    b = sys.argv[4] if len(sys.argv) > 4 else '2'
    ffmpeg = os.environ.get('FFMPEG', 'ffmpeg')
    os.makedirs(carpeta, exist_ok=True)
    imagen = ['-f', 'lavfi', '-i',
              f'testsrc2=size=1920x1080:rate=30000/1001:duration={segundos}']
    campos = [imagen[0], imagen[1], imagen[2], imagen[3] + ',setfield=tff']
    sonido = ['-f', 'lavfi', '-i', f'sine=frequency=440:duration={segundos}']
    campos = [imagen[0], imagen[1], imagen[2], imagen[3] + ',setfield=tff']

    def ts(nombre, entrada, video):
        salida = os.path.join(carpeta, nombre)
        subprocess.run([ffmpeg, '-v', 'error', '-y', *entrada, *sonido,
                        '-pix_fmt', 'yuv420p', *video,
                        '-c:a', 'aac', '-b:a', '128k', '-shortest',
                        '-f', 'mpegts', salida], check=True)
        return salida

    uniforme = ts('1080i-uniforme.ts', campos, [
        '-c:v', 'libx264', '-preset', 'veryfast', '-flags', '+ilme+ildct',
        '-b:v', '6M', '-g', '30', '-bf', b,
        '-x264-params', 'tff=1:pic-struct=1:slices=1:aud=1'])
    with open(uniforme, 'rb') as f:
        mezclado, cambiados, imagenes = mezcla(f.read(), cada)
    if not cambiados:
        sys.exit('No se encontró el SEI de temporización que se esperaba de x264')
    salida = os.path.join(carpeta, '1080i-marca-mezclada.ts')
    with open(salida, 'wb') as f:
        f.write(mezclado)
    ts('1080p.ts', imagen, ['-c:v', 'libx264', '-preset', 'veryfast', '-g', '30'])
    ts('1080p-hevc.ts', imagen, ['-c:v', 'libx265', '-preset', 'ultrafast',
                                 '-x265-params', 'log-level=error', '-g', '30'])
    print(f'{salida}: {cambiados} de {imagenes} fotogramas marcados como progresivos')


if __name__ == '__main__':
    main()
