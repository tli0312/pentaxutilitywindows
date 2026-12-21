# Makes PentaxUtility-<version>-Setup.exe with Inno Setup, and a zip of the
# same folder for people who'd rather not install. The version comes from the
# app's project file, which matches the Mac version.
param(
    [string]$Source = 'out/PentaxUtility',
    [string]$Output = 'out'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = (Resolve-Path $Source).Path
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$output = (Resolve-Path $Output).Path

[xml]$project = Get-Content (Join-Path $root 'app\PentaxUtility\PentaxUtility.csproj')
$version = ($project.Project.PropertyGroup | Where-Object { $_.Version } | Select-Object -First 1).Version
if (-not $version) { throw "No <Version> in PentaxUtility.csproj" }
Write-Host "PentaxUtility $version"

$iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) {
    choco install innosetup -y --no-progress | Out-Null
    $iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
}
& $iscc "/DAppVersion=$version" "/DSourceDir=$source" "/DOutputDir=$output" (Join-Path $root 'installer\PentaxUtility.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed" }

$zip = Join-Path $output "PentaxUtility-$version-Windows.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path $source -DestinationPath $zip
Get-ChildItem $output -File | ForEach-Object { '{0,-44} {1,14:N0}' -f $_.Name, $_.Length }
