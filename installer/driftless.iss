; Inno Setup script for the Windows app.
;   iscc installer\driftless.iss /DAppVersion=1.2.3 /DSourceDir=..\app\build\windows\x64\runner\Release
; Installs per user (no administrator prompt) so the in-app updater can run it silently.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\app\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{6B0F6D1E-3C58-4D0B-9C8E-5D5F2A7B1E41}
AppName=Driftless
AppVersion={#AppVersion}
AppPublisher=Yueby
AppPublisherURL=https://github.com/Yueby/driftless
DefaultDirName={autopf}\Driftless
DefaultGroupName=Driftless
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=Driftless-Setup-{#AppVersion}
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Driftless.exe
Compression=lzma2
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
WizardStyle=modern

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Driftless"; Filename: "{app}\Driftless.exe"
Name: "{autodesktop}\Driftless"; Filename: "{app}\Driftless.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

; No "skipifsilent": the in-app updater runs this silently and relies on it to start the new
; version again.
[Run]
Filename: "{app}\Driftless.exe"; Description: "Launch Driftless"; Flags: nowait postinstall
