; Windows installer for RxPos Pro (Inno Setup 6). Built by .github/workflows/windows.yml:
;   iscc /DAppVersion=2.2.7 /DSourceDir=<Release folder> rxpos.iss
; Installs for the current user (no administrator needed) as "RxPos Pro", next to the current RxPOS app (Electron,
; in Programs\RxPOS) and the retired Flutter pilot ("RxPOS"), without replacing either: its own AppId, its own folder,
; its own shortcuts. Its data stays on the computer when it is uninstalled (%APPDATA%\RxPOS\RxPos Pro).
#ifndef AppVersion
  #define AppVersion "2.2.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
; never reuse the pilot's AppId (6E2B6E1C-...): that would replace the pilot instead of installing next to it
AppId={{69A0963D-6AC4-43D7-8EC9-27493126918E}
AppName=RxPos Pro
AppVerName=RxPos Pro {#AppVersion}
UninstallDisplayName=RxPos Pro
AppVersion={#AppVersion}
VersionInfoVersion={#AppVersion}
AppPublisher=RxPOS
DefaultDirName={userpf}\RxPos Pro
DefaultGroupName=RxPos Pro
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputBaseFilename=RxPos-Pro-Setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
UninstallDisplayIcon={app}\rxpos.exe
; the installer itself carries the app's icon, not Inno Setup's
SetupIconFile=..\runner\resources\app_icon.ico
WizardStyle=modern
; an update closes the running app first
CloseApplications=force

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\RxPos Pro"; Filename: "{app}\rxpos.exe"
Name: "{userdesktop}\RxPos Pro"; Filename: "{app}\rxpos.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"

[Run]
Filename: "{app}\rxpos.exe"; Description: "Open RxPos Pro"; Flags: nowait postinstall skipifsilent
; an update installed silently (/VERYSILENT): open the app again
Filename: "{app}\rxpos.exe"; Flags: nowait; Check: WizardSilent
