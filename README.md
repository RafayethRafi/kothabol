<p align="center"><img src="docs/icon.png" width="128" alt=""></p>
<h1 align="center">Kothabol</h1>
<p align="center"><b>Speak, and it is written.</b><br>Free dictation for the Mac, in any app, without the internet. English and বাংলা first.</p>

*Kotha bol* (কথা বল) is Bangla for "speak".

Hold **right ⌘**, say something, let go. Your words appear where the cursor is.

<p align="center"><img src="docs/pill-en.png" width="96" alt="The indicator while listening to English"> <img src="docs/pill-bn.png" width="96" alt="The indicator while listening to Bangla"></p>

- **Private.** Speech is recognized on your Mac. There is no account, no tracking and no server.
- **Small.** The app is about 2 MB, and each language about 35 MB.
- **Out of the way.** A menu bar icon, and a tiny indicator only while you speak.
- **All at once, or as you speak.** The text appears when you let go or, if you switch on *Write while I speak*, sentence by sentence.
- **Careful with your things.** The clipboard is put back as it was, one Undo removes a dictation (or one sentence, if you write while you speak), and nothing is ever written into password fields.

## Install

You need a Mac with Apple silicon and macOS 14.4 or later.

1. Download `Kothabol-….dmg` from the [latest release](https://github.com/RafayethRafi/kothabol/releases/latest), open it and drag Kothabol to Applications.
2. Open Kothabol. macOS warns that it could not verify the app, because it is not registered with Apple, which costs money every year. **Click Done, not Move to Trash.**
3. Open **System Settings > Privacy & Security**, scroll down to Security, and click **Open Anyway**.
4. Kothabol opens and leads you through the rest: it asks for the microphone and for the permission to write in other apps (*Accessibility*, one switch in the settings), and downloads a language.

Or with [Homebrew](https://brew.sh): `brew install --cask rafayethrafi/tap/kothabol`. Step 3 is needed there too.

**macOS 27.3 and later** call the second permission *System & App Protection Override*. macOS does not ask for it: add Kothabol with the + button.

## Use

| | |
|---|---|
| Hold right ⌘ | dictate until you let go |
| Tap right ⌘ | start; tap again to stop |
| Escape | cancel: nothing is written |
| ⌃⌥L | next language, also in the middle of a dictation |

Open Kothabol from Applications, or from its menu bar icon, to see what you dictated and to change things. macOS hides menu bar icons when there are too many; opening the app always works.

Shortcuts, microphone, names and rare words, replacements ("my address" becomes your address), spoken commands and the removal of "um" are in the same window.

For Bangla with some English words in it, use Bangla.

### If Kothabol is gone from Applications

*Move to Trash* in the warning of macOS removes it. Install it again and click *Done* the next time. With Homebrew, use `brew reinstall --cask rafayethrafi/tap/kothabol`: `brew install` believes that it is still there.

### If the text does not appear

It is never lost: the indicator offers to copy it, and it is in the history. Common reasons:

- You clicked somewhere else while speaking. Kothabol does not write into another field than the one where you began.
- Terminal has *Secure Keyboard Entry* switched on. It then accepts no text from other apps.
- After an update the permission is switched on but does not work: remove Kothabol from the list and add it again.

## Privacy

- Sound is kept in memory while it is recognized, and never saved.
- The network is used for one thing: downloading a language from [Hugging Face](https://huggingface.co/TelegramMessenger/TinyASR) when you click Download. Each file is compared with a checksum that is part of the app.
- The history is a file on your Mac that only your user can read. It is deleted after 30 days; you can change that, delete it at once, or keep none.
- What you say is never written to a log.

## Known limits of version 0.1

- It makes mistakes, as every speech recognition does. Read before you send.
- Tested on one Mac, with an M3 and macOS 26.6. Macs with Intel processors are not supported.
- Live captions and other languages than English and Bangla are not finished.

## Build it yourself

With Apple's Command Line Tools and [Rust](https://rustup.rs) 1.87 or later:

```sh
Scripts/make_app.sh      # build/Kothabol.app
Scripts/make_dmg.sh      # dist/Kothabol-….dmg
Scripts/test.sh          # tests; with KOTHABOL_TEST_MODELS=FOLDER also those that need the models
python3 Scripts/update_engine.py   # compares the engine's source with the original
```

## Thanks

Kothabol stands on [TinyASR](https://github.com/dkaraush/tinyasr) and its authors, who made speech recognition this small and good. All credits are in [NOTICE.md](NOTICE.md).

License: [Apache 2.0](LICENSE)
