; The installer of Soundiver for Windows, made by Inno Setup 6.4 or later. Tools\package.ps1 gives it Processor (arm64 or x64), Version and Source, the folder of the app.
#define Name "Soundiver"

[Setup]
; Never to be changed: Windows knows by it that a new version takes the place of the one that is there. The same for both processors.
AppId={{8C0E5C52-6F0D-4B52-9D7E-2E0E0B6C5A17}
AppName={#Name}
AppVersion={#Version}
AppPublisher={#Name}
DefaultDirName={autopf}\{#Name}
DefaultGroupName={#Name}
DisableProgramGroupPage=yes
DisableDirPage=auto
; For the user only, without an administrator's password, unless asked otherwise.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
#if Processor == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
; ARM PCs run it too: for those whose plug-ins are for x64.
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif
MinVersion=10.0.22000
LicenseFile=..\..\LICENSE
SetupIconFile=..\Resources\Soundiver.ico
UninstallDisplayIcon={app}\Soundiver.exe
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
; The same data is in each plug-in, for each processor.
LZMADictionarySize=262144
LZMAUseSeparateProcess=yes
OutputDir=..\build
OutputBaseFilename=Soundiver-{#Version}-Windows-{#Processor}
CloseApplications=yes
ChangesAssociations=yes

[Files]
Source: "{#Source}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion
Source: "..\..\THIRD-PARTY-NOTICES.md"; DestDir: "{app}"; DestName: "THIRD-PARTY-NOTICES.txt"; Flags: ignoreversion
Source: "..\..\THIRD-PARTY-LICENSES.txt"; DestDir: "{app}"; Flags: ignoreversion
; For the user, or for all of them, as the app. An ARM PC gets both processors: many DAWs there are for x64.
#if Processor == "arm64"
Source: "..\build\VST3\*"; DestDir: "{autocf}\VST3"; Flags: ignoreversion recursesubdirs; Tasks: plugins
#else
Source: "..\build\VST3\*"; DestDir: "{autocf}\VST3"; Excludes: "arm64-win"; Flags: ignoreversion recursesubdirs; Tasks: plugins
#endif

[InstallDelete]
; What a former version had and this one hasn't.
Type: files; Name: "{app}\*.dll"
Type: filesandordirs; Name: "{autocf}\VST3\Soundiver Sampler.vst3"; Tasks: plugins
Type: filesandordirs; Name: "{autocf}\VST3\Soundiver Host.vst3"; Tasks: plugins

[Icons]
Name: "{autoprograms}\{#Name}"; Filename: "{app}\Soundiver.exe"
Name: "{autodesktop}\{#Name}"; Filename: "{app}\Soundiver.exe"; Tasks: desktop

[Tasks]
Name: plugins; Description: "Sampler and Host plug-ins for DAWs (VST3)"
Name: desktop; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Registry]
Root: HKA; Subkey: "Software\Classes\.soundiverpreset"; ValueType: string; ValueData: "Soundiver.SamplerPreset"; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\Soundiver.SamplerPreset"; ValueType: string; ValueData: "Soundiver Sampler Preset"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Soundiver.SamplerPreset\DefaultIcon"; ValueType: string; ValueData: "{app}\Soundiver.exe,0"
Root: HKA; Subkey: "Software\Classes\Soundiver.SamplerPreset\shell\open\command"; ValueType: string; ValueData: """{app}\Soundiver.exe"" ""%1"""

; For the Host, which opens the app.
Root: HKA; Subkey: "Software\Microsoft\Windows\CurrentVersion\App Paths\Soundiver.exe"; ValueType: string; ValueData: "{app}\Soundiver.exe"; Flags: uninsdeletekey

[Run]
Filename: "{app}\Soundiver.exe"; Description: "{cm:LaunchProgram,{#Name}}"; Flags: nowait postinstall skipifsilent
; An update that the app itself started, and closed for.
Filename: "{app}\Soundiver.exe"; Flags: nowait runasoriginaluser; Check: IsUpdate

[Code]
function IsUpdate: Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;

{ The MIDI port for Cubase, which the app adds when the user asks for it: only an administrator can take it out of Windows. }
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Answer: Integer;
begin
  if (CurUninstallStep = usUninstall) and DirExists(ExpandConstant('{win}\Soundiver')) then
    ShellExec('runas', ExpandConstant('{app}\Extensions\Soundiver MIDI Port.exe'), '/remove', '', SW_SHOW, ewWaitUntilTerminated, Answer);
end;
