PentaxUtility 1.0.2 beta, now in two versions: one for Apple silicon Macs and a Universal one that also runs on Intel Macs, both for macOS 14 or later.

Which file to download
- PentaxUtility-1.0.2-AppleSilicon.dmg: for Macs with Apple silicon (M1 and later). It's the smaller download.
- PentaxUtility-1.0.2-Universal.dmg: for Intel Macs, or if you're not sure. The Universal build has been reported working on an Intel iMac. The app is made and tested on Apple silicon.

What changed
- Cameras PentaxUtility can't control over USB, such as the K-3 II, connect in basic mode. In 1.0.1, Take Photo did nothing on a K-3 II because the camera has no standard capture command. Now Take Photo and Shoot are greyed out on such a camera, and the app says why and what still works: Camera Info reads the battery, memory cards, clock and firmware, and the tools that take photo files work with its photos.
- Tools that need full camera control now say plainly when a camera can't be controlled over USB, instead of suggesting Reconnect.
- The README says which DMG to pick, and that a K-3 II connects in basic mode.
- For anyone building it themselves: scripts/make-dmg.sh builds the Apple silicon DMG, the Universal DMG, or both in one run.

Thanks to the K-3 II owner who tested 1.0.1 on an Intel Mac and sent the log.

To install, open the DMG and drag PentaxUtility to Applications. The app isn't notarized, so the first time you open it, go to System Settings > Privacy & Security and press Open Anyway. CHANGELOG.md lists every change.

If you try a camera that isn't confirmed yet, please send the log file (Camera > Show Log Files) so it can be added.
