# Copies PentaxCore.dll, pentaxcli.exe, the Swift runtime DLLs and the Visual
# C++ runtime DLLs into app\PentaxUtility\native, where the app build picks
# them up. Run after `swift build -c release`.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$native = Join-Path $root 'app\PentaxUtility\native'
New-Item -ItemType Directory -Force -Path $native | Out-Null
Get-ChildItem $native -Filter *.dll | Remove-Item

$release = Join-Path $root '.build\release'
foreach ($f in 'PentaxCore.dll', 'pentaxcli.exe') {
    Copy-Item (Join-Path $release $f) $native
}

# The Swift runtime: every DLL beside swiftCore.dll in the installed runtime.
$places = @("$env:LOCALAPPDATA\Programs\Swift", "$env:ProgramFiles\Swift", 'C:\Library')
$core = $places | Where-Object { Test-Path $_ } |
    ForEach-Object { Get-ChildItem $_ -Recurse -Filter swiftCore.dll -ErrorAction SilentlyContinue } |
    Where-Object { $_.FullName -match 'Runtimes' -and $_.FullName -match 'bin' } |
    Select-Object -First 1
if (-not $core) {
    $core = $places | Where-Object { Test-Path $_ } |
        ForEach-Object { Get-ChildItem $_ -Recurse -Filter swiftCore.dll -ErrorAction SilentlyContinue } |
        Where-Object { $_.FullName -match '\\bin\\' } | Select-Object -First 1
}
if (-not $core) { throw "Couldn't find the Swift runtime (swiftCore.dll)" }
Write-Host "Swift runtime: $($core.DirectoryName)"
Get-ChildItem $core.DirectoryName -Filter *.dll | Copy-Item -Destination $native

# The Visual C++ runtime, deployed beside the app as Microsoft allows.
$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath
$crt = Get-ChildItem "$vs\VC\Redist\MSVC" -Directory | Sort-Object Name -Descending |
    ForEach-Object { Join-Path $_.FullName 'x64\Microsoft.VC143.CRT' } | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $crt) { throw "Couldn't find the Visual C++ runtime" }
Write-Host "C++ runtime: $crt"
Get-ChildItem $crt -Filter *.dll | Copy-Item -Destination $native

Get-ChildItem $native | Sort-Object Name | ForEach-Object { '{0,-48} {1,10:N0}' -f $_.Name, $_.Length }
