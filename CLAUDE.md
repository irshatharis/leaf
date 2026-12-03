# Leaf

A personal fork of [Notebook](https://github.com/lukaskaibel/notebook) by Lukas Kaibel, trimmed for speed, low memory
and a minimal window. A Mac app, and an iPhone app with the Mac's features where a phone can use them (no iPad).
GPL-3.0, like upstream.

## Priorities

Performance, low memory (the app stays open all day), less UI, less code. When in doubt, delete.

## Build and check

- `Tools/build.sh` builds Release and installs `/Applications/Leaf.app` plus the `leaf` CLI. `--no-install` only builds.
- `Tools/release.sh` builds `build/release/Leaf-<version>.dmg` and its SHA-256 for download. The `leaf` CLI ships in the
  app as `Contents/Helpers/leaf`, and Leaf > Install Command Line Tool… links it from `/usr/local/bin`.
- `Tools/measure.sh build/Build/Products/Release/Leaf.app` reports time to first window, footprint and idle CPU on
  `~/vaults/irsh-world`. Run it before and after any change that could cost memory or launch time.
- `Tools/build-ios.sh` builds the iPhone app in Release, signs it with your Apple ID's team and installs it on the
  connected iPhone. `--simulator` only builds for the Simulator, into `build/ios-sim`.
- `Tools/measure-ios.sh [folder] [runs]` launches that Simulator build on a copy of `~/vaults/irsh-world` and reports
  the median time to the first frame and to today's note on screen. Run it before and after any iPhone change that
  could cost launch time; it must not regress.
- Xcode 27 is required. Scripts set `DEVELOPER_DIR` to `/Applications/Xcode.app` themselves.

## Keeping up with upstream

`upstream` is lukaskaibel/notebook. Internal names (`NotebookKit`, `Notebook.xcodeproj`, type names) stay as they are
so upstream merges stay small. Only user-visible text says Leaf.
