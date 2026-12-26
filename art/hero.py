"""The first picture of the README: a drop takes off from the moon. Run by scripts/art.sh."""
from ink import *

W, H = 1280, 600
w, h = W // 2, H // 2
x, y = grid(w, h)

# The moon fills the lower right.
light, ball = moon(w, h, 470, 470, 262, seed=8, craters=90)
light = np.clip(light * 1.25 - 0.28, 0.02, 1) * np.clip(1.15 - (x - 330) / 420, 0.3, 1)
sky = ~ball & (((x - 470) ** 2 + (y - 470) ** 2) > 268 ** 2) & ~((x < 366) & (y > 44) & (y < 222))

# The drop, in dots of its own: a ball below, a tip above.
DW, DH = 96, 150
dx, dy = grid(DW, DH)
cx, cy, r = 48, 92, 33
up = np.clip((cy - dy) / (cy - 14), -1, 1)
half = np.where(dy > cy, np.sqrt(np.clip(r * r - (dy - cy) ** 2, 0, None)), r * np.clip(1 - np.clip(up, 0, 1) ** 1.55, 0, 1) ** 0.86)
drop = np.abs(dx - cx) < half
u = np.clip((dx - cx) / np.maximum(half, 1e-3), -1, 1)
v = np.where(dy > cy, (dy - cy) / r, -0.55 * np.clip(up, 0, 1))
z = np.sqrt(np.clip(1 - u * u * 0.96 - v * v * 0.9, 0, 1))
lit = np.clip(-0.55 * u - 0.42 * v + 0.72 * z, 0, 1)
shine = np.clip(1 - np.hypot((dx - 34) / 7, (dy - 74) / 15), 0, 1) ** 0.6
# A window, and two fins behind.
hole = np.hypot(dx - cx - 4, dy - 90)
ring = drop & (hole < 14) & (hole >= 10.5)
pane = drop & (hole < 10.5)
side = np.abs(dx - cx)
fin = (side > 22) & (side < 25 + (dy - 96) * 0.42) & (dy > 98) & (dy < 134 - np.clip(38 - side, 0, 20) * 0.75) & ~drop

place = dict(x=470 * 2 - DW, y=70)
body = [
    path(stars(w, h, 90, 1, sky), "#8a8a8a", 2, more=' class="far"'),
    path(stars(w, h, 36, 5, sky), WHITE, 2, more=' class="near"'),
    path(dither(light * 0.95, ball), "#dedbd6"),
]

# What it burns: red dots that fall and spread, four pictures in turn.
FW, FH = 150, 150
fx, fy = grid(FW, FH)
flame = []
for i in range(6):
    rng = np.random.default_rng(20 + i)
    on, hot = np.zeros((FH, FW), bool), np.zeros((FH, FW), bool)
    for _ in range(620):
        # Down to the ground, then along it.
        far = rng.random() ** 1.1 * 1.5
        if far < 1:
            px, py = 75 + rng.normal() * (4 + 7 * far), far * 56
        else:
            out = (far - 1) * 2
            px, py = 75 + rng.choice([-1, 1]) * (10 + out * 62 * rng.random()), 55 + rng.normal() * 2 - out * rng.random() * 9 + out * 5
        px, py = int(px), int(py)
        if 0 <= px < FW and 0 <= py < FH - 4:
            (hot if far < 0.45 and rng.random() < 0.6 else on)[py:py + (rng.integers(1, 4) if far < 1 else 1), px] = True
    core = (np.abs(fx - 75) < 10 * np.clip(1 - fy / (34 + 6 * (i % 3)), 0, 1) ** 0.7)
    at = dict(x=470 * 2 - FW, y=70 + 125 * 2)
    flame.append(f'<g class="f" style="animation-delay:{-i * .09:.2f}s">' + path(on & ~core, RED, **at) + path(hot & ~core, PINK, **at) + path(core, WHITE, **at) + "</g>")

ship = "".join([
    path(dither(np.where(dx < cx, 0.85, 0.35), fin), "#8f1628", **place),
    path(drop, "#4a0a14", **place),
    path(dither(lit * 1.12, drop & ~ring & ~pane), RED, **place),
    path(dither(np.clip(lit * 2.1 - 1.18, 0, 1), drop & ~ring & ~pane), HOT, **place),
    path(dither(shine, drop & ~ring & ~pane), "#fff3ec", **place),
    path(dither(np.clip(0.9 - (dx - 40) / 40, 0.3, 1), ring), WHITE, **place),
    path(pane, "#0a0a0a", **place),
    path(dither(np.clip(0.75 - np.hypot(dx - 47, dy - 85) / 11, 0, 1), pane), "#8fd0ff", **place),
])
body.append(f'<g class="ship"><g>{"".join(flame)}</g>{ship}</g>')

# Dust where it stood.
rng = np.random.default_rng(9)
dust = np.zeros((h, w), bool)
for _ in range(420):
    a = rng.normal() * 62
    px, py = int(470 + a), int(212 + (a / 62) ** 2 * 7 - abs(rng.normal()) * 7)
    if 0 <= px < w and 0 <= py < h: dust[py, px] = True
body.append(path(dust, "#dedbd6", more=' class="near"'))

L = 72
body.append(text("BLOUNCHER", L, 246, 150, RED, "anton", 1, more=' filter="url(#ink)"'))
body.append(text("a stupidly small launcher for macOS.", L, 318, 25, WHITE))
body.append(text("press a key and", L, 366, 25, SOFT))
words = ["launch", "paste", "speak", "translate", "stay awake"]
at = L + width("press a key and ", 25)
for i, word in enumerate(words):
    body.append(f'<g class="w" style="animation-delay:{i * 2 - 10}s">{stamp(word, at + 6, 366, 25)}</g>')
line = L
for part, color in [("written in ", DIM), ("Blood", HOT), (" · no garbage collector · no Electron", DIM)]:
    body.append(text(part, line, 420, 17, color)); line += width(part, 17)

style = """
.f{opacity:0;animation:f .54s steps(1) infinite}@keyframes f{0%{opacity:1}16.7%{opacity:0}}
.ship{animation:s 5s ease-in-out infinite}@keyframes s{50%{transform:translateY(-14px)}}
.far{animation:t 7s steps(6) infinite}.near{animation:t 4s steps(5) infinite}@keyframes t{50%{opacity:.45}}
.w{opacity:0;animation:w 10s steps(1) infinite}@keyframes w{0%{opacity:1}20%{opacity:0}}
@media(prefers-reduced-motion:reduce){.f:first-child,.w:nth-of-type(2){opacity:1}}
"""
svg("hero.svg", W, H, "".join(body), "Blouncher. A stupidly small launcher for macOS, written in Blood.", style)
