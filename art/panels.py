"""The other pictures of the README. Those with a window in them become PNG in scripts/art.sh, the rest are SVG."""
import base64, sys
from ink import *

L, R = 64, 420
MONO = dict(name="openmono")


def head(title, lines, y=92):
    """The left column: what it is, and a few words on it. A line may be (text, colour)."""
    out = text(title.upper(), L, y, 25, WHITE, "openmono-cond", 1.2)
    for i, line in enumerate(lines):
        s, color = line if isinstance(line, tuple) else (line, SOFT)
        out += text(s, L, y + 50 + i * 30, 18, color)
    return out


def keys(names, x, y):
    out = ""
    for k in names:
        w = max(44, width(k, 20) + 24)
        out += f'<rect x="{x}" y="{y}" width="{w}" height="44" rx="6" fill="#151413" stroke="#3a3733"/>' + text(k, x + w / 2, y + 29, 20, WHITE, "openmono", 0, "middle")
        x += w + 8
    return out


def window(name, x, y, w, h, r=19):
    data = base64.b64encode((HERE / "shots" / f"{name}.png").read_bytes()).decode()
    return f'<rect x="{x - 1}" y="{y - 1}" width="{w + 2}" height="{h + 2}" rx="{r}" fill="none" stroke="#383531"/><image x="{x}" y="{y}" width="{w}" height="{h}" href="data:image/png;base64,{data}"/>'


def ball(cx, cy, r, seed, w=1280, h=640, color="#dedbd6", gain=1.0, ring=False):
    gw, gh = w // 2, h // 2
    light, on = moon(gw, gh, cx / 2, cy / 2, r / 2, seed=seed, craters=0 if ring else 60)
    x, y = grid(gw, gh)
    dx, dy = (x - cx / 2) / (r / 2), (y - cy / 2) / (r / 2)
    if ring:
        light = np.clip(light * (0.82 + 0.18 * np.sin((dy * 0.96 + dx * 0.28) * 19)), 0, 1)
        a, b = dx * 0.96 - dy * 0.28, (dx * 0.28 + dy * 0.96) / 0.3
        d = np.hypot(a, b)
        band = (d > 1.35) & (d < 2.05) & ~((d > 1.68) & (d < 1.75)) & ~(on & (b < 0))
        return path(dither(light * gain, on & ~band), color) + path(dither(np.where(d < 1.7, 0.62, 0.36), band), RED)
    return path(dither(np.clip(light * 1.2 - 0.12, 0, 1) * gain, on), color)


def sky(w, h, n, seed, free):
    x, y = grid(w // 2, h // 2)
    return path(stars(w // 2, h // 2, n, seed, free(x * 2, y * 2)), "#9a9a9a")


def launch():
    H = 600
    b = sky(1280, H, 70, 2, lambda x, y: (x > 400) | (y > 330))
    b += ball(150, 640, 190, 12, 1280, H)
    b += head("launch", ["type a few letters.", "it learns what you", "open for each query."]) + keys(["⌥", "space"], L, 252)
    b += window("launch", R, 60, 796, 504)
    svg("launch.build.svg", 1280, H, b, "Search")


def calculate():
    H = 680
    b = sky(1280, H, 80, 6, lambda x, y: (x > 400) | (y > 330))
    b += ball(150, 620, 130, 21, 1280, H)
    b += head("calculate", ["sums, units, money,", "dates and time zones,", "in the same field.", "in mini mode the field", "is all there is."]) + keys(["⌘", "M"], L, 312)
    b += window("mini", R, 47, 796, 59.4, 31) + window("money", R, 129, 796, 242, 31) + window("miles", R, 394, 796, 242, 31)
    svg("calculate.build.svg", 1280, H, b, "Calculator")


def clipboard():
    H = 600
    b = sky(1280, H, 70, 4, lambda x, y: (x > 400) | (y > 330))
    b += ball(170, 470, 62, 3, 1280, H, ring=True)
    b += head("clipboard", ["90 days of text, images,", "files, links and colors.", "it never leaves the Mac."]) + keys(["⌥", "V"], L, 252)
    b += window("clips", R, 60, 796, 504)
    svg("clipboard.build.svg", 1280, H, b, "Clipboard")


def settings():
    H = 640
    b = sky(1280, H, 70, 6, lambda x, y: (x > 400) | (y > 330))
    b += ball(120, 560, 120, 21, 1280, H, color=RED)
    b += head("settings", ["every shortcut is yours.", "or let your AI agent", "set it all up."]) + keys(["⌘", ","], L, 252)
    b += window("settings", R, 34, 796, 575)
    svg("settings.build.svg", 1280, H, b, "Settings")


def voice():
    H = 520
    said = "Привет, я завтра не успею доделать отчёт, давай перенесём встречу на среду."
    out = [
        ("en", "Hi, I won't have time to finish", "the report tomorrow. Can we move", "our meeting to Wednesday?"),
        ("uk", "Привіт, я завтра не встигну доробити", "звіт, давай перенесемо зустріч", "на середу."),
        ("de", "Hallo, ich schaffe es morgen nicht,", "den Bericht fertigzustellen. Können wir", "das Treffen auf Mittwoch verschieben?"),
        ("pl", "Cześć, nie zdążę jutro dokończyć", "raportu, może przełożymy spotkanie", "na środę?"),
    ]
    b = sky(1280, H, 60, 8, lambda x, y: (x < 390) & (y > 330))
    b += head("speak", ["say it in any words.", "a finished message comes", "out where the cursor is,", "in the language you chose."])
    b += keys(["⌥", "."], L, 292)
    # The voice: columns of dots that swell.
    n, wide = 54, 15
    rng = np.random.default_rng(3)
    for i in range(n):
        t = i / (n - 1)
        tall = (0.18 + 0.82 * abs(np.sin(t * 9.3) * np.sin(t * 23 + 1)) ** 0.8) * np.sin(np.pi * t) ** 0.6
        rows = 2 * max(1, round(tall * 17))
        on = np.zeros((rows, 5), bool)
        yy = np.abs(np.arange(rows) + 0.5 - rows / 2) / (rows / 2)
        on[:] = dither(np.repeat(np.clip(1.25 - yy, 0.15, 1)[:, None], 5, 1))
        b += f'<g class="v" style="animation-delay:{-rng.random() * 1.6:.2f}s;animation-duration:{0.9 + rng.random() * 0.9:.2f}s">' + path(on, RED, 2, R + i * wide, 116 - rows) + "</g>"
    b += text("ru", R, 214, 17, DIM)
    b += text(said[:41], R + 44, 214, 19, SOFT, "jetbrains") + text(said[42:], R + 44, 242, 19, SOFT, "jetbrains")
    for i, (code, *lines) in enumerate(out):
        g = stamp(code, R + 8, 330, 26)
        for j, line in enumerate(lines): g += text(line, R + 66, 330 + j * 38, 25, WHITE, "jetbrains")
        b += f'<g class="t" style="animation-delay:{i * 3 - 12}s">{g}</g>'
    b += text("on this Mac with TinyASR, or with Soniox. translated by Claude Haiku.", R, 462, 16, DIM)
    style = """.v{transform-box:fill-box;transform-origin:center;animation:v 1.2s ease-in-out infinite alternate}@keyframes v{0%{transform:scaleY(.25)}100%{transform:scaleY(1)}}
.t{opacity:0;animation:t 12s steps(1) infinite}@keyframes t{0%{opacity:1}25%{opacity:0}}@media(prefers-reduced-motion:reduce){.t{opacity:0}#first,.t[style*="-12s"]{opacity:1}}"""
    svg("speak.svg", 1280, H, b, "Speak in Russian, get a finished message in English, Ukrainian, German or Polish", style)


def awake():
    H = 520
    w, h = 640, 260
    x, y = grid(w, h)
    b = sky(1280, H, 110, 11, lambda x, y: (x > 400) & (y < 330) & ~((x < 1010) & (y > 70) & (y < 200)) | (y > 330) & (x < 390))
    light, on = moon(w, h, 572, 68, 38, seed=5, craters=40, sun=(-0.8, -0.3, 0.35))
    b += path(dither(np.clip(light * 1.3 - 0.05, 0, 1), on), "#dedbd6")
    b += head("stay awake", ["30 minutes, 2 hours or", "until you turn it off.", "with the lid closed too."])
    # A closed laptop on a table, seen a little from above.
    top, front, left, right = 168, 206, 262, 572
    k = np.clip((y - top) / (front - top), 0, 1)
    l, r = left + (1 - k) * 30, right - (1 - k) * 30
    lid = (y >= top) & (y < front) & (x > l) & (x < r)
    sheen = 0.2 + 0.42 * np.exp(-(((x - 500) + (y - top) * 1.2) / 70) ** 2) + 0.12 * k
    b += path(dither(sheen, lid), "#c9c6c1")
    edge = (y >= front) & (y < front + 3) & (x > left) & (x < right)
    b += path(edge, WHITE)
    body = (y >= front + 4) & (y < front + 10) & (x > left + 1) & (x < right - 1)
    b += path(dither(np.full_like(x, 0.42), body), "#c9c6c1")
    shadow = (y >= front + 10) & (y < front + 26) & (np.abs(x - (left + right) / 2) < (right - left) / 2 - (y - front - 10) * 3)
    b += path(dither(np.clip(0.3 - (y - front - 10) / 60, 0, 1), shadow), "#5a5754")
    logo = np.hypot((x - 417) / 11, (y - 188) / 5.4) < 1
    b += path(logo, RED)
    # What it does meanwhile leaves through the gap.
    b += f'<rect class="led" x="{(left + right) - 12}" y="{front * 2 + 10}" width="24" height="4" fill="{HOT}"/>'
    for i, (s, c) in enumerate([("agent", SOFT), ("build", SOFT), ("download", SOFT)]):
        b += f'<g class="z" style="animation-delay:{i * 1.3:.1f}s">' + stamp(s, 620 + i * 150, 296, 19) + "</g>"
    b += text("the lid is shut. the work goes on.", R, 110, 25, WHITE)
    b += text("it stops at 10% battery, when the Mac gets hot,", R, 150, 17, DIM) + text("and by itself if the app ever quits.", R, 178, 17, DIM)
    style = """.led{animation:led 2.4s ease-in-out infinite}@keyframes led{50%{opacity:.15}}
.z{animation:z 3.9s linear infinite;opacity:0}@keyframes z{0%{transform:translateY(24px);opacity:0}20%{opacity:1}70%{opacity:1}100%{transform:translateY(-56px);opacity:0}}@media(prefers-reduced-motion:reduce){.z{opacity:1}}"""
    svg("awake.svg", 1280, H, b, "A closed laptop that keeps working", style)


def numbers():
    H = 300
    b = sky(1280, H, 40, 13, lambda x, y: (y < 60) | (y > 250))
    at = L
    for big, unit, a, c in [("10.5", "ms", "from the shortcut", "to the panel"), ("3.0", "MB", "to download.", "speech adds 35"), ("52", "MB", "of memory with", "the panel open"), ("0.1", "%", "of a CPU core", "while it waits")]:
        b += text(big, at, 158, 92, RED, "anton", 1, more=' filter="url(#ink)"')
        b += text(unit, at + width(big, 92, "anton", 1) + 10, 158, 30, WHITE, "openmono-cond")
        b += text(a, at, 204, 18, SOFT) + text(c, at, 230, 18, SOFT)
        at += 300
    svg("numbers.svg", 1280, H, b, "10.5 ms from the shortcut to the panel. 3.0 MB to download. 52 MB of memory with the panel open. 0.1% of a CPU core while it waits.")


def social():
    """The card shown when the repository is linked: the first picture on its larger page."""
    hero = (OUT / "hero.svg").read_text()
    data = base64.b64encode(hero.encode()).decode()
    (OUT / "social.build.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 640" width="1280" height="640"><rect width="1280" height="640" fill="{BLACK}"/><image y="20" width="1280" height="600" href="data:image/svg+xml;base64,{data}"/></svg>')


for make in (launch, calculate, clipboard, settings, voice, awake, numbers, social): make()
