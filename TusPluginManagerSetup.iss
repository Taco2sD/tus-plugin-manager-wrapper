; Builds "TUS Plugin Manager Setup.exe", a normal setup wizard for TUS Plugin Manager. Build it with Build.cmd.
;
; The setup carries TusPluginManager.ps1 and runs its -Install mode, which downloads the latest
; Plugin Manager from GitHub, checks its SHA-256 checksum, adds the Start menu shortcuts and the
; Installed apps entry, and schedules update checks. Uninstalling goes through that Installed apps
; entry, so the setup registers no uninstaller of its own. Running it again repairs or updates.
;
; ScriptFile can be overridden (ISCC /DScriptFile=...) to build a test setup around another script.

#define WrapperVersion "1.0.0"
#ifndef ScriptFile
  #define ScriptFile "TusPluginManager.ps1"
#endif

[Setup]
AppName=TUS Plugin Manager
AppVersion={#WrapperVersion}
PrivilegesRequired=lowest
Uninstallable=no
CreateAppDir=no
DisableProgramGroupPage=yes
DisableWelcomePage=no
CloseApplications=no
WizardStyle=modern
SetupIconFile=TusPluginManager.ico
OutputDir=dist
OutputBaseFilename=TUS Plugin Manager Setup
Compression=lzma2
SolidCompression=yes
SetupLogging=yes
VersionInfoVersion={#WrapperVersion}
VersionInfoProductName=TUS Plugin Manager
VersionInfoDescription=TUS Plugin Manager Setup (unofficial installer)

[Messages]
WelcomeLabel2=This installs TUS Plugin Manager by The Usual Suspects for your Windows account. No administrator rights are needed.%n%nSetup downloads the latest version from The Usual Suspects' releases on GitHub and checks it against its published SHA-256 checksum. It adds TUS Plugin Manager to the Start menu and to Installed apps, and checks for a new version every Monday. TUS Plugin Manager Updates in the Start menu changes how often.%n%nSetup needs an internet connection.
FinishedLabelNoIcons=Setup has installed TUS Plugin Manager. To find it later, press the Windows key and type TUS.

[Files]
Source: "{#ScriptFile}"; DestDir: "{tmp}"; DestName: "TusPluginManager.ps1"; Flags: dontcopy

[Run]
Filename: "{localappdata}\Programs\The Usual Suspects\Plugin Manager\TUS Plugin Manager.exe"; WorkingDir: "{localappdata}\Programs\The Usual Suspects\Plugin Manager"; Description: "Open TUS Plugin Manager"; Flags: postinstall nowait skipifsilent

[Code]
var
  ProgressPage: TOutputMarqueeProgressWizardPage;

procedure InitializeWizard;
begin
  ProgressPage := CreateOutputMarqueeProgressPage('Installing', 'Please wait while Setup installs TUS Plugin Manager on your computer.');
end;

// Runs the script's install mode. Returns '' on success, or the script's console output as the reason.
function RunWrapperInstall: String;
var
  Script, Output: String;
  Lines: TArrayOfString;
  ResultCode, I: Integer;
begin
  Result := '';
  ExtractTemporaryFile('TusPluginManager.ps1');
  Script := ExpandConstant('{tmp}\TusPluginManager.ps1');
  Output := ExpandConstant('{tmp}\install-output.txt');
  if not Exec(ExpandConstant('{cmd}'),
      '/c powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + Script + '" -Install > "' + Output + '" 2>&1',
      '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
  begin
    Result := 'Windows PowerShell could not be started: ' + SysErrorMessage(ResultCode);
    Exit;
  end;
  if ResultCode = 0 then
    Exit;
  if LoadStringsFromFile(Output, Lines) then
    for I := 0 to GetArrayLength(Lines) - 1 do
      if Trim(Lines[I]) <> '' then
        Result := Result + Trim(Lines[I]) + #13#10;
  StringChangeEx(Result, 'Install failed: ', '', True);
  Result := Trim(Result);
  if Result = '' then
    Result := 'The install step stopped with exit code ' + IntToStr(ResultCode) + '.';
end;

// The work runs here rather than during the file-copy step, so that a failure stops Setup with a
// plain message on its Preparing to Install page (Back retries), and with exit code 7 when silent.
function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  ProgressPage.SetText('Downloading TUS Plugin Manager from GitHub and setting it up...', '');
  ProgressPage.Show;
  try
    ProgressPage.Animate;
    Result := RunWrapperInstall;
  finally
    ProgressPage.Hide;
  end;
  if Result <> '' then
    Result := 'TUS Plugin Manager could not be installed:' + #13#10#13#10 + Result;
end;
