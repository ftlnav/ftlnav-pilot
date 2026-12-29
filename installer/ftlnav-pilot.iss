; FTL Nav Pilot Windows Installer (Inno Setup 6 Script) — 009-PKG
; Standard CI script alongside the self-contained Rust ftlnav-pilot-setup.exe.

#define MyAppName "FTL Nav Pilot"
#define MyAppVersion "0.3.0-beta.1"
#define MyAppPublisher "FTL Navigation"
#define MyAppURL "https://github.com/ftlnav/ftlnav-pilot"
#define MyAppExeName "ftlnav-pilot.exe"

[Setup]
AppId={{8D6B5F2E-1B3C-4F1D-9A77-29D4F1A2C009}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
DefaultDirName={localappdata}\Programs\FTLNavPilot
DefaultGroupName={#MyAppName}
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=..\dist
OutputBaseFilename=ftlnav-pilot-{#MyAppVersion}-windows-x86_64-inno-setup
SetupIconFile=..\apps\pilot_app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\apps\pilot_app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
