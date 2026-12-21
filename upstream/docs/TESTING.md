# Trying 1.0.2 with a camera

A short checklist for a K-1, KP or K-3 Mark III. Live View and Camera Info were checked in 0.1, Hot Pixel Check and AF Fine-Tune Helper in 0.2, and Film Scanning in 0.3. Focus Stacking and Lens Test came in 0.4, Pixel Shift in 0.5, Star Focus Meter in 0.6, Sensor Dust Check in 0.8 and Camera Health Log in 0.9. The camera clock from 0.7 and Focus Stacking (0.8.4) were checked on a KP, and Lens Test (0.9.2), Sensor Dust Check and Camera Health Log on a K-1. On 0.9.12, Star Focus Meter worked on a K-1 indoors and under the night sky, and Lens Test, Focus Stacking and AF Fine-Tune Helper worked on a K-1 in RAW+JPEG, so every tool has now been tried with a camera. The checks for unplugging, Sensor Dust Check's grade limits and Pixel Shift memory were done on a K-1 too, and the full Film Scanning test on a K-3 Mark III. On 16 December a K-3 Mark III also ran Live View, tethered shooting, Focus Stacking, Camera Info with the clock set, Hot Pixel Check and AF Fine-Tune Helper on 0.9.12, and Pixel Shift over USB on 1.0 after its fix. Star Focus Meter and Lens Test haven't been tried on a K-3 Mark III. On 17 December photos from a K10D, which can't connect over USB, were dropped on Camera Info, Hot Pixel Check, Sensor Dust Check and Camera Health Log on 1.0, and all four worked. Nothing here changes a camera setting except the ones you change yourself, and the clock when you set it. The log is in `~/Library/Logs/PentaxUtility/` (Camera > Show Log Files).

Before you start: `swift run RunTests` should end with "All 171 tests passed".

## A camera with no capture command (new in 1.0.2)

Found on 1.0.1 with a K-3 II on an Intel Mac: it connected in basic mode, Camera Info read its battery, card, clock and firmware, but Take Photo did nothing, because the camera has no standard capture command over USB.

1. Connect a K-3 II (or another body outside the camera list). The header should say "Basic mode: no shooting", and the message should say Take Photo is off and what still works.
2. Take Photo in Tether and Live View, and Shoot in Film Scanning, should be greyed out. Camera Info should read the battery, cards and clock as before.
3. A tool that needs control mode, such as Focus Stacking, should say the camera can't be controlled over USB rather than suggesting Reconnect.
4. With a K-1, KP or K-3 Mark III, Take Photo and Shoot should work as before.

## A body that doesn't connect over USB (new in 1.0.1)

Found on 1.0 with a K10D: the Health Log said "1 shots since" and counted from the wrong photo when an older photo was added after a check, its firmware row asked to connect the camera, and the log called the camera "Not a Pentax/Ricoh camera".

1. Plug in the K10D. The log should say "K10D" looks like a Pentax camera that this app can't connect to over USB, and name the tools its photos can be dropped on.
2. In Camera Health Log, choose the K10D. Its shutter count should be the highest one in its history, and the note should count shots since the lowest, like "3 shots since the count of 12,497", with "1 shot" for one.
3. The Firmware and Battery level rows should say they aren't available because the app can't connect to this body over USB.
4. With a K-1, KP or K-3 Mark III, the Health Log should look as before, and Camera Info and Tether should connect as usual.

## Checks before 1.0: all done

All three checks left before 1.0 were done on a K-1:

1. Unplugging the camera during Live View and during a download (below).
2. Sensor Dust Check's grade limits from 0.9.8 (below).
3. Pixel Shift memory with a K-1 file (below).

Done on 0.9.12 with a K-1: Lens Test measured the centre at every aperture from f/2 to f/22 with the 0.9.9 edge fit; Star Focus Meter's sweep, its warning at an end of the sweep and a clear night; and Lens Test, Focus Stacking and AF Fine-Tune Helper in RAW+JPEG. Their sections below stay as a record.

## Pixel Shift over USB on a K-3 Mark III (fixed in 1.0)

Found on 0.9.12: a Pixel Shift DNG shot with Shoot read as three frames and wasn't merged, while the same file from the card worked. Done on 1.0 (27) with a K-3 Mark III: the camera sent the same bad link, the app mended it, and the shot merged. The steps below stay as a record.

1. With RAW (DNG) and Pixel Shift Resolution on, open Pixel Shift and shoot with Shoot. The merged picture should appear, and the log should have a line with "mended the link after the image directory".
2. Copy the same file from the card and drop it on Pixel Shift. Both merges should look the same.
3. Shoot an ordinary DNG and JPEG in Tether: they should save as before, with no such line in the log.

## Unplugging the camera

Done on a K-1. With the camera connected but idle, the cable was pulled twice: each time the app said the camera was gone within a second, stayed usable, and picked the camera up again by itself when it was plugged back in. During Live View, the app saw the camera go, connected again about 8 seconds after the cable went back in, and started Live View again by itself. During a tethered download, the download stopped when the cable came out, the app connected again about 5 seconds after it went back in, and the next shot downloaded as usual. The folder held no partial file of the interrupted photo, which was still on the memory card.

1. Open Live View with the camera connected, then pull the USB cable while the picture is moving. Check the app says the camera is gone within a few seconds, doesn't freeze or quit, and that the window can still be used.
2. Plug the camera back in. Check it connects again by itself, and that Live View can be started again.
3. Start tethering to a folder, take a shot, and pull the cable while the photo is downloading. Check the app doesn't quit, and that the folder holds no half-written file: the app writes each photo in one go, so the photo should be either whole or missing.
4. Plug it back in and take another shot. Check it downloads as usual.
5. Note anything odd in the log (Camera > Show Log Files), with the time.

## Pixel Shift memory on a K-1 file

Done on a K-1: a Pixel Shift merge peaked at about 1.6 GB, under the 2 GB line, and memory fell to about 340 MB once Pixel Shift was closed, so the merged image is let go.

1. Open Activity Monitor on the Memory tab and find PentaxUtility.
2. Merge a K-1 Pixel Shift PEF or DNG, with motion correction on and then off.
3. Note the highest Memory figure during each merge and once it's done. A few hundred MB to about 1.5 GB during the merge is expected for a 36 MP file. Note it if it goes much above 2 GB, stays high after the merge, or the Mac slows down or the memory pressure graph turns yellow or red.

## Lens Test and Focus Stacking with RAW+JPEG (new in 0.9.11)

Lens Test waited 2.5 s and Focus Stacking 2 s after a file before taking a shot as done, the same short wait that lost Star Focus Meter's shots. The K-1 Lens Test runs so far were RAW only, so they weren't caught by it. Now both wait for each shot's own files, and a shot that brings no photo is taken once more, then the series stops and says so.

1. Set the K-1 to RAW+JPEG. Run Lens Test over 4 or 5 apertures, and check each aperture has both files in the series folder, the results list every aperture, and the log has no "camera still busy" line.
2. Run a Focus Stacking series of about 8 shots in RAW+JPEG. Check the folder has 8 pairs, and that each focus move in the log comes after the previous shot's DNG is saved.
3. Set the camera back to RAW only and run a short Lens Test, to check nothing changed there.

## Star Focus Meter at the end of a sweep (new in 0.9.12)

The second indoor K-1 round on 0.9.11 got all 9 RAW+JPEG pairs. One sweep of 9 shots 4 steps apart ran from position -17 to 15, because positions carry on from the sweep before, which ended at -1. The smallest stars were at 15, the last shot, so best focus may have been beyond the range, but that was easy to miss. Focus did end up at 15: it went 8 steps back and 8 forward. Now the message says best focus wasn't found at an end, or that it was found next to an end with only one shot on that side, and Sweep Again Here centres a new sweep there. When the best is where the sweep ended, focus stays put.

1. Start a sweep with focus well off to one side of sharp, so the smallest stars come at an end. Check the message says best focus wasn't found, focus is at that end, and Sweep Again Here shows.
2. Press Sweep Again Here. Check the log line gives the new positions centred on that end, and the new sweep finds best focus inside its range.
3. Check the log has no focus moves after "sweep finished" when the best is the last shot.

## Star Focus Meter sweep with RAW+JPEG (new in 0.9.10)

The first indoor try on 0.9.9 (K-1, RAW+JPEG) sent 9 shots and got 5 photos. The sweep took a shot as done 1.5 s after its first file, but a K-1 DNG comes about 3.5 s after its JPEG. So the sweep moved on with the RAW still coming, took that late RAW as the next shot, and moved focus while the next exposure was running. A K-1 holding a photo then ignores a new shot command, though it answers OK, so every other shot was lost and the readings landed on the wrong positions. Now each shot waits for both of its files, the camera finishes and hands over a photo before focus moves or the next shot is asked for, a shot with no photo is taken once more and then reported, and late files of an earlier shot are passed over. The move back to best focus was right: back past the best spot, then forward onto it.

1. Same setup as before: K-1, AF lens, RAW+JPEG, M, the pinhole or point light indoors. Press Find Best Focus with 9 shots, 2 steps apart.
2. Check 9 photos come back (18 files), with no "camera still busy" in the log, and that each FocusControl comes after the previous shot's DNG is saved.
3. Check the star size graph makes a clean U, and the best position isn't at an end.
4. Take a test shot after the sweep and check the star size is about the best one from the sweep.
5. Try once with JPEG only, and note whether it behaves the same.

## Lens Test edges at the sharpest apertures (new in 0.9.9)

The K-1 series in 0.9.8 found no clean edge in the centre at f/5.6 to f/11, the sharpest place at the sharpest apertures, and with auto ISO lost every edge from f/8 down. The edge fit asked every one of the 73 rows in a window to hold a single clean step. With no anti-aliasing filter and the lens at its best, the paper's grain, the print's ragged toner and the noise show on a few rows, so one row was enough to throw the edge out. Now the slope noise is measured and set aside, up to one row in eight may be passed over, and rows far off the line are left out before the line is fitted again; a bent edge, a bar or plain paper is still turned away.

1. Drop the three earlier K-1 series on Lens Test again (the ISO 100 manual focus one first). Check the centre now has a value at f/5.6 to f/11, and note how many places still have no clean edge at each aperture.
2. Check the centre value peaks somewhere in f/5.6 to f/8 and drops at f/16 and f/22, as diffraction should make it.
3. Check the auto ISO series gets a note on each shot above ISO 400.
4. If any place still has no clean edge at f/5.6 to f/11, send me that shot's DNG and say which place.

## Sensor Dust Check grade limits (new in 0.9.8)

Done on a K-1: the grade limits below were set from this check, then tried and kept.

A K-1 check at f/22 in 0.9.7 found 9 spots of 7.4 to 16.1 %. None showed at f/8 or in everyday photos, so the limits are now dark from 25 %, noticeable from 15 % and faint below that. That check now reads "A few spots", with 1 noticeable and 8 faint, where 0.9.7 said "Worth cleaning". Each sensitivity's least counted depth is doubled to 8, 5 and 3 % (Low, Medium, High), to count the same spots as before.

1. Show that K-1 check again from the History. Check it now says "A few spots", 0 dark, 1 noticeable and 8 faint.
2. Check the note that earlier checks were measured differently sits on its own line below the result, with its last line whole and clear of the Raised contrast box.
3. If you can, take one sky shot at f/11 and look for the 16 % spot (bottom left). If it shows, the noticeable limit is about right; if nothing shows at f/11 either, tell me and I'll move it up.

## Sensor Dust Check depths as a share of light (new in 0.9.7)

Spot depths are now the share of light a spot blocks, so the same spot reads about twice as deep as in 0.9.5 and 0.9.6. The grade limits (dark from 12 %, noticeable from 5 %) haven't been changed yet, so more spots will come out dark or noticeable until they are tuned. Expect them to end up near dark from about 25 % and noticeable from about 10 %.

1. Take a check as before (f/16 to f/22, about +1 EV, RAW+JPEG) on the K-1.
2. Check it says earlier checks were measured differently, and that the History marks 0.9.5 and 0.9.6 checks "before 0.9.7".
3. Pick a few spots you can see in the photo and note each one's depth and whether it shows at f/8 to f/11, only at f/16 and smaller, or hardly at all. Those notes set the new limits.
4. Note whether it says the photo is too dark or nearly white. The limits are meant to match 0.9.6's.
5. Take a second check and check it is compared with the first new one.

## One history per camera body (new in 0.9.6)

With one body of a model:

1. Open Camera Health Log before connecting. Check your older K-1 history is still there under PENTAX K-1.
2. Connect the K-1 and take a photo. Check the log has "Camera body … (from the serial number over USB, hashed)" with a 12-character code, and no serial number anywhere in the log.
3. Check Health Log still shows the older history together with the new rows, with "Body" and the code above the summary, and no question about older history.
4. If the log also has "linked as one body", the camera spells its serial differently over USB and in photos. Note it; that is handled, but good to know.
5. Press Name This Camera…, give it a name, and check the name shows in Health Log, Hot Pixel Check's and Sensor Dust Check's history and the CSV.
6. Drop an older K-1 PEF or DNG, and a JPEG, on Health Log. Check they land on the same body, not a new one. If one lands on a new body, note the file type.
7. Do the same with the KP.

With two bodies of one model (if you can borrow one):

1. Connect the second body and take a photo. Check Health Log now lists both, as PENTAX K-1 (1) and (2) or by name, with different codes.
2. Check "History from before 0.9.6 belongs to" appears, and that switching it moves the older rows between the two.
3. Run a Hot Pixel Check on each. Check each is compared only with its own earlier check.

## Lens Test and Sensor Dust Check in linear light (new in 0.9.5)

RAW files are now measured with Apple's tone curve, local tone mapping and lens corrections off. Results move a little compared with 0.9.4, so this is a re-check rather than a new test.

1. Lens Test: run a series on the same lens, chart and light as a 0.9.2 to 0.9.4 test, then compare the CSVs. Sharpness (MTF50) may shift somewhat, and light falloff should show more, closer to real stops. Note any aperture that now comes out blank or underexposed.
2. Sensor Dust Check: take a check as before (f/16 to f/22, about +1 EV, RAW+JPEG). Note whether it says the photo is too dark; if so, try +1.5 EV and note which works.
3. Compare the grades with what you see: do real spots still come out dark or noticeable, and does a clean area stay free of faint spots? The grade limits (12 % and 5 %) were set on the old rendering and may need new numbers, so note the depths of a few spots you can see in the photo.
4. Check the History marks older RAW checks "before 0.9.5", and that the new check says earlier checks were measured differently instead of listing them all as new spots. Take a second check and check it is compared with the first new one.

## Licence texts and About window (new in 0.9.5)

1. Choose PentaxUtility > About PentaxUtility. Check the credits show the GPL, the source link and LibRaw, and the line under the version mentions LibRaw.
2. Open the DMG and check a Licenses folder sits beside the app, with PentaxUtility-LICENSE.txt and a LibRaw folder holding three files.
3. In the app (right-click > Show Package Contents), check Contents/Resources/Licenses holds the same files, and that the app still opens without a damaged-app message.

## Camera Info memory cards (new in 0.9.4)

1. Open Camera Info on the K-1 with both cards in. Check only SD1 and SD2 are listed, with no rows of odd characters and 70 TB.
2. Check each card says roughly how many more RAW photos fit, marked as estimated, and that the numbers are in proportion to the free space (about 50 MB a photo on the K-1).
3. On a KP, check the one card shows the same way and nothing else is listed.
4. In the log, look for "not a real card" lines for the extra entries.

## Connecting with a full memory card (new in 0.9.3)

1. Put the card with many photos in the camera, connect it, and start the app. Note how long until the header says the camera is ready.
2. While it waits, check the header says macOS is reading the photos already on the card, with seconds, a percentage and a file count.
3. In the log, look for "The camera answered after … while Image Capture is still reading the card". If it is there, the app started early; note the time and check Pentax control mode came on ("Vendor mode on") and Tether works. If it isn't, note the "Early check" lines and the "Card catalog complete after … s" line.
4. Take one photo and check only that photo is downloaded, not old ones from the card.

## Live View

1. Open Live View and press Start Live View. Note the frame rate shown in the header.
2. Switch the grid between None, Thirds and Fine.
3. Turn on Focus peaking and move the focus ring by hand. Red should gather on the edges in focus. Try the three sensitivities.
4. Point the camera at a bright window. The histogram should push to the right and "Bright clipped" should rise.
5. With the lens on AF, try ← → (small), ⌥← ⌥→ and ⇧← ⇧→. If near and far are swapped on a body, turn on Reverse and note which body.
6. Press A for autofocus without a photo.
7. Click a detail in the picture, then press F. The focus check should show that spot at 100%. Try 200%, then Esc.
8. Check that the focus check photo is not in the save folder and not in the viewer. Then press Space for a normal photo and check that it is.
9. Leave the tool and check that live view stops.
10. With the camera set to RAW+JPEG, repeat step 7. It should show the JPEG.

## Camera Info

1. Open Camera Info with the camera connected. Compare the battery level with the camera's own display, and the free space and free shots with the camera's display.
2. Try with one card and with two, and with an empty slot on the K-1 or K-3 Mark III.
3. Check the shutter count shown for the newest photo against another reader if you have one.
4. Drop a JPEG, a PEF and a DNG from each body on the window. Note any that show no shutter count.
5. Press Read Again and Run Camera Check, then send the camera check report back only if something looks wrong. Remove anything personal first.

## Camera clock (new in 0.7)

1. Open Camera Info with the camera connected. Check the Clock section shows the camera's date and time, ticking, beside the Mac's, and the difference matches what the camera's own display shows.
2. Press Set to Mac Time. Check the difference drops to "In step with the Mac" and the camera's own display (Menu > Date Adjustment) shows the new time.
3. Check the camera's time zone, daylight saving and World Time settings didn't change.
4. Turn on Set it each time a camera connects, unplug the camera, set its clock a few minutes off on the camera, and plug it back in. The clock should be put right on its own, with a line in the log.
5. Try each body. Note any that say they don't offer their date and time over USB, or refuse the new time, and send the log lines that start with "Camera clock".

## Hot Pixel Check

1. Put the cap on, turn off Long Exposure NR and High-ISO NR, set RAW+JPEG, and choose 30 s at ISO 1600 in the tool. Press Take Dark Frame.
2. Check the result shows the RAW file's name, the exposure, ISO and camera temperature, and a map. Note the count.
3. Check that the dark frame is not in the save folder or the viewer.
4. Take a second dark frame. Most pixels should show as "still there" and few as new.
5. Try Low, Medium and High sensitivity on a dropped dark frame and note the counts.
6. Drop an ordinary photo. It should warn that it's too bright and not add it to the history.
7. Optional: run Pixel Mapping in the camera's setup menu, then check again and note how many are gone.

## Sensor Dust Check (new in 0.8)

1. Open Sensor Dust Check. Put on a lens of 50 mm or longer, switch it to manual focus and turn it to the closest distance. Set f/16 or f/22, about +1 EV, and RAW+JPEG in the tool.
2. Point at a clear sky (or a plain white wall with focus at infinity) and press Take Test Shot. Check the result shows the RAW file's name, the aperture, a verdict, a map and the darkest spots.
3. Check the test shot is not in the save folder or the viewer.
4. Look at the map with Raised contrast on. The rings should sit on the dark specks you can see in the picture. Note any ring on nothing, or any clear speck without a ring.
5. Take a second test shot without changing lenses. Nearly every spot should show as "still there".
6. Try Low, Medium and High sensitivity on a dropped test shot and note the counts.
7. Drop an ordinary photo with detail in it. It should say the photo isn't plain enough and not add it to the history. Try one at f/5.6 too: it should note the wide aperture.
8. Optional: run Dust Removal in the camera's setup menu, or clean the sensor, then check again and note how many spots are gone. Try the K-1 and K-3 Mark III after a day of lens changes.

## Camera Health Log (new in 0.9)

1. Connect the camera and open Camera Health Log. Check a "Connected" row with the firmware appears, and the Firmware line matches Camera Info.
2. Press Read Camera Now. Check a "Camera Info" row with a battery level appears. Compare the percentage, and the camera's own number and scale in the row's detail, with the battery icon on the camera.
3. Take one photo from Tether. Check a "Photo" row appears with the shutter count and temperature, and that the count matches Camera Info's shutter count for the same photo. Take a second photo and check no new row appears (one per session).
4. Check Battery health says "Not available" with its reason.
5. Run a Hot Pixel Check and a Sensor Dust Check. Check both show in the history and in the summary, with the shutter count and temperature.
6. Drop a few older photos from the camera. Check each adds a row, and the summary gives the shots since the first count.
7. With a second body (K-1 or K-3 Mark III), connect it and take a photo. Check a picker appears with both cameras and each keeps its own history.
8. Press Export CSV… and open the file in Numbers or Excel. Check the columns, the Battery health column, and that the rows are oldest first. Try Export All Cameras… too.
9. Delete one Photo row and check it goes. Quit and reopen the app and check the history is still there.

## AF Fine-Tune Helper

1. Tripod, a flat target with fine detail at 2 to 5 m, lens wide open, AF-S, centre point.
2. Start a series with −8 −4 0 +4 +8 and 3 shots each. Set the camera to −8 and press Shoot.
3. Watch that live view comes on for a moment while the focus moves away, then turns off, the camera focuses back, and three shots arrive (0.8.1 change: before, the move away happened with live view off and did nothing). Note any problem banner about focus steps; if focus steps fail, turn off "Turn focus away first" and note the body.
4. Go through the values. Check the chart fills in and the shots stay out of the save folder.
5. Click a different detail on the latest shot. Every dot should move as the shots are measured again.
6. At the end, note the value it names, then press Refine Around and run the second series.
7. Compare the result with what you know of the lens, or with a live view check at 100%.
8. 0.9.1: shoot RAW (DNG) for one series, since that is where the first shot got stuck in 0.9.0. Every shot should arrive. If the log shows "The camera started … over", note how many restarts. If a shot still gets stuck, the tool should say so at once and show Discard Stuck Photo; press it, then Shoot, and check the series carries on.

## Film Scanning, full test before 1.0

Done on 0.9.12 with a K-3 Mark III (firmware 2.13): every step passed. With RAW+JPEG one positive was made, from the DNG, after it arrived; RAW only converted at once; JPEG only converted after the wait; nothing was converted with Convert each new shot off or from another tool; rotate and flip, Pick Base and black and white film worked; and a scan converted again with the camera unplugged. The steps below stay as a record.

Only a basic capture was tried in 0.3, so this goes through every part of the tool. The tool handles colour negatives and black and white negatives; there is no setting for slides. Each step says what a pass looks like. Note anything else, with the time, and keep the log (Camera > Show Log Files): a converted frame writes "Positive saved: <name>-positive.tif" and a failure writes "Film scan: <what went wrong>".

You need a strip of colour negatives (ideally one with a well exposed frame, one thin or dark frame and one dense frame), a strip of black and white negatives if you have one, an even light (a light pad, or a phone or tablet at full white in a dark room), a holder that keeps the film flat, and a macro lens. A K-1 frame's TIFF is about 200 MB, so leave a few GB free.

### Setup

1. Camera on a copy stand or tripod, square to the film, macro lens, manual focus. Base ISO, f/5.6 to f/8, in M or Av. USB in PTP mode, Pentax control mode on.
2. Start with RAW+JPEG. Open Film Scanning, set Film to Colour negative, and press New Roll. Pass: the message says the base and colour will be found in each frame.

### Live view

3. Press Start Live View. Pass: the negative shows as a positive with roughly right colours, and it doesn't flicker much from frame to frame. Note the frame rate.
4. Press rotate four times and flip twice. Pass: the live picture turns a quarter turn each press and ends where it started.
5. Focus on the grain with the focus buttons or the lens, and expose so the clear film edge is bright but not clipped (Live View's histogram helps).

### Shooting and converting

6. Frame one negative with some clear film edge showing and no bare light, and press Shoot. Pass: live view stops, the RAW and JPEG land in the save folder, "Waiting for the RAW file…" shows, then "Converting <name>.DNG…" (or .PEF), and the positive appears under Last shot. The name in that line must be the RAW file, not the JPEG.
7. Press Show in Finder. Pass: `Positives/<name>-positive.tif` sits in a Positives folder beside the scan. Open it in Preview and check Tools > Show Inspector: 16 bits per sample, sRGB, the full size of the frame. The log has a "Positive saved" line for it.
8. Shoot two more frames. Pass: each converts once; there is one TIFF per frame, not one for the RAW and one for the JPEG.
9. Switch the camera to RAW only and shoot. Pass: it converts at once, with no wait for a RAW file.
10. Switch to JPEG only and shoot. Pass: it waits about 6 seconds for a RAW file, then converts the JPEG.
11. Turn off Convert each new shot and shoot. Pass: the photo is saved but nothing is converted. Turn it back on.
12. Go to the Tether tool, take a photo there, and come back. Pass: that photo isn't converted, because Film Scanning only converts while it is showing.

### Film base and colour

13. Frame a negative so the sprocket holes or bare light show, and shoot. Note whether the colours go wrong; this is the case Pick Base is for.
14. Press Pick Base… and click the clear orange film edge. Pass: the swatch beside Film base changes to the orange of the film, and the preview redraws with better colour.
15. Press Pick Base… again and click a dark part of the picture. Pass: an orange message says that spot is much darker than the clearest part of the frame. Then pick the film edge again.
16. Press Find Automatically. Pass: the picked base is dropped and the preview goes back to the base found in the frame.
17. With a well balanced frame showing, turn on Same colour for the whole roll, then shoot two frames of different scenes. Pass: their colour stays the same as the locked frame rather than being balanced on its own. Turn it off and shoot again: that frame is balanced on its own.
18. Quit the app and open it again. Pass: Film Scanning keeps the film type, picked base, locked colour, sliders, rotation and flip. Press New Roll. Pass: the base and locked colour are cleared and the sliders go back to zero.

### Adjusting and saving again

19. Move Brightness, Contrast, Warmth and Tint. Pass: the preview follows each slider within a moment, and the TIFF on disk doesn't change yet (its modified time stays the same).
20. Press Convert Again. Pass: the TIFF is replaced, with the new look, and a new "Positive saved" line is logged. Press Reset under Adjust and check the sliders go back to zero.
21. Press rotate once. Pass: the last shot is converted again, turned, and its TIFF is replaced with the turned picture.

### Black and white

22. Set Film to Black and white negative. Pass: Warmth and Tint disappear. Shoot or drop a black and white negative. Pass: a neutral grey positive with no colour cast.
23. Convert a colour negative as Black and white, and a black and white negative as Colour negative. Note what each looks like; neither should fail or hang.

### Files without the camera

24. Drop a RAW scan, then a JPEG scan, on the picture with the camera unplugged. Pass: each converts and gets its TIFF.
25. Drop a text file. Pass: the drop is refused and nothing happens. Then make a copy of a text file, rename it broken.jpg and drop that. Pass: an orange message says it couldn't be opened as a photo, the log has a "Film scan:" line, and the app carries on.
26. Press Convert Folder… and choose the roll's folder (it holds RAW and JPEG pairs). Pass: the count is one per frame, the RAW of each pair is used, the TIFFs in Positives aren't converted again, and the progress reads "Converting 2 of N". At the end the message says how many were converted.
27. Run Convert Folder… again and press Stop partway. Pass: it stops after the frame in progress, says positives already saved are kept, and no half-written TIFF is left.

### Exposure and problems

28. Shoot one frame about 2 stops over (the film edge clips) and one about 2 stops under. Note how each positive looks; a clipped film edge is expected to give wrong colour.
29. While a frame is converting, pull the USB cable. Pass: the conversion finishes (the file is already on the Mac), the app says the camera is gone, and it picks the camera up again when plugged back in. Shoot once more and check it converts.
30. Leave Film Scanning while live view is on. Pass: live view stops.
31. Compare one frame with another converter you use, such as Negative Lab Pro. Note what differs: colour, contrast, shadows, highlights.

What to send back: the step numbers that didn't pass with what you saw, the log lines around them, and a screenshot of any positive that looks wrong next to the negative. Photos stay on your Mac; they aren't added to the repository.

## Focus Stacking

1. Tripod, a small subject with depth (a flower, a watch) at close range, an autofocus lens set to AF, the camera in manual exposure. RAW+JPEG is fine.
2. Open Focus Stacking, press Start Live View, and set the steps between shots (start with 12, which worked well on a KP; 0.8.4 sends a gap as even moves of up to 7, so 12 goes as 6 and 6). Press → once and watch live view: that is exactly how far focus moves between two shots (0.8.2 change). If it barely moves, raise the steps between shots and try again until one press gives a small but clear change.
3. Focus on the nearest part with the fine buttons (⌥← and ⌥→) if needed, press Mark Start, move to the farthest part with → (or ⇧→ for five gaps) and press Mark End. Check the message gives a number of gaps and shots, and the direction reads Nearer.
4. Keep a 1 second settle and press Start Series. Watch live view between shots: note whether the picture changes after each move and stays that way through the shot, or jumps back when the shot is taken (0.8.3 measures this too, and says so under the series when it finishes). Check live view stays on, the lens moves one gap back and forward before the first shot, the shots arrive one by one, and the last shot is focused about where you pressed Mark Start. The log has a "Focus move" line for each move with its size, which helps if the range still comes out short.
5. Check the files are in `Focus Stacks/<date and time>` in the save folder and not among your normal photos, with RAW and JPEG counted as one shot.
6. Try Stop After This Shot on a second series and check it stops after one more shot.
7. Press Return Focus and check the focus goes back to where the series started.
8. Press Choose Stacking App… and pick your stacking app, then Open RAW or Open JPEG, and check the app opens the files. Note whether the shots overlap enough to merge cleanly.
9. Note the lens, the step size that worked and any problem banner.

## Lens Test

1. Press Save Chart PDF…, print it at 100% on matte paper, and fix it flat to a wall with even light.
2. Tripod, the camera square to the chart, the chart filling the frame, a lens with an A position. Base ISO, aperture priority or manual.
3. Open Lens Test, press Wide Open and Full Stops, and check the right apertures light up. Leave Autofocus on First shot.
4. Press Start Series. Check each aperture is set and shot in turn, the shots go to `Lens Tests/<date and time>`, and the aperture goes back to where it was at the end.
   - 0.9.2, in M: check the line under the apertures says the shutter follows each aperture, the log's "Lens test:" line lists the speed for each aperture, the shots look equally bright, and the shutter speed goes back at the end.
   - 0.9.2, Pixel Shift: with Pixel Shift on, the series should stop after the first shot and say so. Turn it off before the real run.
   - 0.9.2: every aperture should get a row with values. Each measurement adds a "Lens test measured" line to the log with the values and the white paper's brightness; note any row with a Note.
5. Check each shot gets a row, the chart draws lines for centre, middle and corners, and the picture shows nine boxes. Note any red boxes and where they were.
6. Check the numbers make sense: the centre should be sharpest, and stopping down a little should help the corners.
7. Switch to Light falloff and check the middle and corners read darker wide open and less so stopped down.
8. Drop a few of your own chart shots, a PEF and a JPEG, and check they are measured with the aperture from the file.
9. Press Save CSV… and open the file.

## Pixel Shift (0.5)

1. Before the camera, drop a Pixel Shift PEF you already have on the picture. Check a merged picture appears, the line under it names the camera and says whether the frame order was found, and `Pixel Shift/<name>-pixelshift.tif` beside the file opens in Preview, upright and 16-bit.
2. Compare it at 100% with the camera's own JPEG or an ordinary shot: fine detail should be crisper, with no colour moiré. Note how long the merge took.
3. Drop an ordinary (not Pixel Shift) RAW file and check the message says it isn't a Pixel Shift file.
4. Turn on Show movement. On a still subject, little or nothing should be red. Try a scene with moving leaves, water or people: those places should be red, and in the TIFF they should look like a normal photo with no colour fringes. Try Low and High, and Off, with Merge Again, and note which looks best.
5. Move the Exposure slider, check the preview follows, then press Merge Again and check the TIFF is brighter or darker.
6. With the camera in Pentax control mode, turn on Pixel Shift Resolution in the camera, shoot with Shoot, and check the RAW file is merged as it arrives. With RAW+JPEG, only the RAW file should be merged.
7. Try a DNG Pixel Shift file if your camera can save them, and a shot in portrait orientation.
8. Use Merge Folder… on a folder with a mix of files and check the message counts the merged ones. Try Stop partway.
9. Note anything that looks wrong, such as colour casts, a checkerboard or zigzag pattern in fine detail (which would mean the frame order was wrong), or red marks where nothing moved.

## Star Focus Meter (new in 0.6)

On a clear night, with the camera on a tripod pointed at a part of the sky with some bright stars.

1. Start Live View, point at a bright star, and draw a box around it. Check a green circle sits on it and the number changes as you turn the focus ring (or press ← and →), smallest when the star looks sharpest.
2. Note the smallest live view number, then switch to Test shots. Set a few seconds at a high ISO on the camera and press Take Test Shot. Check the shot appears, it doesn't show up in the save folder or the viewer, circles sit on the stars in the box, and the number is close to the live view one or smaller.
3. Turn on Repeat and turn the ring a little between shots. Check the graph shows the number dropping toward focus and rising past it. Press Stop and check it stops after the shot under way.
4. With an autofocus lens, focus roughly, press Set to 0, then Find Best Focus. Check live view stays on during the sweep (0.8.1 change), the lens steps between shots, the progress counts the shots, and at the end focus moves to the best position. Take a test shot and check the number is near the smallest in the sweep. Note the steps between shots that suit each lens.
5. Graph by Focus position after a sweep and check the curve has its low point where the orange line is.
6. Try RAW only (no JPEG), and check the measuring still works, just more slowly.
7. Note anything odd, such as circles on things that aren't stars, a number that jumps a lot from shot to shot, or focus that ends up somewhere else than the sweep said.

## Hot Pixel Check (0.3 addition)

1. Read your earlier dark frame again by dropping it. The result should split the count into very bright, bright and faint.

What to send back: which body, which step, what you saw, and the matching part of the log.
