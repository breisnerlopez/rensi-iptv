#!/usr/bin/env python3
"""Saca de las fuentes de assets/fonts los trazos de la marca y los
escribe como SVG en tool/marca/fuentes/. Solo hace falta repetirlo si cambia la
fuente o el dibujo; los recursos se generan después a partir de esos SVG.

    python3 -m venv /tmp/v && /tmp/v/bin/pip install fonttools==4.60.1
    /tmp/v/bin/python tool/marca/extraer_trazos.py
"""
from pathlib import Path

from fontTools.pens.basePen import BasePen
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

ROOT = Path(__file__).resolve().parents[2]
FONT = ROOT / "assets/fonts/BricolageGrotesque.ttf"
OUT = Path(__file__).resolve().parent / "fuentes"


def n(v):
    return f"{v:.1f}".rstrip("0").rstrip(".")


class SvgPen(BasePen):
    """Solo M, L, Q, C y Z absolutos: es lo que entiende el generador."""

    def __init__(self, glyphs):
        super().__init__(glyphs)
        self.d = []

    def _add(self, op, *pts):
        self.d.append(op + " ".join(f"{n(x)},{n(y)}" for x, y in pts))

    def _moveTo(self, p): self._add("M", p)
    def _lineTo(self, p): self._add("L", p)
    def _curveToOne(self, a, b, c): self._add("C", a, b, c)
    def _qCurveToOne(self, a, b): self._add("Q", a, b)
    def _closePath(self): self.d.append("Z")


def instance(wght, path=FONT):
    font = TTFont(path)
    axes = {a.axisTag: a for a in font["fvar"].axes}
    want = {"wght": wght, "opsz": 96, "wdth": 100}
    return instantiateVariableFont(
        font,
        {t: min(max(v, axes[t].minValue), axes[t].maxValue)
         for t, v in want.items() if t in axes},
    )


def text(font, word, tracking=0):
    """Trazos de `word` con su avance y su `kern` óptico a mano (tracking)."""
    glyphs, cmap = font.getGlyphSet(), font.getBestCmap()
    x, parts, box = 0, [], None
    for ch in word:
        name = cmap[ord(ch)]
        t = (1, 0, 0, -1, x, 0)
        pen, bounds = SvgPen(glyphs), BoundsPen(glyphs)
        glyphs[name].draw(TransformPen(pen, t))
        glyphs[name].draw(TransformPen(bounds, t))
        parts += pen.d
        b = bounds.bounds
        box = b if box is None else (min(box[0], b[0]), min(box[1], b[1]),
                                     max(box[2], b[2]), max(box[3], b[3]))
        x += glyphs[name].width + tracking
    return parts, box


def bar(x, top, w, r):
    """El trazo corto: apoyado en la línea base, con las esquinas `r`."""
    if r <= 0:
        return [f"M{n(x)},{n(top)}", f"L{n(x+w)},{n(top)}", f"L{n(x+w)},0",
                f"L{n(x)},0", "Z"]
    k = r * 0.4477
    return [
        f"M{n(x+r)},{n(top)}", f"L{n(x+w-r)},{n(top)}",
        f"C{n(x+w-k)},{n(top)} {n(x+w)},{n(top+k)} {n(x+w)},{n(top+r)}",
        f"L{n(x+w)},{n(-r)}",
        f"C{n(x+w)},{n(-k)} {n(x+w-k)},0 {n(x+w-r)},0",
        f"L{n(x+r)},0", f"C{n(x+k)},0 {n(x)},{n(-k)} {n(x)},{n(-r)}",
        f"L{n(x)},{n(top+r)}",
        f"C{n(x)},{n(top+k)} {n(x+k)},{n(top)} {n(x+r)},{n(top)}", "Z",
    ]


def write(name, parts, box, note):
    x0, y0, x1, y1 = box
    (OUT / f"{name}.svg").write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{n(x0)} {n(y0)} '
        f'{n(x1-x0)} {n(y1-y0)}">\n  <!-- {note} -->\n'
        f'  <path d="{"".join(parts)}"/>\n</svg>\n', encoding="utf-8")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    heavy, bold = instance(800), instance(700)
    hanken = instance(800, FONT.with_name("HankenGrotesk.ttf"))
    r, box = text(heavy, "R")
    x0, top, x1, _ = box
    cap = -top
    for name, width, height, radius, note in (
        ("monograma", 0.135, 0.46, 0.5, "R + trazo corto de puntas redondas"),
        ("monograma-recto", 0.135, 0.46, 0, "Alternativa: trazo de puntas rectas"),
    ):
        w = cap * width
        x = x1 + cap * 0.085
        write(name, r + bar(x, -cap * height, w, w * radius),
              (x0, top, x + w, 0), f"{note}. Bricolage Grotesque 800 (SIL OFL 1.1)")
    for name, word, font, tracking in (("logotipo", "Rensi", bold, -10),
                                       ("qa", "QA", hanken, 10)):
        parts, b = text(font, word, tracking)
        write(name, parts, b, f"{word}. {font['name'].getDebugName(1)} (SIL OFL 1.1)")


if __name__ == "__main__":
    main()
