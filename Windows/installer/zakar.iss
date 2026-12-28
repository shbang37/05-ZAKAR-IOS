; ZAKAR Windows 설치 파일 (Inno Setup 6). 관리자 권한 없이 현재 사용자에게만 설치한다.
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{6B0E5C1C-6E0B-4B53-9C6F-2C1E0B7A4D21}
AppName=ZAKAR
AppVersion={#AppVersion}
AppPublisher=ZAKAR
DefaultDirName={localappdata}\Programs\ZAKAR
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\dist
OutputBaseFilename=ZAKAR-Windows-{#AppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\ZAKAR.exe
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
CloseApplications=yes

[Languages]
Name: "ko"; MessagesFile: "compiler:Languages\Korean.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"

[InstallDelete]
; 새 버전을 덮어 설치할 때 예전 버전의 파일이 남지 않게 한다
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\ZAKAR"; Filename: "{app}\ZAKAR.exe"
Name: "{autodesktop}\ZAKAR"; Filename: "{app}\ZAKAR.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\ZAKAR.exe"; Description: "{cm:LaunchProgram,ZAKAR}"; Flags: nowait postinstall skipifsilent
