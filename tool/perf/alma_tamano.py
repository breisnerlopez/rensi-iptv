#!/usr/bin/env python3
"""Presupuesto de tamaño de «Detalles con alma».

    python3 -I tool/perf/alma_tamano.py RAMA.apk [BASE.apk] [MAX_KB] [ALARMA_KB]

RAMA es el APK **release, armeabi-v7a, sabor de producción (no QA)** de la rama
con los cambios. Se compara siempre con la base fija del diseño:

    48 624 705 bytes  (tren 0102, release, armeabi-v7a, producción)

Falla (salida 1) si RAMA pesa más de MAX_KB (250) sobre esa base; avisa a
partir de ALARMA_KB (200). También falla si el APK no es de esa arquitectura
(otra ABI, o varias) o es del sabor QA: la cifra no sería comparable.

Con BASE.apk (el de la rama de partida, construido igual) compara además
archivo a archivo: falla si hay un recurso de Flutter nuevo o si alguno de los
que había CRECE, y dice cuánto cambian las bibliotecas. No instala ni ejecuta
nada: solo lee los archivos.
"""
import os
import sys
import zipfile

BASE_BYTES = 48624705
ABI = "armeabi-v7a"
RECURSOS = "assets/flutter_assets/"
# Los genera la herramienta y cambian con cualquier compilación.
GENERADOS = ("AssetManifest", "FontManifest.json", "NOTICES", "kernel_blob.bin",
             "isolate_snapshot_data", "vm_snapshot_data")
QA = b"info.breisner.rensi.iptv.qa"


def leer(ruta):
    with zipfile.ZipFile(ruta) as z:
        archivos = {i.filename: (i.file_size, i.compress_size) for i in z.infolist()}
        manifiesto = z.read("AndroidManifest.xml") if "AndroidManifest.xml" in archivos else b""
    abis = sorted({n.split("/")[1] for n in archivos if n.startswith("lib/") and n.count("/") >= 2})
    qa = QA in manifiesto or QA.decode().encode("utf-16-le") in manifiesto
    return archivos, abis, qa


def comprobar(nombre, ruta, abis, qa):
    problemas = []
    if abis != [ABI]:
        problemas.append("%s (%s) no es un APK solo de %s: lleva %s"
                         % (nombre, ruta, ABI, ", ".join(abis) or "ninguna biblioteca"))
    if qa:
        problemas.append("%s (%s) es del sabor QA; hace falta el de producción" % (nombre, ruta))
    return problemas


def generado(nombre):
    return os.path.basename(nombre).startswith(GENERADOS)


def main(argv):
    rutas = [a for a in argv[1:] if not a.isdigit()]
    cifras = [int(a) for a in argv[1:] if a.isdigit()]
    if not rutas or len(rutas) > 2:
        print(__doc__)
        return 2
    tope = cifras[0] if cifras else 250
    alarma = cifras[1] if len(cifras) > 1 else 200
    fallos = []

    rama, abis, qa = leer(rutas[0])
    fallos += comprobar("RAMA", rutas[0], abis, qa)
    total = os.path.getsize(rutas[0]) - BASE_BYTES
    print("APK: %d bytes; base fija %d; %+d bytes (%+.1f KB); tope +%d KB, alarma +%d KB"
          % (os.path.getsize(rutas[0]), BASE_BYTES, total, total / 1024, tope, alarma))
    if total > tope * 1024:
        fallos.append("supera el tope de +%d KB sobre la base fija" % tope)
    elif total > alarma * 1024:
        print("AVISO: por encima de la alarma de +%d KB" % alarma)

    if len(rutas) == 2:
        base, abis_base, qa_base = leer(rutas[1])
        fallos += comprobar("BASE", rutas[1], abis_base, qa_base)
        entre = os.path.getsize(rutas[0]) - os.path.getsize(rutas[1])
        print("Contra BASE.apk (%d bytes): %+d bytes (%+.1f KB)"
              % (os.path.getsize(rutas[1]), entre, entre / 1024))
        if entre > tope * 1024:
            fallos.append("supera el tope de +%d KB sobre BASE.apk" % tope)
        for nombre in sorted(set(base) | set(rama)):
            if nombre.endswith(".so"):
                a, b = base.get(nombre, (0, 0)), rama.get(nombre, (0, 0))
                if a != b:
                    print("  %s: %+d bytes (%+d comprimido)" % (nombre, b[0] - a[0], b[1] - a[1]))
        for nombre in sorted(rama):
            if not nombre.startswith(RECURSOS) or nombre.endswith("/") or generado(nombre):
                continue
            if nombre not in base:
                print("  RECURSO NUEVO: %s (%d bytes)" % (nombre, rama[nombre][0]))
                fallos.append("recurso nuevo: %s" % nombre)
            elif rama[nombre][0] > base[nombre][0]:
                print("  RECURSO QUE CRECE: %s (%+d bytes)"
                      % (nombre, rama[nombre][0] - base[nombre][0]))
                fallos.append("recurso que crece: %s" % nombre)
    else:
        print("Sin BASE.apk no se comparan los recursos uno a uno "
              "(lo vigila test/alma/presupuesto_test.dart).")

    for f in fallos:
        print("FALLA: " + f)
    if not fallos:
        print("DENTRO DE PRESUPUESTO")
    return 1 if fallos else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
