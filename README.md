# Sweep

Tinder for your messy Mac. Your files show up one at a time: left to trash, right to keep. Tiny, native macOS, open source and written in [Blood](https://github.com/anomalyco/blood).

![A photo being dragged to the left, towards the Trash, on a window of coloured glass](docs/hero.png)

- **As fast as your fingers.** Press `←` and `→` without waiting: no press waits for an animation. Forty in a row are done in a third of a second.
- **Your folders.** It starts with Desktop and Downloads. Add or remove any, up to six.
- **Three piles.** Screenshots, other files, and duplicates that are identical byte for byte. The biggest files come first.
- **Nothing is deleted.** Swiping only marks. Files go to the Trash when you press **Move to Trash**, and **Put back** returns them.
- **It never takes the last copy.** Of a set of duplicates, one always stays.
- **Private.** It has no network code.

## Install

1. Download [Sweep.dmg](https://github.com/ricardomoratomateos/sweep/releases/latest/download/Sweep.dmg) (0.7 MB) and drag the app to Applications. It needs an Apple Silicon Mac with macOS 15.2 or newer.
2. Open it. macOS blocks it, because it is not notarized by Apple yet. Go to System Settings, **Privacy & Security**, and click **Open Anyway**. If you would rather not, [build it yourself](#build-it).
3. macOS asks for permission the first time it looks inside a folder.
## Use it

| Key | What it does |
|---|---|
| `←` | Marks the file for the Trash |
| `→` | Keeps it, and does not ask about it again |
| `space` | Looks closer |
| `⌘Z` | Undoes, as many times as you want |

You can also drag the card or use the buttons. Holding a key down counts as one press, so it cannot sweep a whole folder by accident.

Sweep only shows plain files at the top of the folders you choose. Folders, apps, links, hidden files and iCloud files that are not on this Mac are left alone.

## Build it

You need the Xcode Command Line Tools and Blood 0.0.23.

```sh
blood check && blood lint && blood test
./packaging/build_app.sh
```

To try it on made-up files:

```sh
packaging/make_fixtures.sh /tmp/sweep-demo
dist/Sweep.app/Contents/MacOS/sweep --root /tmp/sweep-demo
```

With `--root`, Sweep starts with `DIR/Desktop` and `DIR/Downloads` and keeps its memory in `DIR/.sweep-state`.

## How it is built

- `domain/`: piles, decisions, duplicates and the rules that keep files safe.
- `application/`: the use cases and their ports.
- `infrastructure/`: the bridge to macOS and the words on screen.
- `native/`: AppKit; `native/sweep_mac.h` is the contract.
- `packaging/`: the app bundle, its icon and the made-up files.

## License

[MIT](LICENSE)
