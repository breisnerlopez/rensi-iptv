"""fake_panel.py como un proveedor de verdad: pocas conexiones y despacio.

    python3 scripts/fake_panel/limited_panel.py --clips DIR --max-connections 1 --rate 400000

Cada vídeo servido deja una línea: `EMPIEZA <ruta> desde=<byte> a la vez=<n>` y
`ACABA <ruta> bytes=<n>`. Pasarse del límite contesta 403 y escribe `EXCESO`.

El límite cuenta títulos distintos a la vez: el reproductor abre una segunda
conexión al mismo MP4 para leer su índice. Con `--strict` cuenta conexiones, y
entonces el reproductor tropieza consigo mismo aunque no haya descargas.
"""
import argparse
import os
import sys
import threading
import time
from http.server import ThreadingHTTPServer

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from fake_panel import H  # noqa: E402


def say(text):
    print("%s %s" % (time.strftime("%H:%M:%S") + ("%.3f" % (time.time() % 1))[1:], text), flush=True)


class Limited(H):
    limit = 1
    rate = 0
    now = 0
    strict = False
    open = []
    lock = threading.Lock()

    def account(self, user, password):
        data = super().account(user, password)
        data["user_info"]["max_connections"] = str(self.limit)
        data["user_info"]["active_cons"] = str(Limited.now)
        return data

    def send_file(self, path):
        with Limited.lock:
            busy = Limited.open if self.strict else set(Limited.open) - {self.path}
            full = len(busy) >= self.limit
            if not full:
                Limited.now += 1
                Limited.open.append(self.path)
            count = Limited.now
        if full:
            say("EXCESO %s" % self.path)
            return self.send_json(403, {"error": "too many connections"})
        start = self.headers.get("Range", "bytes=0-")[6:].partition("-")[0]
        say("EMPIEZA %s desde=%s a la vez=%d" % (self.path, start, count))
        wire, sent = self.wfile, [0]
        rate = self.rate

        class Slow:
            def write(_, data):
                step = max(rate // 10, 1) if rate else len(data)
                for i in range(0, len(data), step):
                    wire.write(data[i:i + step])
                    sent[0] += len(data[i:i + step])
                    if rate:
                        time.sleep(0.1)

            def __getattr__(_, name):
                return getattr(wire, name)

        self.wfile = Slow()
        try:
            super().send_file(path)
        finally:
            self.wfile = wire
            with Limited.lock:
                Limited.now -= 1
                Limited.open.remove(self.path)
            say("ACABA %s bytes=%d" % (self.path, sent[0]))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8811)
    ap.add_argument("--clips", required=True)
    ap.add_argument("--movies", type=int, default=60)
    ap.add_argument("--series", type=int, default=10)
    ap.add_argument("--live", type=int, default=5)
    ap.add_argument("--max-connections", type=int, default=1)
    ap.add_argument("--rate", type=int, default=0, help="bytes por segundo; 0 = sin freno")
    ap.add_argument("--strict", action="store_true", help="cuenta conexiones, no títulos")
    a = ap.parse_args()
    Limited.movies, Limited.series, Limited.live = a.movies, a.series, a.live
    Limited.limit, Limited.rate, Limited.strict = a.max_connections, a.rate, a.strict
    Limited.clips = sorted(os.path.join(a.clips, n) for n in os.listdir(a.clips)
                           if os.path.isfile(os.path.join(a.clips, n)))
    print("panel con límite en %s:%d" % (a.host, a.port), flush=True)
    ThreadingHTTPServer((a.host, a.port), Limited).serve_forever()
