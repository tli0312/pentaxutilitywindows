# How the window talks to the engine

PentaxUtility for Windows is two parts:

- **PentaxCore.dll**, the engine, in Swift. It is the Mac app's own code
  (`upstream/`) plus the Windows parts in `Sources/`: the camera connection
  over Windows Portable Devices (`WPDBridge`, `CameraKitWin`), RAW and picture
  reading on LibRaw and stb (`ImagingBridge`, `ToolKit/PhotoPixels.swift`),
  and the camera session and the twelve tools' models (`AppCore`), ported from
  the Mac app's `Sources/PentaxUtility` file by file.
- **PentaxUtility.exe**, the window, in C# with WinUI 3 (`app/PentaxUtility`).
  It draws each tool's screen and holds no camera or measuring logic.

They talk through five C functions, with JSON both ways.

| Function | What it does |
|---|---|
| `pu_set_callback(cb)` | Gives the engine a function to call with each event, as UTF-8 JSON. Called on an engine thread; the window passes it to the UI thread. |
| `pu_set_app_version(text)` | The window's version, for logs and the camera check report. |
| `pu_command(json)` | Sends one command. Returns at once; any answer comes as an event. |
| `pu_shutdown()` | Stops live view, the interval timer and the camera connection, and waits for them. Called when the main window closes. |
| `pu_version()` | The engine version, a UTF-8 string the engine owns. |

## Commands

```json
{ "part": "lensTest", "action": "toggleAperture", "args": { "value": 56 } }
```

`part` names a model on the engine: `session` (the camera, settings, tether,
interval timer), `bodies` (named camera bodies), `viewer`, and one per tool:
`liveView`, `hotPixels`, `dustCheck`, `photoInfo` (Camera Info's dropped
photos), `healthLog`, `starFocus`, `filmScan`, `fineTune`, `lensTest`,
`focusStack`, `pixelShift`. Each model's `handle(_:_:)` lists its actions;
they match the Mac model's methods by name (`start`, `stop`, `measure`, …).
File paths go as `path` or `paths`, full Windows paths.

## Events

```json
{ "event": "state", "part": "lensTest", "value": { "phase": "idle", ... } }
```

- `state`: a part's whole state, sent whenever it changes. The window keeps
  the newest per part and redraws the screens that use it. Each model's
  `State` struct (in its `// MARK: Bridge` section) is the list of fields.
- `log`: a line for the log panel.
- `liveViewFrame`: `{ "jpeg": base64, "framesPerSecond": n }`, one live view
  frame. Sent only while live view runs.
- `filmScanLive`: a base64 JPEG of Film Scanning's live positive.

Pictures that a screen shows (a dark frame map, a merged Pixel Shift preview,
the viewer's RAW preview) are written by the engine as JPEG files under
`%LOCALAPPDATA%\PentaxUtility\Cache`, and the state carries their path.

## Threads

The engine runs its models on one actor, `CoreActor`, so commands are handled
one at a time and in order, as the Mac app's main actor did. Slow work (RAW
reading, merging, measuring) runs off that actor, as on the Mac.
