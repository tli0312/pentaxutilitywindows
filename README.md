# PentaxUtility for Windows

The Windows port of [PentaxUtility](https://github.com/tli0312/PentaxUtility), the free, open-source app of twelve tools for Pentax cameras: tethered shooting, Live View, Film Scanning, Focus Stacking, Pixel Shift, Camera Info, Hot Pixel Check, Sensor Dust Check, Camera Health Log, Star Focus Meter, AF Fine-Tune Helper and Lens Test, all over a USB cable.

The Windows app keeps the same name, the same features and a window laid out as close as possible to the Mac version. It reuses the Mac app's Swift camera engine and measuring code, with Windows-specific code for USB (Windows Portable Devices, no driver to install), image decoding and the user interface (WinUI 3).

**Status:** first full build, ready for testing with cameras. Every push builds the engine, runs the Mac app's 171 tests on Windows, starts the app once on each tool, and makes `PentaxUtility-<version>-Setup.exe` and a zip, which can be downloaded from the newest green "Windows build" run on the Actions page. The camera test list is [docs/TESTING-WINDOWS.md](docs/TESTING-WINDOWS.md), and the plan is in [docs/PLAN.md](docs/PLAN.md).

Works on Windows 10 (version 1809 or later) and Windows 11, 64-bit, with a K-1, K-1 Mark II, KP or K-3 Mark III set to PTP over USB. Nothing else needs installing.

## How it's built

- `upstream/`: the Mac app's code, unchanged, at the release this version matches.
- `Sources/`: the Windows parts of the engine in Swift (USB through Windows Portable Devices, RAW reading with LibRaw, the tools' models), built into `PentaxCore.dll`.
- `app/PentaxUtility`: the window, in C# with WinUI 3.
- `installer/`, `scripts/`: the installer and the build scripts.

[docs/BRIDGE.md](docs/BRIDGE.md) explains how the window talks to the engine, and [docs/PORTING.md](docs/PORTING.md) how to bring in a new Mac release.

## Licence

PentaxUtility for Windows is free software under the GNU GPL version 3, the same licence as the Mac app (see [LICENSE](LICENSE)). Third-party components and their licences are listed in [docs/THIRD-PARTY.md](docs/THIRD-PARTY.md), which also goes in the app folder.
