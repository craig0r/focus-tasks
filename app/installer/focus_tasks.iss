; Focus Tasks Windows installer (Inno Setup 6).
; Build with scripts\build-installer.ps1, or let .github/workflows/release.yml
; build it for a version tag. Expects the release build in
; ..\build\windows\x64\runner\Release and the version passed as
;   ISCC.exe /DAppVersion=0.9.0 focus_tasks.iss
;
; Per-user install (no admin) to %LOCALAPPDATA%\Programs\Focus Tasks. Data
; lives in %APPDATA%\dev.focustasks and survives uninstalling.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#define AppName "Focus Tasks"
#define AppExe "focus_tasks.exe"
; Must match appId in lib/services/platform_services.dart so toasts are
; attributed to the Start menu shortcut.
#define AppUserModelId "dev.focustasks.FocusTasks"

[Setup]
; Never change AppId: it ties upgrades and the uninstaller together.
AppId={{8975A878-4E62-4712-B417-1C5298483F96}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=craig0r
VersionInfoVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\build\installer
OutputBaseFilename=FocusTasks-Setup-{#AppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Close a running copy (it lives in the tray) before replacing files.
CloseApplications=force
RestartApplications=no

[Tasks]
Name: "autostart"; Description: "Start Focus Tasks when I sign in (in the tray)"
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; Remove files left by an older version (Flutter bundles change names).
Type: filesandordirs; Name: "{app}\data"

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; AppUserModelID: "{#AppUserModelId}"
Name: "{autoprograms}\{#AppName} (compact)"; Filename: "{app}\{#AppExe}"; Parameters: "--compact"; AppUserModelID: "{#AppUserModelId}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; AppUserModelID: "{#AppUserModelId}"; Tasks: desktopicon

[Run]
; The app registers or removes its own startup entry (same entry as the
; in-app "Start when I sign in" switch).
; Both flags exit straight away without showing a window.
Filename: "{app}\{#AppExe}"; Parameters: "--enable-autostart"; Flags: runhidden waituntilterminated; Tasks: autostart
Filename: "{app}\{#AppExe}"; Parameters: "--disable-autostart"; Flags: runhidden waituntilterminated; Tasks: not autostart
Filename: "{app}\{#AppExe}"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent
; In-app updates run this installer with /SILENT /RELAUNCH=1 after the app
; quits (lib/services/update_installer.dart): start the new version.
Filename: "{app}\{#AppExe}"; Flags: nowait; Check: ShouldRelaunch

[UninstallRun]
Filename: "{app}\{#AppExe}"; Parameters: "--disable-autostart"; Flags: runhidden waituntilterminated; RunOnceId: "DisableAutostart"

[Code]
function ShouldRelaunch: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:RELAUNCH|0}') = '1');
end;
