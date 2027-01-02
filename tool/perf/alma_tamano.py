#!/usr/bin/env python3
"""Presupuesto de tamaño de «Detalles con alma»: compara dos APK.

    python3 -I tool/perf/alma_tamano.py BASE.apk RAMA.apk [MAX_KB] [ALARMA_KB]

BASE es el APK armeabi-v7a de la rama de la que se parte y RAMA el de la rama
con los cambios, construidos igual (misma orden, mismo sabor). Falla (salida 1)
si RAMA pesa más de MAX_KB (250) que BASE, o si lleva algún recurso de Flutter
que BASE no tenía; avisa a partir de ALARMA_KB (200). No instala ni ejecuta
nada: solo lee los dos archivos.
"""
import sys
import zipfile


def leer(ruta):
    with zipfile.ZipFile(ruta) as z:
        return {i.filename: (i.file_size, i.compress_size) for i in z.infolist()}


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    import os
    base_ruta, rama_ruta = argv[1], argv[2]
    tope = int(argv[3]) if len(argv) > 3 else 250
    alarma = int(argv[4]) if len(argv) > 4 else 200
    base, rama = leer(base_ruta), leer(rama_ruta)
    total = os.path.getsize(rama_ruta) - os.path.getsize(base_ruta)
    print("APK: %+d bytes (%+.1f KB); tope %d KB, alarma %d KB"
          % (total, total / 1024, tope, alarma))
    for nombre in sorted(set(base) | set(rama)):
        if not nombre.endswith(("libapp.so", "libflutter.so", "libmpv.so")):
            continue
        a, b = base.get(nombre, (0, 0)), rama.get(nombre, (0, 0))
        print("  %s: %+d bytes (%+d comprimido)" % (nombre, b[0] - a[0], b[1] - a[1]))
    recursos = "assets/flutter_assets/"
    nuevos = sorted(n for n in rama if n.startswith(recursos) and n not in base
                    and not n.endswith("/"))
    for n in nuevos:
        print("  RECURSO NUEVO: %s (%d bytes)" % (n, rama[n][0]))
    fallo = False
    if nuevos:
        print("FALLA: el presupuesto es de 0 recursos nuevos")
        fallo = True
    if total > tope * 1024:
        print("FALLA: supera el tope de +%d KB" % tope)
        fallo = True
    elif total > alarma * 1024:
        print("AVISO: por encima de la alarma de +%d KB" % alarma)
    if not fallo:
        print("DENTRO DE PRESUPUESTO")
    return 1 if fallo else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
