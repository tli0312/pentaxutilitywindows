# PentaxUtility for Windows: credits and licences

PentaxUtility is free software under the GNU GPL version 3 (see `LICENSE.txt`).
The Windows app folder also includes these parts made by others.

| Part | Used for | Licence |
|---|---|---|
| [LibRaw](https://www.libraw.org) 0.22.3, copyright LibRaw LLC | Reading Pentax PEF and DNG files (Pixel Shift, Lens Test, Film Scan, the viewer) | GNU LGPL 2.1 (`Licenses\LibRaw-LICENSE.LGPL.txt`, `Licenses\LibRaw-COPYRIGHT.txt`) |
| [stb_image and stb_image_write](https://github.com/nothings/stb), Sean Barrett | Reading and writing JPEG and PNG pictures | Public domain or MIT, at your choice (in the files' own text) |
| [Swift](https://swift.org) runtime and Foundation (the DLLs named swift*, Foundation*, dispatch, BlocksRuntime) | Running the engine shared with the Mac app | Apache 2.0 with the Runtime Library Exception |
| [Windows App SDK](https://github.com/microsoft/WindowsAppSDK) and WinUI 3 | The window and its controls | MIT |
| [.NET](https://dotnet.microsoft.com) 8 runtime | Running the window's code | MIT |
| Microsoft Visual C++ runtime (msvcp140, vcruntime140 and the like) | Used by the engine and LibRaw | Microsoft Visual Studio redistributable files |

PentaxUtility's own code, including the Pixel Shift merge, the measuring tools
and the camera connection, is under the GPL version 3. The Windows engine is
the Mac app's code (github.com/tli0312/PentaxUtility), built for Windows.

Pentax and Ricoh are trademarks of Ricoh Imaging Company. PentaxUtility is not
made or endorsed by Ricoh.
