# PentaxUtility for Windows: credits and licences

PentaxUtility is free software under the GNU GPL version 3 (see `LICENSE.txt`).
The Windows app folder also includes these parts made by others.

| Part | Used for | Licence |
|---|---|---|
| [LibRaw](https://www.libraw.org) 0.22.3, copyright LibRaw LLC | Reading Pentax PEF and DNG files in every tool and the viewer | GNU LGPL 2.1 (`Licenses\LibRaw-LICENSE.LGPL.txt`, `Licenses\LibRaw-COPYRIGHT.txt`) |
| [stb_image and stb_image_write](https://github.com/nothings/stb), Sean Barrett | Reading and writing JPEG and PNG pictures (the JPEG writer is based on Jon Olick's jo_jpeg) | Public domain or MIT, at your choice (in the files' own text) |
| [Swift](https://swift.org) runtime and Foundation (the DLLs named swift*, Foundation*, dispatch, BlocksRuntime) | Running the engine shared with the Mac app | Apache 2.0 with the Runtime Library Exception |
| [Windows App SDK](https://github.com/microsoft/WindowsAppSDK) and WinUI 3 | The window and its controls | MIT |
| [.NET](https://dotnet.microsoft.com) 8 runtime | Running the window's code | MIT |
| Microsoft Visual C++ runtime (msvcp140, vcruntime140 and the like) | Used by the engine and LibRaw | Microsoft Visual Studio redistributable files |

The installer is made with [Inno Setup](https://jrsoftware.org/isinfo.php)
by Jordan Russell and Martijn Laan; Inno Setup itself isn't part of the app.

PentaxUtility's own code, including the Pixel Shift merge, the measuring tools
and the camera connection, is under the GPL version 3. The Windows engine is
the Mac app's code (github.com/tli0312/PentaxUtility), built for Windows.

The camera command formats come from published documentation and testing in
the ian-morgan99 fork of libgphoto2 (LGPL-2.1), which describes Ricoh IMAGE
Transmitter 2's USB protocol, and from PentaxWifi's USB feature list. Richard
Romano's ASCOM Pentax camera driver helped confirm that Windows' own driver is
enough to control Pentax bodies. No code from these projects, and nothing from
Ricoh's closed camera SDK, is included.

Pentax and Ricoh are trademarks of Ricoh Imaging Company. PentaxUtility is not
made or endorsed by Ricoh.
