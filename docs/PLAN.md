# PentaxUtility for Windows: port plan

As of 20 December 2026, based on the Mac app at version 1.0.2 (commit `ea5ff7d`, 18 December 2026).

## Summary and recommendation

Build PentaxUtility for Windows as a native WinUI 3 app (C#) on top of the Mac app's own Swift camera engine, compiled for Windows. About 7,000 lines of the Mac code (the camera protocol, the tethering loop, every measuring algorithm and the Pixel Shift merge) carry over unchanged, together with their 3,600 lines of tests and LibRaw. What has to be new on Windows is the USB transport (Windows Portable Devices, with no driver to install), RAW and image decoding (LibRaw and the Windows Imaging Component instead of Apple's RAW engine), the tool screens, and the installer.

The rough effort is 13 to 17 weeks to a public beta in six milestones. The first milestone is a one to two week spike that proves a Pentax body answers Pentax's own USB commands through Windows' built-in camera driver. Everything else depends on that answer.

All twelve tools, the viewer and the camera features stay exactly as on the Mac. The window keeps the same layout: a sidebar of tools in three groups, the tool on the right, and a separate viewer window.

## What the Mac app is made of

PentaxUtility 1.0.2 is a Swift 5.9 package for macOS 14 and later, licensed GPLv3. It has about 18,600 lines of Swift in five modules, plus LibRaw 0.22.3 (LGPL 2.1) for Pixel Shift files.

| Module | Lines | What it does | Apple-only parts | On Windows |
| --- | --- | --- | --- | --- |
| PTPKit | 2,654 | PTP and Pentax vendor commands, the tethering engine, downloads, side shots, clock, status block. Talks to the camera through a `PTPTransport` protocol. | None (Foundation only) | Reused unchanged |
| ImageKit | 3,536 | Folder and RAW+JPEG logic, maker notes (shutter count), hot pixel and dust finders, health log, slanted-edge MTF50, star size, Pixel Shift merge, negative conversion, live view histogram and peaking | `CryptoKit` HMAC for body IDs | Reused unchanged, with a small CryptoKit stand-in built on swift-crypto |
| ToolKit | 1,287 | Reading photos into pixels for measuring, Hot Pixel Check history, saved test runs, shot files, body ID key, a camera connection for other apps | `PhotoPixels` (Core Image RAW engine, ImageIO); `CameraLink` (ImageCaptureCore, Combine) | Four files reused unchanged; `PhotoPixels` rewritten on LibRaw and WIC; `CameraLink` replaced by the Windows camera session |
| CameraKit | 464 | Finding the camera, opening a session, sending raw PTP through ImageCaptureCore, log files | All of it (ImageCaptureCore) | Rewritten on Windows Portable Devices (WPD) with the same public API |
| PentaxUtility (app) | 10,645 | SwiftUI main window, 12 tools (a model and a view each), the AppKit viewer window, folder watching (FSEvents), camera session | SwiftUI, AppKit, Swift Charts, FSEvents, Core Image, SF Symbols | Models (3,900 lines) and the camera session (800 lines) ported to Swift file by file; views (4,500 lines) rebuilt in WinUI 3 |
| Tests | 3,622 | `swift run RunTests`: a simulated camera for full connect, shoot and download runs, plus the image algorithms | None (own mini test runner, no XCTest) | Run unchanged on Windows in CI |

The camera protocol is documented in `docs/PROTOCOL.md` and the camera test checklist in `docs/TESTING.md`; both carry over.

## Feature inventory mapped to Windows

| Tool or feature | Shared code reused | Windows-specific work |
| --- | --- | --- |
| Tether and interval timer | TetherEngine, exposure controls, download, file naming | Screen; folder picker; "Show in Explorer" |
| Viewer window | Session and RAW+JPEG folder logic | New window with zoom, full screen, info bar, right-click menu; JPEG and RAW preview decoding; folder watching with `ReadDirectoryChangesW` |
| Live View | Live view analysis (histogram, peaking), focus commands | Screen with grid, histogram, peaking overlay, focus check box, arrow-key focus |
| Film Scanning | Negative conversion, film base finder | RAW read through LibRaw with the tone curve off; 16-bit LZW TIFF writer; screen |
| Focus Stacking | Focus moves, shot sequencing, sharpness check | Screen; "Choose Stacking App" and "Open RAW/JPEG" with Windows apps |
| Pixel Shift | Pixel Shift merge, motion mask, K-3 III link fix | LibRaw bridge as on Mac; TIFF writer; preview; screen |
| Camera Info | Battery, cards, firmware, clock, maker notes reader | Screen; drop and choose a photo |
| Hot Pixel Check | Finder, comparison, history | `PhotoPixels` on LibRaw; history folder under `%APPDATA%` |
| Sensor Dust Check | Dust finder, grades, history | `PhotoPixels` on LibRaw in linear light; map and flip view |
| Camera Health Log | Health log summary and CSV, body IDs | Screen; CSV export |
| Star Focus Meter | Star measure, sweep and curve fit | Screen with box drawing and chart |
| AF Fine-Tune Helper | Fine-tune series runs and measuring | Screen with chart |
| Lens Test | Slanted-edge MTF50, falloff, saved runs | Printable chart PDF (Windows print to PDF or a PDF writer); screen with chart; CSV |
| Camera connection | Vendor mode, basic mode, full-card probe, auto reconnect | WPD device arrival and removal; raw PTP through WPD; logs under `%LOCALAPPDATA%\PentaxUtility\Logs` |
| Settings, About, licences | App settings keys | Settings stored per user; About window with the same credits; licence files beside the app |

Mac terms map to Windows ones: ⌘ becomes Ctrl, ⌥ becomes Alt, Finder becomes Explorer, `~/Library/Logs` and `~/Library/Caches` become folders under `%LOCALAPPDATA%\PentaxUtility`, and Application Support becomes `%APPDATA%\PentaxUtility`. SF Symbols may not be used outside Apple platforms, so each tool's icon is matched with a Segoe Fluent icon.

## Tech stack options and recommendation

**Recommended: shared Swift engine plus a WinUI 3 app in C#.**

- The Swift engine (PTPKit, ImageKit, the shared ToolKit files) compiles with the official Swift toolchain for Windows and its Foundation. A Windows Swift layer adds the WPD camera transport, `PhotoPixels` on LibRaw and WIC, the camera session and the tool models, ported from the Mac files one to one.
- The whole engine is built as one DLL (`PentaxCore.dll`) with a small C interface: commands in, state and events out as JSON. The C# app calls it with P/Invoke.
- The app is WinUI 3 (Windows App SDK) with a `NavigationView` sidebar, which matches the Mac sidebar closely. Charts use LiveCharts2 or ScottPlot (both MIT licensed).
- Why: every camera command and measuring algorithm stays the same code as on the Mac, so a fix made in the Mac engine reaches Windows by copying files, and results match. The UI is native Windows, built with the best supported Windows tools.

| Option | Reuse of Mac code | Windows UI quality | Risk | Verdict |
| --- | --- | --- | --- | --- |
| Shared Swift engine + WinUI 3 (C#) | Engine, algorithms and tests unchanged; models ported in Swift | Native, well supported | Swift on Windows and the C# bridge are new ground | Recommended |
| Swift for everything, UI through swift-winrt WinUI bindings | Highest | Native, but bindings are young and thinly documented | High: few apps ship this way, hard for contributors | Revisit later |
| Full rewrite in C# (.NET 8, WinUI 3 or WPF) | None: about 10,000 lines of engine and tests rewritten | Native | Two engines drift; every fix done twice; results differ | Not recommended |
| Cross-platform UI (Qt, Avalonia, Electron) | Engine as above | Not native, further from the Mac look | Medium | Not recommended |

**USB and PTP on Windows.** The Mac app sends raw PTP commands through ImageCaptureCore, with no driver. The Windows equivalent is Windows Portable Devices: its MTP extension commands (`WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITHOUT_DATA_PHASE`, `..._WITH_DATA_TO_READ` and `..._WITH_DATA_TO_WRITE`) send any operation code, including Pentax's vendor operations such as 0x9001 SetVendorMode and 0x900F GetAllConditions, through Windows' built-in driver. This is written in C++ (COM) as a `WPDTransport` that implements PTPKit's `PTPTransport`, so the engine above it doesn't change.

- If a Pentax body binds to Windows' imaging (WIA) driver instead, the same commands go through WIA's vendor escape (`PTP_VENDOR_DATA_IN`), also with no driver install.
- Last resort: libusb over WinUSB. It needs the camera's driver replaced, and the camera then stops appearing in Explorer and Photos, so it is used only if both built-in routes fail.
- To check in the spike: whether WPD lets the app talk to the camera before it has listed the whole memory card (the slow connect on the Mac), and whether Windows Photos or AutoPlay holds the camera.

**RAW and image decoding.** On the Mac, Hot Pixel Check, Sensor Dust Check, Lens Test and Film Scanning read RAW files through Apple's RAW engine with the tone curve, sharpening and noise reduction off. On Windows they use LibRaw, which is already in the repo, set up to give the same linear, unsharpened output. JPEG decoding and 16-bit LZW TIFF writing use the Windows Imaging Component, which is part of Windows. The two RAW engines won't give identical numbers, so milestone 3 compares both apps on the same photos and sets tolerances.

## Repo layout and staying in sync with the Mac version

```
pentaxutilitywindows/
  upstream/            Shared Mac sources, copied by script at a Mac release tag. Never edited by hand.
    UPSTREAM.lock      The Mac tag and commit the copy came from.
  Package.swift        Swift package for Windows: the shared modules plus the Windows ones.
  Sources/
    CryptoKitShim/     CryptoKit's HMAC and SHA-256 on swift-crypto, so ImageKit builds unchanged.
    CameraKitWin/      Camera discovery, WPDTransport, logs. Same public API as the Mac CameraKit.
    WPDBridge/         C++ COM code for WPD behind a C header.
    ToolKitWin/        PhotoPixels on LibRaw and WIC; TIFF writer.
    AppCore/           Camera session and the 12 tool models, one file per Mac file, same names.
    PentaxCore/        The C interface exported by PentaxCore.dll.
  App/PentaxUtility/   C# WinUI 3 app: one view per tool, the viewer window, assets.
  Tests/               Windows-only tests (WPD replay, TIFF writer, paths). The Mac tests run from upstream/.
  installer/           Installer scripts.
  scripts/             build.ps1, sync-upstream.ps1, make-installer.ps1.
  docs/                PLAN.md, PORTING.md (Mac file to Windows file map), TESTING-WINDOWS.md.
```

How the two stay in step:

1. Each Mac release gets a tag. `scripts/sync-upstream.ps1 <tag>` copies the shared files into `upstream/`, updates `UPSTREAM.lock`, and lists every Mac app file that changed since the last sync.
2. `docs/PORTING.md` maps each Mac app file to its Windows counterpart, with the Mac commit it was last brought up to date with. The sync script flags the Windows files whose Mac file changed, and each flagged file gets reviewed and updated.
3. CI on a Windows runner builds the package and runs the Mac's own `RunTests` on every push, so a Mac change that breaks Windows shows up at once.
4. CHANGELOG entries on Windows name the Mac version they match.
5. Later, with the maintainer's agreement, a few small guarded changes in the Mac repo after milestone 3 (`#if canImport(CryptoKit)`, `PhotoPixels` behind a protocol, tool models moved out of the app target into a shared module) would let Windows use the Mac package directly and remove most of the copied and ported code. Nothing in the Mac repo changes before then.

## Milestones and testing on real cameras

1. **Setup and spikes (1 to 2 weeks).** CI on a Windows runner builds the shared Swift code and runs the Mac tests. A WPD spike on a K-1, KP and K-3 Mark III: connect, GetDeviceInfo, SetVendorMode, GetAllConditions, one live view frame, one shot and one download. Gate: Pentax vendor commands work through the built-in driver; if not, choose between WIA escape and libusb.
2. **Engine on Windows (2 to 3 weeks).** CameraKitWin and WPDTransport, unplug and reconnect, basic mode, logs, and a command-line test tool that connects, shoots, downloads and saves live view frames. Real-camera smoke test on all three bodies.
3. **Imaging parity (2 weeks).** PhotoPixels on LibRaw, TIFF writer, Pixel Shift merge and film conversion. A golden set of photos goes through the Mac app and the Windows engine, and hot pixel counts, dust grades, MTF50, star size and film output are compared within agreed tolerances.
4. **App shell and first tools (3 weeks).** WinUI shell, sidebar, settings, About, viewer window, Tether, Live View and Camera Info. Internal alpha.
5. **The other nine tools (4 to 5 weeks).** Hot Pixel Check, Sensor Dust Check, Camera Health Log, Star Focus Meter, AF Fine-Tune Helper, Lens Test, Focus Stacking, Film Scanning and Pixel Shift, with charts.
6. **Packaging and beta (1 to 2 weeks).** Unsigned installer, licences, a Windows README, the full TESTING-WINDOWS checklist on each body, and a private beta with forum users. The maintainer then makes the repo public and publishes the first Windows release.

Where it stands on 21 December 2026: the maintainer asked for every milestone to be built straight through, with the camera testing done together at the end. The milestone 1 gate passed the same day: PentaxProbe ran every check on a K-1, KP and K-3 Mark III through Windows' own driver on Windows 10 22H2 (the driver lists one vendor command, or none on the K-3 Mark III, yet passes them all). The code for milestones 2 to 6 is written, the engine passes all 171 Mac tests on GitHub's Windows machines, and each build starts the app once and makes the installer and zip. What's left is the end-to-end camera pass in `docs/TESTING-WINDOWS.md`.

Testing plan:

- **Every push:** the Mac `RunTests` suite (simulated camera, algorithms) plus Windows tests that replay recorded PTP traffic through the WPD layer.
- **Golden images:** PEF, DNG and JPEG files from the K-1, KP, K-3 Mark III and K10D (dark frames, sky shots, lens charts, stars, Pixel Shift, negatives), run through both apps and compared.
- **Real cameras:** `docs/TESTING.md` becomes `docs/TESTING-WINDOWS.md`, run at milestones 2, 4, 5 and 6 on the K-1, KP and K-3 Mark III. It adds Windows cases: unplugging during Live View and downloads, a full memory card, Windows Photos and AutoPlay, sleep and wake, USB-A and USB-C ports.
- **Machines:** a Windows 11 PC and a Windows 10 PC (x64) for release testing, which the maintainer is finding. A Windows 11 ARM virtual machine on the Mac is fine for UI work, but USB pass-through and an emulated x64 app are not a fair test.

## Packaging, installer and code signing

- **Target:** Windows 11 and Windows 10 22H2, x64. ARM64 isn't decided yet.
- **What ships:** the app, `PentaxCore.dll`, the Swift runtime DLLs, the Windows App SDK and .NET runtime bundled (self-contained, so users install nothing else), and the licence texts. Expected size 80 to 150 MB, to be measured.
- **Installer:** an unsigned setup .exe (Inno Setup or WiX) plus a portable zip, published on GitHub Releases only, like the Mac DMGs. No Microsoft Store or MSIX, which needs a trusted signature even to install.
- **Code signing:** the beta ships unsigned, with no paid signing, to keep costs low. Windows SmartScreen shows "Windows protected your PC" and users press More info, then Run anyway, much like the Mac's Open Anyway, and the Windows README explains this. If signing is wanted later, SignPath offers free signing for open-source projects once the repo is public.
- **Licences:** the app stays GPLv3. LibRaw (LGPL 2.1), the Swift runtime and swift-crypto (Apache 2.0), the Windows App SDK and .NET (MIT), and the chart library (MIT) are compatible and get credited in About and in a `Licenses` folder.

## What the ASCOM driver and Ricoh's SDK tell us

A forum post pointed to two Windows projects on 21 December 2026. Both support keeping PentaxUtility's own USB layer on Windows' built-in driver, and neither should be shipped with the app.

- **[ASCOM Pentax driver](https://github.com/richromano/ASCOMPentaxCameraDriver)** (Richard Romano, commit e624da7, October 2026): an astronomy camera and focuser driver in C# built on Ricoh's SDK and LibRaw. Its README asks only for PTP mode and the camera showing as a Camera in Explorer, with no driver installed, which matches our WPD approach. Milestone 1's PentaxProbe test is still needed, because it checks the exact vendor commands our engine sends.
- **Licence:** the ASCOM driver is CC BY-SA 3.0, which isn't compatible with GPLv3, so we take what it learned and none of its code.
- **[RICOH Camera USB SDK for .NET](https://ricohapi.github.io/docs/camera-usb-sdk-dotnet/):** a closed .NET Framework 4.5 library released in 2018. Its overview lists the K-1 Mark II, KP, K-1 and 645Z and offers higher-level calls that hide the raw commands our tools rely on. Shipping it in a GPLv3 app would go against the Mac README's statement that nothing from Ricoh's closed SDK is included. **Not checked:** [Ricoh's downloads page](https://ricohapi.github.io/downloads/) didn't open, so the SDK's licence terms, redistribution rules, current version and current camera list are unknown.

Lessons to carry into the engine and TESTING-WINDOWS:

- The ASCOM driver runs the K-70 and KF only by saving each photo to the card, with no live view or focus.
- It starts, stops and starts live view again when it connects, then waits 1 s after changing settings.
- Changing capture settings through the SDK fails unless the camera saves to a single SD card.
- The SDK can capture without writing to the card. PentaxUtility keeps every photo on the card, so this is only noted.
- It treats a negative SDK focus value as moving toward infinity. That's a lead for the focus direction docs/PROTOCOL.md leaves open, not a confirmed fact for the raw 0x9016 and 0x9017 commands.
- Ricoh's [known issues](https://ricohapi.github.io/docs/camera-usb-sdk-cpp/known-issues) say autofocus and capture commands can answer OK without doing anything, rapid shots can freeze or restart the camera, slot 2 isn't used when slot 1 is full, and connecting in movie mode misbehaves. The Mac engine already retakes a shot that brings no photo; the Windows tests should cover the rest.

## Risks and open questions

Risks:

- **WPD may not pass Pentax vendor commands.** Milestone 1 tests this first; the fallbacks are WIA escape (no driver) and libusb (driver swap).
- **RAW numbers may differ** between LibRaw and Apple's engine, so dust grades or hot pixel counts can shift slightly. Milestone 3 measures this.
- **Swift on Windows is less travelled.** Foundation differences, toolchain bugs and debugging are slower than on the Mac. CI from day one catches them early.
- **The C# to Swift bridge** adds threading and error-handling work for camera events.
- **Drift between the two codebases** if Mac changes aren't brought over. The sync script and file map keep this visible.
- **Time:** 13 to 17 weeks alongside Mac maintenance.

Decisions made on 20 December 2026:

1. **Stack:** the shared Swift engine with a WinUI 3 app in C#, as recommended.
2. **Mac repo:** a few small guarded changes may go into the Mac repo later so both apps share one package, not before milestone 3.
3. **Windows versions:** support both Windows 11 and Windows 10. The maintainer will find a test PC. ARM64 isn't decided yet.
4. **Code signing:** the beta ships unsigned, with no paid signing, to keep costs low.
5. **Version numbers:** Windows versions match the Mac version numbers.
6. **Distribution:** setup .exe and zip on GitHub Releases only.
7. **Private beta:** the K-1, KP and K-3 Mark III first, the same bodies as the Mac version. The forum testers aren't named yet.
