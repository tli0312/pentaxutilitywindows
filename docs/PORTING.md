# Keeping the Windows version in step with the Mac app

The Mac app's code is copied, unchanged, into `upstream/`. `upstream/UPSTREAM.lock`
names the Mac release it came from. The Windows version's number matches the
Mac version it is built from.

## When the Mac app has a new release

1. Copy the Mac repository's `Sources/PTPKit`, `Sources/ImageKit`, the shared
   `Sources/ToolKit` files, `Sources/PentaxUtility` (read only, for porting),
   `Tests`, `ThirdParty` and the licence and changelog into `upstream/`, and
   update `UPSTREAM.lock`.
2. Build and run the tests on GitHub (the "Windows build" workflow). PTPKit,
   ImageKit and the tests compile from `upstream/` as they are, so a change
   there needs nothing more.
3. For each changed file under `upstream/Sources/PentaxUtility`, make the
   same change in its Windows counterpart:

| Mac file | Windows file |
|---|---|
| `Camera/CameraSession.swift` | `Sources/AppCore/Session.swift` |
| `Tools/<Tool>/<Tool>Model.swift` | `Sources/AppCore/Tools/<Tool>Model.swift` |
| `Tools/<Tool>/<Tool>Tool.swift` (the view) | `app/PentaxUtility/Pages/<Tool>Page.cs` |
| `Viewer/*.swift` | `Sources/AppCore/Viewer/*.swift` and `app/PentaxUtility/Viewer/ViewerWindow.cs` |
| `ToolKit/PhotoPixels.swift` (Core Image) | `Sources/ToolKit/PhotoPixels.swift` (LibRaw and stb) |
| `CameraKit` (ImageCaptureCore) | `Sources/CameraKitWin` and `Sources/WPDBridge` (WPD) |
| `App/AppSettings.swift`, `UserDefaults` | `Sources/AppCore/AppSettings.swift`, `Defaults.swift` |
| `ThirdParty/LibRawBridge/LibRawBridge.cpp` | `Sources/ImagingBridge/RawFrames.cpp` (opens files by their UTF-16 path) |

4. Change the `<Version>` in `app/PentaxUtility/PentaxUtility.csproj` and
   `CoreInfo.engineVersion` to the new Mac version.
5. Add the Mac's new camera test steps that touch Windows to
   `docs/TESTING-WINDOWS.md`.

## Making a release

Push a tag `vX.Y.Z` (the Mac version). The workflow builds the installer and
the zip; attach them to a GitHub release by hand after testing.

## What differs from the Mac, on purpose

- USB goes through Windows Portable Devices, Windows' own camera driver, with
  Pentax's vendor commands sent as MTP extension commands. No driver is
  installed.
- RAW files are read with LibRaw (Pixel Shift used LibRaw on the Mac too);
  other pictures with stb_image. The Mac used Core Image and ImageIO.
- TIFF files are written by the app's own 16-bit LZW writer, with an sRGB
  profile made in code.
- Folder watching polls the folder (0.2 s while photos arrive, 0.6 s when
  quiet), where the Mac used FSEvents.
- Settings live in `%APPDATA%\PentaxUtility\defaults.json`; logs and caches
  under `%LOCALAPPDATA%\PentaxUtility`.
