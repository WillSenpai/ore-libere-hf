; Installer per il solo utente corrente: non chiede i permessi di amministratore.
#ifndef Versione
  #define Versione "0.0.0"
#endif

[Setup]
AppId={{7C1E2B54-0B0D-4C1B-9E57-5B6B7D0B6A11}
AppName=Studio
AppVersion={#Versione}
DefaultDirName={autopf}\Studio
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\studio.exe
OutputDir=..\build\installer
OutputBaseFilename=Studio-installa

[Languages]
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktop"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[InstallDelete]
; Un aggiornamento non deve lasciare file della versione precedente.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Studio"; Filename: "{app}\studio.exe"
Name: "{autodesktop}\Studio"; Filename: "{app}\studio.exe"; Tasks: desktop

[Run]
Filename: "{app}\studio.exe"; Description: "{cm:LaunchProgram,Studio}"; Flags: nowait postinstall skipifsilent
; L'aggiornamento dall'app è silenzioso e la riapre.
Filename: "{app}\studio.exe"; Flags: nowait; Check: DaRiavviare

[Code]
{ Rimasto aperto dopo una chiusura improvvisa, bloccherebbe la copia. }
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Codice: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM studio-vpn.exe', '', SW_HIDE, ewWaitUntilTerminated, Codice);
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM studio-ffmpeg.exe', '', SW_HIDE, ewWaitUntilTerminated, Codice);
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM studio-torrent.exe', '', SW_HIDE, ewWaitUntilTerminated, Codice);
  Result := '';
end;

function DaRiavviare: Boolean;
begin
  Result := ExpandConstant('{param:riavvia|0}') = '1';
end;
