#!/usr/bin/env python3
"""Presupuesto de tamaño de «Detalles con alma».

    python3 -I tool/perf/alma_tamano.py RAMA.apk [BASE.apk] [MAX_KB] [ALARMA_KB]

RAMA es el APK **release, armeabi-v7a** de la rama con los cambios.

- Si es el **APK de pruebas (sabor QA)**, se compara con la base fija del
  diseño: 48 624 705 bytes (`rensi-qa-armeabi-v7a.apk`, tren 0102, 79efe23b).
- Si es el de **producción**, esa cifra no vale (es de otro sabor): hay que dar
  BASE.apk, el de producción de la rama de partida construido igual. Sin él,
  el guion lo dice y falla.

Falla (salida 1) si RAMA pesa más de MAX_KB (250) sobre su base; avisa a partir
de ALARMA_KB (200). También falla si un APK no es solo de armeabi-v7a (otra
ABI, o universal), o si RAMA y BASE no son del mismo sabor.

Con BASE.apk compara además archivo a archivo: falla si hay un recurso de
Flutter nuevo o si alguno de los que había CRECE, y dice cuánto cambian las
bibliotecas. No instala ni ejecuta nada: solo lee los archivos.
"""
import os
import sys
import zipfile

BASE_QA_BYTES = 48624705
BASE_QA = "rensi-qa-armeabi-v7a.apk, tren 0102 (79efe23b)"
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


def sabor(qa):
    return "QA" if qa else "producción"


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

    def abi(nombre, ruta, abis):
        if abis != [ABI]:
            fallos.append("%s (%s) no es un APK solo de %s: lleva %s"
                          % (nombre, ruta, ABI, ", ".join(abis) or "ninguna biblioteca"))

    def medir(contra, bytes_base):
        extra = os.path.getsize(rutas[0]) - bytes_base
        print("Contra %s (%d bytes): %+d bytes (%+.1f KB); tope +%d KB, alarma +%d KB"
              % (contra, bytes_base, extra, extra / 1024, tope, alarma))
        if extra > tope * 1024:
            fallos.append("supera el tope de +%d KB sobre %s" % (tope, contra))
        elif extra > alarma * 1024:
            print("AVISO: por encima de la alarma de +%d KB sobre %s" % (alarma, contra))

    rama, abis, qa = leer(rutas[0])
    print("RAMA: %s, %d bytes, sabor %s" % (rutas[0], os.path.getsize(rutas[0]), sabor(qa)))
    abi("RAMA", rutas[0], abis)
    if qa:
        medir("la base fija de QA [%s]" % BASE_QA, BASE_QA_BYTES)
    elif len(rutas) == 1:
        fallos.append("RAMA es de producción y la base fija (%d bytes) es del APK de QA: "
                      "no son comparables. Pasa el APK de QA, o da BASE.apk de producción "
                      "como segundo argumento" % BASE_QA_BYTES)
    else:
        print("RAMA es de producción: la base fija de QA no se usa; manda BASE.apk.")

    if len(rutas) == 2:
        base, abis_base, qa_base = leer(rutas[1])
        abi("BASE", rutas[1], abis_base)
        if qa_base != qa:
            fallos.append("RAMA es de %s y BASE de %s: no son comparables"
                          % (sabor(qa), sabor(qa_base)))
        else:
            medir("BASE.apk", os.path.getsize(rutas[1]))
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
