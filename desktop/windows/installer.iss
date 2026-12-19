; The installer for Windows, compiled by build.ps1. Installs for the current user: no administrator needed.
[Setup]
AppId={{B23743C2-188D-431F-9838-F1A7C6F15F12}
AppName=SoundStick
AppVersion={#Version}
AppVerName=SoundStick {#Version}
AppPublisher=Zaick
AppPublisherURL=https://github.com/Zaick99/soundstick
VersionInfoVersion={#Version}
OutputBaseFilename=SoundStick-{#Version}-windows-setup
SetupIconFile=..\..\assets\icon.ico
UninstallDisplayIcon={app}\SoundStick.exe
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
DefaultDirName={localappdata}\Programs\SoundStick
; The folder is fixed because [InstallDelete] empties parts of it
DisableDirPage=yes
DisableProgramGroupPage=yes
; Same name as in Program.cs: asks to quit SoundStick before replacing or removing it
AppMutex=SoundStickStudio
Compression=lzma2
SolidCompression=yes
LZMAUseSeparateProcess=yes
LZMANumBlockThreads=4

[Languages]
Name: en; MessagesFile: compiler:Default.isl
Name: it; MessagesFile: compiler:Languages\Italian.isl
Name: es; MessagesFile: compiler:Languages\Spanish.isl

[Tasks]
Name: desktopicon; Description: {cm:CreateDesktopIcon}; Flags: unchecked

; Nothing of the previous version may stay behind
[InstallDelete]
Type: filesandordirs; Name: {app}\app
Type: filesandordirs; Name: {app}\runtime

[Files]
Source: {#Payload}\*; DestDir: {app}; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: {userprograms}\SoundStick; Filename: {app}\SoundStick.exe
Name: {userdesktop}\SoundStick; Filename: {app}\SoundStick.exe; Tasks: desktopicon

[Run]
Filename: {app}\SoundStick.exe; Description: {cm:LaunchProgram,SoundStick}; Flags: nowait postinstall skipifsilent
