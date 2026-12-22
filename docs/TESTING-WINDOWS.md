# Trying PentaxUtility for Windows with a camera

The whole Windows version was built in one go and has only been checked by
the automatic tests on GitHub's Windows machines, with no camera. This list is
the first real try, with a K-1, KP or K-3 Mark III on Windows 11 and then
Windows 10 (64-bit). Go through it in order: the first two parts decide
whether the rest can work.

Nothing here changes a camera setting except the ones you change yourself and
the clock when you set it. The log is in `%LOCALAPPDATA%\PentaxUtility\Logs`
(Camera > Show Log Files). It never holds serial numbers or the camera's
Windows device path. When something goes wrong, send the newest log file and
say which step, with the time.

## 0. Getting it

1. On the repository's Actions page, open the newest green "Windows build"
   run and download the artifact. It holds `PentaxUtility-1.0.2-Setup.exe`
   and `PentaxUtility-1.0.2-Windows.zip`.
2. Run the Setup. It isn't signed, so Windows SmartScreen says "Windows
   protected your PC": choose More info, then Run anyway. It installs for
   your user only, with no administrator question, and adds PentaxUtility to
   the Start menu. (Or unzip the zip anywhere and run `PentaxUtility.exe`.)
3. Start PentaxUtility. The window should open with the tool list on the left
   in three groups (Shooting, Camera, Focus and lens). Choose Help > About
   PentaxUtility: it should say 1.0.2 and name LibRaw.
4. If it doesn't open at all, open a Command Prompt in the install folder
   (`%LOCALAPPDATA%\Programs\PentaxUtility`) and run `pentaxcli version`.
   Send what it prints.

## 1. The camera connects

This is the part the whole port rests on: Windows' own camera driver has to
pass Pentax's own USB commands through. PentaxProbe showed on 21 December,
on Windows 10 22H2, that it does with all three bodies: the K-1 (firmware
2.41), KP (1.31) and K-3 Mark III (2.13) each entered control mode, read the
status block, ran live view (about 14 frames a second on the K-1 and KP, 10
on the K-3 Mark III), took a shot and downloaded it (about 10 MB/s on the
K-1 and KP, 31 MB/s on the K-3 Mark III). Windows' driver lists only one
vendor command for the K-1 and KP and none for the K-3 Mark III, but passes
them all, so the app doesn't go by that list. Focus moves (used by Live View,
Focus Stacking, Star Focus Meter and AF Fine-Tune Helper) weren't part of
PentaxProbe, so step 6 below is their first try on Windows.

1. Set the camera's USB connection to PTP (on the K-1 and KP: Setup menu >
   USB Connection > PTP; the K-3 Mark III uses PTP always). Turn it on and
   plug it in.
2. Within a few seconds the header should show the camera's name with a green
   dot and "Pentax control mode". If it says "Basic mode: no shooting" on one
   of these three bodies, Windows didn't pass the vendor commands: stop here,
   run `pentaxcli info` from the install folder, and send its output and the
   log.
3. In Tether, choose a save folder (File > Choose Save Folder, Ctrl+O) and
   press Take Photo (Ctrl+Enter). The photo should download to the folder,
   named as on the Mac. Try JPEG, RAW (PEF and DNG) and RAW+JPEG.
4. Change aperture, shutter speed, ISO and exposure compensation in the
   app, and on the camera's dials. Each should follow the other.
5. Set the interval timer to 3 shots 5 seconds apart and start it.
6. Open Live View with an AF lens and press → and ←: the focus should move.
   This is the first check of the focus commands over Windows' driver.

## 2. Unplugging

1. With the camera idle, pull the cable. The header should say the camera is
   gone within a few seconds and the window should stay usable. Plug it back
   in: it should connect again by itself.
2. Start Live View, pull the cable while the picture moves, plug it back in.
   Live View should be startable again.
3. Pull the cable during a download. The folder should hold no half-written
   file, and the next shot after plugging back in should download.

## 3. The viewer

1. Window > Open Viewer (Ctrl+Shift+T). Take photos: each should show as soon
   as it has finished copying. Check portrait shots stand upright.
2. ← and → move between photos, Home and End (or L) go to the first and
   newest. The info bar shows at each change and fades; I pins it.
3. Double-click, Space or Z shows 100%; drag to move around, Esc goes back.
   With RAW+JPEG, the right-click menu's Options can show the RAW instead: a
   RAW shows its camera preview first and LibRaw's full picture at 100%.
4. F (or F11) is full screen, Esc leaves it. If you have a second screen,
   right-click > Show on Display moves the viewer there, and it opens there
   next time.
5. Right-click > Options: try Wait for the Next Photo, Jump to Each New Photo
   off, Keep Display Awake. Close the viewer and the main window: nothing
   should be left running in Task Manager.

## 4. Live View and Camera Info

1. Live View: start it, check the frame rate in the header, the grid, focus
   peaking at the three sensitivities, and the histogram against a bright
   window. With an AF lens try ← → (small), Alt+← → and Shift+← → moves, and
   A for autofocus. Click a detail and press F for the 100% focus check, then
   200%, then Esc. Leave the tool: live view should stop.
2. Camera Info: compare battery, free space and free shots with the camera's
   own display, with one and two cards. Drop a JPEG, PEF and DNG from each
   body and check the shutter count. Check the clock against the PC's, press
   Set to PC Time, and check the camera's menu shows the new time.

## 5. The measuring tools

Use the same setups as on the Mac. Results should be close to the Mac's but
needn't be identical: Windows reads RAW files with LibRaw where the Mac used
Apple's RAW engine, so figures from RAW files can differ a little. If you
have Mac results for the same files, drop the same files on both and note any
large differences.

1. Hot Pixel Check: cap on, 30 s at ISO 1600, Take Dark Frame. Take a second
   one; most pixels should be "still there". Drop an ordinary photo: it should
   warn it's too bright.
   If a dark frame is called too bright, run `pentaxcli.exe hotpixels <file>`
   from the app folder on it and send the output: it prints the background
   level the check saw (above 25 counts as lit). Fixed after the K-3 III run
   (RAW files were brightened automatically; the Mac doesn't do that).
2. Sensor Dust Check: f/16 to f/22 at a white wall or sky, +1 EV. Check the
   grade, the map and the flip view. Drop an older check's photo and compare.
3. Camera Health Log: the body should appear with its shutter count. Name it,
   export the CSV, and check the CSV opens in Excel.
4. Star Focus Meter: indoors with a pinhole light or outdoors on a star. Try
   live view measuring and a sweep of test shots, and Sweep Again Here.
5. AF Fine-Tune Helper: run a series at the camera's suggested values and
   check the chart and the "Sharpest at" line.
6. Lens Test: save the chart PDF and open it (it should print at A4/Letter
   with black squares). Shoot a series over 4 or 5 apertures in RAW+JPEG,
   then Save CSV and compare with a Mac CSV if you have one.

## 6. Film, stacking and Pixel Shift

1. Film Scanning: shoot a colour negative and a black-and-white one. Check the
   positive looks right, try Fine-tune, and save a TIFF. Open the TIFF in
   another app (Photoshop, Affinity, GIMP or Windows Photos): it should be
   16-bit and sRGB.
2. Focus Stacking: with live view, mark the start and end, shoot 8 shots in
   RAW+JPEG, then Show in File Explorer. Choose a stacking app (Helicon Focus,
   Zerene Stacker or Affinity Photo's .exe) and Open RAW in it.
3. Pixel Shift: with Pixel Shift Resolution on, press Shoot. The merged TIFF
   should appear in a Pixel Shift folder beside the RAW. On the K-3 Mark III
   the log should say it mended the link. Drop a K-1 Pixel Shift file and
   watch Task Manager: a few hundred MB to about 1.6 GB during the merge is
   expected; note it if it goes past 2 GB or stays high afterwards.

## 7. Windows 10

Repeat parts 0 to 3 on a Windows 10 PC (version 1809 or later, 64-bit). The
window looks a little plainer there (no rounded corners or Mica), which is
expected.

## First run with the K-1 (21 December, Windows 10)

Tethered shooting in RAW+JPEG, the interval timer, Live View with the focus
check, focus moves, Focus Stacking (several series, both directions), a Pixel
Shift merge, Camera Info and setting the clock all worked, and the camera was
picked up again after it went away. Fixed after it: a memory card named "K-1"
was called a camera that can't connect; the clock line said "from the Mac".
Still to look at: a 30 s dark frame arrived after the app had stopped waiting
for it (the app knew the shutter as 1/60), so it was saved as an ordinary
photo. A fix belongs in the engine shared with the Mac app; on 21 December
Tong chose to leave it for now, so set the dark frame's shutter speed in Hot
Pixel Check itself rather than on the camera.

## What's known to be different from the Mac

- The window is WinUI, so controls look like Windows controls; the layout,
  words and order follow the Mac app.
- RAW files are read with LibRaw, so RAW measurements can differ slightly
  from the Mac's, and the viewer's RAW at 100% is LibRaw's rendering.
- Settings are kept in `%APPDATA%\PentaxUtility`; a Mac's settings and
  history don't carry over.
- The installer and the app aren't signed, so SmartScreen warns once.
