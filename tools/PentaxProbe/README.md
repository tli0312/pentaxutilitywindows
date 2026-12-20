# PentaxProbe: the first camera test on Windows

PentaxProbe checks whether a Pentax camera answers Pentax's own USB commands through Windows' built-in camera driver, with nothing installed. It is milestone 1 in [docs/PLAN.md](../../docs/PLAN.md). It changes no settings on the camera or the PC, and the test photo stays on the memory card.

## What it does

1. Lists the USB devices from Ricoh Imaging and the driver Windows gave each one.
2. Finds the camera through Windows Portable Devices and opens it.
3. Reads the camera's model, firmware and battery level (standard PTP).
4. Puts the camera in Pentax control mode (vendor command 0x9001) and reads its status block (0x900F).
5. Turns live view on, saves one live view frame and counts frames for six seconds, then turns live view off.
6. Takes one photo without autofocus (0x9011) and downloads it with Pentax's download commands (0x900B to 0x900E), both files with RAW+JPEG.
7. Leaves Pentax control mode and writes a summary.

The serial number is never logged.

## Getting it

1. Open the repo's **Actions** tab on GitHub, choose **PentaxProbe** and open the newest run with a green tick.
2. Under **Artifacts**, download **PentaxProbe**. It is a zip with `PentaxProbe.exe`, this README and the licence.
3. Unzip it into a folder of its own, for example `Downloads\PentaxProbe`.

The program isn't signed, so Windows may say "Windows protected your PC". Press **More info**, then **Run anyway**.

## Before you run it

- Quit PentaxUtility, IMAGE Transmitter 2, Lightroom, Photos and any other app that may use the camera.
- In Windows Settings > Bluetooth & devices > AutoPlay, set the camera, or "Default for removable drives" and "Camera storage", to **Take no action**.
- On the camera: USB connection mode **PTP**, a stills exposure mode (P, Av, Tv or M), single-frame drive, and live view off.
- Put a lens on with its cap off. The test photo is taken without autofocus, so it doesn't matter what it shows.
- Use a USB data cable straight into the PC, not through a hub, and switch the camera on.

## Running it

Double-click `PentaxProbe.exe`. A window shows each step and the summary, and waits for Enter at the end. Each camera takes about a minute.

Each run writes a folder beside the program named `PentaxProbe-<date>-<time>` with:

- `PentaxProbe.log`, the whole log
- `liveview-frame.jpg`, the first live view frame
- the test photo, with the camera's file name

Run it once with each camera (K-1, KP, K-3 Mark III), switching the camera off before unplugging it. Send back the log files; the photos aren't needed.

Options, from a Command Prompt in the folder:

- `PentaxProbe.exe --no-shot` skips the test photo.
- `PentaxProbe.exe --no-liveview` skips live view.
- `PentaxProbe.exe --no-pause` closes without waiting for Enter.

Ctrl+C stops the test; the program still turns live view off and leaves Pentax control mode.

## If something fails

The summary marks each step PASS, FAIL or SKIPPED. The steps that decide the plan are **Camera seen by Windows Portable Devices**, **Driver offers raw PTP commands** and **Enter Pentax control mode**. If any of those fail, the USB section at the top of the log shows which driver Windows picked for the camera, and that tells us which fallback to try.
