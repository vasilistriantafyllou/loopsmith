# Loopsmith

A native Mac app that records part of your screen, lets you edit it frame by frame, and exports a small GIF, MP4 or set of PNGs.

**[Website](https://vasilistriantafyllou.github.io/loopsmith/)** · **[Download](https://github.com/vasilistriantafyllou/loopsmith/releases/latest)**

![The Loopsmith editor](docs/screenshot.jpg)

## Features

- Record a dragged area, a window or a whole screen, at 5 to 50 fps, with pause
- Window recording leaves out other apps that cover the window, and follows it when it moves
- Choose the exact area size and the width to save at, or pick a preset
- Click highlights, and optional key labels (shortcuts only, or everything)
- Delete, trim, duplicate, reverse, yo-yo, retime, crop, resize, add text, undo
- Exact GIF size before export, with an optional size limit
- Open existing GIFs, videos and images; save `.loopsmith` projects
- ⇧⌘7 starts and stops recording from any app

## Install

Needs macOS 14 or later, on Apple Silicon or Intel.

Download the zip, unzip it and move the app to Applications. The build isn't notarized by Apple, so macOS blocks the first launch. To run it anyway, choose **Open Anyway** in System Settings › Privacy & Security.

Permissions: **Screen Recording** is required. **Input Monitoring** is only needed to show keys.

## Build

Needs Xcode; there are no other dependencies.

```bash
Scripts/build-app.sh        # build/Loopsmith.app
swift test                  # engine tests
Scripts/package-release.sh  # universal zip in dist/
```

`Sources/LoopsmithCore` is the engine (frames, edits, GIF encoder, import and export). `Sources/Loopsmith` is the app.

## Status

Early version. Not yet tested in real use: right-click rings, multi-monitor recording, PNG export from the app, long or full-Retina recordings, and the Intel build.

## License

[MIT](LICENSE). Made by Vasilis Triantafyllou.
