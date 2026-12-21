# Opens the built app once on each tool and prints a small picture of the
# screen into the build log, between ==SHOT name== and ==END== lines, as
# base64 JPEG. It lets the screens be checked without a Windows PC.
param([string]$App = 'out/PentaxUtility/PentaxUtility.exe')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$prefs = Join-Path $env:LOCALAPPDATA 'PentaxUtility\window.json'
$tools = 'Tether', 'LiveView', 'CameraInfo', 'HotPixels', 'DustCheck', 'HealthLog', 'StarFocus', 'FilmScan', 'AFFineTune', 'LensTest', 'FocusStack', 'PixelShift'
$codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
$quality = New-Object System.Drawing.Imaging.EncoderParameters 1
$quality.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), 55L
foreach ($tool in $tools) {
    New-Item -ItemType Directory -Force (Split-Path $prefs) | Out-Null
    @{ selectedTool = $tool } | ConvertTo-Json | Set-Content $prefs
    $p = Start-Process -FilePath (Resolve-Path $App) -PassThru
    Start-Sleep -Seconds 9
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    [System.Drawing.Graphics]::FromImage($bitmap).CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $stream = New-Object System.IO.MemoryStream
    $bitmap.Save($stream, $codec, $quality)
    Write-Host "==SHOT $tool=="
    Write-Host ([Convert]::ToBase64String($stream.ToArray()))
    Write-Host "==END=="
    if ($p.HasExited) {
        Write-Host "PentaxUtility quit on $tool with exit code $($p.ExitCode)"
        Get-Content (Join-Path $env:LOCALAPPDATA 'PentaxUtility\Logs\startup.txt') -ErrorAction SilentlyContinue
    }
    else { Stop-Process -Id $p.Id -Force; Start-Sleep -Seconds 1 }
}
# Two tools with results: a made-up dark frame with bright pixels on Hot Pixel
# Check, and a made-up grey sky with soft dark spots on Sensor Dust Check.
function New-TestPhoto([string]$path, [bool]$dark) {
    $b = New-Object System.Drawing.Bitmap 3000, 2000
    $g = [System.Drawing.Graphics]::FromImage($b)
    $g.Clear($(if ($dark) { [System.Drawing.Color]::FromArgb(6, 6, 6) } else { [System.Drawing.Color]::FromArgb(170, 170, 170) }))
    $r = New-Object System.Random 7
    if ($dark) {
        for ($i = 0; $i -lt 60; $i++) { $b.SetPixel($r.Next(3000), $r.Next(2000), [System.Drawing.Color]::White) }
    } else {
        for ($i = 0; $i -lt 6; $i++) {
            $x = $r.Next(200, 2800); $y = $r.Next(200, 1800)
            $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(70, 40, 40, 40))
            $g.FillEllipse($brush, $x, $y, 40, 40)
        }
    }
    $b.Save($path, [System.Drawing.Imaging.ImageFormat]::Jpeg)
}
$tests = @(@{ tool = 'HotPixels'; part = 'hotPixels'; dark = $true }, @{ tool = 'DustCheck'; part = 'dustCheck'; dark = $false })
foreach ($t in $tests) {
    $photo = Join-Path $env:TEMP "$($t.tool)-test.jpg"
    New-TestPhoto $photo $t.dark
    @{ selectedTool = $t.tool } | ConvertTo-Json | Set-Content $prefs
    $p = Start-Process -FilePath (Resolve-Path $App) -ArgumentList '--measure', $t.part, "`"$photo`"", '--scroll', '420' -PassThru
    Start-Sleep -Seconds 14
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    [System.Drawing.Graphics]::FromImage($bitmap).CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $stream = New-Object System.IO.MemoryStream
    $bitmap.Save($stream, $codec, $quality)
    Write-Host "==SHOT $($t.tool)Result=="
    Write-Host ([Convert]::ToBase64String($stream.ToArray()))
    Write-Host "==END=="
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force; Start-Sleep -Seconds 1 }
}
$crash = Join-Path $env:LOCALAPPDATA 'PentaxUtility\Logs\crash.txt'
if (Test-Path $crash) { Write-Host '---- crash.txt'; Get-Content $crash; throw 'The app reported an error on a tool' }
