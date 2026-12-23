# How the three PentaxUtility apps are built

PentaxUtility comes in three versions, each in its own repository:

| | Repository | Window | Engine |
|---|---|---|---|
| **Mac** | [tli0312/PentaxUtility](https://github.com/tli0312/PentaxUtility) | Swift, SwiftUI and AppKit | Swift, in the same app |
| **Windows** | [tli0312/pentaxutilitywindows](https://github.com/tli0312/pentaxutilitywindows) (this one) | C#, WinUI 3 on .NET 8 | Swift, as `PentaxCore.dll` |
| **Linux** | [tli0312/pentaxutilitylinux](https://github.com/tli0312/pentaxutilitylinux) | C#, Avalonia on .NET 8 | Swift, as `libPentaxCore.so` |

The Mac app came first and is the reference: its camera protocol, measuring code and tests are used unchanged by the other two. The Windows version wrapped that code in a portable engine with a C interface and put a C# window on it. The Linux version reuses the Windows version's engine and window code and swaps the two parts that are tied to an operating system: the USB connection and the window toolkit. Version numbers match across the three, following the Mac app.

This page is for builders. The [README](../README.md) is for people using the app.

## How the repositories build on each other

```mermaid
flowchart LR
    subgraph MAC["PentaxUtility (Mac)"]
        direction TB
        M1["PTPKit · ImageKit · ToolKit<br/>camera protocol, measuring, Pixel Shift<br/><i>Swift</i>"]
        M2["171 tests<br/><i>swift run RunTests</i>"]
        M3["CameraKit: ImageCaptureCore"]
        M4["App: SwiftUI + AppKit"]
        M5["LibRaw 0.22.3"]
    end
    subgraph WIN["pentaxutilitywindows"]
        direction TB
        W0["upstream/: the Mac code, unchanged"]
        W1["AppCore · ImagingBridge · ToolKit · PentaxCore C API<br/>portable engine<br/><i>Swift, C++</i>"]
        W2["WPDBridge · CameraKitWin<br/>Windows Portable Devices<br/><i>C++, Swift</i>"]
        W3["Window: WinUI 3<br/><i>C#</i>"]
    end
    subgraph LNX["pentaxutilitylinux"]
        direction TB
        L0["upstream/: the Mac code, unchanged"]
        L1["Windows' portable engine<br/>+ a small Linux patch"]
        L2["USBBridge · CameraKitLinux<br/>libusb, GNOME Files<br/><i>C++, Swift</i>"]
        L3["Window: Avalonia<br/><i>Windows' C#, ported</i>"]
    end
    M1 -- "sync-upstream<br/>(unchanged)" --> W0
    M1 -- "sync-upstream<br/>(unchanged)" --> L0
    M5 --> W0
    M5 --> L0
    W1 -- "sync-windows.sh<br/>+ linux-changes.patch" --> L1
    W3 -- "ported from<br/>WinUI 3" --> L3
    M4 -. "screens and words<br/>ported by hand" .-> W3
```

Three kinds of reuse, from strictest to loosest:

1. **Copied unchanged.** Windows and Linux each keep the Mac app's code in `upstream/`, at the Mac release they match (`upstream/UPSTREAM.lock`). PTPKit (the camera protocol and tethering), ImageKit (the measuring and the Pixel Shift merge), four ToolKit files, LibRaw and the Mac's 171 tests are built straight from there. A fix in the Mac repository reaches the other two at their next sync.
2. **Copied with a small patch.** Linux copies the Windows version's portable engine (`AppCore`, `ImagingBridge`, `ToolKit`, `PentaxCore`, `pentaxcli`, `CryptoKitShim`) with `scripts/sync-windows.sh`, at the commit in `WINDOWS.lock`, and applies `scripts/linux-changes.patch`: imports, folder names and the word Windows. That patch is a few dozen lines.
3. **Ported.** The Windows window was written from the Mac app's SwiftUI screens, tool by tool, with the same words and order. The Linux window is that C# moved from WinUI 3 to Avalonia, with a thin layer (`app/PentaxUtility/Ui`) that keeps most screen code close to the Windows file it came from.

## What each app is made of

### Mac

```mermaid
flowchart TB
    UI["PentaxUtility app<br/>SwiftUI, AppKit, Swift Charts"] --> SES["CameraSession<br/>one owner of the camera"]
    SES --> PTP["PTPKit<br/>PTP + Pentax vendor commands"]
    PTP --> CK["CameraKit<br/>ImageCaptureCore"]
    UI --> IK["ImageKit · ToolKit<br/>measuring, Pixel Shift, viewer logic"]
    IK --> IIO["ImageIO, Core Image<br/>RAW and JPEG"]
    IK --> LR["LibRaw<br/>Pixel Shift frames"]
```

One Swift package, about 18,600 lines plus 3,600 lines of tests. The camera is reached through Apple's ImageCaptureCore. Photos are read with ImageIO and Core Image, and LibRaw reads the four frames of a Pixel Shift file. It ships as a DMG, ad-hoc signed. The Mac repository's [docs/DEVELOPMENT.md](https://github.com/tli0312/PentaxUtility/blob/main/docs/DEVELOPMENT.md) describes it folder by folder.

### Windows and Linux

```mermaid
flowchart TB
    subgraph WINDOW["Window process: C# on .NET 8, self-contained"]
        PAGES["12 tool pages, viewer, menus<br/>WinUI 3 (Windows) or Avalonia (Linux)"]
        HUB["CoreHub: P/Invoke + JSON"]
        PAGES --> HUB
    end
    subgraph ENGINE["Engine library: Swift"]
        CAPI["PentaxCore C API<br/>pu_command · pu_set_callback · pu_shutdown"]
        APP["AppCore<br/>camera session + 12 tool models"]
        PTP["PTPKit · ImageKit · ToolKit<br/>from the Mac app"]
        IMG["ImagingBridge<br/>LibRaw + stb, C++"]
        USB["Windows: WPDBridge (C++, Windows Portable Devices)<br/>Linux: USBBridge (C++, libusb) + GNOME Files handling"]
        CAPI --> APP --> PTP
        APP --> IMG
        PTP --> USB
    end
    HUB -- "commands as JSON" --> CAPI
    CAPI -- "events as JSON" --> HUB
```

- **Engine.** The camera session and the twelve tools' models (`AppCore`) are the Mac app's view models with the screens taken out, so the logic, the timing and the camera commands are the Mac's. RAW files are read with LibRaw everywhere on Windows and Linux, in linear light, through `ImagingBridge`, since ImageIO and Core Image exist only on Apple platforms. `CryptoKitShim` stands in for Apple's CryptoKit (the keyed hash that tells camera bodies apart without keeping serial numbers).
- **Camera connection.** The only part written separately for each system. Windows uses Windows Portable Devices, the driver File Explorer uses, so nothing extra is installed: `WPDBridge.cpp` sends the PTP and Pentax vendor commands as WPD's MTP extension commands, on one worker queue, and `CameraWatcher` notices cameras coming and going. Linux speaks PTP over libusb itself (`USBBridge.cpp` frames the commands), installs a udev rule so no root is needed, and takes the camera back from GNOME Files, which opens every camera it sees.
- **Bridge.** The window and the engine talk through five C functions with JSON both ways: the window sends a command such as `{"part":"lensTest","action":"start"}`, and the engine publishes each model's state as an event, which the window draws. The window holds no camera or measuring logic. [BRIDGE.md](BRIDGE.md) lists the commands and events.
- **Window.** C# on .NET 8, published self-contained so users install no runtime. Windows uses WinUI 3 from the Windows App SDK, unpackaged, written in code rather than XAML; Linux uses Avalonia 11.3, which draws with Skia under X11 or XWayland.
- **Installer.** On Windows, Inno Setup makes a per-user `Setup.exe` (no administrator rights) and the same folder goes in a zip. Both carry the engine, the Swift runtime DLLs and the Visual C++ runtime, so a PC with no developer tools runs it.
- **Command line.** `pentaxcli` is built from the same engine, for reporting problems (`usb`, `info`, `hotpixels <file>`). On Windows the build also uses it to check that dark frames aren't brightened, that RAW files open from folders with non-English names (`rawinfo`) and that 16-bit TIFFs read back exactly (`tifftest`).
- **Probe.** `tools/PentaxProbe` is a standalone C++ program that checks a camera's USB connection step by step. It was the first thing built for each port.

Rough sizes, in lines of code:

| Part | Mac | Windows | Linux |
|---|---|---|---|
| Shared Mac engine (PTPKit, ImageKit, ToolKit) | 7,500 | from `upstream/` | from `upstream/` |
| Camera session and tool models | in the app (10,600 with screens) | AppCore, 7,100 | AppCore, 7,300 |
| Camera connection | CameraKit, 460 | WPDBridge + CameraKitWin, 910 | USBBridge + CameraKitLinux, 1,110 |
| RAW and picture reading | ImageIO | ImagingBridge, 430 | ImagingBridge, 430 |
| Window | SwiftUI, in the app | C#, 5,700 | C#, 6,500 |

## Languages, frameworks and tools

| | Mac | Windows | Linux |
|---|---|---|---|
| Engine language | Swift (5.9 package format, built with Xcode's Swift) | Swift 6.2 for Windows, C++ | Swift 6.2 for Linux, C++ |
| Window | SwiftUI, AppKit, Swift Charts | C#, WinUI 3, .NET 8 | C#, Avalonia 11.3, .NET 8 |
| Camera | ImageCaptureCore | Windows Portable Devices (COM) | libusb 1.0 + udev |
| RAW files | ImageIO, Core Image; LibRaw for Pixel Shift | LibRaw 0.22.3 | LibRaw 0.22.3 |
| JPEG and PNG | ImageIO | stb_image, stb_image_write | stb_image, stb_image_write |
| Tests | 171, `swift run RunTests` | the same 171, on Windows | the same 171, on Linux |
| Package | DMG (ad-hoc signed) | Inno Setup installer and zip | .deb and tar.gz |
| CI | build and test scripts run on a Mac | GitHub Actions, Windows | GitHub Actions, Ubuntu 22.04 container |
| Licence | GPLv3 | GPLv3 | GPLv3 |

## Where to change what

- **A camera command, a measurement or a tool's logic:** in the Mac repository, so all three get it. Then bring it in with `scripts/sync-upstream.sh` and carry the change into the matching Windows file ([PORTING.md](PORTING.md) has the steps and the table of which file matches which).
- **The engine's portable parts or the C interface** (`Sources/AppCore`, `Sources/ImagingBridge`, `Sources/ToolKit`, `Sources/PentaxCore`, `Sources/pentaxcli`): here. The Linux version copies them from this repository with its `scripts/sync-windows.sh`, so a fix here reaches Linux at its next sync.
- **USB on Windows, the installer, Windows folders:** only here (`Sources/WPDBridge`, `Sources/CameraKitWin`, `installer/`, `scripts/`).
- **A screen:** `app/PentaxUtility/Pages`, kept close to the Mac tool it came from. The Linux window is ported from these files, so keeping names and order the same makes the change easy to carry over there too.

The repository started from a written plan, and [PLAN.md](PLAN.md) keeps it, with where it stands now.
