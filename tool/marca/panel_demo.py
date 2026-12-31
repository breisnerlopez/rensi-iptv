#!/usr/bin/env python3
"""Panel Xtream con el catálogo de demostración, para hacer capturas publicables.

Es scripts/fake_panel.py con los títulos inventados de
test/fixtures/demo_catalog.dart y sin imágenes: la app pinta sus carátulas
tipográficas. Nada de lo que sale aquí existe.

    python3 tool/marca/panel_demo.py [--port 8798] [--clips DIR]
"""
import argparse
import re
import sys
from http.server import ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import fake_panel as fp  # noqa: E402

SRC = (ROOT / "test/fixtures/demo_catalog.dart").read_text(encoding="utf-8")


def titles(name):
    block = SRC.split(f"{name} = [")[1].split("];")[0]
    return re.findall(r"DemoTitle\('([^']+)', (\d+), (\d+), ([\d.]+), '([^']+)'\)", block)


MOVIES, SERIES = titles("demoMovies"), titles("demoSeries")
CHANNELS = re.findall(r"DemoChannel\((\d+), '([^']+)', '([^']+)'\)", SRC)
fp.MOVIE_CATS = sorted({m[4] for m in MOVIES})
fp.SERIES_CATS = sorted({s[4] for s in SERIES})
fp.LIVE_CATS = sorted({c[2] for c in CHANNELS})
fp.PLOT = ("Una historia inventada para enseñar la app: un regreso, un secreto de familia "
           "y una última oportunidad de arreglar las cosas.")
SHOWS = ["Informativo de la mañana", "Resumen de la jornada", "Tarde de estrenos", "Sesión doble",
         "Historias del barrio", "La hora del cuento", "Concierto en directo", "Mares del sur"]
fp.SCHEDULE = {str(fp.LIVE0 + i): (SHOWS[i % len(SHOWS)], "Programa inventado.")
               for i in range(len(CHANNELS))}


class Demo(fp.H):
    movies, series, live = len(MOVIES), len(SERIES), len(CHANNELS)

    def movie_list(self):
        rows = super().movie_list()
        for row, (name, year, _, rating, genre) in zip(rows, MOVIES):
            row.update(name=f"{name} ({year})", stream_icon="", rating=rating,
                       rating_5based=float(rating) / 2,
                       category_id=str(100 + fp.MOVIE_CATS.index(genre)))
        return rows

    def movie_info(self, i):
        info = super().movie_info(i)
        name, year, minutes, rating, genre = MOVIES[i]
        info["info"].update(name=name, movie_image="", genre=genre, rating=rating,
                            releasedate=f"{year}-01-15", duration_secs=int(minutes) * 60,
                            duration=f"{int(minutes) // 60:02}:{int(minutes) % 60:02}:00")
        return info

    def series_row(self, i):
        row = super().series_row(i)
        name, year, _, rating, genre = SERIES[i]
        row.update(name=name, cover="", genre=genre, rating=rating, releaseDate=f"{year}-01-15",
                   rating_5based=float(rating) / 2,
                   category_id=str(200 + fp.SERIES_CATS.index(genre)))
        return row

    def series_info(self, i):
        info = super().series_info(i)
        for season in info["seasons"]:
            season.update(cover="", cover_big="")
        for season in info["episodes"].values():
            for e in season:
                e["info"]["movie_image"] = ""
        return info

    def live_list(self):
        rows = super().live_list()
        for row, (_, name, group) in zip(rows, CHANNELS):
            row.update(name=name, stream_icon="",
                       category_id=str(300 + fp.LIVE_CATS.index(group)))
        return rows


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8798)
    ap.add_argument("--clips")
    args = ap.parse_args()
    if args.clips:
        Demo.clips = sorted(str(p) for p in Path(args.clips).iterdir() if p.is_file())
    print(f"panel de demostración en 127.0.0.1:{args.port}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", args.port), Demo).serve_forever()
