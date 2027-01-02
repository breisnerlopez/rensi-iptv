#!/usr/bin/env python3
"""autoprueba_panel.py   El panel falso arranca y contesta lo que el humo le pide.

Segundos, sin emulador ni Flutter. Sin esto, un panel roto se descubre después de
compilar el APK y arrancar el emulador, y el humo sale rojo sin haber mirado la app.
"""
import ast, json, os, socket, subprocess, sys, time, urllib.request

RAIZ = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PANEL = os.path.join(RAIZ, "scripts", "fake_panel.py")
fallos = []

# Un atributo de clase con el nombre de un método lo tapa sin avisar: el archivo
# se importa y el servidor arranca, y solo falla la petición que lo llama.
for ruta in (PANEL, os.path.join(RAIZ, "scripts", "fake_panel", "limited_panel.py")):
    for clase in [n for n in ast.walk(ast.parse(open(ruta).read())) if isinstance(n, ast.ClassDef)]:
        metodos = {n.name for n in clase.body if isinstance(n, ast.FunctionDef)}
        for n in clase.body:
            for t in getattr(n, "targets", []) if isinstance(n, ast.Assign) else []:
                if isinstance(t, ast.Name) and t.id in metodos:
                    fallos.append("%s:%d: el atributo %s.%s tapa al método del mismo nombre"
                                  % (os.path.relpath(ruta, RAIZ), n.lineno, clase.name, t.id))

with socket.socket() as s:
    s.bind(("127.0.0.1", 0))
    puerto = s.getsockname()[1]
base = "http://127.0.0.1:%d" % puerto
panel = subprocess.Popen([sys.executable, PANEL, "--port", str(puerto), "--epg-lock", "0.1"],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


def pide(ruta):
    with urllib.request.urlopen(base + ruta, timeout=5) as r:
        return r.read()


try:
    api = "/player_api.php?username=q&password=q"
    for _ in range(40):
        try:
            socket.create_connection(("127.0.0.1", puerto), 0.5).close()
            break
        except OSError:
            time.sleep(0.25)
    casos = [
        ("cuenta", api, lambda d: json.loads(d)["user_info"]["auth"] == 1),
        ("categorías de directo", api + "&action=get_live_categories", lambda d: len(json.loads(d)) > 0),
        ("canales", api + "&action=get_live_streams", lambda d: len(json.loads(d)) > 0),
        ("películas", api + "&action=get_vod_streams", lambda d: len(json.loads(d)) > 0),
        ("series", api + "&action=get_series", lambda d: len(json.loads(d)) > 0),
        ("guía", api + "&action=get_short_epg&stream_id=1", lambda d: len(json.loads(d)["epg_listings"]) > 0),
        ("lista m3u", "/list.m3u", lambda d: d.startswith(b"#EXTM3U")),
    ]
    for nombre, ruta, vale in casos:
        try:
            if not vale(pide(ruta)):
                fallos.append("%s: respuesta inesperada (%s)" % (nombre, ruta))
        except Exception as e:  # noqa: BLE001 — cualquier fallo es un fallo de la autoprueba
            fallos.append("%s: %s: %s (%s)" % (nombre, type(e).__name__, e, ruta))
finally:
    panel.terminate()
    salida = panel.communicate(timeout=10)[0]

if fallos:
    print("FALLO: el panel falso no sirve:")
    print("\n".join("  " + f for f in fallos))
    print(salida)
    sys.exit(1)
print("panel falso: bien (%d peticiones)" % len(casos))
