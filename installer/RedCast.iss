; RedCast for Windows — installer (Inno Setup 6).
; Built in CI: iscc /DAppVersion=2.8.3 /DSourceDir=<publish folder> /DOutputDir=<folder> installer\RedCast.iss
; The user picks the folder. «Только для меня» (default) installs without admin rights,
; so the in-app updater can replace the files; «Для всех» asks for admin rights.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\out\RedCast"
#endif
#ifndef OutputDir
  #define OutputDir "..\out"
#endif

[Setup]
AppId={{6B0E2C4A-3F1D-4E8B-9C57-2A7D51E0F3B8}
AppName=RedCast
AppVersion={#AppVersion}
AppVerName=RedCast {#AppVersion}
AppPublisher=RedCast
AppPublisherURL=https://github.com/Shelt00n/RedCast
AppSupportURL=https://github.com/Shelt00n/RedCast/issues
AppUpdatesURL=https://github.com/Shelt00n/RedCast/releases
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\RedCast
DefaultGroupName=RedCast
DisableDirPage=no
DisableProgramGroupPage=yes
AppendDefaultDirName=yes
UsePreviousAppDir=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
; Same mutex as the app: the installer and uninstaller ask to close a running RedCast.
AppMutex=RedCast.SingleInstance
CloseApplications=yes
RestartApplications=no
SetupIconFile=..\windows\Assets\redcast.ico
UninstallDisplayIcon={app}\RedCast.exe
UninstallDisplayName=RedCast
OutputDir={#OutputDir}
OutputBaseFilename=RedCast-Setup
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes
WizardStyle=modern
ShowLanguageDialog=no

[Languages]
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "Создать значок на рабочем столе"; GroupDescription: "Значки:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\RedCast"; Filename: "{app}\RedCast.exe"
Name: "{autodesktop}\RedCast"; Filename: "{app}\RedCast.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\RedCast.exe"; Description: "Запустить RedCast"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Files the in-app updater may have added after installation. Only RedCast's own names:
; the folder itself may have been chosen by the user and can hold other files.
Type: filesandordirs; Name: "{app}\runtimes"
Type: files; Name: "{app}\RedCast.exe"
Type: files; Name: "{app}\RedCast.files"
Type: files; Name: "{app}\README.md"
Type: files; Name: "{app}\.write-test"
Type: dirifempty; Name: "{app}"
