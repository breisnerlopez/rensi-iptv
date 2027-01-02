#!/usr/bin/env python3
"""Presupuesto de tamaño de «Detalles con alma».

    python3 -I tool/perf/alma_tamano.py RAMA.apk BASE.apk [MAX_KB] [ALARMA_KB]

RAMA es el APK **release, armeabi-v7a** con los cambios; BASE, **obligatorio**,
el del tren sobre el que se integra, construido igual y del mismo sabor (la
compilación QA de ese tren). No hay cifra fija: la base cambia con cada tren
(tren 0102: 48 624 705 bytes; tanda B, 02dbe90d02: 48 772 185).

Falla (salida 1) si RAMA pesa más de MAX_KB (250, es decir 256 000 bytes) sobre
BASE;
avisa a partir de ALARMA_KB (200). También falla si un APK no es solo de
armeabi-v7a (otra ABI, o universal), si RAMA y BASE no son del mismo sabor, si
hay un recurso de Flutter nuevo o si alguno de los que había CRECE.

Dice además cuánto cambia cada biblioteca y, de `libapp.so`, cuánto es código
(.text) y cuánto datos (.rodata, los textos), y cuánto falta para bajar un
escalón: el archivo crece a saltos del alineamiento de cada segmento. No
instala ni ejecuta nada: solo lee los archivos.
"""
import os
import sys
import zipfile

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


def segmentos(datos):
    """(nombre, tamaño, alineamiento) de los segmentos que se cargan de un ELF
    de 32 bits: el de solo lectura (.rodata) y el de código (.text)."""
    import struct
    if datos[:4] != b"\x7fELF" or datos[4] != 1:
        return []
    phoff, = struct.unpack_from("<I", datos, 28)
    phentsize, phnum = struct.unpack_from("<HH", datos, 42)
    out = []
    for i in range(phnum):
        tipo, _off, _va, _pa, filesz, _memsz, flags, align = struct.unpack_from(
            "<8I", datos, phoff + i * phentsize)
        if tipo == 1:  # PT_LOAD
            nombre = "código (.text)" if flags & 1 else "datos (.rodata)" if not flags & 2 else None
            if nombre:
                out.append((nombre, filesz, align))
    return out


def libapp(ruta):
    with zipfile.ZipFile(ruta) as z:
        for n in z.namelist():
            if n.endswith("/libapp.so"):
                return segmentos(z.read(n))
    return []


def main(argv):
    rutas = [a for a in argv[1:] if not a.isdigit()]
    cifras = [int(a) for a in argv[1:] if a.isdigit()]
    if len(rutas) != 2:
        print(__doc__)
        print("FALLA: hacen falta RAMA.apk y BASE.apk (la base es obligatoria)")
        return 2
    tope = cifras[0] if cifras else 250
    alarma = cifras[1] if len(cifras) > 1 else 200
    fallos = []

    rama, abis, qa = leer(rutas[0])
    base, abis_base, qa_base = leer(rutas[1])
    for nombre, ruta, lleva in (("RAMA", rutas[0], abis), ("BASE", rutas[1], abis_base)):
        if lleva != [ABI]:
            fallos.append("%s (%s) no es un APK solo de %s: lleva %s"
                          % (nombre, ruta, ABI, ", ".join(lleva) or "ninguna biblioteca"))
    print("RAMA: %s, %d bytes, sabor %s" % (rutas[0], os.path.getsize(rutas[0]), sabor(qa)))
    print("BASE: %s, %d bytes, sabor %s" % (rutas[1], os.path.getsize(rutas[1]), sabor(qa_base)))
    if qa_base != qa:
        fallos.append("RAMA es de %s y BASE de %s: no son comparables"
                      % (sabor(qa), sabor(qa_base)))
    else:
        extra = os.path.getsize(rutas[0]) - os.path.getsize(rutas[1])
        limite = tope * 1024
        print("Diferencia: %+d bytes (%+.1f KB); tope +%d KB (%d bytes), alarma +%d KB"
              % (extra, extra / 1024, tope, limite, alarma))
        if extra > limite:
            fallos.append("supera el tope de +%d KB sobre BASE.apk por %d bytes"
                          % (tope, extra - limite))
        elif extra > alarma * 1024:
            print("AVISO: por encima de la alarma de +%d KB" % alarma)

    for nombre in sorted(set(base) | set(rama)):
        if nombre.endswith(".so"):
            a, b = base.get(nombre, (0, 0)), rama.get(nombre, (0, 0))
            if a != b:
                print("  %s: %+d bytes (%+d comprimido)" % (nombre, b[0] - a[0], b[1] - a[1]))
    antes = dict((n, t) for n, t, _ in libapp(rutas[1]))
    for nombre, tam, alin in libapp(rutas[0]):
        sobra = tam % alin or alin
        print("    libapp.so, %s: %+d bytes; quitando más de %d baja un escalón de %d"
              % (nombre, tam - antes.get(nombre, 0), sobra, alin))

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

    for f in fallos:
        print("FALLA: " + f)
    if not fallos:
        print("DENTRO DE PRESUPUESTO")
    return 1 if fallos else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
