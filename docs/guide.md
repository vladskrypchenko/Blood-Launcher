# Guide

## Let it paste

Without this permission Blouncher only copies, and you press <kbd>⌘</kbd> <kbd>V</kbd> yourself. The same steps are in **Settings → Permissions**, where a button opens the right place.

On macOS 27.3 or later:

1. Open **System Settings → Privacy & Security → System & App Protection Override**.
2. Press **+** under the list and choose Blouncher.
3. **Override System Protections** lets it paste into every app. **Choose Apps** lets it paste only into those you pick.
4. Press **OK** in every line of the warning, then **Allow System & App Protection Override**.
5. Confirm with Touch ID or your password.

This is a broad permission: it allows an app to control others. Blouncher presses <kbd>⌘</kbd> <kbd>V</kbd>, and for dictation it reads the text before the cursor and the title of the window. **Choose Apps** is the safer choice.

Before macOS 27.3 the pane is called **Accessibility**, and one switch is enough.

## Shortcuts

| Keys | |
|---|---|
| <kbd>⌥</kbd> <kbd>Space</kbd> | Apps and commands |
| <kbd>⌥</kbd> <kbd>V</kbd> | Clipboard history |
| <kbd>⌥</kbd> <kbd>/</kbd> | Dictation |
| <kbd>⌥</kbd> <kbd>.</kbd> | Speak, get English |
| <kbd>⌥</kbd> <kbd>,</kbd> | Speak, get Ukrainian |
| <kbd>⌘</kbd> <kbd>,</kbd> | Settings, while the panel is open |

To change one, click it in the settings and press the new keys. <kbd>⌫</kbd> leaves it without a shortcut, <kbd>Esc</kbd> keeps the old one. Shortcuts that belong to macOS, to Blouncher itself, or exclusively to another app are refused. macOS doesn't tell about the ordinary kind, so then both apps may react.

Shortcuts with <kbd>⌘</kbd> work in any keyboard layout.

## Search

Each launch is remembered together with what you typed. For the same letters, or the first of them, that app comes first next time, and unused ones fade. The last 500 queries are kept.

## Clipboard history

- Recorded: text up to 32,000 characters, images, up to 32 files at a time.
- Not recorded: what an app marks as secret or temporary, as password managers do, and a repeat of the last entry.
- Entries stay for 90 days, or for as long as you choose. Pinned ones stay for good. Only the path of a file is kept.
- <kbd>↵</kbd> pastes, <kbd>⌘</kbd> <kbd>↵</kbd> copies, <kbd>⌘</kbd> <kbd>K</kbd> shows all actions, <kbd>⌘</kbd> <kbd>P</kbd> picks a type, <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>0</kbd> paste the pinned ones.
- A shorter time to keep entries deletes the older ones when you close the settings, not before.

## Dictation and translation

- Tap the shortcut to start, tap it again or press <kbd>↵</kbd> to finish. Or hold it while you speak. <kbd>Esc</kbd> cancels. One recording can last 5 minutes.
- The text goes to the cursor, and your clipboard is put back afterwards. When there is nowhere to type, the text stays on the clipboard.
- Dim words in the pill are a guess that may still change.
- **TinyASR** sends nothing anywhere. Its model, 35 MB, is downloaded once and checked. It takes about 150 MB of memory and quits after an idle minute.
- **Soniox** needs a key and gets the sound while you record.
- **Translation** needs Claude Code, installed and signed in, or a Claude API key. Pick up to ten of 39 languages. Kazakh is not among them: Haiku answered in Russian or Ukrainian about every other time.
- Dictation doesn't start in password fields.

## Staying awake

macOS ignores the usual ways to prevent sleep once the lid is closed. What works is `pmset disablesleep`, and only root can change it. So there is a helper, and macOS asks once whether to allow it, in **System Settings → General → Login Items**.

- The helper can only turn that setting on and off, and it listens only to a Blouncher signed by the same team.
- A session ends with its connection. If either side quits or crashes, sleep is back.
- It checks the time, the battery (10%) and the heat itself, even when the app hangs.
- Before it turns sleep off, it leaves a mark on the disk. After a crash or a restart macOS runs it again, and it cleans up.
- When a session ends with the lid closed, the Mac goes to sleep at once.
- The built-in display is always off while the lid is closed. The Mac itself keeps working.
- This needs a build signed with an Apple Development certificate. A free one will do. Everything else works without it.
