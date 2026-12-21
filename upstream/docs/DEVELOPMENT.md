# Developing PentaxUtility

How the code is laid out, how to build it and how to run the tests. The [README](../README.md) is for people using the app.

## Build

You need the Xcode Command Line Tools (or full Xcode).

```sh
bash scripts/make-dmg.sh              # Apple silicon
bash scripts/make-dmg.sh universal    # Apple silicon and Intel (needs full Xcode)
bash scripts/make-dmg.sh both
```

This builds `build/PentaxUtility.app` (ad-hoc signed) and `build/PentaxUtility-<version>-AppleSilicon.dmg` or `-Universal.dmg`, named after the version in `Resources/Info.plist`. The universal build goes in `.build-universal`, apart from the Apple silicon build in `.build`, since switching architectures in one build folder can break the next build. `DRY_RUN=1` prints which DMGs would be made. To build only the app, run `bash scripts/build-app.sh`, or `ARCHS="arm64 x86_64" bash scripts/build-app.sh` for a universal app. The first build compiles LibRaw (in `ThirdParty/LibRaw`) as well, so it takes a few minutes longer than later ones. The build writes source file names without their folders and strips the debugger's list of object files, so the app holds no folder path from the Mac that built it (no `/Users/<name>/`); it says so at the end, or warns if any are left.

## Tests

```sh
swift run RunTests
```

They include a full connect, shoot and download run against a simulated camera, the focus check, dark frame and fine-tune shots, the Camera Info reads, the shutter count reader, the histogram and peaking, the hot pixel and dust finders, the health log's summary and CSV, the sharpness measure and the Pixel Shift merge, and the viewer's folder logic. They are a small program rather than `swift test`, because `swift test` needs XCTest, which comes only with full Xcode, not with the Command Line Tools.

To try a build with a camera, follow [TESTING.md](TESTING.md).

## How it's laid out

- `Sources/PTPKit`: the camera protocol and the tethering loop from PentaxTether, plus the side shots, camera info and clock commands the tools use. Foundation only, tested with a simulated camera (`Tests/PTPKitTests`, run by `swift run RunTests`). [docs/PROTOCOL.md](PROTOCOL.md) lists each command.
- `Sources/CameraKit`: finding and opening the camera (`CameraBrowser`), sending commands through ImageCaptureCore (`ICCTransport`), and the log files.
- `Sources/ImageKit`: the viewer's folder logic (which files are photos, when a file has finished copying, RAW+JPEG pairs), tested in `Tests/ImageKitTests`. It also holds the live view analysis (histogram, peaking), the maker note reader for the shutter count, the hot pixel and dust finders, the health log's summary and CSV, the sharpness measure, the Pixel Shift merge and the star size measure.
- `Sources/ToolKit`: the tools' work without their screens, shared with other apps built on this engine: reading photos into pixels for measuring (`PhotoPixels`), the body ID key (`BodySalt`), Hot Pixel Check's measuring, comparing and history (`HotPixelCheck`), and a camera connection for apps without the viewer (`CameraLink`). The session log (`FileLog`) is named after the app it runs in, from its bundle's name, so another app's log goes to its own `~/Library/Logs/<app>` folder. PTPKit, CameraKit, ImageKit and ToolKit are also library products, so another package can depend on them; a fix made here reaches every app on the engine.
- `ThirdParty/LibRaw`: LibRaw 0.22.3, unchanged, for reading the frames of Pixel Shift files. `ThirdParty/LibRawBridge` is the small C interface the app calls it through.
- `Sources/PentaxUtility`: the app.
  - `App/`: the app, its settings, the sidebar and the list of tools.
  - `Camera/CameraSession.swift`: the one object that owns the camera connection, so only one thing sends commands at a time. Every tool goes through it.
  - `Tools/`: one folder per tool (`Tether/`, `LiveView/`, `CameraInfo/`, `HotPixels/`, `DustCheck/`, `HealthLog/`, `AFFineTune/`, `FilmScan/`, `FocusStack/`, `LensTest/`, `PixelShift/`, `StarFocus/`), and `Shared/` for the preview helper and series folders.
  - `Viewer/`: the viewer window, folder watching and image decoding.
- `docs/screenshots/`: one screenshot per tool, used in the README.

