# Sweep

Tinder for your messy Mac. Files show up one at a time: swipe left to trash, right to keep, and finish with the space you freed.

- Three piles: screenshots, other files and byte-identical duplicates.
- Choose which folders it looks at: Desktop and Downloads to start with, up to six.
- Drag the card, or press ← and → as fast as you like: no press waits for an animation. ⌘Z undoes, space looks closer.
- Swiping only marks. Nothing moves until you press **Move to Trash**, and **Put back** restores it.
- Nothing is ever deleted, and the last copy of a duplicate cannot be marked.
- Only plain files at the top of the folders you choose. Folders, apps, links, hidden files and iCloud placeholders are left alone.
- No network code.

## Build

Needs Blood 0.0.23 and the Xcode command line tools.

```sh
blood check && blood lint && blood test
packaging/build_app.sh        # dist/Sweep.app
```

## Try it on made-up files

```sh
packaging/make_fixtures.sh /tmp/sweep-demo
dist/Sweep.app/Contents/MacOS/sweep --root /tmp/sweep-demo
```

With `--root`, Sweep only looks at `DIR/Desktop` and `DIR/Downloads` and remembers kept files in `DIR/.sweep-state`.

## Layout

`domain/` rules, `application/` use cases and ports, `infrastructure/` the Mac adapters and screen text, `native/` the AppKit shim (window, drawing, disk calls).
