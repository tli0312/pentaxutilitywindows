# Changelog

What changed in each version of PentaxUtility. The [README](README.md) describes the app as it is now, and [docs/TESTING.md](docs/TESTING.md) holds the checklists used to try each build with a camera.

## Where each tool has been tried

| Tool | Tried with |
| --- | --- |
| Tether and the viewer | Carried over from PentaxTether 0.1.2 and Tether Viewer; a K-3 Mark III in JPEG, RAW and RAW+JPEG (0.9.12) |
| Live View | A camera (0.1); a K-3 Mark III at about 12 frames a second (0.9.12) |
| Camera Info | A camera (0.1); the clock on a KP (0.7); the clock on a K-3 Mark III (0.9.12); a dropped K10D photo (1.0) |
| Hot Pixel Check | A camera (0.2); a K-3 Mark III (0.9.12); a dropped K10D dark frame (1.0) |
| Sensor Dust Check | A K-1 (0.8); grade limits from a K-1 check (0.9.8); a dropped K10D photo (1.0) |
| Camera Health Log | A K-1 (0.9); a K10D from dropped photos and checks (1.0) |
| AF Fine-Tune Helper | A camera (0.2); a K-1 in RAW+JPEG (0.9.12); a K-3 Mark III (0.9.12) |
| Film Scanning | Film (0.3); a full test on a K-3 Mark III (0.9.12) |
| Focus Stacking | A KP (0.8.4); a K-1 in RAW+JPEG (0.9.12); a K-3 Mark III (0.9.12) |
| Lens Test | A K-1 (0.9.2); a K-1 in RAW+JPEG (0.9.12) |
| Pixel Shift | A KP file (0.9.1); memory use with a K-1 file; shot over USB on a K-3 Mark III (1.0) |
| Star Focus Meter | A K-1 indoors and under the night sky (0.9.12) |

Before 1.0 three more checks were done on a K-1. Unplugging the camera while idle, during Live View and during a download: the app connected again by itself each time and left no partial file. Sensor Dust Check's grade limits from 0.9.8 were tried and kept. A Pixel Shift merge peaked at about 1.6 GB of memory and fell to about 340 MB after leaving Pixel Shift.

## 1.0.2

- Two DMGs from now on: Apple silicon and Universal, which also runs on Intel Macs.

- `scripts/make-dmg.sh` builds the Apple silicon DMG (no argument, as before), the universal DMG (`universal`) or both (`both`), named `PentaxUtility-<version>-AppleSilicon.dmg` and `PentaxUtility-<version>-Universal.dmg` to match the release files. The universal build uses full Xcode from `/Applications` when only the Command Line Tools are selected, and builds in its own `.build-universal` folder so the two don't get in each other's way. Each DMG is opened after it's made to check the app's architectures. The way it works follows PentaxAI's script. Both DMGs were built and checked on an Apple silicon Mac with `make-dmg.sh both`.
- In basic mode, Take Photo and Shoot are off when the camera has no standard capture command, and the app says so, instead of the button doing nothing. A K-3 II on 1.0.1 showed this: it connected in basic mode and Camera Info read its battery, memory card, clock and firmware, but Take Photo did nothing. Tools that need Pentax control mode now say that the app can't control a camera that isn't in its list over USB, rather than suggesting Reconnect.
- The README says a K-3 II connects in basic mode with Camera Info's readings, tried on an Intel Mac.
- The README says which DMG to pick: Apple silicon Macs can use either, and Intel Macs need the Universal DMG, which has been reported working on one Intel Mac.

## 1.0.1

- Camera Health Log counts shots since by the shutter count itself, not by when each reading was added. A photo taken before a check but added after it no longer makes the count look smaller: the newest count is the highest, and shots since start from the lowest. The note reads like "3 shots since the count of 12,497", and one shot is "1 shot".
- For a body this app can't connect to over USB, like the K10D, the Health Log says the firmware and battery level aren't available rather than asking you to connect the camera.
- When an older Pentax body like the K10D is plugged in, the log says it's a Pentax camera the app can't connect to over USB and that its photos can be dropped on Camera Info, Hot Pixel Check, Sensor Dust Check and Camera Health Log, instead of "Not a Pentax/Ricoh camera". The K10D shows up with no USB maker ID.
- For other apps built on the engine, such as PentaxAI (no change to how PentaxUtility itself works): the engine can read camera settings like white balance, focus mode, metering mode and exposure mode without changing them, and can set white balance after checking the camera lists the value, reading it back afterwards. `CameraLink` passes on live view frames, ordinary photos, autofocus and focus moves (only with live view on), and keeps the camera's latest status. The session log is named after the app it runs in, so another app's log goes to its own folder. Two new tests on the simulated camera cover reading and writing; the K-1, KP and K-3 Mark III haven't been tried with these settings yet.
- The README has a section on older and unsupported cameras, listing the tools that work on their photos.
- Tried on 1.0 with a K10D, from files only: Camera Info read a dropped photo, Hot Pixel Check and Sensor Dust Check measured dropped photos, and the Health Log kept their shutter counts. The fixes above came from that round.

## 1.0 beta

- First release for everyone, as a beta. Every tool has been tried with a K-1 or a KP, and the checks before 1.0 (unplugging the camera, Sensor Dust Check's grade limits and Pixel Shift memory) are done.
- Pixel Shift over USB on a K-3 Mark III: a DNG shot with Shoot read as three frames instead of four, so it wasn't merged, while the same file copied from the card worked. The camera sends the last link between frames with a value past the end of the file. The app now points that link at the fourth frame the camera sent, says so in the log, and leaves every other file as it came. Tried on 1.0: a Pixel Shift DNG shot with Shoot on a K-3 Mark III was mended and merged.
- A second round on a K-3 Mark III with 0.9.12: Live View, tethered shooting, a 4-shot focus stack, Camera Info with the clock set to the Mac's time, Hot Pixel Check and two AF Fine-Tune Helper series from −8 to +8 all worked, with no lost shots.

## 0.9.12

- Star Focus Meter says plainly when the smallest stars were at an end of the sweep, or next to one, and offers **Sweep Again Here** to centre a new range on that spot. Focus no longer goes back and forth when the best is where the sweep ended. The log gives each sweep's positions.
- First full run on a K-3 Mark III (firmware 2.13): it connected, ran live view at about 12 frames a second, and shot and downloaded JPEG, RAW and RAW+JPEG, with a 30 MB DNG in about 1.3 seconds. The full Film Scanning test passed on it.
- Tried on a K-1 with a 35mm f/2 in RAW+JPEG: Star Focus Meter worked indoors on a pinhole light and outdoors on real stars, including Find Best Focus and the warning at an end of the sweep. Lens Test measured 8 apertures from f/2 to f/22 with a value in the centre at every one. Focus Stacking shot a 6-shot stack moving farther and an 11-shot stack moving nearer. AF Fine-Tune Helper ran −8 to +8 with three shots each and found the sharpest at −4. Every shot came back with both files.

## 0.9.11

- Lens Test and Focus Stacking get the 0.9.10 fix: with RAW+JPEG each shot waits for both files, a shot that brings no photo is taken once more, and a second miss stops the series and says so.

## 0.9.10

- Star Focus Meter's Find Best Focus no longer loses shots with RAW+JPEG. It used to move on after the JPEG while the RAW was still coming, so readings landed on the wrong focus positions and the camera ignored every other shot.

## 0.9.9

- Lens Test finds clean edges in the sharpest places at the sharpest apertures. A little noise or paper texture on one row of a very sharp edge used to throw out the whole edge, so the centre at the best apertures could come out blank on a body with no anti-aliasing filter.
- Lens Test notes a shot taken above ISO 400.

## 0.9.8

- New Sensor Dust Check grade limits, set from a K-1 check at f/22 whose spots, 7 to 16 %, didn't show at f/8 or in everyday photos: dark from 25 %, noticeable from 15 %.

## 0.9.7

- Sensor Dust Check measures spot depths in linear light, so a depth is the share of light a spot blocks. Before, a spot that blocks 10 % of the light near white read only about 4 to 5 % darker. Older checks are marked "before 0.9.7" in the history.

## 0.9.6

- A separate history for each camera body in Camera Health Log, Hot Pixel Check and Sensor Dust Check, so two bodies of the same model no longer share one. Bodies are told apart by a keyed hash of the serial number, never the serial itself, and can be named.

## 0.9.5

- Lens Test and Sensor Dust Check read RAW files in linear light, so their results aren't directly comparable with earlier builds.
- The licence texts ship with the app and the DMG.

## 0.9.4

- Camera Info no longer lists memory cards that aren't there (a K-1 lists four for its two slots) or an impossible count of photos left.

## 0.9.3

- The app tries not to wait for macOS to read a full memory card before connecting, by asking the camera its battery level while macOS reads.

## 0.9.2

- Lens Test no longer leaves most apertures blank when the camera is in M: the shutter speed follows each aperture, darker shots are still measured and named as underexposed, Pixel Shift files are recognised, and each measurement is logged. Lens Test then worked on a K-1.

## 0.9.1

- AF Fine-Tune Helper no longer gets stuck on a test shot when the camera starts sending the file over.
- Pixel Shift merging worked with a KP file.

## 0.9

- New tool: Camera Health Log.

## 0.8.1 to 0.8.4

- 0.8.1 fixes focus not moving in Focus Stacking, Star Focus Meter's sweep and AF Fine-Tune Helper. Focus Stacking used to stop live view first, so the lens didn't move and every shot came out the same.
- 0.8.2 makes Focus Stacking's range buttons move exactly as far as the series does.
- 0.8.3 has Focus Stacking check in live view whether each move holds through the shot.
- 0.8.4 splits larger gaps into even moves the KP accepts. Focus Stacking then worked on a KP, with 12 steps between shots a good fit.

## 0.8

- New tool: Sensor Dust Check.

## 0.7

- Set the camera's clock from the Mac, in Camera Info. Checked on a KP.

## 0.6

- New tool: Star Focus Meter, the last of the first ten tools.

## 0.5

- New tool: Pixel Shift, which merges the camera's four frames itself.

## 0.4

- New tools: Focus Stacking and Lens Test.

## 0.3

- New tool: Film Scanning, tried with film.
- Hot Pixel Check splits its count by brightness.

## 0.2

- New tools: Hot Pixel Check and AF Fine-Tune Helper, checked with a camera.

## 0.1

- New tools: Live View and Camera Info, checked with a camera.

## 0.0.1

- The PentaxTether 0.1.2 code moved into the new app, with a sidebar of tools.
