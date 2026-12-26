# Building

`scripts/build.sh` downloads the compiler, checks, tests, builds and signs `build/Blouncher.app`. It needs macOS 26 and the Xcode Command Line Tools.

## Scripts

| | |
|---|---|
| `scripts/build.sh` | Everything above |
| `scripts/test-voice.sh` | Dictation, translation and typing. No microphone, keys or paid requests. Needs `bun`, and downloads the 35 MB speech model the first time |
| `scripts/test-clip.sh` | Recording and pasting, on a clipboard of its own |
| `scripts/test-lid.sh` | The lid helper, without root and without touching the Mac's settings |
| `scripts/memory.sh` | Memory after each kind of use |
| `scripts/package.sh` | The archive, its checksum and the cask, in `build/release` |
| `scripts/build-tinyasr.sh` | Builds `src/tinyasr/libtinyasr.a` again. Needs Rust |
| `scripts/art.sh` | Draws the pictures of the README. Needs `uv` and Google Chrome |

`swiftc -O scripts/drive.swift -o build/drive` builds a tool for live checks. It presses real keys, so run it only when nobody is using the Mac.

For checks, `BLOUNCHER_DATA=folder` keeps the data apart, `BLOUNCHER_PASTEBOARD=name` uses another clipboard, and `BLOUNCHER_SOUND=file` plays a file instead of the microphone.

## Files

| | |
|---|---|
| `src/main.blood` | State, windows, messages |
| `src/items.blood`, `src/usage.blood` | Apps and commands, search, and what was opened for each query |
| `src/lang.blood` | Languages. Every text of the app stands where it is used, in all three |
| `src/awake.blood` | When staying awake has to end |
| `src/history.blood`, `src/kind.blood` | Clipboard entries in SQLite, and what kind each one is |
| `src/clips.blood`, `src/clips_view.blood` | The clipboard screen |
| `src/prefs.blood`, `src/prefs_view.blood` | Settings: what there is, how it is stored in `settings.txt`, how it looks |
| `src/voice.blood` | Dictation and translation: what each key and event does, and what Claude is told |
| `src/pictures.blood` | Icons and thumbnails in video memory |
| `src/mac.m`, `src/keys.m`, `src/setup.m` | Menu bar, launching, global shortcuts, permissions |
| `src/clip.m`, `src/db.c` | The macOS clipboard, pasting, SQLite |
| `src/voice.m`, `src/speech.m`, `src/claude.m`, `src/capsule.m` | Microphone, recognition, translation and the Keychain, the pill |
| `src/ear/ear.c` | A separate process with TinyASR |
| `src/lid/helper.m`, `src/power.c` | The root helper for a closed lid |
| `art/` | The icon, and the pictures of the README |

## Releasing

Change the number in `VERSION` and push to `main`. GitHub Actions builds the app, runs the tests, publishes a release with a SHA-256 and a build attestation, and updates `Casks/blouncher.rb`, where Homebrew finds it.

Without a certificate the signature is made anew each time. After every update macOS then asks for the permissions again, and staying awake with the lid closed doesn't work. To sign with your own, add two repository secrets: `SIGN_P12`, the certificate with its key in base64, and `SIGN_PASSWORD`. The name in an Apple Development certificate is visible to everyone who downloads the app, and it is often an email address.

## Notes on Blood 0.0.23

- There is no backward compatibility before 1.0, so `scripts/bootstrap.sh` pins the compiler together with its SHA-256.
- A buffer may be freed right after its last use (#717). Keep memory that C holds for longer with `defer keep(v)`.
- Warnings in C files are errors.
- Translucent colors are blended in linear light: use about a quarter of the usual alpha.
- The `ui` package refuses when macOS asks to quit, which blocks shutting down. `mac.m` replaces that answer.
- An open `overlay` takes the keys from the field below it. Declare them again with `v.key`.
- Only the topmost node with `on_input` gets the scroll wheel. It isn't passed on to the parent.
- The `ui` package matches a shortcut by the letter in the current layout. `keys.m` puts the Latin one there.
- The compiler's cache can't be inside a git repository.
