# Pentax USB commands used by PentaxUtility

*Carried over from PentaxTether 0.1.2, whose camera code PentaxUtility builds on. The Focus check shot and Camera Info sections are new in PentaxUtility 0.1 and not yet tried on a camera. The full test of 0.1.2 on 13 December 2026 also saw focus steps, live view and autofocus-only working on the K-1, KP and K-3 Mark III, and exposure changes and interval shooting working on the KP and K-3 Mark III. The tables below don't show that test yet.*

Pentax bodies speak standard PTP over USB plus Ricoh's own vendor operations (vendor extension 0x0D), the ones Ricoh IMAGE Transmitter 2 uses. PentaxTether sends them through ImageCaptureCore's PTP pass-through.

**Sources.** Command formats come from the published notes and tests in the ian-morgan99 fork of libgphoto2 (LGPL-2.1, `docs/pentax/PENTAX_WIRE_PROTOCOL.md` and related files, commit 31153dd), which were worked out by watching IMAGE Transmitter 2. Only facts were taken from it, no code. Upstream libgphoto2 treats the K-1 and KP as plain PTP cameras.

**Confidence key.**
- **Tested**: seen working with PentaxTether 0.1.1 on the bodies named, in the test of 12 December 2026 (K-1 firmware 2.41, KP firmware 1.31, K-3 Mark III firmware 2.13, on a MacBook Air M3 with macOS 26.7.3).
- **Confirmed (others)**: tested on a K-1 Mark II or K-3 Mark III by the libgphoto2 fork, not yet with PentaxTether.
- **Inferred**: described in the notes but not confirmed by a test, or a detail PentaxTether had to guess.

## What the 12 December test showed

| Feature | K-1 | KP | K-3 Mark III |
| --- | --- | --- | --- |
| Vendor mode on and off | Tested | Tested | Tested (second connection; see below) |
| Take a photo from the app (0x9011, AF then release) | Tested | Tested | Tested |
| Autofocus only (0x9011 focus mode 1) | Tested | Not tried | Not tried |
| Photos taken with the camera's shutter button are downloaded | Tested | Tested | Tested |
| Download DNG | Tested, 46 to 51 MB in 3.2 to 6.6 s | Tested, 31 to 33 MB in 3.6 to 4.3 s | Tested, 33 to 35 MB in 1.2 to 3.7 s |
| Download RAW+JPEG | Not tried | Tested (JPEG first, then DNG) | Not tried |
| Change aperture (0x5007) | Not tried | Tested: f/5.6 to f/8, status block and read-back agreed within 0.4 s | Not tried |
| Change shutter, ISO, exposure comp. | Not tried | Not tried | Not tried |
| Manual focus steps (0x9016 / 0x9017) | Not tried | Not tried | Not tried |
| Live view (0xD035 + 0x9006) | Tested: about 15 frames a second, 27 to 29 KB JPEGs | Not tried | Not tried |
| Camera check report | Tested | Not run | Not run |

No command failed, timed out or had to be retried on the K-1 or KP, and every JPEG ended with its end marker. Download times vary with what the camera is doing; the same body was twice as fast on some shots as on others.

**K-3 Mark III, first connection.** Image Capture took 36 s just to report the camera ready and was still listing the card's files (about 5 a second, 490 listed) 75 s in. PentaxTether 0.1.1 stopped waiting after 8 s, so GetDeviceInfo and SetVendorMode got no answer in 10 s and it fell back to basic mode. Basic mode then treated the files being listed as new photos and copied 85 old ones from the card into the save folder before the cable was unplugged. Fixed in 0.1.2: it waits up to 3 minutes for the card to be read, tries vendor mode again once the card has been read, and basic mode only downloads files that appear after that. **Second connection**, 5 minutes later: the card was read in 1 s and everything worked. From 0.9.3 the app also sends one GetDevicePropValue for the battery level (0x1015, 0x5001) as soon as the session opens and every 2 s while Image Capture is still reading the card, one at a time. Any answer other than Device Busy (0x2019) counts as the camera being ready and the app starts without waiting for the catalog. Whether a Pentax body answers pass-through commands while Image Capture is listing its card is not yet known; ImageCaptureCore has no public option to skip the listing.

## Cameras

| Body | USB product ID | Model number (SetVendorMode) | Focus command |
| --- | --- | --- | --- |
| K-1 | 0x0179 | 77970 (tested) | 0x9016 |
| KP | 0x017F | 78380 (tested) | 0x9017 |
| K-1 Mark II | 0x0183 | 78400 | 0x9016 |
| K-3 Mark III | 0x0189 | 78420 (tested) | 0x9017 |

USB vendor ID 0x25FB (Ricoh Imaging). The K-1 and KP list 23 operations in DeviceInfo, the K-3 Mark III 16; 0x9011 and the download commands work in vendor mode either way. In vendor mode the K-1 reports vendor extension 0xD and sends its extension text big-endian ("pentax.jp: 1.0;"); 0.1.2 decodes that. The body is picked from the DeviceInfo model string ("PENTAX K-1"), with the product ID as a fallback. The model numbers match the IDs pktriggercord uses for the same bodies.

## Session

| Step | Command | Parameters | Data | Confidence |
| --- | --- | --- | --- | --- |
| Camera info | 0x1001 GetDeviceInfo | none | in | Standard. Only answered once Image Capture has finished reading the card. |
| Enter control mode | 0x9001 SetVendorMode | 13, model number, 1, 1, 0 | none | Tested on all three. Took 1.5 s on the K-1 and KP, 24 ms on the K-3 Mark III. Response parameters: K-1 [0, 3], KP none, K-3 Mark III [0, 0]. Can answer 0x2002 right after the camera is switched on (not seen in the test). |
| Leave control mode | 0x9001 SetVendorMode | 13, model number, 0, 1, 0 | none | Tested on all three. Sent on quit and disconnect. |
| Status | 0x900F GetAllConditions | none | in | Tested: 560 bytes on the KP, 576 on the K-1 and K-3 Mark III. Polled every 0.15 s; usually answers in under 15 ms. |

### Status block fields used (byte offsets, little-endian UINT32)

| Offset | Meaning |
| --- | --- |
| 24 | Operation state (low byte) |
| 32 | 1 = a captured file is waiting |
| 36 | Handle of that file |
| 104 | Activity bits: 0x1 shooting, 0x2 processing, 0x100 movie mode, 0x200 recording, 0x1000 interval, 0x100000 self-timer |
| 184 | Exposure mode: 8 M, 9 B, 12 lens B, 20 Astrotracer (inferred; others shown as a number). The test saw 5 on the KP, 2 on the K-1 and 22 on the K-3 Mark III, dial positions not recorded |
| 196 | AF mode, 0 = MF |
| 280 / 284 | Aperture numerator / denominator (tested: 56/10 became 80/10 after setting f/8) |
| 288 / 292 | Exposure compensation numerator (signed) / denominator (tested: -3/10 matched -0.3 EV on the camera's descriptor) |
| 312 | ISO (tested; with Auto ISO on the K-3 Mark III it shows the ISO the camera is choosing, so it changes as the light does) |
| 328 | Open-aperture value, used for the KP focus step (values seen: 35, 20, 32) |
| 492 | Drive mode: 4, 5, 6 are continuous |
| 504 | What can be changed now: 0x1 aperture, 0x2 shutter, 0x4 ISO, 0x8 EV, 0x20 busy changing, 0x40 Bulb timer on |
| 524 | File format 0 JPEG, 1 RAW, 2 RAW+JPEG (tested: 2 on the KP shooting RAW+JPEG, 1 on the K-1 and K-3 Mark III shooting DNG) |

The offsets above were checked against the K-1 camera check and the values the three cameras showed; they all matched.

## Shooting

| Step | Command | Parameters | Confidence |
| --- | --- | --- | --- |
| Take a photo | 0x9011 InitiateCapture | 0, focus mode, 0, 0, 0. Focus mode 3 = AF then release, 2 = release without AF, 1 = AF only | Tested: mode 3 on all three (60 to 500 ms), mode 1 on the K-1 (400 to 900 ms). Mode 2 is used for Focus Stacking on the KP and answers OK in 2 to 70 ms in live view, but whether the body really skips autofocus with it is not confirmed |
| Stop a capture | 0x9012 TerminateCapture | 0 | Not used yet (needed for held Bulb) |

PentaxTether refuses to shoot in movie mode, in continuous drive, and in Bulb without the camera's Bulb timer, because those need other release modes. If the camera says busy (0x2019) it retries up to three times.

## Download

After a shot, the status block reports a waiting file. Then:

1. **0x900B** GetTransferCandidateFileInfo [0], data in: byte 0 format (1 JPEG, 2 PEF, 3 DNG, 4 TIFF), byte 1 quality, byte 2 size, byte 3 name length in UTF-16 characters, then the name in UTF-16LE. *Tested on all three. The handle is always 1.*
2. Repeat **0x900C** GetCamFileOperationCommand, data in: byte 0 is the instruction (1 begin, 2 end, 3 read N bytes, 4/5/6 seek from start/current/end), bytes 1 to 4 a signed number. *Tested: a JPEG took 6 instructions and a DNG 8 (begin, seek, read the header, seek, read the image, seek, read the rest, end).*
3. For each "read N", repeat **0x900D** GetTransferFileDataBlock [requested size] until N bytes have arrived. Response parameter 1 says how many bytes in the data are valid. PentaxTether asks for up to 2 MB at a time. *Tested. No short blocks were seen, so the short-block handling is still inferred.*
4. After the file is safely written, **0x900E** DeleteTransferCandidate (data in, ignored). This only tells the camera the transfer is done; the photo stays on the card. *Tested on all three.*
5. With RAW+JPEG, the second file appears after the first is finished. *Tested on the KP: the JPEG came first.*

A file that fails three times is skipped; Camera > Discard Stuck Photo sends 0x900E so the camera carries on.

A KP that is still writing the file can answer begin again: twice in a row, or after begin, seek and the first read. This was seen on an AF shot (InitiateCapture focus mode 3) taken 0.3 s after live view stopped, with a DNG; the candidate info had bytes 32 and 36 set to 1, which were 0 in every file that downloaded straight away, and the status block showed activity 0x2 and state 3 rather than state 46. Since 0.9.1 a second begin starts the file over instead of failing, with a 0.3 s pause each time and up to 80 restarts, and side shots wait 1 s after live view stops. What the two bytes mean is not known.

## Exposure settings

Read with 0x1014 GetDevicePropDesc (even when DeviceInfo doesn't list the property), written with 0x1016 SetDevicePropValue.

| Setting | Property | Type and value | Confidence |
| --- | --- | --- | --- |
| Shutter speed | 0xD00F | UINT64: numerator in the low 32 bits, denominator in the high 32 bits (1/125 s = 01 00 00 00 7D 00 00 00) | Format tested (the K-1's list runs from 1/8000 to 30 s, plus 0 for Bulb). Writing not tried |
| Aperture | 0x5007 | UINT16, f-number × 100 | Tested, read and write (KP) |
| ISO | 0xD01E, else 0x500F | UINT32 / UINT16 | Format tested: 0 is Auto ISO, listed first on all three bodies. Writing not tried |
| Exposure compensation | 0x5010 | INT16, 1/1000 EV | Unit tested: the K-1 lists -5000 to +5000 in steps of 300 and 400 (1/3 EV) and reported -300 when the camera was at -0.3 EV. Writing not tried |

Other settings can be read with the engine's `readProperties` command (0x1014 for each code, in one queue step). Apps on the engine use it to show the camera's current settings; PentaxAI's Manual Helper asks for 0x5005 (WhiteBalance), 0x500A (FocusMode), 0x500B (ExposureMeteringMode) and 0x500E (ExposureProgramMode). Their values follow the PTP standard where the camera uses standard values (white balance 2 is Automatic, 4 Daylight; focus mode 1 is Manual, 2 Automatic), and values from 0x8000 up are Pentax's own and not decoded. Whether the K-1, KP and K-3 Mark III answer each of these is *not yet tried*; a code the camera refuses is not asked for again that session. `CameraLink` also keeps the latest status block (`conditions`) for such apps.

White balance (0x5005) is the one such property that can also be written, with `writeProperty` (0x1016 SetDevicePropValue, encoded in the descriptor's own data type). The engine first reads the descriptor and refuses when the camera marks it read-only or doesn't list the value, then reads it back after 0.35 s. `CameraLink.writeProperty` only passes 0x5005 on; PentaxAI's live view coach uses it for its Apply button, which you press for each change. Writing 0x5005 on the K-1, KP and K-3 Mark III is *not yet tried*.

`CameraLink` also passes on ordinary capture (`takePhoto(autofocus:)`, the engine's `capture` command, saved to the app's `saveFolder` and reported through `onPhotoSaved` and `lastPhoto`), `autofocus()` (`autofocusOnly`) and `focus(steps:)` (the engine's `focus`, refused by `CameraLink` while live view is off, with its own `reverseFocus` for bodies that turn the other way). These run the same engine steps as the Tether tool's Take Photo, AF and focus buttons; PentaxAI's live view coach uses them, each only on a press.

The descriptor's "current value" can lag, and the K-1 Mark II sometimes accepted a change and ignored it. PentaxTether reads the setting back 0.35 s after a change and logs any difference. Sending data to the camera (a write) is the one direction where ImageCaptureCore's pass-through has been reported to time out on some cameras, so watch for that in the log.

## Live view and focus

The Live View tool uses these. They were the Experimental section of PentaxTether.


| Feature | Command | Parameters | Confidence |
| --- | --- | --- | --- |
| Focus step (K-1, K-1 II, K-70, KF, 645Z, K-3) | 0x9016 | amount (5 per step, up to 35), direction 0 = near, 1 = far | Confirmed on the K-1 II, which sometimes stopped answering after many steps. Not tried with PentaxTether |
| Focus step (KP, K-3 III) | 0x9017 | signed displacement, open-aperture value × 5/6 per step | Moves the KP's lens only in live view (0.8.1); outside it the camera answers OK in about 1 ms and nothing moves. In live view each command took about 180 ms. On one KP test a focus stack of 3-step commands (displacement 69 each) looked to cover much less than the user expected after focusing with 5-step commands (115 each), though the totals were about the same, so the lens may not move in proportion to the displacement. Not measured; Focus Stacking now measures its range with the same commands it shoots with (0.8.2). The KP refuses a displacement of 23 (one step at open aperture 28) with 0xA00C; 69, 92, 115 and 138 are accepted. The 560-byte conditions block doesn't change after a focus move, so it holds no lens position. A shot (InitiateCapture focus mode 2) in live view keeps the lens where the moves left it: in 0.8.3's live view check on the KP, sharpness after each shot matched sharpness after the move. 161 (7 steps) is accepted in one command; larger single moves are not tried, so moves over 7 steps are split evenly (0.8.4). With that, a 12-step gap (two moves of 138) gave a good stack on a KP. The unit is inferred. The sign for "far" disagrees between that project's notes and its code; PentaxTether uses positive = far and has a "Reverse focus direction" switch. Not tried with PentaxTether, so the direction is still unknown |
| Live view on / off | 0xD035 | UINT8 1 / 0 | Tested on the K-1: on took 1.1 s, off 1.5 s. Its descriptor comes back with data type 0, so the camera check shows it as unparsed |
| Live view frame | 0x9006 | none, JPEG in the data | Tested on the K-1. The first 0.5 s and up to 1.5 s after each shot answer 0xA008 with no frame; 0.1.2 no longer counts those as failures while a shot is on its way |

Focus needs the lens set to AF. Commands not used on purpose: 0x9004 (card writing), 0x9013 (Green button).

## Side shots: focus check, dark frame, AF fine-tune test, focus stack, lens test

Some tools take photos that belong to the tool, not to your shoot. Each is an ordinary capture, InitiateCapture 0x9011, downloaded the usual way, but the engine sends the file to a folder for that kind under `~/Library/Caches/PentaxUtility/` instead of the save folder:

| Kind | Folder | Focus mode |
| --- | --- | --- |
| Live View's focus check | `FocusCheck` | 2, no autofocus |
| Hot Pixel Check's dark frame | `DarkFrame` | 2, no autofocus (the cap is on) |
| AF Fine-Tune Helper's test shot | `FineTune` | 3, autofocus then the shot |
| Focus Stacking's shots | `FocusStack` | 2, no autofocus |
| Lens Test's shots | `LensTest` | 3 or 2, as the tool's Autofocus setting says |

After the first file only its partner with the same name (the other half of RAW+JPEG) counts as part of the side shot, for up to 5 s, so a photo taken on the camera straight after still goes to the save folder. Any other shot ends the side shot. A kind's folder is emptied before its next shot (for AF fine-tune, before each series) and when the app starts or quits. The files stay on the memory card.

Focus Stacking and Lens Test keep their shots: the app moves each file from the cache into a dated folder under `Focus Stacks` or `Lens Tests` in the save folder as it arrives.

Focus Stacking sends its focus moves in steps of at most 7 (0x9016 or 0x9017), split evenly so no part is a lone small step, the same commands for its gap buttons and between shots, plus one gap back and forward before the first shot to take up play in the focus drive. Then a pause in the engine's queue (no camera command, up to 10 s) so the camera settles, then the shot. Lens Test sets the aperture (0x1016 SetDevicePropValue, as for the exposure controls), pauses 1 s, then shoots. In M (exposure mode 8 in GetAllConditions) the ISO and shutter speed stay put, so on 14 December a KP series at ISO 800 got a stop darker at each aperture; from 0.9.2 Lens Test also sets the shutter speed (0xD00F) to the allowed speed nearest the one that keeps the exposure, and puts it back at the end. A Pixel Shift shot arrives as one DNG of about 105 to 117 MB from a KP, downloaded in four image reads of about 28 MB; LibRaw reports four frames in it.

Before a dark frame or a fine-tune shot the app turns live view off (0xD035), because live view keeps the mirror up and its contrast autofocus ignores AF Fine Adjustment. With "Turn focus away first" on, each fine-tune shot is preceded by a focus step of 5, alternating near and far, so the camera focuses from scratch. Whether the cameras accept focus steps with live view off is still to be checked.

## Camera Info

Read-only, standard PTP:

| What | Command | Notes |
| --- | --- | --- |
| Model, firmware | GetDeviceInfo 0x1001 | Read again each time. The serial number is never shown or logged |
| Memory cards | GetStorageIDs 0x1004, GetStorageInfo 0x1005 | An ID whose low 16 bits are 0 is an empty slot. Free space, capacity, free shots and the slot's description are shown. The volume label is left out because it can hold a name the owner gave the card. The K-1 (firmware 2.41) lists four IDs (0x00010001 to 0x00040001) for its two slots and the KP two for its one; the extras answer with 0x3FFF_FFFF_C000 bytes (about 70 TB) free of the same, 0 free shots and a 9-character description of stray bytes, so entries over 16 TB, with more free than capacity or with a description outside printable ASCII are left out. The free shot count is unreliable: a K-1 gave 886,474 for 122 GB free and a KP 1,321,121 for 5 GB, though the K-1 also gave a sensible 1,107 for 60 GB. It is shown only when it works out to 2 to 300 MB a photo; otherwise the app estimates from about 1.4 MB per megapixel |
| Battery | GetDevicePropDesc 0x5001 (BatteryLevel) | Shown as a share of the range or list the camera gives. Whether Pentax bodies report a useful level is not known yet. Camera Health Log keeps it with the camera's own number and scale. Battery health (wear or charge cycles) has no standard PTP property and none is known for Pentax, so the log names it as not reported |
| Clock | GetDevicePropValue 0x1015 and SetDevicePropValue 0x1016 on 0x5011 (DateTime) | A PTP string, "YYYYMMDDThhmmss", optionally with ".s" and a zone. Read whenever Camera Info reads the camera; set only when you press Set to Mac Time or turn on setting it at each connection. The Mac's local time is sent at the start of a second, then read back. Not yet tried on a Pentax body |

Shutter count and camera temperature come from the photo, not over USB: Pentax maker note tags 0x005D (ShutterCount) and 0x0047 (CameraTemperature), as documented in ExifTool's Pentax module. The count is stored XOR-ed with the maker note Date (0x0006) and Time (0x0007): count = raw ^ date ^ (0xFFFFFFFF − time), each read big-endian, with the 3-byte time padded by a zero byte. The reader handles the "AOC\0" header (JPEG and PEF), the "PENTAX \0" header (newer bodies and DNG private data 0xC634) and Adobe's "Adobe\0MakN" wrapper.

## Camera check report

Read-only: DeviceInfo (serial number left out), the model match, the vendor-mode flags, storage IDs, a hex dump of the status block, and the descriptors for 0x5001, 0x5005, 0x5007, 0x500A, 0x500F, 0x5010, 0x5011, 0xD00F, 0xD013, 0xD01B, 0xD01E and 0xD035.
