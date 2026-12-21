#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef Source
  #define Source "..\..\build\windows\x64\runner\Release"
#endif
#ifdef Trial
  #define Running "vysetv-trial-holder.exe"
#else
  #define Running "vyse_tv.exe"
#endif

[Setup]
#ifdef Trial
AppId={{F2A91D3C-0B77-4C1E-9D55-3A6E8B14C7D2}
AppName=VyseTV-Trial
DefaultDirName={autopf}\VyseTV-Trial
OutputBaseFilename=VyseTV-Trial-Setup
Compression=lzma2/fast
#else
AppId={{4F7934FE-F68D-428A-A59B-DE5DF5906EEF}
AppName=Vesper Movies
AppVerName=Vesper Movies {#AppVersion}
DefaultDirName={autopf}\Vesper Movies
DefaultGroupName=Vesper Movies
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\vyse_tv.exe
UninstallDisplayName=Vesper Movies
OutputBaseFilename=Vesper_Movies_Setup
Compression=lzma2/max
#endif
AppVersion={#AppVersion}
AppPublisher=hsuy.a
AppSupportURL=https://github.com/AroseEditor/Vesper-Movies
VersionInfoVersion={#AppVersion}
VersionInfoDescription=Vesper Movies Setup
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
WizardStyle=modern
SolidCompression=yes
LZMAUseSeparateProcess=yes
CloseApplications=force
CloseApplicationsFilter=*.*
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

#ifndef Trial
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
#endif

[Files]
Source: "{#Source}\vyse_tv.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Source}\flutter_windows.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Source}\data\app.so"; DestDir: "{app}\data"; Flags: ignoreversion
Source: "{#Source}\*"; DestDir: "{app}"; Excludes: "*.lib,*.exp,*.pdb,*.ilk,\vyse_tv.exe,\flutter_windows.dll,\data\app.so"; Flags: ignoreversion recursesubdirs createallsubdirs

#ifndef Trial
[Icons]
Name: "{autoprograms}\Vesper Movies"; Filename: "{app}\vyse_tv.exe"; AppUserModelID: "Vyse.VyseTV"
Name: "{autodesktop}\Vesper Movies"; Filename: "{app}\vyse_tv.exe"; AppUserModelID: "Vyse.VyseTV"; Tasks: desktopicon
#endif

[Run]
#ifdef Trial
Filename: "{cmd}"; Parameters: "/c echo relaunched> ""{app}\relaunched.txt"""; Flags: runhidden; Check: RelaunchAsked
#else
Filename: "{app}\vyse_tv.exe"; Description: "{cm:LaunchProgram,Vesper Movies}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\vyse_tv.exe"; Flags: nowait; Check: RelaunchAsked
#endif

[Code]
function RelaunchAsked: Boolean;
begin
  Result := ExpandConstant('{param:relaunch|0}') = '1';
end;

function IsFree(const Path: String): Boolean;
var
  Stream: TFileStream;
begin
  Result := True;
  if not FileExists(Path) then
    Exit;
  try
    Stream := TFileStream.Create(Path, fmOpenReadWrite or fmShareExclusive);
    Stream.Free;
  except
    Result := False;
  end;
end;

function AppFilesFree: Boolean;
begin
  Result := IsFree(ExpandConstant('{app}\vyse_tv.exe'))
    and IsFree(ExpandConstant('{app}\flutter_windows.dll'))
    and IsFree(ExpandConstant('{app}\data\app.so'));
end;

function WaitForAppFiles(HalfSeconds: Integer): Boolean;
var
  Waited: Integer;
begin
  Waited := 0;
  while (Waited < HalfSeconds) and not AppFilesFree do
  begin
    Sleep(500);
    Waited := Waited + 1;
  end;
  Result := AppFilesFree;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  Result := '';
  if WaitForAppFiles(30) then
    Exit;
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM {#Running}', '', SW_HIDE, ewWaitUntilTerminated, Code);
  if WaitForAppFiles(16) then
    Exit;
  Result := 'Vesper Movies'' files are in use by another program, so nothing was changed. Close it and run the update again.';
  if RelaunchAsked then
#ifdef Trial
    SaveStringToFile(ExpandConstant('{app}\old-copy-started-again.txt'), 'yes', False);
#else
    Exec(ExpandConstant('{app}\vyse_tv.exe'), '', '', SW_SHOWNORMAL, ewNoWait, Code);
#endif
end;
