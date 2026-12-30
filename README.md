<div align="center">

<img src="docs/assets/hero.svg" alt="Blouncher. A stupidly small launcher for macOS, written in Blood." width="100%">

**Launch apps, paste from history, speak a message in another language, keep the Mac awake.**<br>
One small app in the menu bar, written in [Blood](https://blood-lang.org).<br>
Speech and translation can stay on your Mac, with [TinyASR](https://github.com/dkaraush/tinyasr) and [TinyTranslate](https://github.com/dkaraush/tinytranslate).

**[blouncher.vlad.wf](https://blouncher.vlad.wf)** · [Install](#install) · [Features](#launch) · [Written in Blood](#written-in-blood) · [Guide](docs/guide.md) · [Build it](docs/building.md)

</div>

> [!WARNING]
> **Blouncher is young, and Blood is early pre-alpha.** So far it has been tested on one Mac. Expect rough edges, and please [open an issue](https://github.com/vladskrypchenko/Blood-Launcher/issues) when you hit one.

## Install

```sh
brew tap vladskrypchenko/blouncher https://github.com/vladskrypchenko/Blood-Launcher
brew trust --cask vladskrypchenko/blouncher/blouncher
brew install --cask vladskrypchenko/blouncher/blouncher
```

Homebrew asks for the second line before it installs anything from outside its own catalog. The app needs a Mac with Apple silicon and macOS 26 or later. When a newer version is out, an **Update** button appears beside the search field and does the rest. From 0.2.0, which has no button yet, run `brew update && brew upgrade --cask blouncher` once.

Apple hasn't notarized the app, so macOS blocks the first launch. Allow it in **System Settings → Privacy & Security → Open Anyway**. The menu, the settings and every message are in 🇺🇸 English, 🇺🇦 Українська and ru.

<img src="docs/assets/numbers.svg" alt="10.5 ms from the shortcut to the panel. 4.0 MB to download, and 35 MB more for speech. 83 MB of memory with the panel open. 0.1% of a CPU core while it waits." width="100%">

<sub>The size and the memory are those of version 0.8.0, the rest was measured on an M4 with 0.2.0. The first number is the median of 25 openings, from macOS reporting the shortcut to the panel on the screen. The last one is an average over five idle minutes.</sub>

## Launch

<img src="docs/assets/launch.png" alt="The panel with the letters ca typed in. Calendar comes first, then Calculator, then the commands that keep the Mac awake." width="100%">

- <kbd>⌥</kbd> <kbd>Space</kbd> opens it over any app, full screen ones included.
- It remembers what you opened for each query and puts it first next time. Choose something else twice, and that comes first.
- Typos are forgiven: "chorme" finds Chrome. So are the wrong keyboard layout, "ыфафкш" for Safari, and other languages: "калькулятор" finds Calculator, whatever the language of macOS.
- First letters are enough: "vsc" finds Visual Studio Code.
- Pin up to nine apps with <kbd>⌘</kbd> <kbd>.</kbd>. They stay on top, and <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>9</kbd> open them.
- Give an app an alias, so that "terminal" finds Ghostty, or a shortcut that opens it from anywhere. The settings have [a table of all apps](docs/guide.md#aliases-and-shortcuts-of-apps) for both.
- **Mini mode** leaves only a rounded search field, which unfolds as you type. <kbd>⌘</kbd> <kbd>M</kbd> switches between the two.
- [macOS itself](docs/guide.md#macos-itself) is in the list: "volume 40", lock the screen, empty the Trash, switch dark and light, eject the disks, and 36 pages of System Settings.
- Quit an app, or remove it with the files it left in your Library. <kbd>⌘</kbd> <kbd>K</kbd> [shows what goes to the Trash](docs/guide.md#quitting-and-removing-apps) before it does.
- Everything the app does is a command here too: dictation, translation, staying awake, each page of the settings.

## Calculate

<img src="docs/assets/calculate.png" alt="Three panels. The mini mode, which is only the field. 100 usd to eur, 93.24 EUR. 5 miles to km, 8.0467 km." width="100%">

Type a question into the same field. <kbd>↵</kbd> copies the answer, <kbd>⌘</kbd> <kbd>↵</kbd> pastes it into the app you came from.

| | |
|---|---|
| `(1200 + 350) * 20%`, `sqrt(2)^3`, `255 to hex` | Arithmetic, functions, percent, number systems |
| `5 gb at 100 mbps`, `10 km in 50 min`, `$120 split 4 ways` | Downloads, pace, a bill for four |
| `5 ft 3 in to cm`, `150 km/h to mph`, `72 f` | Units, from inches to gigabytes |
| `100 usd to uah`, `$20 + €5` | Money, at the rates of the day |
| `days until christmas`, `born 14 may 1990`, `9:15 to 17:45` | Dates, ages and time |
| `time in tokyo`, `5pm london in kyiv` | Clocks of other places |

It understands Ukrainian and Russian too: `20% від 350`, `сколько дней до нового года`. [More in the guide](docs/guide.md#calculator).

## Clipboard

<img src="docs/assets/clipboard.png" alt="The clipboard history: text, an image, a color, a link, a file and an email address, with a large preview of the image." width="100%">

- <kbd>⌥</kbd> <kbd>V</kbd> shows what you copied, <kbd>↵</kbd> pastes it into the app you came from, formatting included. <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>↵</kbd> pastes the words alone, and a setting makes that the usual way.
- Search all of it as you type, or show only images, links, files, colors or emails.
- Pin what you need often and paste it with <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>0</kbd>. Edit an entry, or copy the text out of a picture: <kbd>⌘</kbd> <kbd>K</kbd> has the rest.
- **Paste as…**, <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>V</kbd>, gives the text another form first: another case, tidy JSON, a link without its tracking, a color as RGB.
- <kbd>Space</kbd> shows a picture or a file large.
- What password managers mark as secret is never recorded. Neither are API keys, tokens and private keys of the usual kinds, wherever you copy them. Name the apps nothing should be kept from, and nothing is.

## Speak

<img src="docs/assets/speak.svg" alt="A sentence said in Russian comes out as a finished message in English, Ukrainian, German or Polish." width="100%">

- <kbd>⌥</kbd> <kbd>/</kbd> types what you say. <kbd>⌥</kbd> <kbd>.</kbd> types it in English, <kbd>⌥</kbd> <kbd>,</kbd> in Ukrainian. Tap the shortcut or hold it.
- It translates into 39 languages. Pick up to ten and give each its own shortcut.
- The result is a message, not a transcript. Fillers go, corrections are applied, and the tone fits the app you write in.
- You choose who listens and who translates.

| | On your Mac, free, without the internet | In the cloud |
|---|---|---|
| **Listens** | [TinyASR](https://github.com/dkaraush/tinyasr), a 35 MB model for English, Ukrainian and Russian | [Soniox](https://soniox.com), with a key |
| **Translates** | [TinyTranslate](https://github.com/dkaraush/tinytranslate), 47 MB for the first pair of languages | Claude or ChatGPT, through the subscription you have in Claude Code or Codex, or with a Claude API key |

With TinyASR and TinyTranslate together, nothing you say leaves the Mac. TinyTranslate keeps fillers and slips, so for a tidied-up message choose Claude or ChatGPT.

## Rewrite

- Select text in any app and press <kbd>⌥</kbd> <kbd>T</kbd>. A panel opens beside it with the translation.
- Or say what you want: "make a Telegram post out of this", "shorter", "reply that I can't". <kbd>↵</kbd> puts the answer in place of the selection.
- Every answer is kept in a history of its own, with its source. <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>T</kbd> opens it.

## Stay awake

<img src="docs/assets/awake.svg" alt="A closed laptop at night. The lid is shut, the work goes on." width="100%">

- For 30 minutes, 1 or 2 hours, or until you turn it off. A restart or an update of the app doesn't end it.
- **With the lid closed too**, with no external display and no charger. A small helper turns sleep off, and only for that time.
- The helper watches on its own. It gives sleep back at 10% battery, when the Mac gets hot, and when Blouncher quits or crashes. After a power cut it does so at the next start.

## Settings

<img src="docs/assets/settings.png" alt="The settings window: the language of the app, its shortcut, a prompt for an AI agent, and updates." width="100%">

- **Or let an AI agent do it.** Everything is in one file, `~/.config/blouncher/config.toml`, with each setting explained in place. **Copy prompt** in the settings tells Claude Code, Codex or any other agent where it is. Saved changes work at once, and a mistake is refused with its line number. [More in the guide](docs/guide.md#the-settings-file).
- Every shortcut can be changed, and one that is already taken is refused.
- API keys go to the Keychain. Copy a key on its website, come back, and it is picked up, checked and erased from the clipboard history.
- The permissions page shows what macOS will ask, step by step.

## Written in Blood

[Blood](https://github.com/anomalyco/blood) is a new systems language: memory-safe, compiled to native code, without a garbage collector. Blouncher is a bet that it can already carry a real Mac app.

**What is in Blood:** search and ranking, the calculator, the clipboard history and what gets into it, talking to Claude and Codex, the dictation state machine, settings, and every view, drawn by Blood's own [`ui`](https://github.com/anomalyco/blood/tree/HEAD/pkg/ui) package. **What is in C and Objective-C:** what macOS wants classes and callbacks for, such as the menu bar, the microphone, global shortcuts and the Keychain. It is about 11,800 lines of the first and 3,500 of the second. There is no Electron and no web view.

Rules are plain functions, so they read like rules:

```rust
pub enum Awake {
    Off
    /// `until` is Unix seconds, 0 until turned off. `lid` is staying awake with the lid closed too.
    On { until: i64, lid: bool }
}

/// `battery` is the charge while discharging, or 100 on power.
pub fn Awake.has_to_end(a: Awake, now: i64, battery: u64) -> bool {
    match a {
        .Off => false
        .On { until, .. } => battery <= BATTERY_FLOOR || (until > 0 && now >= until)
    }
}
```

And what a function may touch is a part of its type. This one can talk to the voice code and to nothing else, neither files nor the network:

```rust
fn Voice.finish(mut v: Voice) needs { Talk } {
    if v.phase != .Opening && v.phase != .Hearing { return }
    v.phase = .Ending
    Talk.hold(0, 1)
    tell(LOOK_WORK, tidy("${v.heard}${v.guess}"))
    Talk.finish()
}
```

What we learned on the way, rough spots included, is in [the notes on Blood 0.0.26](docs/building.md#notes-on-blood-0026).

## Privacy

| | Where it goes |
|---|---|
| Clipboard and text history, what you open | Stay in `~/Library/Application Support/Blouncher`. The histories are not encrypted. |
| Settings | Stay in `~/.config/blouncher/config.toml`. Keys are in the Keychain. |
| Speech with TinyASR | Never leaves the Mac. |
| Speech with Soniox | The sound goes to Soniox while you record. |
| Translation with TinyTranslate | Never leaves the Mac. |
| Translation with Claude or ChatGPT | What you said, the name of the app and of its window, and the text before the cursor go to the model you chose. |
| Selected text | Only when you press the shortcut: the text, your request and the name of the app go to the model you chose. A translation with TinyTranslate stays on the Mac. |
| Exchange rates | Only when you ask about money, twice a day at most, the app downloads the [list of the day](https://github.com/fawazahmed0/exchange-api) from jsDelivr or Cloudflare. What you typed is not sent. |
| Looking for updates | A few times a day at most, the app asks GitHub for the number of the latest version. It sends nothing about you. You can turn it off. |

There is no account and no analytics.

## Build it

```sh
git clone https://github.com/vladskrypchenko/Blood-Launcher && cd Blood-Launcher
scripts/build.sh
open build/Blouncher.app
```

The script downloads the right Blood compiler, checks its SHA-256, runs the tests and signs the app. You need the Xcode Command Line Tools. See [docs/building.md](docs/building.md).

## Thanks

- [Blood](https://github.com/anomalyco/blood) for the language, and [blood-lang.org](https://blood-lang.org) for the look of this page. Blouncher is not affiliated with it.
- [Bloodlight](https://github.com/sutekimeppou/bloodlight) for how to show a panel without a flash.
- [Switchblade](https://github.com/anomalyco/switchblade), another launcher in Blood, for what API keys look like, and for minding files that an app has only promised. Under the [MIT License](licenses/switchblade.txt).
- [Bloodcast](https://github.com/ChloeVPin/Bloodcast), one more launcher in Blood, for ideas such as pasting text in another form.
- [Console](https://github.com/traf/console) for the idea of staying awake with the lid closed.
- [TinyASR](https://github.com/dkaraush/tinyasr) for speech that fits in 35 MB, and [TinyTranslate](https://github.com/dkaraush/tinytranslate) for translation that fits in 47.
- The [Unicode CLDR](https://cldr.unicode.org) for the names of countries and cities, under the [Unicode License](https://www.unicode.org/license.txt).

## License

[GPL-3.0](LICENSE). The fonts in the pictures, OpenMono, Anton and JetBrains Mono, are under the [SIL Open Font License](art/fonts).
