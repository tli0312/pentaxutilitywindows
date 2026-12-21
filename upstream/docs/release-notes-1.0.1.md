PentaxUtility 1.0.1 beta: fixes from trying an older Pentax body, and engine additions for other apps built on PentaxUtility. For Apple silicon Macs with macOS 14 or later.

Older and unsupported cameras
- Photos from a K10D, which can't connect over USB, were tried in Camera Info, Hot Pixel Check, Sensor Dust Check and Camera Health Log, and all four worked.
- Camera Health Log counts shots from the lowest shutter count to the highest, so a photo taken earlier but added later no longer throws the count off. One shot now reads "1 shot".
- For a body the app can't connect to over USB, the Health Log shows firmware and battery level as not available instead of asking you to connect the camera.
- Plugging in an older Pentax body like the K10D now logs that the app can't connect to it over USB and which tools its photos work in, instead of "Not a Pentax/Ricoh camera".
- The README has a new section, "Older and unsupported cameras", on the tools that work on photos from the K-3 II, K-30, K-50, K-S1, K-S2 and older bodies.

For other apps built on the engine
- The engine can read camera settings such as white balance, focus mode, metering mode and exposure mode without changing them, and can set white balance after checking that the camera lists the value.
- CameraLink passes on live view frames, ordinary photos, autofocus and focus moves.
- The session log is named after the app it runs in.
These don't change how PentaxUtility itself works, and the new settings haven't been tried on a camera yet.

To install, open the DMG and drag PentaxUtility to Applications. The app isn't notarized, so the first time you open it, go to System Settings > Privacy & Security and press Open Anyway. CHANGELOG.md lists every change.

If you try a camera that isn't confirmed yet, please send the log file (Camera > Show Log Files) so it can be added.
