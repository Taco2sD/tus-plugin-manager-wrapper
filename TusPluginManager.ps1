#Requires -Version 5.1
<#
.SYNOPSIS
    Installs TUS Plugin Manager like a regular Windows program and keeps it up to date.

.DESCRIPTION
    The Usual Suspects publish their Plugin Manager as a zip with a portable .exe. This script
    puts it in %LOCALAPPDATA%\Programs, adds Start menu shortcuts and an Apps > Installed apps
    entry with a working Uninstall button, and runs a weekly or monthly scheduled check that
    downloads new releases from GitHub, verifies their SHA-256 checksum and installs them.

    Only the Plugin Manager itself is updated. The emulators it installs are left to you.

.EXAMPLE
    .\TusPluginManager.ps1 -Install          # first install, or repair
    .\TusPluginManager.ps1                   # settings window
    .\TusPluginManager.ps1 -Update           # check now from a console
    .\TusPluginManager.ps1 -Schedule Monthly # Weekly, Monthly or Off
    .\TusPluginManager.ps1 -Uninstall
#>
[CmdletBinding(DefaultParameterSetName = 'Settings')]
param(
    [Parameter(ParameterSetName = 'Install', Mandatory)][switch]$Install,
    [Parameter(ParameterSetName = 'Update', Mandatory)][switch]$Update,
    [Parameter(ParameterSetName = 'Update')][switch]$Scheduled,
    [Parameter(ParameterSetName = 'Settings')][switch]$Settings,
    [Parameter(ParameterSetName = 'Uninstall', Mandatory)][switch]$Uninstall,
    [Parameter(ParameterSetName = 'Uninstall')][switch]$Quiet,
    [Parameter(ParameterSetName = 'Schedule', Mandatory)][ValidateSet('Weekly', 'Monthly', 'Off')][string]$Schedule
)

$ErrorActionPreference = 'Stop'

# --- Fixed locations and names ----------------------------------------------------------------

$AppName      = 'TUS Plugin Manager'
$Publisher    = 'The Usual Suspects'
$Repo         = 'dsp56300/gearmulator'
$AssetPattern = '^TheUsualSuspects-PluginManager-(?<ver>\d+(\.\d+){1,3})-win64\.zip$'

$InstallDir   = Join-Path $env:LOCALAPPDATA 'Programs\The Usual Suspects\Plugin Manager'
$WrapperDir   = Join-Path $InstallDir 'wrapper'
$ScriptName   = 'TusPluginManager.ps1'
$InstalledScript = Join-Path $WrapperDir $ScriptName
$Exe          = Join-Path $InstallDir 'TUS Plugin Manager.exe'
$IconPng      = Join-Path $WrapperDir 'icon.png'
$LogFile      = Join-Path $WrapperDir 'update.log'

$StartDir     = Join-Path ([Environment]::GetFolderPath('Programs')) 'The Usual Suspects'
$AppLink      = Join-Path $StartDir 'TUS Plugin Manager.lnk'
$UpdatesLink  = Join-Path $StartDir 'TUS Plugin Manager Updates.lnk'

$UninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\TUSPluginManager'
$StateKey     = 'HKCU:\Software\TUS Plugin Manager Wrapper'
$Aumid        = 'TheUsualSuspects.PluginManager.Updater'
$AumidKey     = "HKCU:\Software\Classes\AppUserModelId\$Aumid"
$TaskName     = 'TUS Plugin Manager update check'

$Conhost      = Join-Path $env:SystemRoot 'System32\conhost.exe'
$Http         = @{ 'User-Agent' = 'TUS-Plugin-Manager-Wrapper'; 'Accept' = 'application/vnd.github+json' }

# --- Small helpers ----------------------------------------------------------------------------

function Write-Log([string]$Message) {
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message
    Write-Verbose $line
    if (Test-Path $WrapperDir) { try { Add-Content $LogFile $line -Encoding UTF8 } catch { } }
}

# Arguments that run this script with no console window. conhost --headless hosts PowerShell
# without showing a window; a WinForms window opened by the script still appears.
function Get-HiddenArguments([string]$ScriptArgs) {
    "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$InstalledScript`" $ScriptArgs"
}

# Creates the key when needed. Set-ItemProperty stores integers as DWORD and text as strings.
function Set-RegistryValues([string]$Key, [Collections.IDictionary]$Values) {
    if (-not (Test-Path $Key)) { New-Item $Key -Force | Out-Null }
    foreach ($name in $Values.Keys) { Set-ItemProperty $Key -Name $name -Value $Values[$name] }
}

function Get-State([string]$Name, $Default = $null) {
    try { Get-ItemPropertyValue $StateKey -Name $Name } catch { $Default }
}

# Only the leading numbers count, so a suffix in a future build's version can't break the comparison.
function Get-InstalledVersion {
    if ((Test-Path $Exe) -and (Get-Item $Exe).VersionInfo.FileVersion -match '^\d+(\.\d+){1,3}') { [version]$Matches[0] }
}

# Copies elsewhere on disk don't lock these files, so only copies started from here count.
function Get-RunningCopies {
    Get-Process -Name 'TUS Plugin Manager', 'tuspm' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith("$InstallDir\", [StringComparison]::OrdinalIgnoreCase) }
}

function Show-Toast([string]$Title, [string]$Body) {
    try {
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>$([Security.SecurityElement]::Escape($Title))</text><text>$([Security.SecurityElement]::Escape($Body))</text></binding></visual></toast>")
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($Aumid).Show(
            [Windows.UI.Notifications.ToastNotification]::new($xml))
    } catch { Write-Log "Could not show a notification: $($_.Exception.Message)" }
}

# --- GitHub -----------------------------------------------------------------------------------

# Newest release (pre-releases skipped) that carries a Windows Plugin Manager zip.
function Get-LatestRelease {
    $releases = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases?per_page=20" -Headers $Http -UseBasicParsing -TimeoutSec 60
    foreach ($rel in $releases) {
        if ($rel.prerelease) { continue }
        foreach ($asset in $rel.assets) {
            if ($asset.name -match $AssetPattern) {
                return [pscustomobject]@{ Version = [version]$Matches.ver; Name = $asset.name; Url = $asset.browser_download_url; Digest = $asset.digest }
            }
        }
    }
    throw "None of the latest releases of $Repo has a Windows Plugin Manager download."
}

function Install-Build($Release) {
    $tmp = Join-Path $env:TEMP ('tus-pm-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $tmp | Out-Null
    try {
        $zip = Join-Path $tmp $Release.Name
        Write-Log "Downloading $($Release.Url)"
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest $Release.Url -OutFile $zip -Headers @{ 'User-Agent' = $Http['User-Agent'] } -UseBasicParsing -TimeoutSec 600

        if ("$($Release.Digest)" -notmatch '^sha256:(?<h>[0-9a-fA-F]{64})$') {
            throw "GitHub listed no SHA-256 checksum for $($Release.Name), so it was not installed."
        }
        $expected = $Matches.h.ToLowerInvariant()
        $actual = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $expected) {
            throw "The download of $($Release.Name) does not match GitHub's checksum (expected $expected, got $actual). Nothing was changed."
        }
        Write-Log "Checksum OK: $actual"

        $stage = Join-Path $tmp 'files'
        Expand-Archive $zip $stage -Force
        if (-not (Test-Path (Join-Path $stage 'TUS Plugin Manager.exe'))) {
            throw "$($Release.Name) has no 'TUS Plugin Manager.exe' at its top level. Nothing was changed."
        }

        New-Item -ItemType Directory -Force $InstallDir | Out-Null
        Get-ChildItem $stage | Copy-Item -Destination $InstallDir -Recurse -Force
        Write-Log "Installed $($Release.Version) into $InstallDir"
    } finally {
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- Windows integration ----------------------------------------------------------------------

function Register-UninstallEntry {
    $values = @{
        DisplayName          = $AppName
        DisplayVersion       = "$(Get-InstalledVersion)"
        Publisher            = $Publisher
        DisplayIcon          = $Exe
        InstallLocation      = $InstallDir
        URLInfoAbout         = 'https://theusualsuspects.io/'
        HelpLink             = 'https://theusualsuspects.io/docs/installation-guide'
        UninstallString      = "`"$Conhost`" " + (Get-HiddenArguments '-Uninstall')
        QuietUninstallString = "`"$Conhost`" " + (Get-HiddenArguments '-Uninstall -Quiet')
        NoModify             = 1
        NoRepair             = 1
        EstimatedSize        = [int]((Get-ChildItem $InstallDir -Recurse -File | Measure-Object Length -Sum).Sum / 1KB)
    }
    if (-not (Test-Path $UninstallKey)) { $values.InstallDate = Get-Date -Format yyyyMMdd }
    Set-RegistryValues $UninstallKey $values
}

function New-Shortcut([string]$Path, [string]$Target, [string]$Arguments, [string]$Description) {
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($Path)
    $lnk.TargetPath = $Target
    $lnk.Arguments = $Arguments
    $lnk.WorkingDirectory = Split-Path $Target   # never the install folder for the settings window, so it can't block an uninstall
    $lnk.IconLocation = "$Exe,0"
    $lnk.Description = $Description
    $lnk.Save()
}

function Register-Shortcuts {
    New-Item -ItemType Directory -Force $StartDir | Out-Null
    New-Shortcut $AppLink $Exe '' 'Install and update The Usual Suspects emulators'
    New-Shortcut $UpdatesLink $Conhost (Get-HiddenArguments '-Settings') 'Choose how often TUS Plugin Manager checks for a new version'
}

# Lets notifications show "TUS Plugin Manager" and its icon instead of "Windows PowerShell".
function Register-NotificationIdentity {
    try {
        Add-Type -AssemblyName System.Drawing
        $icon = [Drawing.Icon]::ExtractAssociatedIcon($Exe)
        $bmp = $icon.ToBitmap(); $bmp.Save($IconPng, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $icon.Dispose()
    } catch { Write-Log "Could not extract the icon: $($_.Exception.Message)" }
    $values = @{ DisplayName = $AppName }
    if (Test-Path $IconPng) { $values.IconUri = $IconPng }
    Set-RegistryValues $AumidKey $values
}

function Set-UpdateSchedule([ValidateSet('Weekly', 'Monthly', 'Off')][string]$Frequency) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Set-RegistryValues $StateKey @{ Schedule = $Frequency }
    if ($Frequency -eq 'Off') { Write-Log 'Scheduled checks turned off'; return }

    $start = (Get-Date).Date.AddHours(10).ToString('yyyy-MM-ddTHH:mm:ss')
    $calendar = if ($Frequency -eq 'Weekly') {
        '<ScheduleByWeek><DaysOfWeek><Monday /></DaysOfWeek><WeeksInterval>1</WeeksInterval></ScheduleByWeek>'
    } else {
        '<ScheduleByMonth><DaysOfMonth><Day>1</Day></DaysOfMonth></ScheduleByMonth>'   # Task Scheduler fills in all 12 months
    }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $esc = [Security.SecurityElement]::Escape((Get-HiddenArguments '-Update -Scheduled'))
    $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Checks GitHub for a new TUS Plugin Manager and installs it ($Frequency).</Description></RegistrationInfo>
  <Triggers><CalendarTrigger><StartBoundary>$start</StartBoundary><Enabled>true</Enabled>$calendar</CalendarTrigger></Triggers>
  <Principals><Principal id="Author"><UserId>$sid</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>true</RunOnlyIfNetworkAvailable>
    <ExecutionTimeLimit>PT13H</ExecutionTimeLimit>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author"><Exec><Command>$Conhost</Command><Arguments>$esc</Arguments></Exec></Actions>
</Task>
"@
    Register-ScheduledTask -TaskName $TaskName -Xml $xml -Force | Out-Null
    Write-Log "Scheduled checks set to $Frequency"
}

# --- Update -----------------------------------------------------------------------------------

# Checks GitHub and installs a newer build if there is one. Every outcome is logged, saved for the
# settings window and returned as a Status (UpToDate, Updated, Running, Failed) with a Message.
function Invoke-Update([switch]$Background) {
    try {
        $installed = Get-InstalledVersion
        $latest = Get-LatestRelease
        Set-RegistryValues $StateKey @{ LastCheck = (Get-Date -Format 'yyyy-MM-dd HH:mm'); LatestVersion = "$($latest.Version)" }

        if ($installed -and $installed -ge $latest.Version) {
            $status, $msg = 'UpToDate', "Version $installed is the latest."
        } elseif (-not $Background -and (Get-RunningCopies)) {
            $status, $msg = 'Running', "Version $($latest.Version) is available. Close TUS Plugin Manager, then check again."
        } else {
            # A scheduled check waits for the manager to close rather than skip a week.
            if (Get-RunningCopies) { Write-Log "Version $($latest.Version) found; waiting for TUS Plugin Manager to close" }
            $deadline = (Get-Date).AddHours(12)
            while ((Get-RunningCopies) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 60 }
            if (Get-RunningCopies) { throw "TUS Plugin Manager stayed open for 12 hours, so version $($latest.Version) was not installed. The next check will try again." }
            Install-Build $latest
            $status = 'Updated'
            $msg = if ($installed) { "Updated from $installed to $($latest.Version)." } else { "Installed version $($latest.Version)." }
        }
        if (Test-Path $UninstallKey) { Register-UninstallEntry }   # also picks up the manager's own self-updates
    } catch {
        $status, $msg = 'Failed', $_.Exception.Message
    }

    $summary = if ($status -eq 'Failed') { "Failed: $msg" } else { $msg }
    Write-Log $summary
    Set-RegistryValues $StateKey @{ LastResult = $summary }
    if ($Background -and $status -eq 'Updated') { Show-Toast 'TUS Plugin Manager updated' $msg }
    if ($Background -and $status -eq 'Failed') { Show-Toast 'TUS Plugin Manager update failed' "$msg Open TUS Plugin Manager Updates and click Open log for details." }
    [pscustomobject]@{ Status = $status; Message = $msg }
}

# --- Install and uninstall --------------------------------------------------------------------

function Invoke-Install {
    New-Item -ItemType Directory -Force $WrapperDir | Out-Null
    if ($PSCommandPath -ne $InstalledScript) { Copy-Item $PSCommandPath $InstalledScript -Force }
    $result = Invoke-Update
    if ($result.Status -eq 'Running') { throw 'Close TUS Plugin Manager, then run the install again.' }
    if ($result.Status -eq 'Failed') { throw $result.Message }

    Register-NotificationIdentity
    Register-Shortcuts
    Register-UninstallEntry
    Set-UpdateSchedule (Get-State Schedule 'Weekly')
    Write-Log "Install finished: version $(Get-InstalledVersion)"
}

function Invoke-Uninstall([switch]$Silent) {
    Add-Type -AssemblyName System.Windows.Forms
    $mb = [Windows.Forms.MessageBox]
    if (-not $Silent) {
        $answer = $mb::Show(
            "Remove TUS Plugin Manager from this PC?`n`nYour emulators, ROMs and patches stay where they are. To remove the emulators as well, open TUS Plugin Manager first and use Uninstall all.",
            'Uninstall TUS Plugin Manager', 'YesNo', 'Question')
        if ($answer -ne 'Yes') { return }
    }
    if (Get-RunningCopies) {
        if (-not $Silent) { $null = $mb::Show('Close TUS Plugin Manager, then uninstall again.', 'Uninstall TUS Plugin Manager', 'OK', 'Warning') }
        exit 1
    }

    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item $AppLink, $UpdatesLink -Force -ErrorAction SilentlyContinue
    if ((Test-Path $StartDir) -and -not (Get-ChildItem $StartDir -Force)) { Remove-Item $StartDir -Force }
    Remove-Item $AumidKey, $StateKey, $UninstallKey -Recurse -Force -ErrorAction SilentlyContinue

    # Windows won't delete a folder that a process is working in. PowerShell's location and the
    # process's working folder are separate, so both have to move out.
    Set-Location $env:TEMP
    [Environment]::CurrentDirectory = $env:TEMP
    Remove-Item $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
    $parent = Split-Path $InstallDir
    if ((Test-Path $parent) -and -not (Get-ChildItem $parent -Force)) { Remove-Item $parent -Force }

    if (-not $Silent) {
        $left = if (Test-Path $InstallDir) { "`n`nSome files could not be removed: $InstallDir" } else { '' }
        $null = $mb::Show("TUS Plugin Manager was removed.$left", 'Uninstall TUS Plugin Manager', 'OK', 'Information')
    }
}

# --- Settings window --------------------------------------------------------------------------

function Show-SettingsWindow {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    Add-Type -Namespace Tus -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
'@
    [void][Tus.Native]::SetProcessDPIAware()
    # Without its own identity, the taskbar files this window under Windows PowerShell and shows that icon.
    [void][Tus.Native]::SetCurrentProcessExplicitAppUserModelID($Aumid)
    [Windows.Forms.Application]::EnableVisualStyles()

    # Sizes below are pixels at 100% scaling. AutoScaleDimensions, set before ResumeLayout at the
    # end, scales them to the screen's actual DPI.
    $form = New-Object Windows.Forms.Form -Property @{
        Text = 'TUS Plugin Manager Updates'; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false
        StartPosition = 'CenterScreen'; AutoSize = $true; AutoSizeMode = 'GrowAndShrink'
        Font = New-Object Drawing.Font('Segoe UI', 9.5); Padding = New-Object Windows.Forms.Padding(14)
    }
    $form.SuspendLayout()
    if (Test-Path $Exe) { try { $form.Icon = [Drawing.Icon]::ExtractAssociatedIcon($Exe) } catch { } }

    $grid = New-Object Windows.Forms.TableLayoutPanel -Property @{ AutoSize = $true; ColumnCount = 2; Dock = 'Fill' }
    $null = $grid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    $null = $grid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    function New-Label([string]$Text) {
        New-Object Windows.Forms.Label -Property @{ Text = $Text; AutoSize = $true; Margin = New-Object Windows.Forms.Padding(0, 3, 12, 3) }
    }

    $lblInstalled, $lblLatest, $lblLast = (New-Label ''), (New-Label ''), (New-Label '')
    $lblLast.MaximumSize = New-Object Drawing.Size(360, 0)
    $rows = ('Installed version', $lblInstalled), ('Latest found', $lblLatest), ('Last check', $lblLast)
    for ($i = 0; $i -lt $rows.Count; $i++) { $grid.Controls.Add((New-Label $rows[$i][0]), 0, $i); $grid.Controls.Add($rows[$i][1], 1, $i) }

    $box = New-Object Windows.Forms.GroupBox -Property @{ Text = 'Check for a new version'; AutoSize = $true; Dock = 'Fill'; Padding = New-Object Windows.Forms.Padding(10, 6, 10, 6); Margin = New-Object Windows.Forms.Padding(0, 10, 0, 10) }
    $flow = New-Object Windows.Forms.FlowLayoutPanel -Property @{ FlowDirection = 'TopDown'; AutoSize = $true; Dock = 'Fill' }
    $radios = [ordered]@{
        Weekly  = New-Object Windows.Forms.RadioButton -Property @{ Text = 'Weekly (Mondays at 10:00)'; AutoSize = $true }
        Monthly = New-Object Windows.Forms.RadioButton -Property @{ Text = 'Monthly (the 1st at 10:00)'; AutoSize = $true }
        Off     = New-Object Windows.Forms.RadioButton -Property @{ Text = 'Off'; AutoSize = $true }
    }
    foreach ($r in $radios.Values) { $flow.Controls.Add($r) }
    $flow.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = 'A check missed while the PC was off runs at the next chance.'; AutoSize = $true; ForeColor = [Drawing.SystemColors]::GrayText; Margin = New-Object Windows.Forms.Padding(0, 6, 0, 0) }))
    $box.Controls.Add($flow)
    $grid.Controls.Add($box, 0, 3); $grid.SetColumnSpan($box, 2)

    $buttons = New-Object Windows.Forms.FlowLayoutPanel -Property @{ AutoSize = $true; Dock = 'Fill' }
    $btnCheck, $btnLog, $btnClose = foreach ($text in 'Check now', 'Open log', 'Close') {
        $button = New-Object Windows.Forms.Button -Property @{ Text = $text; AutoSize = $true; AutoSizeMode = 'GrowAndShrink'; Padding = New-Object Windows.Forms.Padding(8, 2, 8, 2) }
        $buttons.Controls.Add($button)
        $button
    }
    $btnClose.DialogResult = 'Cancel'
    $grid.Controls.Add($buttons, 0, 4); $grid.SetColumnSpan($buttons, 2)
    $form.Controls.Add($grid)
    $form.CancelButton = $btnClose

    $refresh = {
        $v = Get-InstalledVersion
        $lblInstalled.Text = if ($v) { "$v" } else { 'not installed' }
        $lblLatest.Text = Get-State LatestVersion 'unknown'
        $when = Get-State LastCheck 'never'
        $what = Get-State LastResult ''
        $lblLast.Text = if ($what) { "$when - $what" } else { $when }
    }

    $current = Get-State Schedule 'Weekly'
    $radios[$current].Checked = $true
    foreach ($name in $radios.Keys) {
        $radios[$name].Tag = $name
        $radios[$name].Add_CheckedChanged({
            param($s, $e)
            if (-not $s.Checked) { return }
            try { Set-UpdateSchedule $s.Tag }
            catch { [Windows.Forms.MessageBox]::Show("Could not change the schedule: $($_.Exception.Message)", 'TUS Plugin Manager Updates', 'OK', 'Error') | Out-Null }
        })
    }

    $btnCheck.Add_Click({
        $form.UseWaitCursor = $true; $btnCheck.Enabled = $false; $lblLast.Text = 'Checking...'; $form.Refresh()
        $result = Invoke-Update
        $form.UseWaitCursor = $false; $btnCheck.Enabled = $true
        & $refresh
        if ($result.Status -ne 'UpToDate') {
            $iconKind = if ($result.Status -eq 'Failed') { 'Error' } elseif ($result.Status -eq 'Running') { 'Warning' } else { 'Information' }
            [Windows.Forms.MessageBox]::Show($result.Message, 'TUS Plugin Manager Updates', 'OK', $iconKind) | Out-Null
        }
    })
    $btnLog.Add_Click({ if (Test-Path $LogFile) { Start-Process notepad.exe -ArgumentList "`"$LogFile`"" } })

    & $refresh
    $form.AutoScaleDimensions = New-Object Drawing.SizeF(96, 96)
    $form.AutoScaleMode = 'Dpi'
    $form.ResumeLayout()
    [void]$form.ShowDialog()
}

# --- Entry point ------------------------------------------------------------------------------

switch ($PSCmdlet.ParameterSetName) {
    'Install' {
        try {
            Invoke-Install
            Write-Host "TUS Plugin Manager $(Get-InstalledVersion) is installed in $InstallDir"
            Write-Host "Start menu: 'TUS Plugin Manager' and 'TUS Plugin Manager Updates'. Update checks: $(Get-State Schedule 'Weekly')."
        } catch {
            Write-Log "Install failed: $($_.Exception.Message)"
            Write-Host "Install failed: $($_.Exception.Message)" -ForegroundColor Red
            exit 1
        }
    }
    'Update' {
        $r = Invoke-Update -Background:$Scheduled
        if (-not $Scheduled) { Write-Host $r.Message }
        if ($r.Status -eq 'Failed') { exit 1 }
    }
    'Schedule'  { Set-UpdateSchedule $Schedule; Write-Host "Update checks: $Schedule" }
    'Uninstall' { Invoke-Uninstall -Silent:$Quiet }
    default {
        # The window runs in a hidden console, so without this an error would vanish without a trace.
        try { Show-SettingsWindow }
        catch {
            Write-Log "Settings window failed: $($_.Exception.Message)"
            [Windows.Forms.MessageBox]::Show("The settings window could not open: $($_.Exception.Message)", 'TUS Plugin Manager Updates', 'OK', 'Error') | Out-Null
        }
    }
}
