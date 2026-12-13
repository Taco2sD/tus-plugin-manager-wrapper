# TUS Plugin Manager installer for Windows

An unofficial installer and updater for [TUS Plugin Manager](https://theusualsuspects.io/downloads/plugin-manager), the tool The Usual Suspects provide for installing their emulators (Osirus, OsTIrus, Vavra, Xenia and the rest).

The Usual Suspects ship the Plugin Manager as a zip with a portable `.exe`. This project installs it like a regular Windows program:

- in `%LOCALAPPDATA%\Programs\The Usual Suspects\Plugin Manager`, for your account only, with no administrator rights;
- with Start menu entries, so pressing the Windows key and typing **TUS** finds it;
- with an entry in **Settings > Apps > Installed apps** that uninstalls it;
- with a weekly or monthly check that installs new versions on its own.

It only installs and updates the Plugin Manager itself. You still install and update the emulators from the Plugin Manager's own window.

This project is not made by or affiliated with The Usual Suspects.

## Install

1. Download `TUS Plugin Manager Setup.exe` from the [latest release](https://github.com/Taco2sD/tus-plugin-manager-wrapper/releases/latest).
2. Run it and click **Next**, then **Install**. Setup needs an internet connection, because it downloads the Plugin Manager from GitHub.
3. On the last page, leave **Open TUS Plugin Manager** ticked to start it right away.

The setup isn't code-signed, so Windows SmartScreen may show "Windows protected your PC" the first time. Click **More info**, then **Run anyway**.

Running the setup again repairs the installation, or updates it if a newer Plugin Manager is out.

## What gets installed

| What | Where |
|---|---|
| TUS Plugin Manager (`TUS Plugin Manager.exe`, `tuspm.exe`) | `%LOCALAPPDATA%\Programs\The Usual Suspects\Plugin Manager` |
| The update script and its log, `update.log` | `...\Plugin Manager\wrapper` |
| Start menu entries **TUS Plugin Manager** and **TUS Plugin Manager Updates** | Start menu folder **The Usual Suspects** |
| Installed apps entry | `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\TUSPluginManager` |
| Scheduled task **TUS Plugin Manager update check** | Task Scheduler, runs as you |
| Saved settings | `HKCU\Software\TUS Plugin Manager Wrapper` |

The Plugin Manager keeps its own settings, and the emulators keep their ROMs and patches, in `Documents\The Usual Suspects`. This installer never touches that folder.

## Updates

Open **TUS Plugin Manager Updates** from the Start menu to:

- choose **Weekly** (Mondays at 10:00), **Monthly** (the 1st at 10:00) or **Off**;
- see the installed version, the latest version found, and the result of the last check;
- run **Check now**, or open the log.

A check missed while the PC was off runs at the next chance. If the Plugin Manager is open when a new version is found, the scheduled check waits for you to close it, then installs.

Each check looks at the newest release of [dsp56300/gearmulator](https://github.com/dsp56300/gearmulator/releases) that has a Windows Plugin Manager, skipping pre-releases. It downloads the zip and compares it with the SHA-256 checksum GitHub publishes for it. If they don't match, nothing is installed. The checksum proves the file is exactly what's on GitHub; it can't vouch for the file itself.

If Windows notifications are turned on, a notification tells you when an update was installed or failed.

The Plugin Manager can also update itself while it's open. The wrapper notices this and shows the new version in Installed apps.

## Uninstall

Go to **Settings > Apps > Installed apps**, find **TUS Plugin Manager** and choose **Uninstall**. This removes the program, its Start menu entries, the scheduled check and the saved settings.

Your emulators and `Documents\The Usual Suspects` stay. To remove the emulators as well, open TUS Plugin Manager first and use **Uninstall all**.

## Command line

The installed script lives at `%LOCALAPPDATA%\Programs\The Usual Suspects\Plugin Manager\wrapper\TusPluginManager.ps1`:

```powershell
.\TusPluginManager.ps1 -Install           # install or repair
.\TusPluginManager.ps1 -Update            # check for a new version now
.\TusPluginManager.ps1 -Schedule Monthly  # Weekly, Monthly or Off
.\TusPluginManager.ps1                    # open the Updates window
.\TusPluginManager.ps1 -Uninstall         # add -Quiet to skip the dialogs
```

If PowerShell refuses to run scripts, start it with `powershell -ExecutionPolicy Bypass -File TusPluginManager.ps1 ...`.

## Building the setup

Requirements: Windows 10 or 11 with Windows PowerShell 5.1, and Inno Setup 6.

```cmd
winget install JRSoftware.InnoSetup
Build.cmd
```

`Build.cmd` writes `dist\TUS Plugin Manager Setup.exe`.

To install without building the setup, run `Install.cmd`. It runs `TusPluginManager.ps1 -Install` from this folder.

| File | Purpose |
|---|---|
| `TusPluginManager.ps1` | Does everything: install, update checks, the Updates window, uninstall |
| `TusPluginManagerSetup.iss` | Inno Setup definition. The setup runs the script's `-Install`; it registers no uninstaller of its own |
| `Build.cmd` | Builds the setup with Inno Setup |
| `Install.cmd` | Installs straight from the script |
| `TusPluginManager.ico` | The Plugin Manager's icon, used for the setup |

## License

TUS Plugin Manager and its icon belong to The Usual Suspects; the Plugin Manager comes with its license in `LICENSE.md` in its install folder.
