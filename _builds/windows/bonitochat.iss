#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\output"
#endif

[Setup]
AppId={{5FD9E756-698A-48D3-BCC0-6E36D2AC3E2D}
AppName=BonitoChat
AppVersion={#AppVersion}
AppVerName=BonitoChat {#AppVersion}
AppPublisher=BonitoCat
DefaultDirName={autopf}\BonitoChat
DefaultGroupName=BonitoChat
DisableProgramGroupPage=yes
OutputDir={#OutputDir}
OutputBaseFilename=bonitochat-{#AppVersion}-windows-x64-setup
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\bonitochat.exe
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequiredOverridesAllowed=dialog
CloseApplications=yes

[Languages]
Name: "german"; MessagesFile: "compiler:Languages\German.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\BonitoChat"; Filename: "{app}\bonitochat.exe"
Name: "{autodesktop}\BonitoChat"; Filename: "{app}\bonitochat.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\bonitochat.exe"; Description: "{cm:LaunchProgram,BonitoChat}"; Flags: nowait postinstall skipifsilent
