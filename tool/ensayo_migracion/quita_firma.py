"""quita_firma.py packages.xml PAQUETE — borra la firma apuntada de un paquete (solo emuladores de ensayo)."""
import re
import sys

ruta, paquete = sys.argv[1:3]
s = open(ruta, encoding="utf8").read()
bloque = re.search(r'<package name="%s".*?</package>' % re.escape(paquete), s, re.S)
if not bloque:
    sys.exit("no está %s en %s" % (paquete, ruta))
nuevo, n = re.subn(r"<sigs\b.*?</sigs>", "", bloque[0], flags=re.S)
if n != 1:
    sys.exit("firmas encontradas: %d" % n)
# Si el certificado se define aquí y otro paquete lo cita por índice, se perdería.
clave = re.search(r'<cert index="(\d+)" key=', bloque[0])
resto = s[:bloque.start()] + nuevo + s[bloque.end():]
if clave and re.search(r'<cert index="%s" */>' % clave[1], resto):
    sys.exit("otro paquete usa el mismo certificado")
open(ruta, "w", encoding="utf8").write(resto)
