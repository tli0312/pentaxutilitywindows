; The PentaxUtility for Windows installer, built by scripts/make-installer.ps1
; with Inno Setup 6. It installs for the current user by default, so it
; needs no administrator rights, and puts PentaxUtility in the Start menu.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\out\PentaxUtility"
#endif
#ifndef OutputDir
  #define OutputDir "..\out"
#endif

[Setup]
AppId={{6F0C2B4E-3A5D-4C1B-9E2F-5A7B8C9D0E11}
AppName=PentaxUtility
AppVersion={#AppVersion}
AppVerName=PentaxUtility {#AppVersion}
AppPublisher=PentaxUtility
AppPublisherURL=https://github.com/tli0312/pentaxutilitywindows
DefaultDirName={autopf}\PentaxUtility
DefaultGroupName=PentaxUtility
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
LicenseFile=..\LICENSE
SetupIconFile=..\app\PentaxUtility\Assets\PentaxUtility.ico
UninstallDisplayIcon={app}\PentaxUtility.exe
OutputDir={#OutputDir}
OutputBaseFilename=PentaxUtility-{#AppVersion}-Setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\PentaxUtility"; Filename: "{app}\PentaxUtility.exe"
Name: "{autodesktop}\PentaxUtility"; Filename: "{app}\PentaxUtility.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\PentaxUtility.exe"; Description: "{cm:LaunchProgram,PentaxUtility}"; Flags: nowait postinstall skipifsilent
