#!/usr/bin/env python3
"""Mide la interfaz de la app QA en una TV, con teclas del mando y por adb.

    python3 -I perf_tv.py SERIE ETIQUETA [frio,inicio,catalogo,fichas,busqueda,letras]
    python3 -I perf_tv.py SERIE comparar NOMBRE=A.apk OTRO=B.apk [PASADAS]
    python3 -I perf_tv.py SERIE siembra fake_panel.py [VECES]

`comparar` alterna los dos APK (A B B A A B) con las carátulas ya vistas y da la
mediana de las pasadas de cada uno (tres por defecto). `siembra` busca letras que falten
sembrando de cero un panel falso local, con capturas durante la carga; deja la
lista que estaba activa, pero borra los ajustes de la app QA.

Hace falta la app QA con una lista ya sembrada y en Inicio. No reproduce nada.
Deja `perf-ETIQUETA/resumen.txt` y `perf-ETIQUETA/datos.json`: solo números, sin
títulos ni direcciones. `letras` compara la pantalla de Ajustes entre arranques y
solo descarga las capturas que salen distintas (llevan el nombre de la lista: no
se publican).
"""
import collections
import hashlib
import json
import os
import re
import statistics
import subprocess
import sys
import time

P = "info.breisner.rensi.iptv.qa"
ACT = P + "/info.breisner.rensi.iptv.MainActivity"
RCV = P + "/info.breisner.rensi.iptv.QaCommandReceiver"
UP, DOWN, LEFT, RIGHT, OK, BACK = 19, 20, 21, 22, 23, 4
RAIL = ("Buscar", "Inicio", "Películas", "Series", "TV en vivo", "En vivo", "Mi lista", "Ajustes")


class Tv:
    def __init__(self, serial, out):
        self.serial, self.out = serial, out

    def adb(self, *args, binary=False):
        r = subprocess.run(["adb", "-s", self.serial, *args], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=120)
        return r.stdout if binary else r.stdout.decode(errors="replace").replace("\r", "")

    def sh(self, command):
        return self.adb("shell", command)

    def key(self, *codes):
        self.sh("input keyevent " + " ".join(map(str, codes)))

    def order(self, command, **extras):
        more = "".join(" --e%s qa_%s '%s'" % ("i" if isinstance(v, int) else "s", k, v)
                       for k, v in extras.items())
        self.sh("am broadcast -n %s --es qa_cmd %s%s" % (RCV, command, more))

    def clear(self):
        self.adb("logcat", "-c")

    def beacons(self, *kinds):
        found = []
        for line in self.adb("logcat", "-d", "-v", "epoch", "-s", "RENSI_QA").splitlines():
            m = re.match(r"\s*([\d.]+)\s.*?(\{.*)$", line)
            if not m:
                continue
            try:
                b = json.loads(m[2])
            except ValueError:
                continue
            if not kinds or b.get("e") in kinds:
                b["t"] = float(m[1])
                found.append(b)
        return found

    def wait(self, test, seconds):
        end = time.time() + seconds
        while time.time() < end:
            for b in self.beacons():
                if test(b):
                    return b
            time.sleep(0.4)
        return None

    def memory(self):
        text = self.sh("dumpsys meminfo " + P)
        def row(name):
            m = re.search(r"^\s*%s:?\s+(\d+)" % name, text, re.M)
            return int(m[1]) // 1024 if m else None
        return {k: row(n) for k, n in (("pss", "TOTAL PSS"), ("graficos", "Graphics"),
                                       ("nativo", "Native Heap"), ("codigo", "Code"))}


def frames(beacons):
    f = [b for b in beacons if b["e"] == "FRAME"]
    n = sum(b["n"] for b in f)
    if not n:
        return None
    mean = lambda k, i: round(sum(b[k][i] * b["n"] for b in f) / n, 1)
    return {"n": n, "tardios": sum(b["late"] for b in f),
            "build": [mean("build", 0), max(b["build"][1] for b in f), max(b["build"][2] for b in f)],
            "raster": [mean("raster", 0), max(b["raster"][1] for b in f), max(b["raster"][2] for b in f)]}


def show(name, f):
    if not f:
        return "%-34s sin cuadros" % name
    return "%-34s cuadros %4d  tardíos %3d%%  build %s  raster %s   (p50/p90/p99 ms)" % (
        name, f["n"], round(100 * f["tardios"] / f["n"]),
        "/".join(map(str, f["build"])), "/".join(map(str, f["raster"])))


class Run:
    def __init__(self, tv, say):
        self.tv, self.say, self.data = tv, say, {}

    def burst(self, name, act, seconds):
        tv = self.tv
        time.sleep(5.5)  # que lo anterior salga en su propia baliza
        tv.clear()
        act()
        time.sleep(seconds + 6)
        f = frames(tv.beacons("FRAME"))
        self.data.setdefault("cuadros", {}).setdefault(name, []).append(f)
        self.say(show(name, f))

    def mem(self, name):
        m = self.tv.memory()
        self.data.setdefault("memoria", {})[name] = m
        self.say("memoria %-26s %s" % (name, m))

    def launch(self):
        tv = self.tv
        tv.sh("am force-stop " + P)
        time.sleep(2)
        tv.clear()
        total = re.search(r"TotalTime: (\d+)", tv.sh("am start -W -n " + ACT))
        ready = tv.wait(lambda b: b["e"] == "READY", 25)
        home = tv.wait(lambda b: b["e"] == "HOME", 25)
        if not ready or not home:
            return None
        time.sleep(2)
        born = ready["t"] - ready["ms"] / 1000
        focus = next((b for b in tv.beacons("FOCUS") if b.get("rect")), None)
        return {"ventana": int(total[1]) if total else None, "lista": ready["ms"],
                "foco": round((focus["t"] - born) * 1000) if focus else None}

    # --- pasos ---------------------------------------------------------------

    def frio(self):
        runs = [r for r in (self.launch() for _ in range(5)) if r]
        self.data["frio"] = runs
        for k in ("ventana", "lista", "foco"):
            v = [r[k] for r in runs if r[k]]
            self.say("arranque en frío, %-8s mediana %s ms  %s" % (k, round(statistics.median(v)) if v else "—", v))
        self.mem("Inicio recién abierto")

    def inicio(self):
        tv = self.tv
        self.launch()
        time.sleep(8)
        for _ in range(2):
            self.burst("Inicio: 12 ABAJO + 12 DERECHA", lambda: tv.key(*[DOWN] * 12, *[RIGHT] * 12), 2)
            self.burst("Inicio: 12 ARRIBA", lambda: tv.key(*[UP] * 12), 1)
        self.burst("Inicio: ABAJO mantenida 5 s", lambda: tv.order("hold", arg="20", ms=5000), 5)
        self.burst("Inicio: ARRIBA mantenida 5 s", lambda: tv.order("hold", arg="19", ms=5000), 5)

        def slow():
            for _ in range(8):
                tv.key(DOWN)
                time.sleep(0.9)
        self.burst("Inicio: ABAJO de una en una ×8", slow, 0)
        self.mem("Inicio recorrido")

    def rail(self, label):
        """Al raíl con ATRÁS y hasta [label]. True si el foco llegó."""
        tv = self.tv
        def text():
            f = tv.beacons("FOCUS")
            return (f[-1].get("text") or "") if f else ""
        tv.clear()
        for _ in range(4):
            tv.key(BACK)
            time.sleep(0.9)
            if text().startswith(RAIL):
                break
        else:
            return False
        want = RAIL.index(label)
        for _ in range(9):
            now = next((i for i, r in enumerate(RAIL) if text().startswith(r)), None)
            if now is None:
                return False
            if text().startswith(label):
                return True
            tv.key(DOWN if now < want else UP)
            time.sleep(0.7)
        return False

    @staticmethod
    def poster(b):
        r = b.get("rect") or [0, 0, 0, 0]
        return b["e"] == "FOCUS" and r[0] > 60 and r[3] > 100

    def catalogo(self):
        tv = self.tv
        if not self.rail("Películas"):
            return self.say("catálogo: NO se llegó a «Películas» desde el raíl")
        times = []
        tv.clear()
        tv.key(OK)
        first = tv.wait(self.poster, 15)
        pressed = next((b for b in tv.beacons("KEY") if b["type"] == "down"), None)
        if first and pressed:
            times.append(round((first["t"] - pressed["t"]) * 1000))
        self.data["catalogo_ms"] = times
        self.say("catálogo: de OK al foco en el primer póster %s ms" % (times or "—"))
        time.sleep(3)
        self.burst("Catálogo: ABAJO mantenida 10 s", lambda: tv.order("hold", arg="20", ms=10000), 10)
        self.burst("Catálogo: 20 ABAJO seguidas", lambda: tv.key(*[DOWN] * 20), 2)
        self.burst("Catálogo: ARRIBA mantenida 5 s", lambda: tv.order("hold", arg="19", ms=5000), 5)
        self.mem("Catálogo recorrido")

    def fichas(self):
        tv, times = self.tv, []
        if not self.data.get("catalogo_ms"):
            if not self.rail("Películas"):
                return self.say("fichas: NO se llegó al catálogo")
            tv.key(OK)
            time.sleep(4)
        tv.key(DOWN, DOWN)
        time.sleep(1.5)
        for _ in range(5):
            tv.clear()
            tv.key(OK)
            nav = tv.wait(lambda b: b["e"] == "NAV" and b["op"] == "push", 6)
            time.sleep(1.5)
            seen = tv.beacons()
            pressed = next((b for b in seen if b["e"] == "KEY" and b["type"] == "down"), None)
            focus = next((b for b in seen if b["e"] == "FOCUS" and nav and b["t"] >= nav["t"] - 0.05), None)
            if nav and pressed:
                times.append([round((nav["t"] - pressed["t"]) * 1000),
                              round((focus["t"] - pressed["t"]) * 1000) if focus else None])
            tv.key(BACK)
            time.sleep(1.5)
            tv.key(RIGHT)
            time.sleep(1)
        self.data["fichas_ms"] = times
        self.say("fichas: de OK a [pantalla, foco] ms %s" % times)
        self.mem("tras 5 fichas")

    def busqueda(self):
        tv, runs = self.tv, []
        for text in ("amor", "casa", "amor"):
            tv.clear()
            tv.order("search-probe", arg=text)
            b = tv.wait(lambda b: b["e"] == "SEARCH", 40)
            runs.append(b["ms"] if b else None)
        self.data["busqueda_ms"] = runs
        self.say("búsqueda, ms por letra: %s" % runs)

    # --- comparación de motores -----------------------------------------------

    def fluidez(self):
        """Los recorridos que no cumplían, con todo ya visto una vez."""
        tv = self.tv
        self.launch()
        time.sleep(5)
        self.engine = ("Impeller" if "Impeller" in tv.adb("logcat", "-d", "-s", "flutter")
                       else "sin línea de Impeller")
        self.spanish()
        # Memoria y disco calientes: se pasa por lo mismo que se va a medir.
        tv.order("hold", arg="20", ms=5000)
        time.sleep(7)
        tv.order("hold", arg="19", ms=5000)
        time.sleep(6)
        self.burst("Inicio: ABAJO mantenida 5 s", lambda: tv.order("hold", arg="20", ms=5000), 5)
        self.burst("Inicio: ARRIBA mantenida 5 s", lambda: tv.order("hold", arg="19", ms=5000), 5)

        def slow():
            for _ in range(8):
                tv.key(DOWN)
                time.sleep(0.7)
        self.burst("Inicio: ABAJO de una en una ×8", slow, 0)
        if not self.rail("Películas"):
            return self.say("catálogo: NO se llegó a «Películas» desde el raíl")
        tv.key(OK)
        time.sleep(4)
        # Recuerda dónde se quedó la pasada anterior: siempre desde arriba.
        tv.order("hold", arg="19", ms=7000)
        time.sleep(9)
        tv.key(DOWN)
        time.sleep(1)
        tv.key(DOWN)

        def single():
            for _ in range(10):
                tv.key(DOWN)
                time.sleep(0.7)
        self.burst("Catálogo: ABAJO de una en una ×10", single, 0)
        self.burst("Catálogo: ABAJO mantenida 5 s", lambda: tv.order("hold", arg="20", ms=5000), 5)

    # --- letras que faltan ---------------------------------------------------

    def spanish(self):
        self.tv.clear()
        self.tv.order("locale", arg="es")
        self.tv.wait(lambda b: b["e"] == "CMD", 10)

    def siembra(self, panel, times=4):
        tv, port, seen = self.tv, 8797, []
        server = subprocess.Popen([sys.executable, "-I", panel, "--port", str(port), "--movies", "40000",
                                   "--series", "5000", "--live", "2900"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            tv.adb("reverse", "tcp:%d" % port, "tcp:%d" % port)
            tv.clear()
            tv.order("keep")
            kept = tv.wait(lambda b: b["e"] == "CMD", 10)
            if not kept or not kept.get("ok"):
                return self.say("siembra: no se pudo marcar la lista activa; no se sigue")
            for i in range(times):
                self.launch()
                self.spanish()
                tv.sh("am force-stop " + P)
                time.sleep(2)
                tv.clear()
                tv.sh("am start -n %s --es qa_seed_xtream 'http://127.0.0.1:%d|qa|qa|Panel QA'" % (ACT, port))
                n, end, state = 0, time.time() + 120, None
                while time.time() < end and not state:
                    shot = tv.adb("exec-out", "screencap", "-p", binary=True)
                    with open("%s/carga-%d-%02d.png" % (tv.out, i, n), "wb") as f:
                        f.write(shot)
                    n += 1
                    state = next((b["state"] for b in tv.beacons("SEED")
                                  if b.get("state") in ("done", "error")), None)
                time.sleep(5)
                sums = {}
                for place in ("inicio", "peliculas"):
                    if place != "inicio":
                        if not self.rail("Películas"):
                            continue
                        tv.key(OK)
                        time.sleep(4)
                    shot = tv.adb("exec-out", "screencap", "-p", binary=True)
                    sums[place] = hashlib.md5(shot).hexdigest()
                    with open("%s/tras-%d-%s.png" % (tv.out, i, place), "wb") as f:
                        f.write(shot)
                seen.append({"siembra": state, "capturas": n, "pantallas": sums})
                tv.clear()
                tv.order("reset")
                tv.wait(lambda b: b["e"] == "CMD", 60)
            self.launch()
            self.spanish()  # `reset` borra también el idioma
            odd = {}
            for place in ("inicio", "peliculas"):
                got = [s["pantallas"].get(place) for s in seen]
                usual = collections.Counter(g for g in got if g).most_common(1)
                odd[place] = [i for i, g in enumerate(got) if not usual or g != usual[0][0]]
            self.data["siembra"] = {"pasadas": seen, "distintas": odd}
            self.say("siembra: %s; capturas de carga %s; pasadas distintas a la habitual: %s" % (
                [s["siembra"] for s in seen], [s["capturas"] for s in seen], odd))
        finally:
            server.terminate()
            tv.adb("reverse", "--remove", "tcp:%d" % port)

    def letras(self, times=10):
        tv, seen = self.tv, []
        for i in range(times):
            if not self.launch() or not self.rail("Ajustes"):
                seen.append(None)
                continue
            tv.key(OK)
            time.sleep(3)
            path = "/data/local/tmp/rensi-letras-%d.png" % i
            sums = []
            for _ in range(3):  # hasta que dos capturas seguidas sean iguales
                got = tv.sh("screencap -p %s && md5sum %s" % (path, path)).split()
                sums.append(got[0] if got else "")
                if len(sums) > 1 and sums[-1] == sums[-2]:
                    break
                time.sleep(1.5)
            seen.append(sums[-1])
        count = collections.Counter(s for s in seen if s)
        usual = count.most_common(1)[0][0] if count else None
        odd = [i for i, s in enumerate(seen) if s and s != usual]
        for i in ([seen.index(usual)] if usual and odd else []) + odd:
            with open("%s/letras-%d.png" % (tv.out, i), "wb") as f:
                f.write(tv.adb("exec-out", "cat /data/local/tmp/rensi-letras-%d.png" % i, binary=True))
        tv.sh("rm -f /data/local/tmp/rensi-letras-*.png")
        self.data["letras"] = {"arranques": len(seen), "sin_captura": seen.count(None), "distintas": odd}
        self.say("letras: %d arranques, %d sin captura, pantallas distintas a la habitual: %s"
                 % (len(seen), seen.count(None), odd or "ninguna"))


def compare(tv, say, apks, passes=3):
    """A B B A A B: ninguno sale siempre con la ventaja de ir después."""
    runs = {name: [] for name in apks}
    one, two = apks
    order = [x for i in range(passes) for x in ((one, two) if i % 2 == 0 else (two, one))]
    for n, engine in enumerate(order):
        got = tv.adb("install", "-r", "-d", apks[engine])
        if "Success" not in got:
            sys.exit("No se instaló %s: %s" % (engine, got.strip()[-200:]))
        run = Run(tv, say)
        say("— pasada %d · %s" % (n + 1, engine))
        run.fluidez()
        say("  motor según el registro: " + run.engine)
        runs[engine].append(run.data.get("cuadros", {}))
    say("— mediana de las pasadas: % tardíos · build p50/p90/p99 · raster p50/p90/p99 (ms)")
    names = list(dict.fromkeys(k for e in runs.values() for r in e for k in r))
    for name in names:
        for engine, all_ in runs.items():
            f = [x for r in all_ for x in r.get(name, []) if x]
            if f:
                mid = lambda get: round(statistics.median(map(get, f)), 1)
                say("%-32s %-9s %3d%%  %s · %s   (%d pasadas: %s)" % (
                    name, engine, mid(lambda x: 100 * x["tardios"] / x["n"]),
                    "/".join(str(mid(lambda x, i=i: x["build"][i])) for i in range(3)),
                    "/".join(str(mid(lambda x, i=i: x["raster"][i])) for i in range(3)), len(f),
                    " ".join("%d%%" % round(100 * x["tardios"] / x["n"]) for x in f)))
    return runs


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    serial, label = sys.argv[1], sys.argv[2]
    steps = (sys.argv[3] if len(sys.argv) > 3 else "frio,inicio,catalogo,fichas,busqueda,letras").split(",")
    out = "perf-" + label
    os.makedirs(out, exist_ok=True)
    lines = []

    def say(text):
        lines.append(text)
        print(text, flush=True)

    tv = Tv(serial, out)
    run = Run(tv, say)
    tv.adb("logcat", "-G", "8M")
    tv.sh("input keyevent KEYCODE_WAKEUP")
    if not run.launch():
        sys.exit("La app QA no llegó a Inicio: ¿instalada y con la lista sembrada?")
    ready = tv.beacons("READY")
    say("%s · compilación %s" % (label, ready[-1].get("build") if ready else "?"))
    if label == "comparar":
        run.data = compare(tv, say, dict(a.split("=", 1) for a in sys.argv[3:5]),
                           int(sys.argv[5]) if len(sys.argv) > 5 else 3)
        steps = []
    elif label == "siembra":
        run.siembra(sys.argv[3], int(sys.argv[4]) if len(sys.argv) > 4 else 4)
        steps = []
    for step in steps:
        try:
            getattr(run, step)()
        except Exception as e:  # un paso roto no pierde los demás
            say("%s: FALLÓ EL GUION (%s: %s)" % (step, type(e).__name__, e))
    tv.sh("am force-stop " + P)
    tv.sh("input keyevent KEYCODE_HOME")
    with open(out + "/resumen.txt", "w") as f:
        f.write("\n".join(lines) + "\n")
    with open(out + "/datos.json", "w") as f:
        json.dump(run.data, f, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
