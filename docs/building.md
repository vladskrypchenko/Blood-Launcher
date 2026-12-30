# Building

`scripts/build.sh` downloads the compiler, checks, tests, builds and signs `build/Blouncher.app`. It needs macOS 26 and the Xcode Command Line Tools.

## Scripts

| | |
|---|---|
| `scripts/build.sh` | Everything above |
| `scripts/test-voice.sh` | Dictation, translation and typing. No microphone, keys or paid requests. Needs `bun`, and downloads the 35 MB speech model the first time |
| `scripts/test-tongue.sh` | Translating on this Mac. Downloads 72 MB of models the first time |
| `scripts/test-clip.sh` | Recording and pasting, on clipboards of their own |
| `scripts/test-remove.sh` | Quitting and removing apps made for the purpose, with a stand-in for Finder. Nothing goes to the Trash |
| `scripts/test-update.sh` | Replacing the app with a newer version, and refusing what isn't one. Needs a certificate |
| `scripts/test-lid.sh` | The lid helper, without root and without touching the Mac's settings |
| `scripts/memory.sh` | Memory after each kind of use |
| `scripts/package.sh` | The archive, its checksum and the cask, in `build/release` |
| `scripts/build-tinyasr.sh` | Builds `src/tinyasr/libtinyasr.a` again. Needs Rust |
| `scripts/build-tinytranslate.sh` | The same for `src/tinytranslate`, and writes `src/packs.blood` |
| `scripts/art.sh` | Draws the pictures of the README. Needs `uv` and Google Chrome |
| `scripts/site.sh` | Puts [the website](https://blouncher.vlad.wf) together in `build/site`. `--publish` sends it to Netlify, after a release too: the page carries the version and the link to the archive. Needs `uv` |

`swiftc -O scripts/drive.swift -o build/drive` builds a tool for live checks. It presses real keys, so run it only when nobody is using the Mac.

For checks, `BLOUNCHER_DATA=folder` keeps the data apart, `BLOUNCHER_PASTEBOARD=name` uses another clipboard, `BLOUNCHER_SOUND=file` plays a file instead of the microphone, `BLOUNCHER_RELEASES=url` looks for updates elsewhere than on GitHub, `BLOUNCHER_RATES=url` for exchange rates, and `BLOUNCHER_PACKS=url` for the models of TinyTranslate.

## Files

| | |
|---|---|
| `src/main.blood` | State, windows, messages |
| `src/items.blood`, `src/usage.blood` | Apps and commands, search, and what was opened for each query |
| `src/app_names.blood` | What else apps call themselves, read from their own files |
| `src/marks.blood` | Aliases and shortcuts of apps |
| `src/calc.blood`, `src/units.blood` | The calculator: reading a question, units, money |
| `src/when.blood` | Its other half: dates, time and time zones |
| `src/calc_view.blood` | How an answer looks |
| `src/rates.blood` | Exchange rates: fetching them and keeping the last ones |
| `src/places.blood`, `src/zones.blood` | Where a place is and what time it has there. The names come from `swift scripts/zones.swift` |
| `src/lang.blood` | Languages. Every text of the app stands where it is used, in all three |
| `src/pins.blood` | Pinned apps |
| `src/awake.blood` | When staying awake has to end |
| `src/base.blood` | SQLite, called straight from Blood |
| `src/history.blood`, `src/kind.blood` | Clipboard entries, and what kind each one is |
| `src/copies.blood` | What gets into the clipboard history and what doesn't |
| `src/secrets.blood` | What keys and tokens look like |
| `src/clips.blood`, `src/clips_view.blood` | The clipboard screen |
| `src/facts.blood` | What macOS knows about an entry: its file, app, day and language. And opening it |
| `src/cursor.blood` | The cursor in another app: the text before it and what is selected |
| `src/check/copies.blood` | Watches a clipboard the same way, for `scripts/test-clip.sh`. Not in the app |
| `src/work.blood` | Selected text: what the model is told and what becomes of its answer |
| `src/texts.blood`, `src/texts_view.blood` | The history of that, and how both look |
| `src/removal.blood`, `src/removal_view.blood` | Removing an app: where its files may be, which of them are ticked, and the screen for it |
| `src/rows.blood` | A list under headings, for both histories |
| `src/models.blood` | Which models there are and how each is reached |
| `src/ask.blood` | What Claude, Claude Code and `codex app-server` are asked, and what their answers mean |
| `src/tongue.blood`, `src/packs.blood` | TinyTranslate: which files a translation needs, their sums, and which language a text is in |
| `src/check/ask.blood` | Asks stand-ins for them the same way, for `scripts/test-voice.sh` and `scripts/test-tongue.sh`. Not in the app |
| `src/prefs.blood`, `src/prefs_view.blood` | Settings: what there is and how it looks |
| `src/config.blood` | The settings file: reading, checking and writing `config.toml` |
| `src/update.blood`, `src/update.m` | Finding a newer version and putting it in place |
| `src/voice.blood` | Dictation and translation: what each key and event does, and what the model is told |
| `src/pictures.blood` | Icons and thumbnails in video memory |
| `src/mac.blood` | Clocks, screens and launching, called straight from Blood |
| `src/mac.m`, `src/keys.m`, `src/setup.m` | Menu bar, the panel, staying awake, global shortcuts, permissions |
| `src/clip.m` | Watching the macOS clipboard, writing to it, pressing ⌘C and ⌘V, and pictures |
| `src/voice.m`, `src/speech.m`, `src/capsule.m` | Microphone, recognition, the pill |
| `src/ask.m` | Running Claude Code and Codex, sending requests to Claude, and the Keychain |
| `src/fetch.m` | Downloading and checking the models of both |
| `src/ear/ear.c` | A separate process with TinyASR |
| `src/tongue/tongue.c` | A separate process with TinyTranslate. It lives for one text |
| `src/lid/helper.m`, `src/power.c` | The root helper for a closed lid |
| `art/` | The icon, and the pictures of the README |
| `site/` | The website |
| `licenses/` | Of work by others that is in the source. The app carries all of them |

## Releasing

Change the number in `VERSION` and push to `main`. GitHub Actions builds the app, runs the tests, publishes a release with a SHA-256 and a build attestation, and updates `Casks/blouncher.rb`, where Homebrew finds it.

Without a certificate the signature is made anew each time. The app then can't update itself: it takes only a version signed by the team that signed it. So never publish an unsigned release after a signed one. After every update macOS then asks for the permissions again, and staying awake with the lid closed doesn't work. To sign with your own, add two repository secrets: `SIGN_P12`, the certificate with its key in base64, and `SIGN_PASSWORD`. The name in an Apple Development certificate is visible to everyone who downloads the app, and it is often an email address.

## Notes on Blood 0.0.26

- There is no backward compatibility before 1.0, so `scripts/bootstrap.sh` pins the compiler together with its SHA-256.
- A buffer may be freed right after its last use (#717). Keep memory that C holds for longer with `defer keep(v)`.
- Warnings in C files are errors.
- A package used by name has to be in `deps` of `src/package.blood`, even if another one there brings it along.
- Translucent colors are blended in linear light: use about a quarter of the usual alpha.
- The `ui` package refuses when macOS asks to quit, which blocks shutting down. `mac.m` replaces that answer.
- An open `overlay` takes the keys from the field below it. Declare them again with `v.key`.
- Only the topmost node with `on_input` gets the scroll wheel. It isn't passed on to the parent.
- The `ui` package matches a shortcut by the letter in the current layout. `keys.m` puts the Latin one there.
- The compiler's cache can't be inside a git repository.
- `src/base.blood`, `src/ask.blood`, `src/copies.blood`, `src/facts.blood`, `src/cursor.blood`, `src/mac.blood`, `src/places.blood` and `src/rates.blood` call macOS straight from Blood, through the `objc` package. A selector, class or C function has to be listed in `ffi.symbols` in `src/package.blood`.
- Check `src/main.blood`, not the whole workspace: that also checks the `objc` package, which refuses by design.
- A block that keeps a `str` passes `check` and `test`, but not a release build. Keep a retained `NSString` instead.
