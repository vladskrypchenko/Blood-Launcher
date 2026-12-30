# Guide

## Let it paste

Without this permission Blouncher only copies, and you press <kbd>⌘</kbd> <kbd>V</kbd> yourself. The same steps are in **Settings → Permissions**, where a button opens the right place.

On macOS 27.3 or later:

1. Open **System Settings → Privacy & Security → System & App Protection Override**.
2. Press **+** under the list and choose Blouncher.
3. **Override System Protections** lets it paste into every app. **Choose Apps** lets it paste only into those you pick.
4. Press **OK** in every line of the warning, then **Allow System & App Protection Override**.
5. Confirm with Touch ID or your password.

This is a broad permission: it allows an app to control others. Blouncher presses <kbd>⌘</kbd> <kbd>V</kbd>, and it takes the selected text when you press its shortcut. For dictation it reads the text before the cursor and the title of the window. **Choose Apps** is the safer choice.

Before macOS 27.3 the pane is called **Accessibility**, and one switch is enough.

## Shortcuts

| Keys | |
|---|---|
| <kbd>⌥</kbd> <kbd>Space</kbd> | Apps and commands |
| <kbd>⌥</kbd> <kbd>V</kbd> | Clipboard history |
| <kbd>⌥</kbd> <kbd>T</kbd> | Do something with the selected text |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>T</kbd> | Text history |
| <kbd>⌥</kbd> <kbd>/</kbd> | Dictation |
| <kbd>⌥</kbd> <kbd>.</kbd> | Speak, get English |
| <kbd>⌥</kbd> <kbd>,</kbd> | Speak, get Ukrainian |
| <kbd>⌘</kbd> <kbd>,</kbd> | Settings, while the panel is open |
| <kbd>⌘</kbd> <kbd>M</kbd> | Mini mode or full mode, while the panel is open |

To change one, click it in the settings and press the new keys. <kbd>⌫</kbd> leaves it without a shortcut, <kbd>Esc</kbd> keeps the old one. Shortcuts that belong to macOS, to Blouncher itself, or exclusively to another app are refused. macOS doesn't tell about the ordinary kind, so then both apps may react.

Shortcuts with <kbd>⌘</kbd> work in any keyboard layout.

Any app or command can have a shortcut too, see [Aliases and shortcuts of apps](#aliases-and-shortcuts-of-apps).

## The settings file

Everything in the settings window is also in `~/.config/blouncher/config.toml`, for you or an AI agent to edit. Each setting is explained there, with what it can be.

To let an agent do it, press **Settings → General → Copy prompt**, paste that to Claude Code, Codex or another agent that can edit files on this Mac, and add what you want: "open with cmd+space, pin Safari and Telegram, translate into German with opt+g".

- Changes work as soon as the file is saved. A small note on the screen says so.
- With a mistake in the file, the app keeps the settings it had and names the line.
- This checks the file without touching the app. It ends with 1 when something is wrong:

  ```sh
  /Applications/Blouncher.app/Contents/MacOS/Blouncher --check
  ```

- A setting left out is as it comes with the app.
- A change in the window writes the file anew, without your own comments. If the file had a mistake then, it is kept beside as `config.toml.broken`.
- The file may be a link into your dotfiles.
- A shorter `keep_days` deletes older entries at once. In the window they go when you close it.
- API keys and permissions of macOS are not in the file. They are given in the window.

## Updates

The app asks GitHub for the number of the latest version when it starts and when you open the panel, once in six hours at most. A newer one shows an **Update** button beside the search field, <kbd>⌘</kbd> <kbd>U</kbd> on the keyboard. It downloads the version, checks its SHA-256 and that the same team signed it, puts it in place and opens it again. If anything is wrong, the old version stays.

A build of your own that isn't signed with a certificate opens the download page instead. **Settings → General** turns the checking off.

## Search

Each launch is remembered together with what you typed. For the same letters, or the first of them, that app comes first next time, and unused ones fade. The last 500 queries are kept. If you choose another app for the same letters twice in a row, it takes the place of the old one, however long you had the habit.

**Typos.** When nothing has the letters as you typed them, the closest name counts. From four letters on, one may be missing, extra, wrong or swapped with its neighbor, and from eight letters two. This works for names in any alphabet, and for aliases.

**Parts of a name.** The first letters of its words are enough, "vsc" for Visual Studio Code, and so are its words in any order, "code visual".

**The wrong keyboard layout.** "ыфафкш" finds Safari, and "rfkmrekznjh" finds what "калькулятор" does. This is tried only when nothing has the letters as you typed them.

**Other names.** Apps are also found by the names they have in English, Ukrainian, Russian and the first language of your Mac, and by former ones: "ical" finds Calendar. The name that matched stands beside the app.

## Aliases and shortcuts of apps

Call an app what you like: with the alias `terminal`, Ghostty comes up when you type "terminal". Open an app from anywhere with a shortcut of its own, for example <kbd>⌥</kbd> <kbd>G</kbd>. Both work for commands too, up to 32 apps and commands in all.

**Settings → Apps** is a table of all apps and commands, with a column for aliases and one for shortcuts. Those that have any come first, and the field above finds the rest. Several aliases go in one field, with commas between them. Clear the field to remove them. Click a shortcut and press <kbd>⌫</kbd> to remove it.

From the panel, select the app, press <kbd>⌘</kbd> <kbd>K</kbd> and choose **Add alias…** or **Set shortcut…**.

From the third letter of an alias, or when all of it is typed, its app comes first, even before an app with that very name. With one or two letters it is a name like any other. The app keeps its own name as well.

In the settings file these are `[aliases]` and `[app_shortcuts]`:

```toml
[aliases]
"/Applications/Ghostty.app" = ["terminal", "term"]

[app_shortcuts]
"/Applications/Ghostty.app" = "opt+g"
```

## Quitting and removing apps

Select an app and press <kbd>⌘</kbd> <kbd>K</kbd>. **Quit** and **Force quit** are there while it is open. The second doesn't let it save anything.

**Remove…** lists the app together with its own files in `~/Library`: data, caches, settings, logs and what starts by itself. <kbd>Space</kbd> or a click takes a tick off what should stay, <kbd>⌘</kbd> <kbd>⌫</kbd> moves the rest to the Trash, <kbd>Esc</kbd> goes back. An open app is quit first. If it doesn't quit within ten seconds, because it asks whether to save something for example, nothing is moved.

- Files are found by the identifier of the app, such as `com.example.notes`, so nothing of another app gets in by mistake. Folders that only have the same name are listed apart and without a tick, as they may belong to something else.
- With another copy of the app on this Mac, both use the same files, so these have no tick either.
- Everything goes through Finder, and can be put back from the Trash until you empty it. macOS asks once whether Blouncher may control Finder. For an app that belongs to the administrator Finder asks for a password.
- A folder in `~/Library/Containers` stands without a size, as macOS would ask for permission just to measure it.
- Not looked for: what an installer put into `/Library`, helpers that run as root, and `~/Library/Group Containers`, which several apps may share. An app with an uninstaller of its own is better removed with that, and one from Homebrew with `brew uninstall --cask --zap`.
- Apps that are a part of macOS and Blouncher itself have no **Remove…**.

## macOS itself

What macOS can be told to do is in the same list, in all three languages:

- **Sound and music:** volume, mute, play or pause, next and previous track. "volume 40" sets it at once.
- **Screen and sleep:** lock the screen, turn the display off, start the screen saver, put the Mac to sleep, switch dark and light.
- **Apps and disks:** hide other apps, quit all apps, eject all disks, empty the Trash.
- **Wi-Fi** on or off.
- **The session:** restart, shut down, log out.

Emptying the Trash and quitting all apps ask first. Before a restart, a shutdown and a logout macOS asks itself.

Some of these need a permission. The music keys need the one for [pasting](#let-it-paste). For the Trash and for the end of a session macOS asks once whether Blouncher may control Finder or the login window. If you said no, the switch is in **System Settings → Privacy & Security → Automation**.

The pages of System Settings are in the list too, 36 of them: type "bluetooth", "displays" or "login items". They also answer to what is on them, so "resolution" finds Displays.

With one or two letters typed, apps come before all of these. Each can be pinned and have an alias or a shortcut. **Settings → Apps** has them under **macOS**.

## Mini mode

The panel is only a rounded search field. It unfolds as you type, with as much room as the answer needs, and folds again when the field is empty. <kbd>↓</kbd> shows the list without typing, <kbd>↑</kbd> from its first row puts it away. The keys of pinned apps work while it is folded.

<kbd>⌘</kbd> <kbd>M</kbd> in the panel switches the mode. So do **Settings → General**, the menu of the drop, the command **Mini mode**, and `mini_mode` in the settings file.

## Calculator

The answer stands above the apps while you type. <kbd>↵</kbd> copies it, <kbd>⌘</kbd> <kbd>↵</kbd> pastes it into the app you came from, <kbd>↓</kbd> goes on to the apps. Copied answers are in the clipboard history. It understands English, Ukrainian and Russian, whatever the language of the app.

- **Arithmetic:** `+ - * / ^`, brackets, `mod`, `5!`, `2(3 + 4)`, `10k`, `3 million`. Whole numbers are exact, however long: `2^64`. A fraction is shown beside a long decimal: `1/3 + 1/4` is also 7/12.
- **Functions:** `sqrt`, `cbrt`, `sin` and the others, `ln`, `log`, `round`, `min`, `max`, `sum`, `average`, `median`, `gcd`, `lcm`, `ncr`. Angles are in radians, or in degrees with `°`.
- **Percent:** `20% of 350`, `100 + 20%`, `30 is what % of 120`, `from 100 to 150 in %`, `20% off 80`, `15% tip on $45`.
- **Everyday:** `5 gb at 100 mbps`, `100 km at 60 km/h`, `10 km in 50 min`, `$120 split 4 ways`.
- **Number systems:** `255 to hex`, `0xff + 1`, `10 to base 7`, `1/3 to 2 dp`, `0.75 as fraction`.
- **Units:** length, area, volume, weight, time, speed, temperature, data, fuel, energy, power, pressure, force, frequency, electricity. `5 ft 3 in to cm`, `100 mb / 20 mbps`, `how many feet in a mile`, `12 px to rem`. A unit alone becomes its usual counterpart: `72 f`.
- **Money:** about 340 currencies, cryptocurrencies among them. `100 usd to uah`, `$20 + €5`. An amount alone becomes the money of your region. Rates are those of the day, shown with the answer. Without internet the last ones stay.
- **Dates:** `today + 90 days`, `in 2 weeks`, `3 days before christmas`, `next friday`, `25.08.2027`, `days until 25 aug`, `days between 1 mar and 1 apr`, `10 business days from now`, `week number`, `last day of february 2028`, `born 14 may 1990`. Holidays are not counted.
- **Time:** `9:15 to 17:45`, `now + 90 min`, `1h 30m`, `unix 1735689600`.
- **Places:** `tokyo`, `time in tokyo`, `time difference between london and tokyo`, `5pm london in kyiv`, `17:00 to new york`, `time in utc+3`.

Dates, separators and the 12 or 24 hour clock follow the region of macOS.

## Pinned apps

- <kbd>⌘</kbd> <kbd>.</kbd> pins the selected app or command, and lets it go again. Up to nine stay on top, above what you open most.
- <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>9</kbd> open them, whatever is typed in the field.
- <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>↑</kbd> and <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>↓</kbd> change their order. <kbd>⌘</kbd> <kbd>K</kbd> or a right click shows all actions.

## Menu bar

The icon can be hidden in **Settings → General**. The icon beside the search field is the same one, and opens the same menu.

## Selected text

- Select text in any app and press <kbd>⌥</kbd> <kbd>T</kbd>. A panel opens beside it and translates the text at once. If it already is in that language, it goes into the next one from your dictation languages.
- Or write what to do with it: "make a Telegram post out of this", "shorter", "what does it want from me?". The next request is about the last answer.
- <kbd>↵</kbd> pastes the answer over the selection, <kbd>⌘</kbd> <kbd>↵</kbd> copies it. <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>3</kbd> translate, and **⋯** has the other languages. <kbd>↑</kbd> brings back older requests.
- Without a selection the request stands on its own.
- If you leave while a request is running, it goes on, and the answer waits in the text history.
- Text of password fields is never taken. When an app doesn't tell what is selected, Blouncher presses <kbd>⌘</kbd> <kbd>C</kbd> there and puts your clipboard back.
- **Text history** keeps every answer with its source, as long as the clipboard history does. <kbd>↵</kbd> pastes, <kbd>⌘</kbd> <kbd>O</kbd> goes on with one.

## Models

Choose them in **Settings → Dictation** for translations and in **Settings → Selected Text** for requests. A fast one suits translations: Claude Haiku 5.5 unless you change it. Requests go to Claude Sonnet 5.6.

- **Claude** works through Claude Code with your subscription, or with an API key.
- **ChatGPT** works through Codex with your subscription. It is a part of the ChatGPT app, or can be installed apart. The list shows the models of your account.
- **TinyTranslate** translates on this Mac, both speech and selected text: free, without the internet, in about a tenth of a second. It can't do requests. See below.
- Your instructions, plugins and tools in Claude Code and Codex are left out, and nothing is saved there.

## Clipboard history

- Recorded: text up to 32,000 characters, images, up to 32 files at a time.
- Not recorded: what an app marks as secret or temporary, as password managers do, and a repeat of the last entry.
- Not recorded either: text with an API key, a token or a private key in it, such as those of OpenAI, Anthropic, GitHub, AWS, Google, Stripe, Slack or a Telegram bot. Pasting it works as ever. Passwords can't be told from other words, so they are kept unless the app marks them. **Settings → Clipboard → Skip secrets** turns this off. Entries from before stay until you delete them.
- **Apps you choose** are left out altogether: **Settings → Clipboard → Never keep what is copied in**, or `skip_apps` in the settings file.
- Entries stay for 90 days, or for as long as you choose. Pinned ones stay for good. Only the path of a file is kept.
- <kbd>↵</kbd> pastes text as it was copied, with its fonts, colors and links, and the app you paste into takes what it can. <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>↵</kbd> pastes the words alone. **Settings → Clipboard → Paste without formatting**, or `plain_text` in the settings file, turns the two around. Formatting over 512 KB is not kept, and an edited entry has none.
- <kbd>⌘</kbd> <kbd>↵</kbd> copies, <kbd>⌘</kbd> <kbd>K</kbd> shows all actions, <kbd>⌘</kbd> <kbd>P</kbd> picks a type, <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>⌘</kbd> <kbd>0</kbd> paste the pinned ones.
- <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>V</kbd> is **Paste as…**, a list of the other forms the text can take: UPPERCASE, lowercase, Like in a sentence, camelCase, snake_case, one line, sorted lines, no repeated lines, tidy JSON, a link without its tracking, Base64 and URL encoding both ways, a color as HEX, RGB or HSL. Only those that change something are shown. The entry itself stays as it is.
- <kbd>Space</kbd> shows a picture or a file large, while the search field is empty. So does a click on its preview. <kbd>Space</kbd> or <kbd>Esc</kbd> closes it.
- A shorter time to keep entries deletes the older ones when you close the settings, not before.

## Dictation and translation

- Tap the shortcut to start, tap it again or press <kbd>↵</kbd> to finish. Or hold it while you speak. <kbd>Esc</kbd> cancels. One recording can last 5 minutes.
- The text goes to the cursor, and your clipboard is put back afterwards. When there is nowhere to type, the text stays on the clipboard.
- Files that an app has only promised, as Photos does, could not be put back. While they are on the clipboard, up to 1,000 characters in one line are typed instead of pasted.
- Dim words in the pill are a guess that may still change.
- **TinyASR** sends nothing anywhere. Its model, 35 MB, is downloaded once and checked. It takes about 150 MB of memory and quits after an idle minute.
- **Soniox** needs a key and gets the sound while you record.
- **Translation** needs [a model](#models). Pick up to ten of 39 languages. Kazakh is not among them: Haiku answered in Russian or Ukrainian about every other time.
- **TinyTranslate** is chosen like any other model. Its files are downloaded once and checked: about 47 MB for the first pair of languages, and up to 18 MB for each further one.
- It keeps links, addresses, code and line breaks. But it translates what was said, fillers and corrections included, and doesn't know which app you write in. It is weaker with slang and jargon than Claude or ChatGPT, and from Ukrainian into English than from Russian.
- It has to be told the language of the text. macOS works that out, which can go wrong with a word or two.
- Dictation doesn't start in password fields.

## Staying awake

macOS ignores the usual ways to prevent sleep once the lid is closed. What works is `pmset disablesleep`, and only root can change it. So there is a helper, and macOS asks once whether to allow it, in **System Settings → General → Login Items**.

- Quitting, restarting or updating Blouncher doesn't forget it: opened again, it goes on for as long as you chose. Between the two the Mac may sleep.
- The helper can only turn that setting on and off, and it listens only to a Blouncher signed by the same team.
- A session ends with its connection. If either side quits or crashes, sleep is back.
- If the helper does not answer, or a session ends because of heat or the battery, a note says so at once, and the menu keeps it.
- It checks the time, the battery (10%) and the heat itself, even when the app hangs.
- Before it turns sleep off, it leaves a mark on the disk. After a crash or a restart macOS runs it again, and it cleans up.
- When a session ends with the lid closed, the Mac goes to sleep at once.
- The built-in display is always off while the lid is closed. The Mac itself keeps working.
- This needs a build signed with an Apple Development certificate. A free one will do. Everything else works without it.

## Motion

Windows and lists move a little as they change. With **Reduce motion** on in the settings of macOS they only fade.
