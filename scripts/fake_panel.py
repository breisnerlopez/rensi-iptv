"""Fake Xtream panel: account, invented catalogue, posters, clips and short EPG.

Exists so the app can be proved end to end on a real device without a real
subscription: the widgets, the services, the HTTP client and the parsers all
run for real, and the only thing faked is the panel on the other end.

The catalogue is generated and deterministic (same sizes, same titles and ids):
movies 1001…, series 5001…, live channels 9001…. Any username/password works.

Run:
    python3 scripts/fake_panel.py            # listens on 127.0.0.1:8799
    python3 scripts/fake_panel.py --host 0.0.0.0 --port 9000   # real device on the LAN
    python3 scripts/fake_panel.py --clips DIR --movies 40000 --series 5000 --live 2900

`--clips DIR` serves the files in DIR as the streams (with Range support), in
name order: movie 1001 plays the first, 1002 the second, and so on, wrapping
around. They are also at /clips/<name>. Without it streams answer 404.
The same catalogue is available as M3U at /list.m3u.

Slow provider, for measuring how long a title takes to start:
    --latency 1.5    every clip request waits this long before answering
    --redirect       clip URLs answer 302 to a one-use address, as many panels do
                     (each half pays the latency)
    --rate 1500      KiB/s per connection
    --max-conns 1    refuse (403) a clip request while another one is open
Every clip request is then printed: time, kind, Range, and bytes sent.

Then point the capture at it:
    flutter drive ... --dart-define=EPG_PANEL_URL=http://10.0.2.2:8799
"""
import argparse
import base64
import json
import mimetypes
import os
import re
import struct
import threading
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs


# Titles are base64 in the real API; sending plain text would exercise the
# fallback path instead of the one panels actually use.
def b64(s):
    return base64.b64encode(s.encode()).decode()


# Keyed on the ids the capture fixture generates (`<categoryId>-<index>`).
# Deliberately varied in length: a guide line that only ever gets short titles
# never exercises the ellipsis, which is where a row layout usually breaks.
SCHEDULE = {
    "l1-0": ("Premier League: Arsenal vs Liverpool", "Jornada 28 desde el Emirates."),
    "l1-1": ("SportsCenter", "Resumen y analisis del dia."),
    "l1-2": ("NBA: Lakers vs Celtics en el Crypto.com Arena, partido completo",
             "Cobertura integral."),
    "l1-3": ("Boxeo", "Velada estelar."),
    "l1-4": ("Roland Garros: cuartos de final", "Desde la Philippe-Chatrier."),
    "l2-0": ("Noticias de la Noche", "La actualidad internacional."),
    "l2-1": ("Panorama Mundial", "Reportajes en profundidad."),
    "l2-2": ("Debate", "Analisis con invitados."),
}


MOVIE_CATS = ["Acción", "Comedia", "Drama", "Ciencia ficción", "Terror", "Animación"]
SERIES_CATS = ["Series de drama", "Series de comedia", "Documentales"]
LIVE_CATS = ["Noticias", "Deportes", "Cine", "Infantil"]
ADJECTIVES = ["Último", "Oscuro", "Largo", "Extraño", "Eterno", "Frágil", "Secreto", "Rojo"]
NOUNS = ["Invierno", "Faro", "Camino", "Reino", "Silencio", "Horizonte", "Espejo", "Verano", "Río"]
PLOT = ("Una historia inventada para las pruebas, con un texto lo bastante largo como "
        "para ocupar varias líneas y comprobar cómo se recorta la sinopsis en cada pantalla.")
SEASONS, EPISODES = 2, 6
MOVIE0, SERIES0, LIVE0 = 1001, 5001, 9001


def title(n):
    base = "El %s %s" % (ADJECTIVES[n % len(ADJECTIVES)].lower(), NOUNS[n % len(NOUNS)].lower())
    lap = n // (len(ADJECTIVES) * len(NOUNS))
    return "%s %d" % (base, lap + 1) if lap else base


def poster(seed, w=160, h=240):
    """Flat two-tone PNG, different per id, without any imaging library."""
    hue = zlib.crc32(str(seed).encode())
    a = bytes((60 + (hue & 127), 40 + (hue >> 8 & 127), 40 + (hue >> 16 & 127)))
    b = bytes(c // 2 for c in a)
    split = h * 2 // 3
    raw = (b"\0" + a * w) * split + (b"\0" + b * w) * (h - split)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


class H(BaseHTTPRequestHandler):
    # Filled in from the command line.
    movies = series = live = archive = 0
    connections, log = 2, False
    clips = []  # absolute paths, sorted by name

    # ------------------------------------------------------------ catalogue
    def base(self):
        return "http://%s" % self.headers.get("Host", "127.0.0.1")

    def ext(self, n):
        if not self.clips:
            return "mp4"
        return os.path.splitext(self.clips[n % len(self.clips)])[1].lstrip(".") or "mp4"

    def account(self, user, password):
        host, _, port = self.headers.get("Host", "127.0.0.1").partition(":")
        now = int(time.time())
        return {
            "user_info": {
                "username": user, "password": password, "message": "", "auth": 1,
                "status": "Active", "exp_date": str(now + 365 * 86400), "is_trial": "0",
                "active_cons": "0", "created_at": str(now - 86400), "max_connections": str(self.connections),
                "allowed_output_formats": ["m3u8", "ts"],
            },
            "server_info": {
                "url": host, "port": port or "80", "https_port": "443", "server_protocol": "http",
                "rtmp_port": "1935", "timezone": "UTC", "timestamp_now": now,
                "time_now": time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime(now)),
            },
        }

    def categories(self, names, first):
        return [{"category_id": str(first + i), "category_name": n, "parent_id": 0}
                for i, n in enumerate(names)]

    def movie_list(self):
        now = int(time.time())
        return [{
            "num": i + 1, "name": "%s (%d)" % (title(i), 1980 + i % 45), "stream_type": "movie",
            "stream_id": MOVIE0 + i, "stream_icon": "%s/img/m%d.png" % (self.base(), i),
            "rating": str(5 + i % 5), "rating_5based": 2.5 + (i % 5) / 2,
            "added": str(now - i * 3600), "category_id": str(100 + i % len(MOVIE_CATS)),
            "container_extension": self.ext(i), "tmdb": 100000 + i,
        } for i in range(self.movies)]

    def series_row(self, i):
        now = int(time.time())
        return {
            "num": i + 1, "name": "Serie: %s" % title(i), "series_id": SERIES0 + i,
            "cover": "%s/img/s%d.png" % (self.base(), i), "plot": PLOT, "cast": "", "director": "",
            "genre": SERIES_CATS[i % len(SERIES_CATS)], "releaseDate": "%d-01-15" % (1990 + i % 35),
            "last_modified": str(now - i * 7200), "rating": str(5 + i % 5),
            "rating_5based": 2.5 + (i % 5) / 2, "backdrop_path": [], "youtube_trailer": "",
            "episode_run_time": "45", "category_id": str(200 + i % len(SERIES_CATS)), "tmdb": 200000 + i,
        }

    def live_list(self):
        return [{
            "num": i + 1, "name": "Canal %d" % (i + 1), "stream_type": "live",
            "stream_id": LIVE0 + i, "stream_icon": "%s/img/l%d.png" % (self.base(), i),
            "epg_channel_id": "canal%d" % (i + 1), "added": "0",
            "category_id": str(300 + i % len(LIVE_CATS)), "tv_archive": int(self.archive > 0 and i % 3 == 0),
            "tv_archive_duration": self.archive if i % 3 == 0 else 0,
        } for i in range(self.live)]

    def series_info(self, i):
        episodes = {}
        for s in range(1, SEASONS + 1):
            episodes[str(s)] = [{
                "id": str((SERIES0 + i) * 1000 + s * 100 + e), "episode_num": e,
                "title": "Episodio %d" % e, "container_extension": self.ext(i + e - 1),
                "custom_sid": "", "added": "0", "season": s, "direct_source": "",
                "info": {"plot": PLOT, "duration_secs": 2700, "duration": "00:45:00",
                         "movie_image": "%s/img/e%d-%d-%d.png" % (self.base(), i, s, e)},
            } for e in range(1, EPISODES + 1)]
        return {
            "seasons": [{"id": i * 10 + s, "name": "Temporada %d" % s, "season_number": s,
                         "episode_count": EPISODES, "overview": "", "air_date": "2000-01-01",
                         "cover": "%s/img/s%d.png" % (self.base(), i),
                         "cover_big": "%s/img/s%d.png" % (self.base(), i)}
                        for s in range(1, SEASONS + 1)],
            "info": self.series_row(i),
            "episodes": episodes,
        }

    def movie_info(self, i):
        row = self.movie_list()[i]
        return {
            "info": {"name": row["name"], "movie_image": row["stream_icon"], "plot": PLOT,
                     "genre": MOVIE_CATS[i % len(MOVIE_CATS)], "releasedate": "2000-01-01",
                     "duration_secs": 5400, "duration": "01:30:00", "rating": row["rating"]},
            "movie_data": row,
        }

    def m3u(self, user, password):
        out = ["#EXTM3U"]
        for r in self.live_list():
            out.append('#EXTINF:-1 tvg-id="%s" tvg-logo="%s" group-title="%s",%s' % (
                r["epg_channel_id"], r["stream_icon"], LIVE_CATS[int(r["category_id"]) - 300], r["name"]))
            out.append("%s/live/%s/%s/%d.ts" % (self.base(), user, password, r["stream_id"]))
        for r in self.movie_list():
            out.append('#EXTINF:-1 tvg-logo="%s" group-title="%s",%s' % (
                r["stream_icon"], MOVIE_CATS[int(r["category_id"]) - 100], r["name"]))
            out.append("%s/movie/%s/%s/%d.%s" % (
                self.base(), user, password, r["stream_id"], r["container_extension"]))
        return "\n".join(out) + "\n"

    # -------------------------------------------------------------- routing
    def do_GET(self):
        url = urlparse(self.path)
        q = parse_qs(url.query)
        if url.path.startswith("/img/"):
            return self.send_bytes(200, "image/png", poster(url.path))
        if url.path == "/list.m3u":
            return self.send_bytes(200, "audio/x-mpegurl", self.m3u("qa", "qa").encode())
        if not url.path.endswith("player_api.php"):
            clip = self.clip_for(url.path)
            if clip:
                return self.serve_clip(clip, url.path)
        action = q.get("action", [""])[0]
        if url.path.endswith("player_api.php") and action != "get_short_epg":
            user, password = q.get("username", [""])[0], q.get("password", [""])[0]
            if not user or not password:
                return self.fail(401, "no credentials in query")
            return self.catalogue(action, q, user, password)

        # Validate the request instead of answering anything. Replying to every
        # path and every query made the capture prove only that the parser and
        # the row could paint; whether the client builds the right call went
        # untested, and that is the half of the round trip carrying the
        # credentials.
        if not url.path.endswith("player_api.php"):
            return self.fail(404, "not player_api.php: %s" % url.path)
        if q.get("action", [""])[0] != "get_short_epg":
            return self.fail(400, "missing or wrong action=%r" % q.get("action"))
        # Presence, not correctness: this panel has no user database and is not
        # trying to be an auth check. What it verifies is that the client PUT
        # the credentials in the request at all — the parameters the real API
        # requires and the ones the scrubber has to keep out of the logs.
        if not q.get("username", [""])[0] or not q.get("password", [""])[0]:
            return self.fail(401, "no credentials in query")
        sid = q.get("stream_id", [""])[0]
        if not sid:
            return self.fail(400, "no stream_id")

        if self.epg_lock:
            # A panel that serves one request per account at a time: while the
            # guide is being answered, the channel waits behind it.
            with H.account_lock:
                self.note("EPG %s" % sid)
                time.sleep(self.epg_lock)
        title, desc = SCHEDULE.get(sid, ("Programacion Continua", "Emision en directo."))
        now = int(time.time())
        # Start 22 min ago, run 75 min: mid-programme, so the progress bar has
        # to render a partial fill rather than 0% or 100%.
        start, stop = now - 22 * 60, now + 53 * 60
        self.send_json(200, {"epg_listings": [
            {
                "id": "%s-1" % sid,
                "title": b64(title),
                "description": b64(desc),
                "start_timestamp": str(start),
                "stop_timestamp": str(stop),
            },
            {
                "id": "%s-2" % sid,
                "title": b64("A continuación"),
                "description": b64(""),
                "start_timestamp": str(stop),
                "stop_timestamp": str(stop + 3600),
            },
        ]})

    def catalogue(self, action, q, user, password):
        def number(name, first, count):
            raw = q.get(name, [""])[0]
            i = int(raw) - first if raw.isdigit() else -1
            return i if 0 <= i < count else None

        def by_category(rows):
            cat = q.get("category_id", [None])[0]
            return [r for r in rows if cat is None or r["category_id"] == cat]

        if action == "":
            return self.send_json(200, self.account(user, password))
        if action == "get_vod_categories":
            return self.send_json(200, self.categories(MOVIE_CATS, 100))
        if action == "get_series_categories":
            return self.send_json(200, self.categories(SERIES_CATS, 200))
        if action == "get_live_categories":
            return self.send_json(200, self.categories(LIVE_CATS, 300))
        if action == "get_vod_streams":
            return self.send_json(200, by_category(self.movie_list()))
        if action == "get_series":
            return self.send_json(200, by_category([self.series_row(i) for i in range(self.series)]))
        if action == "get_live_streams":
            return self.send_json(200, by_category(self.live_list()))
        if action == "get_series_info":
            i = number("series_id", SERIES0, self.series)
            return self.fail(404, "no such series") if i is None else self.send_json(200, self.series_info(i))
        if action == "get_vod_info":
            i = number("vod_id", MOVIE0, self.movies)
            return self.fail(404, "no such movie") if i is None else self.send_json(200, self.movie_info(i))
        return self.fail(400, "unknown action=%r" % action)

    def clip_for(self, path):
        """/clips/<name>, or /<kind>/<user>/<password>/<id>[.ext] (kind absent for live)."""
        parts = [p for p in path.split("/") if p]
        if len(parts) == 2 and parts[0] == "clips":
            # Matched against the listing, never joined to a path: no traversal.
            return next((c for c in self.clips if os.path.basename(c) == parts[1]), None)
        if not self.clips or len(parts) < 3:
            return None
        stem = parts[-1].split(".")[0]
        if not stem.isdigit():
            return None
        n = int(stem)
        if parts[0] == "movie":
            n -= MOVIE0
        elif parts[0] == "series":
            n = n // 1000 - SERIES0 + n % 100 - 1
        else:
            n -= LIVE0
        return self.clips[n % len(self.clips)]

    latency = 0.0
    rate = 0
    redirect = False
    max_conns = 0
    watching = False
    open_conns = 0
    lock = threading.Lock()
    epg_lock = 0.0
    account_lock = threading.Lock()

    def note(self, what):
        if self.watching:
            print("%.3f %s" % (time.time(), what), flush=True)

    def serve_clip(self, clip, path):
        ask = self.headers.get("Range", "-")
        with H.lock:
            H.open_conns += 1
            now = H.open_conns
        try:
            time.sleep(self.latency)
            if self.epg_lock and not path.startswith("/clips/"):
                with H.account_lock:
                    pass
            if self.max_conns and now > self.max_conns:
                self.note("REFUSED %s" % ask)
                return self.fail(403, "too many connections")
            if self.redirect and not path.startswith("/clips/"):
                self.note("302 %s" % ask)
                self.send_response(302)
                self.send_header("Location", "%s/clips/%s" % (self.base(), os.path.basename(clip)))
                self.send_header("Content-Length", "0")
                return self.end_headers()
            self.note("GET %s" % ask)
            self.sent = 0
            self.send_file(clip)
            self.note("END %s sent=%d" % (ask, self.sent))
        finally:
            with H.lock:
                H.open_conns -= 1

    def send_file(self, path):
        size = os.path.getsize(path)
        start, end, code = 0, size - 1, 200
        header = self.headers.get("Range", "")
        if header.startswith("bytes="):
            first, _, last = header[6:].split(",")[0].partition("-")
            try:
                if first:
                    start = int(first)
                    end = min(int(last), end) if last else end
                else:
                    start = max(size - int(last), 0)
            except ValueError:
                return self.fail(400, "bad Range")
            if start > end:
                self.send_response(416)
                self.send_header("Content-Range", "bytes */%d" % size)
                self.send_header("Content-Length", "0")
                return self.end_headers()
            code = 206
        self.send_response(code)
        self.send_header("Content-Type", mimetypes.guess_type(path)[0] or "application/octet-stream")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if code == 206:
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, end, size))
        self.end_headers()
        self.streams(1)
        try:
            self.send_range(path, start, end)
        finally:
            self.streams(-1)

    # Vídeos DISTINTOS abiertos a la vez. Un mp4 pide varios trozos solapados del
    # mismo archivo; un directo de verdad, no: esos cuentan como uno.
    active, lock = {}, threading.Lock()

    def streams(self, step):
        with H.lock:
            H.active[self.path] = H.active.get(self.path, 0) + step
            if self.log:
                print("STREAMS %d" % sum(n > 0 for n in H.active.values()), flush=True)

    def send_range(self, path, start, end):
        with open(path, "rb") as f:
            f.seek(start)
            left = end - start + 1
            step = (1 << 14) if self.rate else (1 << 18)
            try:
                while left > 0:
                    block = f.read(min(step, left))
                    if not block:
                        break
                    self.wfile.write(block)
                    left -= len(block)
                    self.sent = getattr(self, "sent", 0) + len(block)
                    if self.rate:
                        time.sleep(len(block) / 1024 / self.rate)
            except (BrokenPipeError, ConnectionResetError):
                pass  # The player closed or seeked: normal.

    def fail(self, code, why):
        # Loud on the console, ordinary HTTP error on the wire: a capture that
        # silently got a valid guide for a malformed request would be reporting
        # success for a broken client.
        print("REJECTED %s: %s" % (code, why), flush=True)
        self.send_json(code, {"error": why})

    def send_json(self, code, payload):
        self.send_bytes(code, "application/json", json.dumps(payload).encode())

    def send_bytes(self, code, kind, body):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass

    def log_request(self, code="-", size="-"):
        if self.log:
            path = re.sub(r"(username|password)=[^&]*", r"\1=*", self.path)
            print("REQ %.3f %s %s %s" % (time.time(), self.command, code, path), flush=True)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    # Loopback by default. The emulator reaches the host's loopback through its
    # own 10.0.2.2 alias, so binding every interface buys nothing for the normal
    # case and puts an unauthenticated HTTP server on whatever network the
    # development machine happens to be on. Pass --host 0.0.0.0 deliberately
    # when driving a real device over the LAN.
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8799)
    ap.add_argument("--movies", type=int, default=60)
    ap.add_argument("--series", type=int, default=20)
    ap.add_argument("--live", type=int, default=24)
    ap.add_argument("--archive", type=int, default=0, help="days of catch-up on one channel in three")
    ap.add_argument("--connections", type=int, default=2, help="max_connections of the account")
    ap.add_argument("--log", action="store_true", help="print every request (user and password masked)")
    ap.add_argument("--clips", help="directory whose files are served as the streams")
    ap.add_argument("--latency", type=float, default=0, help="seconds before each clip answer")
    ap.add_argument("--rate", type=int, default=0, help="KiB/s per clip connection")
    ap.add_argument("--redirect", action="store_true", help="clips answer 302 first")
    ap.add_argument("--max-conns", type=int, default=0, help="clip connections allowed at once")
    ap.add_argument("--epg-lock", type=float, default=0,
                    help="seconds get_short_epg takes, with the account's streams waiting behind it")
    args = ap.parse_args()
    H.latency, H.rate, H.redirect, H.max_conns = args.latency, args.rate, args.redirect, args.max_conns
    H.epg_lock = args.epg_lock
    H.watching = bool(args.latency or args.rate or args.redirect or args.max_conns or args.epg_lock)
    H.movies, H.series, H.live = args.movies, args.series, args.live
    H.archive, H.connections, H.log = args.archive, args.connections, args.log
    if args.clips:
        H.clips = sorted(os.path.join(args.clips, n) for n in os.listdir(args.clips)
                         if os.path.isfile(os.path.join(args.clips, n)))

    # Threading: the guide is fetched once per visible channel, and a
    # single-threaded server serialised ~20 requests behind the capture's fixed
    # wait — which is how one row got photographed without its programme.
    server = ThreadingHTTPServer((args.host, args.port), H)
    print("fake panel on %s:%d" % (args.host, args.port), flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
