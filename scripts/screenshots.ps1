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
$crash = Join-Path $env:LOCALAPPDATA 'PentaxUtility\Logs\crash.txt'
if (Test-Path $crash) { Write-Host '---- crash.txt'; Get-Content $crash; throw 'The app reported an error on a tool' }
