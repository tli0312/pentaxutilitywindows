# PentaxUtility

**Twelve tools for your Pentax camera, in one native Mac app.** Shoot tethered, focus on stars, find your lens's sharpest aperture, check the sensor for dust and hot pixels, scan film with the camera and merge Pixel Shift photos, all over a USB cable on a Mac.

No Java, no Rosetta and no driver to install: it talks to the camera through macOS's own Image Capture framework.

**[Download the latest version](https://github.com/tli0312/PentaxUtility/releases)** · macOS 14 Sonoma or later · Apple silicon and Intel · free and open source (GPLv3)

![Star Focus Meter on a K-1 with test shots, the star size graphed against the focus position, and Find Best Focus](docs/screenshots/star-focus-meter.png)

## What it does

| | Tool | What it does for you |
| --- | --- | --- |
| **Shooting** | [Tether](#tether) | Shoot from the Mac and have each photo land in a folder, with an interval timer and a viewer that shows photos as they arrive. |
| | [Live View](#live-view) | The camera's view on your Mac, with a grid, a histogram, focus peaking and a full-resolution focus check. |
| | [Film Scanning](#film-scanning) | Turns film negatives you photograph with the camera into positives, with the positive shown live while you frame. |
| | [Focus Stacking](#focus-stacking) | Shoots a focus stack with even steps between shots, ready for your stacking app. |
| | [Pixel Shift](#pixel-shift) | Merges Pentax Pixel Shift photos into full-colour 16-bit TIFFs, with motion correction. |
| **Camera** | [Camera Info](#camera-info) | Battery, memory cards, firmware and the camera clock (set it to the Mac's time), plus the shutter count from any photo. |
| | [Hot Pixel Check](#hot-pixel-check) | Counts the hot pixels in a dark frame and shows which are new since last time. |
| | [Sensor Dust Check](#sensor-dust-check) | Maps the dust on your sensor from one sky shot and shows where to aim the blower. |
| | [Camera Health Log](#camera-health-log) | Keeps a history of each body's shutter count, temperature, firmware, battery, hot pixels and dust. |
| **Focus and lens** | [Star Focus Meter](#star-focus-meter) | Measures star size so you can nail focus at night, and can sweep the focus and find the best point by itself. |
| | [AF Fine-Tune Helper](#af-fine-tune-helper) | Finds the AF Fine Adjustment value that gives the sharpest focus with a lens. |
| | [Lens Test](#lens-test) | Measures sharpness from centre to corners at every aperture, and how much the corners darken, from a chart you print. |

Every tool has been tried with a K-1 or a KP, and the K-3 Mark III has run Live View, tethered shooting, Focus Stacking, Pixel Shift, Camera Info, Hot Pixel Check, AF Fine-Tune Helper and the full Film Scanning test. Photos from a K10D have been tried in Camera Info, Hot Pixel Check, Sensor Dust Check and Camera Health Log. A K-3 II has connected in basic mode on an Intel Mac. The current version is 1.0.2 beta; [CHANGELOG.md](CHANGELOG.md) lists what changed in each version.

## Get started

### What you need

- A Mac with macOS 14 Sonoma or later. Apple silicon Macs can use either DMG. Intel Macs need the Universal DMG, which has been reported working on one Intel Mac; the app was made and tested on Apple silicon.
- For camera control, a Pentax camera and a USB data cable. Charge-only cables look the same but carry no data, so the camera won't show up with one. It has been tried on the K-1, KP and K-3 Mark III. The K-1 Mark II and K-3 Mark III Monochrome share their commands and should work. The K-3, K-70, KF and 645Z are listed but untested, so some tools may not work on them. The K-3 II, K-30, K-50, K-S1 and K-S2 can't be controlled over USB. A K-3 II has been tried on an Intel Mac: it connects in basic mode, where Camera Info reads its battery, memory cards, clock and firmware, but the camera has no capture command, so Take Photo is off. If you try one that isn't confirmed, please send the log file so it can be added.
- Several tools also work on photos you drop on them, with no camera connected, so cameras that can't connect over USB can still use them. See [Older and unsupported cameras](#older-and-unsupported-cameras).

### Install

1. Download a DMG from the [Releases page](https://github.com/tli0312/PentaxUtility/releases): `PentaxUtility-<version>-AppleSilicon.dmg` for an Apple silicon Mac (smaller), or `PentaxUtility-<version>-Universal.dmg` for an Intel Mac or if you're not sure. The app in the Apple silicon DMG won't run on an Intel Mac.
2. Open it and drag PentaxUtility to Applications.
3. The app isn't notarized by Apple, so the first time you open it macOS says it can't check it. Open System Settings > Privacy & Security, press **Open Anyway** for PentaxUtility, and open it again.

You can also [build it yourself](#build-it-yourself).

### Connect the camera

- Quit PentaxTether, PentaxWifi, Image Capture, Photos and Lightroom. Only one app can control the camera at a time.
- Stop Photos or Image Capture opening on connect: open Image Capture with the camera connected, choose the camera, and set "Connecting this camera opens" to **No application**.
- On the camera, set the USB connection mode to **PTP**, use a single-frame drive mode, and a stills exposure mode (P, Av, Tv, M).
- **A full memory card slows connecting.** When the camera connects, macOS reads the list of every photo already on the card before it lets an app use the camera, and on a card with thousands of photos that takes a minute or more. The app asks the camera a harmless question (its battery level) while macOS reads, and starts as soon as the camera answers. Whether the camera answers that early depends on the body; if it doesn't, the header shows how far macOS has got. A fresh or emptier card in the first slot connects at once.

If the cable comes out, the app notices and connects again by itself when you plug it back in, also in the middle of Live View or a download.

### Older and unsupported cameras

Bodies the app can't control over USB, such as the K-3 II, K-30, K-50, K-S1, K-S2 and older ones like the K10D, can still use the tools that work on photos you drop on them or choose:

- **Camera Info:** the shutter count and camera temperature from a photo.
- **Hot Pixel Check:** a dark frame you took with the lens cap on.
- **Sensor Dust Check:** a photo of a plain sky or wall at f/16 to f/22.
- **Camera Health Log:** photos you add, plus the Hot Pixel and Sensor Dust checks. Firmware and battery level are shown as not available, since those come over USB.
- **Pixel Shift:** drop PEF or DNG files, or use Merge File or Merge Folder. This is the way in for K-3 II and K-70 Pixel Shift files.
- **Lens Test:** chart shots you took yourself, with the aperture and lens read from each file.
- **Film Scanning:** drop scans you took, or use Convert Folder.

Photos from a K10D have been tried in Camera Info, Hot Pixel Check, Sensor Dust Check and Camera Health Log. Pixel Shift files from a K-3 II or K-70 haven't been tried yet. The oldest bodies may not write a shutter count or temperature into their photos; the K10D's photos give the shutter count.

Each tool below starts with a screenshot of it connected to a camera: a K-1, or a K-3 Mark III for Film Scanning.

## Shooting

### Tether

![Tether on a K-1: Take Photo, the interval timer, the exposure settings and the photos saved this session](docs/screenshots/tether.png)

**Take Photo** (with autofocus first if you like) shoots and downloads the photo to the save folder. The interval timer takes a set number of photos a set time apart, and aperture, shutter, ISO and exposure compensation can be changed from the Mac (those the camera's mode dial sets are greyed out). Each photo saved in the session is listed with its size and download time.

**The viewer** (Window > Open Viewer, ⇧⌘T, or the **Open Viewer** button) shows the photos in the save folder as they arrive. Its choices are on its right-click menu: jump to each new photo, RAW or JPEG of a pair, display, and keeping the display awake. Keys: ← → Home End to move, Space or Z to zoom, F for full screen, I for the info bar, L for the newest photo, and Esc.

### Live View

![Live View on a K-1 with the fine grid, the histogram and the focus check box](docs/screenshots/live-view.png)

The camera's live view on the Mac, with a grid (thirds or fine), a histogram, focus peaking (red on the sharpest edges, three sensitivities) and the focus buttons. Live view stops when you leave the tool, because it keeps the mirror up.

Over USB the K-1 and KP send small 720 × 480 frames with no magnified view, so for critical focus use the **focus check shot**: click the picture to put the yellow box where you want to check, then press **Focus Check** (F). It takes a full-resolution photo without autofocus and shows the area under the box at 100% (or 200%). That photo isn't saved to your folder. It goes to a cache folder that is emptied on the next focus check and when the app quits, and it stays on the memory card.

| Key | Action |
| --- | --- |
| ← → | Focus nearer, farther (small step) |
| ⌥← ⌥→ | Medium step |
| ⇧← ⇧→ | Large step |
| A | Autofocus without a photo |
| F | Focus check shot |
| Space | Take a photo to the save folder |
| Esc | Back to live view from the focus check |

The histogram comes from the live view frame, which the camera has already processed, so it is a guide to the JPEG rather than the RAW file.

### Film Scanning

![Film Scanning on a K-3 Mark III, showing a black and white negative as a positive in live view, with the film, film base, adjust and saving settings](docs/screenshots/film-scanning.png)

Turns film negatives shot with the camera into positives. Put the negative on an even light (a light pad, or a phone or tablet at full white in a dark room) in a holder that keeps it flat, and use a macro lens.

- **Live:** with the camera in Pentax control mode, Start Live View shows the negative as a positive, balanced frame by frame, for framing and focus. It comes from the camera's small processed JPEG, so its colour is only a guide.
- **Shoot** (⌘↩) takes the frame into your save folder as usual. With **Convert each new shot** on, the tool converts it straight away and shows the positive. With RAW+JPEG it waits a moment for the RAW file and converts that.
- **Film base:** the clear orange film between frames sets where black is. The tool finds it in each frame when some clear film edge shows and no bare light does. If the sprocket holes or bare light are in the frame, press **Pick Base…** and click the film edge once per roll.
- **Same colour for the whole roll:** each frame is balanced on its own until you turn this on with a well balanced frame showing; then every frame uses that frame's colour.
- **Adjust:** brightness, contrast, warmth and tint change the preview at once. **Convert Again** saves the shot with them.
- **Black and white** film uses one channel mix and ignores warmth and tint.
- **Convert Folder…** converts every scan in a folder with the current settings, the RAW file where there is one.
- Rotate and flip turn the picture and convert the last shot again.

Positives are saved as 16-bit TIFF files (LZW, sRGB) in a **Positives** folder beside each scan, named like `IMGP1234-positive.tif`. A K-1 frame is about 200 MB. Converting a frame again replaces its TIFF. RAW files are read with macOS's own RAW engine with the tone curve off, so the conversion works on the light that came through the film.

The conversion is a straightforward one (film base, a density curve per channel, a stretch from the darkest to the brightest part of each channel), meant to give a good starting point for editing. Negative Lab Pro, RawTherapee's film negative tool or darktable's negadoctor go further if a roll needs it.

Film Scanning has been tested in full on a K-3 Mark III: colour and black and white negatives, RAW, JPEG and RAW+JPEG, picking the base, rotating and flipping, and converting scans with the camera unplugged.

### Focus Stacking

![Focus Stacking in live view, with the range, the steps between shots and the gap buttons](docs/screenshots/focus-stacking.png)

Shoots a focus stack: a series of shots with the focus moved a set number of steps between them, for merging in Helicon Focus, Zerene Stacker or a similar app. It needs the camera in Pentax control mode, an autofocus lens set to AF, and a tripod.

- **Find the range:** in live view, focus on the nearest part of the subject and press **Mark Start**. Move to the farthest part with the gap buttons (← and →, or ⇧ for five gaps) and press **Mark End**. Each press moves one gap between shots, the same move the series makes, so live view shows how far apart two shots will be; if it barely changes the focus, raise the steps between shots first. The fine buttons (⌥← and ⌥→) make the smallest move the KP accepts (3 steps) to set the start. The tool counts the gaps between the marks and sets the number of shots and the direction. You can also set the shots and direction yourself.
- **Shoot the series:** choose the steps between shots and how long to wait after each move, then press **Start Series** (⌘↩). The series is shot in live view, since Pentax bodies move the lens on command only in live view; it starts on its own if it's off. Before the first shot the lens moves one gap back and forward again, so the play in its focus drive is taken up and the first gap is as long as the rest. The tool checks live view's sharpness around each move and says at the end if a move didn't hold. With RAW+JPEG each shot waits for both files before focus moves on; a shot that brings no photo is taken once more, and a second miss stops the series and says so. **Stop After This Shot** ends it early and keeps what was taken.
- **Merge:** the shots are saved in `Focus Stacks/<date and time>` in the save folder, RAW and JPEG together. **Show in Finder** opens the folder, **Return Focus** moves focus back to where the series started, and **Choose Stacking App…** picks the app that **Open RAW** or **Open JPEG** hands the files to.

The camera reports no focus distance, so the range is counted in its own focus steps, whose size changes with the lens and the distance. The camera takes at most 7 steps in one command, so a larger gap is split into even parts. On a KP, 4 steps between shots was a small change, 8 clearly visible, and 12 a good balance of speed and overlap, so 12 is the starting value; up to 60 can be set. Try a short series first and check the shots overlap, and set the exposure in manual mode so every shot matches.

### Pixel Shift

![Pixel Shift with motion correction, exposure and saving settings](docs/screenshots/pixel-shift.png)

Merges a Pentax Pixel Shift photo into one full-colour picture. With Pixel Shift Resolution on, the camera takes four frames, moving the sensor one pixel between them, so every point is seen through red, blue and two green filters. Putting them together gives each pixel its own red, green and blue with no demosaicing, so fine detail and colour are cleaner than in a single shot. The camera saves all four frames in one PEF or DNG file.

- **From the camera:** with the camera in Pentax control mode and **Merge each new shot** on, each Pixel Shift RAW file is merged as it arrives. Shoot from the camera or with **Shoot** (⌘↩). JPEGs and ordinary shots are left alone.
- **From files:** drop PEF or DNG files on the picture, or use **Merge File…** or **Merge Folder…**. In a folder, files that aren't Pixel Shift files are passed over.
- **Motion correction:** where something moved between the frames, the two green samples of a pixel disagree by more than the noise. Those places are filled from the first frame alone, so they show no colour fringes, at single-shot detail. **Low**, **Normal** and **High** set how small a movement counts; **Off** merges everything, for a still subject. **Show movement** tints those places red.
- **Exposure** brightens or darkens the TIFF. The preview follows the slider; **Merge Again** saves with it.

Merged pictures are saved as 16-bit TIFF files (LZW, sRGB) in a **Pixel Shift** folder beside each RAW file, named like `IMGP1234-pixelshift.tif`. A K-1 picture is about 200 MB, and merging one uses about 1.6 GB of memory at its peak. Merging a file again replaces its TIFF. Shots taken with **Shoot** on a K-3 Mark III merge as they arrive; that camera sends one link in the file wrong over USB, and the app mends it and notes it in the log. The TIFF uses the camera's white balance and LibRaw's colour matrix for the camera, with no tone curve or sharpening, so it is a flat starting point for editing and can look darker than the camera's JPEG.

## Camera

### Camera Info

![Camera Info on a K-1: model, firmware, battery, both memory cards, the camera clock and the current settings](docs/screenshots/camera-info.png)

From the camera: model, firmware, whether Pentax control mode is on, battery level and the memory cards (free space and about how many more photos). The camera's own count of photos left is shown only when it makes sense for the free space; otherwise the app estimates it from a typical RAW file for that body and says so. The serial number is never shown or logged. **Run Camera Check** saves a full read-only report.

**Clock:** the camera's date and time beside the Mac's, and how far apart they are. **Set to Mac Time** sets the camera to the Mac's local time, to the second, and reads it back; **Set it each time a camera connects** does that on every connection, so each body you plug in is put right. The camera's own time zone, daylight saving and World Time settings are left alone. A body that doesn't offer its clock over USB says so.

**From a photo:** the shutter count and camera temperature that Pentax bodies write into each photo. It reads the newest photo in the save folder, or any Pentax JPEG, PEF or DNG you drop on the window or choose. The shutter count counts mechanical shutter releases only, not live view or video, and a service can reset it.

### Hot Pixel Check

![Hot Pixel Check with the dark frame steps and a saved check in the history](docs/screenshots/hot-pixel-check.png)

Finds the pixels that stay bright in a dark frame, a photo taken with the lens cap on. With the camera in Pentax control mode, set the shutter speed and ISO in the tool and press **Take Dark Frame** (⌘↩). The tool takes the shot without autofocus and keeps it out of your save folder. You can also drop or choose a dark frame you took yourself.

For a fair count, turn off Long Exposure NR and High-ISO NR in the camera and shoot RAW. With RAW+JPEG the RAW file is measured. RAW files are rendered with noise reduction and sharpening off, so single hot pixels aren't smoothed away; the count is what a RAW converter shows, which may differ a little from the sensor itself.

The result shows the count, a map of the frame and the brightest pixels, and splits the count by brightness: the very bright ones (200 and up) are the dots you'd see in a long exposure, while faint ones usually stay hidden in the noise. Each check is saved on this Mac and compared with the previous check of the same body, so you can see which pixels are new, still there or gone, for example after running Pixel Mapping in the camera. A photo that is too bright to be a dark frame is measured but not saved.

A check is most useful as a record: compare one taken now with one after a Pixel Mapping, after a season of long exposures, or on a used body you're thinking of buying. Heat raises the count, so compare checks taken at a similar camera temperature.

### Sensor Dust Check

![Sensor Dust Check with the test shot steps and a saved check in the history](docs/screenshots/sensor-dust-check.png)

Maps the dust on the sensor from a photo of a plain bright sky or a plain wall, taken at f/16 to f/22 with the subject blurred. Dust sits a little in front of the sensor, so it casts a soft shadow that is sharpest and darkest at small apertures. With the camera in Pentax control mode, set the aperture, exposure compensation and ISO in the tool and press **Take Test Shot** (⌘↩). The shot is taken without autofocus and kept out of your save folder. You can also drop or choose a photo you took yourself.

How to take it: switch the lens to manual focus and turn it so the subject is a blur (closest distance for a sky, infinity for a nearby wall), fill the frame, hold the camera level, and add about +1 EV so the frame is bright but not white. A lens at 50 mm or longer shows dust most clearly. Shoot RAW or RAW+JPEG; with RAW+JPEG the RAW file is measured.

The tool takes out the lens's falloff and any gradient in the sky, then looks for small patches darker than the area around them. Each spot gets a depth (the share of light it blocks) and a grade:

- **Dark** (25 % and more): shows in sky even at middle apertures.
- **Noticeable** (15 to 25 %): shows from about f/11.
- **Faint** (under 15 %): shows only in smooth sky at small apertures.

The result gives a rule-of-thumb verdict (looks clean, a few spots, or worth cleaning), a map with a ring round each spot over a raised-contrast copy of the photo, and the darkest spots by place in the frame. The lens turns the picture upside down, so the map can be flipped to show the sensor as seen looking into the camera, which is where you'd aim a blower.

Each check is saved on this Mac and compared with the previous check of the same body, so you can see which spots are new, still there or gone, for example after a day of lens changes or after cleaning. A photo that is too dark, nearly white, or not plain enough (detail, clouds or shadows) is measured and shown with a note, but not saved. Checks at different apertures show different faint spots, so compare checks taken at the same aperture.

RAW files are measured in linear light, with Apple's tone curve, local tone mapping, lens corrections, sharpening and noise reduction off. Checks made before 0.9.7 measured depth differently: the history marks them, and new checks aren't compared with them.

### Camera Health Log

![Camera Health Log for a K-1: shutter count, temperature, firmware, battery, hot pixels, dust and the history](docs/screenshots/camera-health-log.png)

A running history of each camera body, built as you use the app, with nothing extra to shoot:

- **Firmware**, noted when the camera connects.
- **Battery level**, when Camera Info is read, or when you press **Read Camera Now** in the tool, as the camera reports it over USB.
- **Shutter count and temperature**, from the first photo saved in each session, or from photos you drop or choose.
- **Hot pixels and dust**, from the checks saved in Hot Pixel Check and Sensor Dust Check.

**Battery health** (wear or charge cycles) shows as "Not reported over USB": the camera doesn't send it, so it isn't guessed. The battery menu on the camera or the charger is the place to check it.

The tool shows the newest of each reading with when and where it came from, the shots since the first count in the history, the warmest temperature so far, and the hot pixel and dust counts against the check before. **Export CSV…** saves one camera's history (**Export All Cameras…** saves every camera's), one row per reading. A reading is noted only when it changed or six hours have passed, so the history doesn't fill with repeats.

**More than one body of a model:** Camera Health Log, Hot Pixel Check and Sensor Dust Check keep a separate history for each body, so two K-1s each get their own. Camera Health Log shows each body's ID, and **Name This Camera…** gives it a name, like Main K-1, that shows in all three tools. Until then, two bodies of one model show as PENTAX K-1 (1) and (2). Checks from before 0.9.6 have no body ID and go with the first body of that model the app sees; with two bodies, Camera Health Log asks which one that older history belongs to.

## Focus and lens

### Star Focus Meter

![Star Focus Meter on a K-1 with test shots, the star size graphed against the focus position, and Find Best Focus](docs/screenshots/star-focus-meter.png)

Helps you focus on stars at night. It shows one number, the half-flux radius of the stars in a box you draw: the radius in pixels that holds half of each star's light, as a median over the stars. It falls as the stars get sharper, so focus is best where it is smallest. A graph shows every reading, in the order taken (**Reading**) or against the focus position (**Focus position**), so the low point is easy to see while you turn the ring or step focus.

- **The box:** drag on the picture to draw it around a few stars, away from the edges and from anything bright on the ground. **Whole Frame** measures everything. Green circles mark the stars measured; orange ones are clipped and are left out when enough others are measured.
- **Live view:** with the camera in Pentax control mode, **Start Live View** and the number updates a few times a second. Live view is 720 × 480, so only bright stars register; point at one and draw the box around it.
- **Test shots:** **Take Test Shot** (⌘↩) takes a full-resolution shot with the exposure set on the camera and measures it. It is slower but much more precise, and fainter stars count. **Repeat** keeps shooting until you press **Stop**, so you can turn the ring between shots. Test shots are kept out of the save folder and the viewer, and each one replaces the last. With RAW+JPEG the JPEG is measured, because it opens much faster.
- **Focus buttons:** with an autofocus lens, the buttons (or the arrow keys, as in Live View) step focus and count the position. **Set to 0** starts the count again and clears the readings. With a manual lens, turn the ring and watch the number.
- **Find Best Focus:** with an autofocus lens, the camera steps focus through a range centred on where it is now (9 shots, 2 steps apart to start), takes a test shot at each, fits a curve to the star sizes and moves to the bottom of it, coming back from the same side to take up play in the focus drive. If the smallest stars were at or next to an end of the range, it says so, and **Sweep Again Here** centres a new range on that spot. A shot that brings no photo is taken once more; if it still brings none, the sweep stops and says so.

The number compares focus from one reading to the next. It depends on the lens, exposure and seeing, so it isn't an absolute measure, and wind or poor seeing make it jump; look at the trend rather than one reading.

### AF Fine-Tune Helper

![AF Fine-Tune Helper after a K-1 series of -8 to +8 with three shots each: sharpest at -4, with Refine Around -4 and the sharpness chart](docs/screenshots/af-fine-tune-helper.png)

Finds the AF Fine Adjustment value that gives the sharpest focus with a lens. The camera doesn't let a computer change that value, so you set it on the camera and the tool does the rest.

1. Put the camera on a tripod in front of a flat, detailed target at your usual distance, with the lens wide open and AF-S on the centre point.
2. Choose a series (−8 to +8 in steps of 4 to start) and the shots per value, then press **Start Series**.
3. For each value the tool asks for, set AF Fine Adjustment on the camera and press **Shoot** (⌘↩). The tool turns live view off (fine adjustment applies to the viewfinder's autofocus), turns the focus a few steps away, then autofocuses and shoots, once per shot.
4. Each shot is measured in a small square at the centre of the frame; click the latest shot to move the square. The chart shows every shot and each value's average.
5. When the series ends, the tool names the sharpest value and where between values the curve peaks. **Refine Around** runs a second series one step apart.

The test shots stay out of your save folder. Remember whether the camera applies the value to all lenses or only this one.

### Lens Test

![Lens Test on a K-1 with a 35mm f/2: a series from f/2 to f/22, with the results table and the sharpness chart for the centre, middle and corners](docs/screenshots/lens-test.png)

Measures how sharp a lens is in the centre, halfway out and in the corners, at each aperture, and how much darker the middle and the corners are.

- **Save Chart PDF…** saves a printable chart of black squares turned 5 degrees. Print it at 100%, mount it flat, and fill the frame with it, square to the camera on a tripod, at ISO 100 to 400.
- **Shoot each aperture:** with the camera in Pentax control mode and the lens at its A position, pick the apertures (or **Wide Open and Full Stops**) and press **Start Series** (⌘↩). The tool sets each aperture, shoots, and puts the aperture back at the end. In Av mode the camera keeps the exposure even; in M the shutter speed follows each aperture, so every shot gets the same exposure. Turn Pixel Shift off first. With RAW+JPEG each aperture waits for both files and the RAW is measured; a shot that brings no photo is taken once more, and a second miss stops the series and says so. Autofocus can run on the first shot only, on every shot, or not at all. The shots are saved in `Lens Tests/<date and time>` in the save folder.
- **Drop shots:** you can also drop or choose chart shots you took yourself, PEF, DNG or JPEG. The aperture, lens and focal length come from each file.
- **Results:** sharpness is MTF50 in line pairs per picture height (lp/ph), measured with the slanted-edge method in nine places, then averaged per ring. The table and chart compare the shots, the picture shows where it measured (red where no clean edge was found), and **Save CSV…** saves the numbers. The Note column says when a shot was underexposed, above ISO 400, a Pixel Shift file, or had places with no clean edge.
- **Light falloff** is read from the chart's white paper, in stops darker than the centre, so it only means something when the chart is lit evenly.

RAW files are read in linear light, with Apple's tone curve, local tone mapping, lens corrections, sharpening and noise reduction off, so vignetting and corner softness are measured as the lens gives them. JPEG files are measured as the camera made them. Noise and the paper's own texture lower the measured sharpness, so shoot at ISO 100 to 400 rather than auto ISO. The numbers compare your own lenses and apertures under the same setup; they aren't lab figures, and results from before 0.9.5 aren't directly comparable with later ones.

## Your data stays on your Mac

- The app doesn't connect to the internet. Checks and histories are kept in `~/Library/Application Support/PentaxUtility/`, and logs in `~/Library/Logs/PentaxUtility/` (Camera > Show Log Files).
- The camera's serial number is never shown, saved or logged. To tell bodies apart, it goes through a keyed hash (HMAC-SHA256) with a random key made the first time on this Mac, and only the first 12 hex digits of the result are saved. That ID can't be turned back into the serial, and the same camera gets a different ID on another Mac. The key is in `~/Library/Application Support/PentaxUtility/BodySalt`, readable only by you; deleting it gives every camera a new ID, so their histories start again.
- Test shots, dark frames and focus check shots are kept out of your save folder.

## Coming from PentaxTether

PentaxUtility grew out of PentaxTether and Tether Viewer and puts both in one app. The tether window is now the Tether tool, and Tether Viewer is the viewer window, which always shows the folder Tether saves to. On first launch the save folder is taken from PentaxTether (or else from Tether Viewer), so photos keep going to the same place; other settings start fresh. Live view moved from Tether's Experimental section to its own tool, and the viewer now opens in a window (press F for full screen, or turn on Options > Open in Full Screen in its right-click menu).

PentaxTether and Tether Viewer still work and can stay installed. Run only one camera app at a time.

## Build it yourself

You need the Xcode Command Line Tools (or full Xcode). If `swift --version` doesn't print a version, install them with `xcode-select --install`.

```sh
bash scripts/make-dmg.sh              # Apple silicon
bash scripts/make-dmg.sh universal    # Apple silicon and Intel
bash scripts/make-dmg.sh both         # both, one after the other
```

These make `build/PentaxUtility-<version>-AppleSilicon.dmg` and `build/PentaxUtility-<version>-Universal.dmg`, with the app in `build/PentaxUtility.app` (ad-hoc signed). The universal build needs full Xcode from the Mac App Store; if only the Command Line Tools are selected, the script uses `/Applications/Xcode.app` for that build without changing `xcode-select`. It builds in its own folder, `.build-universal`, so both can be built in one run. After each DMG is made, the script opens it and checks that the app inside has the right architectures. The universal app has run on an Intel Mac. The first build compiles LibRaw as well, so it takes a few minutes longer than later ones. An ad-hoc signed app runs on the Mac that built it. To give it to other Macs without a security warning, build with a Developer ID and notarize it (needs a paid Apple Developer membership):

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=yourprofile scripts/make-dmg.sh
```

To run the tests, `swift run RunTests`. [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out, [docs/PROTOCOL.md](docs/PROTOCOL.md) lists the camera commands, and [docs/TESTING.md](docs/TESTING.md) is the checklist for trying a build with a camera.

## Credits and licence

PentaxUtility is free software under the GNU GPL version 3 (see [LICENSE](LICENSE)).

The camera command formats come from published documentation and testing in the ian-morgan99 fork of libgphoto2 (LGPL-2.1), which describes Ricoh IMAGE Transmitter 2's USB protocol, and from PentaxWifi's USB feature list. No code from either project, and nothing from Ricoh's closed camera SDK, is included.

Pixel Shift files are read with [LibRaw](https://www.libraw.org) 0.22.3, copyright LibRaw LLC, included unchanged in `ThirdParty/LibRaw` and used under the GNU LGPL version 2.1 (see `ThirdParty/LibRaw/LICENSE.LGPL` and `ThirdParty/LibRaw/COPYRIGHT`). The Pixel Shift merge itself is PentaxUtility's own code.

The app bundle and the DMG include the licence texts (`Contents/Resources/Licenses`, and a `Licenses` folder beside the app on the disk image), and the About window lists the credits.

## Related

[PentaxAI](https://github.com/tli0312/PentaxAI) is a separate app built on the same camera engine. It uses an AI server you choose to give shooting tips, explain camera test results and answer questions from the camera's manual. PentaxUtility doesn't need it, and works fully without it.
