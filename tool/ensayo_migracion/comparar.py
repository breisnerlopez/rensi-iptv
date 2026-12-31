"""comparar.py actualiza DIR | apk DIR | restaura DIR NOMBRE — tabla dato → ¿conservado?; sale con 1 si hay pérdidas."""
import json
import os
import sys

modo, d = sys.argv[1:3]
lee = lambda n: json.load(open(os.path.join(d, n + ".json"), encoding="utf8"))
antes = lee("antes")
filas, malo = [], False


def anota(dato, bien, detalle=""):
    global malo
    malo |= bien is False
    filas.append((dato, {True: "sí", False: "**NO**", None: "no aplica"}[bien], detalle))


def compara_dicc(dato, a, b, esperado=()):
    fuera = sorted(k for k in a if k not in b)
    otros = sorted(k for k in a if k in b and a[k] != b[k])
    real = [k for k in fuera + otros if not any(k.startswith(e) for e in esperado)]
    det = "; ".join(filter(None, [
        "%d de %d iguales" % (len(a) - len(fuera) - len(otros), len(a)),
        fuera and "faltan: " + ", ".join(fuera[:12]),
        otros and "cambian: " + ", ".join("%s (%r → %r)" % (k, a[k], b[k]) for k in otros[:12]),
    ]))
    anota(dato, not real, det)


NOMBRES = {"favorites": "Favoritos y su orden", "watch_histories": "Historial y posiciones",
           "playlists": "Listas (tabla)", "categories": "Categorías", "downloads": "Descargas",
           "reminders": "Recordatorios"}


def compara_tabla(t, a, b, campos=None, dato=None):
    dato = dato or NOMBRES.get(t, "Tabla " + t)
    if isinstance(a, dict):
        return anota(dato, a == b, "%s filas → %s" % (a.get("filas"), b.get("filas", b)))
    if isinstance(b, dict):
        return anota(dato, False, "columnas perdidas: %s" % b)
    if campos:
        rec = lambda x: {json.dumps({k: json.loads(r).get(k) for k in campos}, sort_keys=True) for r in x}
        a, b = rec(a), rec(b)
    faltan = [r for r in a if r not in set(b)]
    anota(dato, not faltan, "%d filas → %d" % (len(a), len(b)) + ("; faltan o cambian %d, p. ej. %s" % (len(faltan), faltan[0][:200]) if faltan else ""))


if modo in ("actualiza", "apk"):
    for cuando in ("lectura",) if modo == "apk" else ("despues", "reposo", "segundo"):
        b = lee(cuando)
        filas = []
        anota("Esquema de la base", b["esquema"] >= antes["esquema"], "%s → %s" % (antes["esquema"], b["esquema"]))
        if "integridad" in b:
            anota("Base sin daños", b["integridad"] == "ok", b["integridad"])
        if "listas" in b:  # el lector no las trae: van en su tabla y en el almacén seguro
            anota("Listas con su cuenta", antes["listas"] == b["listas"], "%d" % len(b["listas"]))
        for t in sorted(antes["tablas"]):
            compara_tabla(t, antes["tablas"][t], b["tablas"].get(t, {}))
        # lastSync_ y las respuestas de TMDb son caché: se renuevan solas.
        compara_dicc("Ajustes", antes["ajustes"], b["ajustes"], ("lastSync_", "tmdb.search.", "tmdb.details."))
        compara_dicc("Cuentas y secretos (almacén seguro)", antes["secretos"], b["secretos"])
        if antes["pin_correcto"]:
            anota("PIN parental", b["pin_correcto"] and not b["pin_incorrecto"], "acepta el bueno, rechaza otro")
        print("\n### %s\n\n| Dato | ¿Conservado? | Detalle |\n|---|---|---|" % {
            "despues": "Recién actualizada", "reposo": "Tras un minuto abierta", "segundo": "Segundo arranque",
            "lectura": "Tras actualizar y abrir dos veces"}[cuando])
        for f in filas:
            print("| %s | %s | %s |" % tuple(str(x).replace("|", "/") for x in f))
    if modo == "actualiza":
        print("\n| Arranque (ms) | main | base lista | primer cuadro |\n|---|---|---|---|")
        for n, t in (("2.23.0", "vieja2"), ("nueva, con migración", "nueva"), ("nueva, siguiente", "nueva2")):
            x = lee(t + "-tiempos")
            print("| %s | %s | %s | %s |" % (n, x["main_ms"], x["bd_ms"], x["primer_cuadro_ms"]))
    err = open(os.path.join(d, "errores.txt"), encoding="utf8").read().splitlines()
    print("\nErrores en el registro: %d%s" % (len(err), "".join("\n- `%s`" % e[:220] for e in err[:10])))
    malo |= any("FATAL" in e or "ANR in" in e for e in err)
else:
    b = lee(sys.argv[3])
    ids = lambda x: sorted((l["id"], l["nombre"], l["tipo"], l["cuenta"]) for l in x["listas"])
    anota("Listas con su cuenta", ids(antes) == ids(b), "%d" % len(b["listas"]))
    # updated_at y el orden de creación los reescribe quien restaura.
    compara_tabla("favorites", antes["tablas"]["favorites"], b["tablas"]["favorites"],
                  ("id", "playlist_id", "content_type", "stream_id", "m3u_item_id", "name"), "Favoritos (sin su orden)")
    orden = lambda x: {json.loads(r)["id"]: json.loads(r)["sort_order"] for r in x["tablas"]["favorites"]}
    filas.append(("Orden manual de favoritos", "sí" if orden(antes) == orden(b) else "límite de 2.23.0",
                  "" if orden(antes) == orden(b) else "la copia vieja no lo llevaba"))
    # Los recordatorios y las descargas no iban en la copia de 2.23.0.
    compara_tabla("watch_histories", antes["tablas"]["watch_histories"], b["tablas"]["watch_histories"],
                  ("playlist_id", "content_type", "stream_id", "series_id", "watch_duration", "total_duration", "last_watched", "title"))
    copia = json.load(open(os.path.join(d, "copia.json"), encoding="utf8"))
    compara_dicc("Ajustes que llevaba la copia", copia["settings"], b["ajustes"])
    no = sorted(k for k in antes["ajustes"] if k not in copia["settings"] and k not in b["ajustes"])
    filas.append(("Ajustes que 2.23.0 no metía en la copia", "límite de 2.23.0", ", ".join(no)))
    filas.append(("PIN parental", "sí" if b["pin_correcto"] else "límite de 2.23.0", "la copia vieja no lo llevaba" if not b["pin_correcto"] else ""))
    print("\n### %s\n\nInforme de la app: `%s`\n\n| Dato | ¿Conservado? | Detalle |\n|---|---|---|" % (sys.argv[3], json.dumps(lee(sys.argv[3] + "-informe"), ensure_ascii=False)))
    for f in filas:
        print("| %s | %s | %s |" % tuple(str(x).replace("|", "/") for x in f))
sys.exit(1 if malo else 0)
