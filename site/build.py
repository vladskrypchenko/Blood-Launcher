"""Puts the website together in build/site: the page, its fonts and its pictures. Run by scripts/site.sh."""
import hashlib, html, pathlib, re, shutil, sys

HERE = pathlib.Path(__file__).parent
ROOT = HERE.parent
OUT = ROOT / "build/site"
sys.path.insert(0, str(ROOT / "art"))
VERSION = (ROOT / "VERSION").read_text().strip()
REPO = "https://github.com/vladskrypchenko/Blood-Launcher"


def picture():
    """The rocket over the moon, without the words that stand next to it in the README."""
    import numpy as np
    import hero
    from ink import WHITE, dither, grid, moon, path, stars
    w, h = 720, 400
    x, y = grid(w, h)
    light, ball = moon(w, h, 470, 470, 262, seed=8, craters=90)
    light = np.clip(light * 1.25 - 0.28, 0.02, 1) * np.clip(1.15 - (x - 330) / 420, 0.3, 1)
    # Towards the bottom and the sides it dissolves into the page.
    light *= np.clip((392 - y) / 120, 0, 1)
    sky = ~ball & (((x - 470) ** 2 + (y - 470) ** 2) > 268 ** 2)
    body = "".join([
        path(stars(w, h, 80, 1, sky), "#8a8a8a", 2, more=' class="far"'),
        path(stars(w, h, 34, 5, sky), WHITE, 2, more=' class="near"'),
        path(dither(light * 0.95, ball), "#dedbd6"),
        f'<g class="ship"><g>{"".join(hero.flame)}</g>{hero.ship}</g>',
        path(hero.dust, "#dedbd6", more=' class="near"'),
    ])
    calm = "@media(prefers-reduced-motion:reduce){*{animation:none!important}.f:first-child{opacity:1}}"
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="440 0 1000 800" width="1000" height="800"><style>{hero.style}{calm}</style>{body}</svg>'


WORDS = r"\b(pub|enum|fn|match|if|return|let|mut|needs|true|false)\b"


def blood(code):
    """Colors for Blood, the same ones as on blood-lang.org."""
    def paint(m):
        kind = m.lastgroup
        return f'<i class="{kind}">{html.escape(m[0], quote=False)}</i>'
    parts = rf'(?P<c>//[^\n]*)|(?P<s>"[^"\n]*")|(?P<k>{WORDS[2:-2]})(?!\w)|(?P<t>\b(?:i64|u64|bool|[A-Z][A-Za-z]*[a-z][A-Za-z]*)\b)|(?P<n>\b\d+\b|\b[A-Z][A-Z_]+\b)|(?P<p>[{{}}()\[\].,:=<>&|!]+)'
    out, at = [], 0
    for m in re.finditer(parts, code):
        out += [html.escape(code[at:m.start()], quote=False), paint(m)]
        at = m.end()
    return "".join(out) + html.escape(code[at:], quote=False)


def main():
    from PIL import Image
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "fonts").mkdir(exist_ok=True)
    for f in ("openmono", "openmono-bold", "openmono-cond", "anton", "jetbrains"):
        shutil.copy(ROOT / f"art/fonts/{f}.woff2", OUT / "fonts")
    for f in ("OpenMono", "anton", "JetBrainsMono"):
        shutil.copy(ROOT / f"art/fonts/{f}-OFL.txt", OUT / "fonts")
    (OUT / "hero.svg").write_text(picture())
    for name in ("launch", "clips", "settings"):
        Image.open(ROOT / f"art/shots/{name}.png").save(OUT / f"{name}.webp", lossless=True, method=6)
    shutil.copy(ROOT / "docs/assets/social.png", OUT / "card.png")
    for f in ("favicon.svg", "site.css", "site.js", "robots.txt", "sitemap.xml", "_headers"):
        shutil.copy(HERE / f, OUT)
    (OUT / "_redirects").write_text(f"/download {REPO}/releases/download/v{VERSION}/Blouncher-{VERSION}-arm64.zip 302\n")

    def mark(name):
        return f"{name}?v={hashlib.sha256((OUT / name).read_bytes()).hexdigest()[:10]}"

    for name in ("index.html", "404.html"):
        page = (HERE / name).read_text().replace("{{version}}", VERSION).replace("{{repo}}", REPO)
        page = re.sub(r"\{\{file ([\w./-]+)\}\}", lambda m: "/" + mark(m[1]), page)
        page = re.sub(r"<pre class=\"blood\">\n(.*?)</pre>", lambda m: f'<pre class="blood"><code>{blood(html.unescape(m[1]))}</code></pre>', page, flags=re.S)
        assert "{{" not in page, name
        (OUT / name).write_text(page)
    for f in sorted(OUT.rglob("*")):
        if f.is_file(): print(f"{f.stat().st_size / 1024:7.1f} KB  {f.relative_to(OUT)}")


main()
