# Starts the built app on the build machine with no camera, waits, takes a
# picture of the screen and checks the app is still running. It catches a
# window that crashes on start, which the compiler can't.
param([string]$App = 'out/PentaxUtility/PentaxUtility.exe', [string]$Shot = 'out/smoke-test.png')
$ErrorActionPreference = 'Stop'
$logs = Join-Path $env:LOCALAPPDATA 'PentaxUtility\Logs'
$process = Start-Process -FilePath (Resolve-Path $App) -PassThru
Start-Sleep -Seconds 25
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
try {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $bitmap.Save((Join-Path (Get-Location) $Shot), [System.Drawing.Imaging.ImageFormat]::Png)
    Write-Host "Screen picture: $Shot ($($bounds.Width) x $($bounds.Height))"
} catch { Write-Host "Couldn't take a screen picture: $_" }
$alive = -not $process.HasExited
if (Test-Path $logs) {
    Get-ChildItem $logs -File | ForEach-Object {
        Write-Host "---- $($_.Name)"
        Get-Content $_.FullName -Tail 60
    }
}
if ($alive) {
    Write-Host "PentaxUtility is running after 25 seconds."
    Stop-Process -Id $process.Id -Force
} else {
    throw "PentaxUtility quit on its own, with exit code $($process.ExitCode)"
}
