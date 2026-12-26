"""Shared by the pictures of the README: dithered shapes and text, both as SVG paths, so nothing is loaded from outside."""
import pathlib
import numpy as np
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

HERE = pathlib.Path(__file__).parent
OUT = HERE.parent / "docs/assets"
BLACK, WHITE, SOFT, DIM, FAINT = "#0a0a0a", "#f2f2f2", "#b9b6b0", "#777", "#2a2a2a"
RED, DEEP, HOT, PINK = "#dc1f3a", "#6d0f1d", "#ff4258", "#ff93ae"

# A Bayer matrix: which dots of an 8 by 8 cell light up first.
_b = np.array([[0]])
for _ in range(3):
    _b = np.block([[4 * _b, 4 * _b + 2], [4 * _b + 3, 4 * _b + 1]])
BAYER = (_b + 0.5) / 64


def grid(w, h):
    y, x = np.mgrid[0:h, 0:w].astype(float)
    return x + 0.5, y + 0.5


def dither(light, mask=None):
    h, w = light.shape
    on = light > np.tile(BAYER, (h // 8 + 1, w // 8 + 1))[:h, :w]
    return on if mask is None else on & mask


def dots(on, size=2, x=0, y=0):
    """The lit dots as one path of horizontal runs."""
    out, px, py = [], None, None
    for row in range(on.shape[0]):
        line = np.concatenate([[0], on[row].astype(int), [0]])
        edge = np.flatnonzero(np.diff(line))
        for a, b in zip(edge[::2], edge[1::2]):
            ax, ay = x + int(a) * size, y + row * size
            out.append(f"M{ax:g} {ay:g}" if px is None else f"m{ax - px:g} {ay - py:g}")
            out.append(f"h{int(b - a) * size:g}v{size:g}h{-int(b - a) * size:g}z")
            px, py = ax, ay
    return "".join(out)


def path(on, color, size=2, x=0, y=0, more=""):
    return f'<path fill="{color}" shape-rendering="crispEdges"{more} d="{dots(on, size, x, y)}"/>'


_fonts = {}


def font(name):
    if name not in _fonts:
        f = TTFont(HERE / "fonts" / f"{name}.woff2")
        _fonts[name] = (f, f.getGlyphSet(), f.getBestCmap(), f["head"].unitsPerEm)
    return _fonts[name]


def width(text, size, name="openmono", track=0):
    f, glyphs, cmap, em = font(name)
    return sum(glyphs[cmap[ord(c)]].width * size / em + track for c in text) - track


def text(s, x, y, size, color=WHITE, name="openmono", track=0, anchor="start", more=""):
    f, glyphs, cmap, em = font(name)
    if anchor == "end": x -= width(s, size, name, track)
    if anchor == "middle": x -= width(s, size, name, track) / 2
    k, out = size / em, []
    for c in s:
        glyph = glyphs[cmap[ord(c)]]
        pen = SVGPathPen(glyphs, ntos=lambda v: f"{v:.1f}".rstrip("0").rstrip("."))
        glyph.draw(TransformPen(pen, (k, 0, 0, -k, x, y)))
        out.append(pen.getCommands())
        x += glyph.width * k + track
    return f'<path fill="{color}"{more} d="{"".join(out)}"/>'


def stamp(s, x, y, size, name="openmono-bold", color=RED, ink=BLACK, track=0):
    """Dark letters on a red block with torn edges, as if printed."""
    w = width(s, size, name, track)
    return f'<rect x="{x - size * .28:.1f}" y="{y - size * .92:.1f}" width="{w + size * .56:.1f}" height="{size * 1.22:.1f}" rx="2" fill="{color}" filter="url(#ink)"/>' + text(s, x, y, size, ink, name, track)


INK = """<filter id="ink" x="-6%" y="-20%" width="112%" height="140%"><feTurbulence type="fractalNoise" baseFrequency=".05 .12" numOctaves="2" seed="4" result="n"/><feDisplacementMap in="SourceGraphic" in2="n" scale="5" xChannelSelector="R" yChannelSelector="G"/></filter>"""


def svg(name, w, h, body, title, style="", defs=""):
    calm = "@media(prefers-reduced-motion:reduce){*{animation:none!important}}"
    out = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img"><title>{title}</title><style>{style}{calm}</style><defs>{INK}{defs}<clipPath id="page"><rect width="{w}" height="{h}" rx="14"/></clipPath></defs><g clip-path="url(#page)"><rect width="{w}" height="{h}" fill="{BLACK}"/>{body}</g></svg>'
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / name).write_text(out)
    print(name, len(out) // 1024, "KB")


def moon(w, h, cx, cy, r, seed=3, sun=(-0.55, -0.62, 0.56), craters=46):
    """Light on a ball with craters. Returns the light and where the ball is."""
    x, y = grid(w, h)
    dx, dy = (x - cx) / r, (y - cy) / r
    inside = dx * dx + dy * dy < 1
    dz = np.sqrt(np.clip(1 - dx * dx - dy * dy, 0, 1))
    n = np.stack([dx, dy, dz])
    rng = np.random.default_rng(seed)
    bump = np.zeros((3, h, w))
    shade = np.zeros((h, w))
    for i in range(craters):
        while True:
            c = rng.normal(size=3); c /= np.linalg.norm(c)
            if c[2] > 0.15: break
        size = rng.uniform(0.03, 0.09) if i > 9 else rng.uniform(0.1, 0.2)
        off = n - c[:, None, None]
        d = np.sqrt((off ** 2).sum(0)) / size
        wall = np.where(d < 1, d ** 3, np.exp(-(d - 1) * 5)) * np.where(d < 1, 1, -0.7)
        bump += wall * off / (d * size + 1e-6) * 0.9
        shade += np.where(d < 0.85, -0.05, 0)
    m = n - bump
    m /= np.sqrt((m ** 2).sum(0)) + 1e-6
    s = np.array(sun) / np.linalg.norm(sun)
    light = np.clip((m * s[:, None, None]).sum(0), 0, 1)
    seas = sum(np.sin(x * a + y * b + p) for a, b, p in rng.uniform(-0.05, 0.05, (6, 3)) * [1, 1, 120]) / 6
    return np.clip(light * (0.92 + 0.2 * seas) + shade, 0, 1), inside


def stars(w, h, n, seed, free=None):
    rng = np.random.default_rng(seed)
    on = np.zeros((h, w), bool)
    for _ in range(n):
        x, y = rng.integers(1, w - 1), rng.integers(1, h - 1)
        if free is None or free[y, x]: on[y, x] = True
    return on
