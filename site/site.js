"use strict";
const $ = (s, at = document) => at.querySelector(s), $$ = (s, at = document) => [...at.querySelectorAll(s)];
const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
const make = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };

// Runs `on` with true and false as the element comes to the screen and leaves it.
const seen = (el, on, far = "0px") => new IntersectionObserver(es => on(es.at(-1).isIntersecting), { rootMargin: far }).observe(el);

// Rows of buttons where one is chosen. The arrow keys move along them.
function tabs(buttons, choose) {
  const row = buttons[0].parentElement;
  row.setAttribute("role", "tablist");
  const pick = (i, focus) => {
    buttons.forEach((b, j) => { b.setAttribute("aria-selected", i === j); b.tabIndex = i === j ? 0 : -1; });
    if (focus) buttons[i].focus();
    choose(i, focus !== undefined);
  };
  buttons.forEach((b, i) => {
    b.setAttribute("role", "tab");
    b.onclick = () => pick(i, false);
    b.onkeydown = e => {
      const by = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
      if (by) { e.preventDefault(); pick((i + by + buttons.length) % buttons.length, true); }
    };
  });
  pick(0);
  return pick;
}
for (const box of $$("[data-tabs]")) {
  const pages = $$("[data-tab]", box);
  pages.forEach(p => p.setAttribute("role", "tabpanel"));
  tabs($$(".tabs button", box), i => pages.forEach((p, j) => { p.hidden = i !== j; p.style.display = i === j ? "" : "none"; }));
}

/* ---- launch ---- */

// Icons of 12 by 12 dots, one number a row.
const ICONS = {
  calendar: [0x204, 0x7fe, 0x7fe, 0x7fe, 0x402, 0x552, 0x402, 0x552, 0x402, 0x522, 0x402, 0x7fe],
  calc: [0x7fe, 0x402, 0x5fa, 0x5fa, 0x402, 0x5b6, 0x402, 0x5b6, 0x402, 0x5b6, 0x402, 0x7fe],
  cup: [0x120, 0x090, 0x120, 0x000, 0x7f8, 0x7fe, 0x7fa, 0x7fa, 0x7fe, 0x3f0, 0x000, 0xffc],
  laptop: [0x000, 0x7fe, 0x402, 0x402, 0x402, 0x402, 0x402, 0x7fe, 0x000, 0xfff, 0xfff, 0x000],
  mic: [0x0f0, 0x0f0, 0x0f0, 0x0f0, 0x2f4, 0x2f4, 0x264, 0x108, 0x0f0, 0x060, 0x060, 0x1f8],
  bubble: [0x7fe, 0xfff, 0xf9f, 0xf6f, 0xf6f, 0xf0f, 0xf6f, 0xfff, 0x7fe, 0x1c0, 0x180, 0x100],
  clip: [0x0f0, 0x7fe, 0x4f2, 0x402, 0x5fa, 0x402, 0x5fa, 0x402, 0x5e2, 0x402, 0x402, 0x7fe],
  gear: [0x060, 0x264, 0x7fe, 0x3fc, 0x39c, 0xf0f, 0xf0f, 0x39c, 0x3fc, 0x7fe, 0x264, 0x060],
  globe: [0x1f8, 0x264, 0x492, 0x891, 0xfff, 0x891, 0x891, 0xfff, 0x891, 0x492, 0x264, 0x1f8],
  mail: [0x000, 0xfff, 0xc03, 0xa05, 0x909, 0x891, 0x861, 0x801, 0x801, 0xfff, 0x000, 0x000],
  note: [0x07e, 0x07e, 0x042, 0x042, 0x042, 0x042, 0x3ce, 0x7de, 0x7de, 0x38c, 0x000, 0x000],
  term: [0xfff, 0x801, 0xa01, 0x901, 0x881, 0x901, 0xa01, 0x8f1, 0x801, 0x801, 0xfff, 0x000],
  photo: [0x000, 0xfff, 0x801, 0x8c1, 0x8c1, 0x801, 0x811, 0x939, 0xb7d, 0xfff, 0xfff, 0x000],
  text: [0x7f8, 0x40c, 0x40e, 0x402, 0x5fa, 0x402, 0x5fa, 0x402, 0x5fa, 0x402, 0x402, 0x7fe],
  down: [0x060, 0x060, 0x060, 0x060, 0x060, 0x666, 0x36c, 0x1f8, 0x0f0, 0x060, 0x000, 0x7fe],
  bird: [0xe03, 0x706, 0x38c, 0x198, 0x0f0, 0x060, 0x0f0, 0x198, 0x31c, 0x60e, 0xc07, 0x000],
};
const NS = "http://www.w3.org/2000/svg";
function icon(name) {
  const svg = document.createElementNS(NS, "svg"), path = document.createElementNS(NS, "path");
  svg.setAttribute("viewBox", "0 0 12 12");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("shape-rendering", "crispEdges");
  let d = "";
  ICONS[name].forEach((row, y) => { for (let x = 0; x < 12; x++) if (row >> (11 - x) & 1) d += `M${x} ${y}h1v1h-1z`; });
  path.setAttribute("d", d);
  svg.append(path);
  return svg;
}

const app = (name, i) => ({ name, icon: i, app: true, say: `${name} would be open by now.` });
const go = (name, i, to, words = []) => ({ name, icon: i, to, words, say: "" });
const THINGS = [
  app("Calculator", "calc"), app("Calendar", "calendar"), app("Mail", "mail"), app("Music", "note"), app("Notes", "text"), app("Photos", "photo"), app("Safari", "globe"), app("Terminal", "term"),
  go("Keep awake: 30 minutes", "cup", "#awake", ["caffeine", "awake"]), go("Keep awake: 1 hour", "cup", "#awake", ["caffeine", "awake"]), go("Keep awake: 2 hours", "cup", "#awake", ["caffeine", "awake"]), go("Keep awake: until I turn it off", "cup", "#awake", ["caffeine", "awake"]),
  go("With the lid closed: 2 hours", "laptop", "#awake", ["caffeine lid", "awake lid"]), go("With the lid closed: until I turn it off", "laptop", "#awake", ["caffeine lid", "awake lid"]),
  go("Clipboard history", "clip", "#clipboard", ["paste", "copy"]), go("Dictation", "mic", "#speak", ["voice", "speak"]), go("Speak in English", "bubble", "#speak", ["translate"]), go("Speak in Ukrainian", "bubble", "#speak", ["translate"]),
  go("Settings", "gear", "#settings", ["preferences"]),
  go("Download Blouncher", "down", "/download", ["install", "get"]), go("Twitter", "bird", "https://x.com/vladskrypchenko", ["x", "vlad"]), go("GitHub", "term", "https://github.com/vladskrypchenko/Blood-Launcher", ["source", "code"]),
];

// The same as in src/items.blood. Tiers are 1000 apart: prefix, first letters of the words, word start, words in any order, substring, other keyboard layout, swapped letters, subsequence, other slips.
function score(needle, hay) {
  if (!needle || needle.length > hay.length) return 0;
  const shorter = 99 - Math.min(hay.length, 99);
  let at = hay.indexOf(needle), inside = at >= 0;
  if (at === 0) return 9000 + shorter;
  for (; at >= 0; at = hay.indexOf(needle, at + 1)) if (hay[at - 1] === " ") return 7000 + shorter;
  if (inside) return 5000 + shorter;
  let i = 0;
  for (const c of hay) if (c === needle[i]) i++;
  return i === needle.length ? 2000 + shorter : 0;
}
function nameScore(needle, hay, isName) {
  const plain = score(needle, hay), shorter = 99 - Math.min(hay.length, 99), words = hay.split(" ").filter(Boolean), typed = needle.split(/\s+/);
  if (plain < 8000 && isName && needle.length > 1 && words.map(w => w[0]).join("").startsWith(needle)) return 8000 + shorter;
  if (plain < 6000 && typed.length > 1 && typed.every(w => score(w, hay) >= 7000)) return 6000 + shorter;
  return plain;
}
// What the keys pressed would have given in the other layouts of the keyboard.
const KEYS = ["`qwertyuiop[]asdfghjkl;'zxcvbnm,.\\", "ʼйцукенгшщзхїфівапролджєячсмитьбюґ", "ёйцукенгшщзхъфывапролджэячсмитьбю\\"];
const retyped = (typed, from, to) => [...typed].map(c => KEYS[to][KEYS[from].indexOf(c)] ?? c).join("");
const otherLayouts = typed => /[Ѐ-ӿ]/.test(typed) ? [retyped(retyped(typed, 2, 0), 1, 0)] : [retyped(typed, 0, 2), retyped(typed, 0, 1)];
// How many letters are missing, extra, wrong or swapped in `typed`, next to the closest beginning of `word`.
function slips(typed, word) {
  const rows = [[...Array(Math.min(word.length, typed.length + 2) + 1).keys()]];
  for (let i = 1; i <= typed.length; i++) {
    const row = [i];
    for (let j = 1; j < rows[0].length; j++) {
      row[j] = Math.min(rows[i - 1][j - 1] + (typed[i - 1] !== word[j - 1]), rows[i - 1][j] + 1, row[j - 1] + 1);
      if (i > 1 && j > 1 && typed[i - 1] === word[j - 2] && typed[i - 2] === word[j - 1]) row[j] = Math.min(row[j], rows[i - 2][j - 2] + 1);
    }
    rows.push(row);
  }
  return Math.min(...rows[typed.length]);
}
function guess(typed, name) {
  const n = typed.length, shorter = 99 - Math.min(name.length, 99);
  if (n < 4) return 0;
  let best = 0;
  for (let from = 0; from < name.length; from++) {
    if ((from && name[from - 1] !== " ") || name.length - from + 2 < n) continue;
    const word = name.slice(from), first = typed[0] === word[0];
    for (let i = 0; i + 1 < n; i++) if (typed[i] !== typed[i + 1] && word.startsWith(typed.slice(0, i) + typed[i + 1] + typed[i] + typed.slice(i + 2))) return 3000 + shorter;
    const count = slips(typed, word);
    if (count === 1 && (first || n > 4)) best = Math.max(best, 1000 + shorter);
    else if (count === 2 && first && n >= 8) best = Math.max(best, 900 + shorter);
  }
  return best;
}
const learned = new Map(), used = new Map();
function search(query) {
  const needle = query.trim().toLowerCase();
  if (!needle) return THINGS.filter(t => t.app || used.has(t)).sort((a, b) => (used.get(b) || 0) - (used.get(a) || 0));
  const rate = (t, how) => {
    const best = how(t.name.toLowerCase(), true), hidden = Math.max(0, ...(t.words || []).map(w => how(w, false)));
    return Math.max(best, hidden - (Math.floor(hidden / 1000) > Math.floor(best / 1000) ? 500 : 1));
  };
  let rates = THINGS.map(t => rate(t, (name, isName) => nameScore(needle, name, isName)));
  const most = Math.max(...rates);
  // Slips of the hand and the wrong layout count only when nothing has the letters as typed.
  if (most < 4500) {
    rates = THINGS.map(t => rate(t, (name, isName) => Math.max(nameScore(needle, name, isName), guess(needle, name))));
    if (needle.length >= (most > 0 ? 4 : 2)) for (const other of otherLayouts(needle)) THINGS.forEach((t, i) => {
      const at = rate(t, (name, isName) => nameScore(other, name, isName));
      if (at >= 5500) rates[i] = Math.max(rates[i], 4000 + Math.trunc((at - 5500) / 5));
    });
  }
  return THINGS.map((t, i) => ({ t, at: rates[i] > 0 ? rates[i] + (learned.get(needle) === t ? 2e4 : 0) : 0 })).filter(h => h.at).sort((a, b) => b.at - a.at).map(h => h.t);
}

const query = $("#query"), found = $("#found"), opened = $("#opened");
let hits = [], chosen = 0;
function marked(name) {
  const q = query.value.trim().toLowerCase(), at = q ? name.toLowerCase().indexOf(q) : -1;
  return at < 0 ? [name] : [name.slice(0, at), make("b", { textContent: name.slice(at, at + q.length) }), name.slice(at + q.length)];
}
function list() {
  hits = search(query.value).slice(0, 9);
  chosen = Math.min(chosen, Math.max(0, hits.length - 1));
  found.replaceChildren(...hits.map((t, i) => {
    const li = make("li", { id: "hit" + i, onclick: () => open(i), onmousemove: () => i !== chosen && point(i) }, icon(t.icon), make("span", {}, ...marked(t.name)));
    li.setAttribute("role", "option");
    if (query.value.trim() && learned.get(query.value.trim().toLowerCase()) === t) li.append(make("small", { textContent: "learned" }));
    return li;
  }));
  if (!hits.length) found.append(make("li", { className: "none", textContent: "Nothing found" }));
  point(chosen);
}
function point(i) {
  chosen = i;
  [...found.children].forEach((li, j) => li.setAttribute("aria-selected", i === j && hits.length > 0));
  hits.length ? query.setAttribute("aria-activedescendant", "hit" + i) : query.removeAttribute("aria-activedescendant");
}
function open(i) {
  const t = hits[i], q = query.value.trim().toLowerCase();
  if (!t) return;
  used.set(t, Date.now());
  if (q) learned.set(q, t);
  opened.replaceChildren(make("b", { className: "stamp", textContent: t.name }), " ", make("span", { textContent: q ? `next time “${q}” starts with it.` : t.say || "opened." }));
  query.value = "";
  chosen = 0;
  list();
  if (t.to?.startsWith("#")) { query.blur(); $(t.to).scrollIntoView(); }
  else if (t.to) location.href = t.to;
}
query.oninput = () => { chosen = 0; list(); };
query.onkeydown = e => {
  const by = { ArrowDown: 1, ArrowUp: -1 }[e.key];
  if (by && hits.length) { e.preventDefault(); point((chosen + by + hits.length) % hits.length); }
  if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); open(chosen); }
  if (e.key === "Escape") { query.value ? (query.value = "", query.oninput()) : query.blur(); }
};
list();
// The shortcut of the app works here as well.
addEventListener("keydown", e => {
  if (!e.altKey || e.metaKey || e.ctrlKey || e.code !== "Space") return;
  e.preventDefault();
  $("#launch .tabs button").click();
  $("#launch").scrollIntoView();
  query.focus({ preventScroll: true });
});

/* ---- clipboard ---- */

const SIGN = { text: "≡", link: "↗", color: "■", image: "▣", email: "@" };
const KIND = { text: "Text", link: "Link", color: "Color", image: "SVG image", email: "Email address" };
const kind = s => /^https?:\/\/\S+$/i.test(s) ? "link" : /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.test(s) ? "color" : /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s) ? "email" : "text";
const clips = [
  { text: "Ship it on Friday, not before the tests are green.", when: "earlier" },
  { text: "The rocket", kind: "image", when: "earlier" },
  { text: "#DC1F3A", when: "earlier" },
  { text: "https://blood-lang.org", when: "earlier" },
  { text: "brew upgrade --cask blouncher", when: "earlier" },
];
const clipList = $("#clips"), clipView = $("#clip");
function preview(c) {
  const k = c.kind || kind(c.text), see = make("div", { className: "see" }), facts = make("dl");
  if (k === "image") see.append(make("img", { src: $(".rocket").src, alt: "The rocket over the moon" }));
  else if (k === "color") {
    const svg = document.createElementNS(NS, "svg"), r = document.createElementNS(NS, "rect");
    r.setAttribute("width", "100%"); r.setAttribute("height", "100%"); r.setAttribute("fill", c.text);
    svg.append(r); see.append(svg);
  } else see.textContent = c.text;
  const rows = [["Type", KIND[k]], k === "image" ? ["Dimensions", "1000 × 800"] : ["Characters", c.text.length.toLocaleString("en")], ["Copied", c.when]];
  facts.append(...rows.map(([a, b]) => make("div", {}, make("dt", { textContent: a }), make("dd", { textContent: b }))));
  clipView.replaceChildren(see, facts);
}
function showClips(at, fresh) {
  clipList.replaceChildren(...clips.map((c, i) => {
    const li = make("li", { tabIndex: 0, className: fresh && i === at ? "new" : "", onclick: () => showClips(i) }, make("span", { textContent: c.text.replace(/\s+/g, " ") }));
    li.onkeydown = e => { if (e.key === "Enter") showClips(i); };
    li.dataset.sign = SIGN[c.kind || kind(c.text)];
    li.setAttribute("role", "option");
    li.setAttribute("aria-selected", i === at);
    return li;
  }));
  preview(clips[at]);
}
function remember(text) {
  text = text.trim().slice(0, 32000);
  if (!text) return;
  const old = clips.findIndex(c => c.text === text);
  if (old >= 0) clips.splice(old, 1);
  clips.unshift({ text, when: "just now, on this page" });
  clips.length = Math.min(clips.length, 30);
  showClips(0, true);
}
showClips(1);
document.addEventListener("copy", () => {
  const f = document.activeElement;
  remember(f?.matches("input") ? f.value.slice(f.selectionStart, f.selectionEnd) : String(getSelection()));
});
for (const b of $$("[data-copy]")) b.onclick = async () => {
  const text = $("#" + b.dataset.copy).textContent;
  try { await navigator.clipboard.writeText(text); b.textContent = "copied"; remember(text); }
  catch { getSelection().selectAllChildren($("#" + b.dataset.copy)); b.textContent = "press ⌘C"; }
  setTimeout(() => { b.textContent = "copy"; }, 2000);
};

/* ---- speak ---- */

const SAID = $("#pill .line span").textContent;
const OUT = {
  en: $("#message").textContent,
  uk: "Привіт, я завтра не встигну доробити звіт, давай перенесемо зустріч на середу.",
  de: "Hallo, ich schaffe es morgen nicht, den Bericht fertigzustellen. Können wir das Treffen auf Mittwoch verschieben?",
  pl: "Cześć, nie zdążę jutro dokończyć raportu, może przełożymy spotkanie na środę?",
};
const pill = $("#pill"), line = $("#pill .line span"), message = $("#message"), bars = $("#pill canvas");
let to = "en", talk = 0;
const pen = bars.getContext("2d");
bars.width = 88; bars.height = 56; pen.scale(2, 2);
function speak() {
  const mine = ++talk;
  message.lang = to;
  if (calm) { message.textContent = OUT[to]; return; }
  message.textContent = "";
  message.classList.add("typing");
  line.textContent = "";
  line.style.transform = "none";
  pill.classList.add("on");
  const began = performance.now(), words = SAID.split(" "), each = 300;
  const tall = Array(7).fill(2);
  let shown = 0, shift = 0, last = began;
  requestAnimationFrame(function step(now) {
    if (mine !== talk) return;
    const t = now - began, talking = t > 350 && shown <= words.length && t < 500 + words.length * each;
    pen.clearRect(0, 0, 44, 28);
    pen.fillStyle = "#fff";
    for (let i = 0; i < 7; i++) {
      const aim = talking ? 2 + 12 * Math.abs(Math.sin(now / 130 + i * 1.7) * Math.sin(now / 310 + i * .9)) : 2;
      tall[i] += (aim - tall[i]) * .25;
      pen.beginPath(); pen.roundRect(2 + i * 5, 14 - tall[i] / 2, 2, tall[i], 1); pen.fill();
    }
    const n = Math.min(words.length, Math.floor((t - 500) / each) + 1);
    if (n > shown) {
      // The new word comes in from the right, and the whole line slides to make room.
      const before = line.offsetWidth;
      const sure = Math.max(0, n === words.length ? n : n - 2);
      line.replaceChildren(words.slice(0, sure).join(" ") + (sure && sure < n ? " " : ""), make("i", { className: "guess", textContent: words.slice(sure, n).join(" ") }));
      shift += line.offsetWidth - before;
      shown = n;
    }
    shift *= Math.exp(-(now - last) / 150); last = now;
    line.style.transform = `translateX(${shift.toFixed(2)}px)`;
    if (t < 500 + words.length * each + 700) return requestAnimationFrame(step);
    pill.classList.remove("on");
    setTimeout(() => { if (mine === talk) { message.textContent = OUT[to]; } }, 250);
  });
}
const languages = $$("#voice [data-to]");
tabs(languages, (i, asked) => { to = languages[i].dataset.to; if (asked) speak(); });
$("#voice .again").onclick = speak;
let spoke = false;
seen($("#voice .desk"), on => { if (on && !spoke) { spoke = true; speak(); } }, "-20%");

/* ---- awake ---- */

// The laptop: rays against two planes, the light turned into dots.
const B4 = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
const BAYER = Array.from({ length: 64 }, (_, i) => {
  const x = i & 7, y = i >> 3, q = [0, 2, 3, 1];
  return (4 * B4[(y & 3) * 4 + (x & 3)] + q[(y >> 2) * 2 + (x >> 2)] + .5) / 64;
});
const laptop = $("#laptop"), ink = laptop.getContext("2d"), lid = $("#lid");
let angle = 1.9, aim = 1.9, blouncher = true, done = .42, near = false, turning = 0;
const chance = n => { const v = Math.sin(n * 127.1) * 43758.5453; return v - Math.floor(v); };
const STARS = Array.from({ length: 60 }, (_, i) => [chance(i + 1), chance(i + 101) * .85]);
function draw(time) {
  const W = laptop.width, H = laptop.height, img = ink.createImageData(W, H), px = new Uint32Array(img.data.buffer);
  const dot = (i, c) => { px[i] = c; };
  const GREY = 0xffd6dbde, RED = 0xff3a1fdc, HOT = 0xff5842ff, FAR = 0xff6a7074, BLUE = 0xffc8b8a0;
  const asleep = !blouncher && aim < .1 && angle < .02;
  for (const [x, y] of STARS) dot((y * H | 0) * W + (x * W | 0), FAR);
  // A camera in front and above, looking a little down.
  const eye = [0, 2.55, 5.6], tilt = -.39, ct = Math.cos(tilt), st = Math.sin(tilt), zoom = Math.min(W * .92, H * 1.62);
  const ca = Math.cos(angle), sa = Math.sin(angle), back = -1.05, deep = 2.1, half = 1.55;
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const dx = (x + .5 - W / 2) / zoom, v = -(y + .5 - H * .665) / zoom;
    const dy = v * ct + st, dz = v * st - ct;
    let light = -1, color = GREY, best = 1e9;
    // The body.
    let t = -eye[1] / dy;
    if (t > 0) {
      const u = eye[0] + dx * t, w = eye[2] + dz * t;
      if (Math.abs(u) < half && w > back && w < back + deep) {
        best = t; light = .5 + .1 * u;
        const kx = (u + 1.35) / 2.7, ky = (w - back - .22) / .95;
        if (kx > 0 && kx < 1 && ky > 0 && ky < 1) {
          const gx = kx * 14 % 1, gy = ky * 5 % 1;
          light = gx > .16 && gy > .2 ? .1 : .42;
        } else if (Math.abs(u) < .5 && w > back + 1.32 && w < back + 1.95) light = .66;
        // The screen lights up the keys.
        if (angle > .3) light += .16 * Math.max(0, 1 - (w - back) / 1.6) * Math.min(1, angle);
      }
    }
    // The front edge.
    t = (back + deep - eye[2]) / dz;
    if (t > 0 && t < best + 1e-6) {
      const u = dx * t, h = eye[1] + dy * t;
      if (Math.abs(u) < half && h < .012 && h > -.1) { best = t; light = h > -.02 ? 1 : .34; if (Math.abs(u) < .07 && h < -.035 && h > -.075) { light = asleep ? .1 : .55 + .5 * Math.sin(time / 380); color = HOT; } }
    }
    // The lid turns around the back edge.
    const nx = [-sa, ca], den = dy * nx[1] + dz * -sa;
    t = ((0.03 - eye[1]) * ca - (back - eye[2]) * sa) / den;
    if (t > 0 && t < best) {
      const u = dx * t, py = eye[1] + dy * t - .03, pz = eye[2] + dz * t - back, r = py * sa + pz * ca;
      if (Math.abs(u) < half && r > 0 && r < deep) {
        const inner = den > 0;
        color = GREY;
        if (inner) {
          light = .12;
          const sx = (u + half - .08) / (2 * half - .16), sy = 1 - (r - .1) / (deep - .18);
          if (sx > 0 && sx < 1 && sy > 0 && sy < 1) {
            // Lines of a log that runs on.
            const row = Math.floor(sy * 15 + (time / 900) % 1), id = row - Math.floor(time / 900), f = (sy * 15 + (time / 900) % 1) % 1;
            const long = .25 + .6 * Math.abs(Math.sin(id * 12.9898) * 43758.5453 % 1);
            light = .05;
            if (f > .3 && f < .72 && sx > .05 && sx < .05 + long * .85 && Math.sin(sx * 61 + id * 7) > -.75) { light = .92; color = id % 5 === 0 ? HOT : BLUE; }
          }
        } else {
          light = .34 + .4 * Math.exp(-(((u - .55) + (r - 1) * .4) ** 2) * 2.2) - .05 * u;
          const lx = u / .2, ly = (r - 1.02) / .27;
          if (lx * lx + ly * ly < 1) { light = 2; color = RED; }
          if (angle < .05 && r > deep - .03) light = 1;
        }
        best = t;
      }
    }
    if (light >= 0) { const i = y * W + x; px[i] = light > BAYER[(y & 7) * 8 + (x & 7)] ? color : 0xff0a0a0a; }
  }
  ink.putImageData(img, 0, 0);
}
function fit() {
  const box = laptop.getBoundingClientRect();
  if (!box.width) return;
  laptop.width = Math.floor(box.width / 2); laptop.height = Math.floor(box.height / 2);
  draw(performance.now());
}
new ResizeObserver(fit).observe(laptop);
const state = $("#state"), shut = $("#shut");
let told = "";
function tell() {
  const closed = aim < .1, asleep = closed && !blouncher;
  lid.classList.toggle("asleep", asleep);
  const [a, b] = asleep ? ["asleep", "the lid is shut, and so is everything else."] : closed ? ["downloading", "the lid is shut. the work goes on."] : ["downloading", "the lid is open."];
  shut.textContent = closed ? "open the lid" : "close the lid";
  if (told !== a + b) { told = a + b; state.replaceChildren(make("b", { className: "stamp", textContent: a }), " ", make("span", { textContent: b })); }
}
let before = 0, drawn = 0;
function turn(now) {
  if (!near) { turning = 0; return; }
  const dt = Math.min(50, now - before); before = now;
  angle += (aim - angle) * (calm ? 1 : 1 - Math.exp(-dt / 220));
  if (Math.abs(aim - angle) < .004) angle = aim;
  if (blouncher || angle > .05) done = done >= 1.04 ? 0 : done + dt / 26000;
  $("#done").style.transform = `scaleX(${Math.min(1, done).toFixed(4)})`;
  // 30 frames a second are enough for dots.
  if (now - drawn > 30) { drawn = now; draw(now); }
  turning = requestAnimationFrame(turn);
}
seen(laptop, on => { near = on; if (on && !turning) { before = performance.now(); turning = requestAnimationFrame(turn); } });
const move = () => { aim = aim > 1 ? 0 : 1.9; touched = true; tell(); };
let touched = false;
shut.onclick = laptop.onclick = move;
tabs($$("#lid [data-with]"), (i, asked) => { blouncher = i === 0; if (asked) { aim = 0; touched = true; } tell(); });
seen(laptop, on => { if (on) setTimeout(() => { if (!touched && near) move(); }, 2200); }, "-25%");

/* ---- the large words ---- */

const big = $("#big");
if (!calm) {
  for (const row of $$("i", big)) row.replaceChildren(...row.textContent.trim().split(" ").flatMap(w => [make("span", { textContent: w }), " "]));
  const words = $$("span", big);
  let busy = false, on = false;
  const light = () => {
    busy = false;
    const r = big.getBoundingClientRect(), p = (innerHeight * .88 - r.top) / (innerHeight * .5);
    words.forEach((w, i) => w.classList.toggle("lit", p > (i + .5) / words.length));
  };
  seen(big, v => { on = v; light(); }, "20%");
  addEventListener("scroll", () => { if (on && !busy) { busy = true; requestAnimationFrame(light); } }, { passive: true });
}
