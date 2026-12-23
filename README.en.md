# WorkshopDL-PS

[简体中文](README.md) | English

[![Latest release](https://img.shields.io/github/v/release/lu-cent/WorkshopDL-PS)](https://github.com/lu-cent/WorkshopDL-PS/releases/latest)
[![License: MIT](https://img.shields.io/github/license/lu-cent/WorkshopDL-PS)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Windows%205.1%2B-blue)

![Main window](docs/screenshot.png)
![UI overview: main window → Manage games → Global settings](docs/demo.gif)

A GUI batch downloader for Steam Workshop mods, built on SteamCMD, with zero dependencies.

## Download

**Direct download, latest version (v1.1.0)**:

| File | Notes |
|---|---|
| [WorkshopDL-PS.exe](https://github.com/lu-cent/WorkshopDL-PS/releases/latest/download/WorkshopDL-PS.exe) | Double-click to run (about 100 KB; no PowerShell modules to install) |
| [WorkshopDL-PS.ps1](https://github.com/lu-cent/WorkshopDL-PS/releases/latest/download/WorkshopDL-PS.ps1) | Script version (plain text, you can read it first; run with `powershell.exe -ExecutionPolicy Bypass -File .\WorkshopDL-PS.ps1`) |
| [SHA256SUMS.txt](https://github.com/lu-cent/WorkshopDL-PS/releases/latest/download/SHA256SUMS.txt) | Checksums (compare with your own hash) |

Release notes and older versions: [Releases](https://github.com/lu-cent/WorkshopDL-PS/releases).

Also available via winget (manifest under review; works once listed):

    winget install -e --id lu-cent.WorkshopDL-PS

> First launch says "Windows protected your PC" or your AV flags it? That is the usual warning for unsigned tools; see [About SmartScreen / antivirus warnings](#about-smartscreen--antivirus-warnings-unsigned) below.

## About SmartScreen / antivirus warnings (unsigned)

`WorkshopDL-PS.exe` is a single file packaged from `WorkshopDL-PS.ps1` with [ps2exe](https://github.com/MScholtes/PS2EXE). It is **not code-signed**, so Windows may warn on first launch. This is normal for unsigned small tools, not a virus detection:

- **SmartScreen blue prompt "Windows protected your PC"**: click "More info" → "Run anyway".
- **AV reports "suspicious / heuristic"** (common false positive for ps2exe-packaged scripts): add the file to your trusted list, or skip the exe:
  - Download `WorkshopDL-PS.ps1`, read it in a text editor first (plain PowerShell, everything is visible), then run:
    ```
    powershell.exe -ExecutionPolicy Bypass -File .\WorkshopDL-PS.ps1
    ```
  - Or rebuild the exe yourself from the script with `Invoke-ps2exe` (see "Option 2" below).
- **Verify file integrity**: compute the hash in PowerShell and compare it with `SHA256SUMS.txt` in the release:
  ```
  Get-FileHash .\WorkshopDL-PS.exe -Algorithm SHA256
  ```

## Features

- Pure PowerShell + WinForms: ships with Windows, no runtime to install
- UI language: follows the system by default (Chinese on Chinese Windows, English elsewhere); override with `WDL_LANG=en` / `WDL_LANG=zh`
- GUI: paste Mod IDs and batch download
- Auto-detects Workshop links, comma/space/newline separated lists, and SteamCMD scripts
- Import Mod IDs from a SteamCMD script file
- Automatic deduplication
- Multiple games with separate saved configs
- Copies downloads into the game's Mods folder automatically
- "Stop on failure" / "skip failures and continue" modes
- Stop button: interrupt the running SteamCMD and clean up its child processes
- Retry by failure reason (Timeout retries quickly from cache; No subscription / rate limit don't spin)
- Watchdog: aborts stalled downloads or hidden password prompts with a hint
- Failure log shows reason, advice and the raw SteamCMD log location
- Background thread: the UI stays responsive
- Config stored at `%APPDATA%\WorkshopDL-PS\config.json`

## Requirements

1. Windows with PowerShell 5.1 or later
2. [SteamCMD](https://developer.valvesoftware.com/wiki/SteamCMD) installed
3. SteamCMD has cached login credentials (see below)

## First-time setup

SteamCMD needs cached login credentials. Run once in a console:

    D:\steamcmd\steamcmd.exe +login YOUR_STEAM_USERNAME

Enter password and Steam Guard code, then type `quit`. After that the tool can sign in automatically.

## Usage

### Option 1: run the script directly

    powershell.exe -ExecutionPolicy Bypass -File "WorkshopDL-PS.ps1"

On first run a global settings dialog appears; fill in:

- SteamCMD path (e.g. `D:\steamcmd\steamcmd.exe`)
- Steam username (leave blank for anonymous)
- SteamCMD directory (e.g. `D:\steamcmd`, the folder containing steamcmd.exe)

Then use "Configure game" in the main window to set a Mods folder per game.

### Option 2: build an exe

    Install-Module ps2exe -Scope CurrentUser -Force
    Import-Module ps2exe
    Invoke-ps2exe -InputFile "WorkshopDL-PS.ps1" -OutputFile "WorkshopDL-PS.exe" -noConsole -STA

## Exporting your subscription list

If you subscribed to hundreds of mods, getting the IDs by hand is tedious:

1. Use [steam-workshop-linker](https://github.com/DLW114/steam-workshop-linker) to export your subscriptions (browser script, one-click `.txt`)
2. Click "Import from file" in this tool and pick that `.txt`
3. Click "Start download"

The file format is auto-detected:
- `workshop_download_item <appid> <modid>` (a SteamCMD script)
- plain numeric IDs

## Supported games

Built-in presets:

- RimWorld
- Left 4 Dead 2 (L4D2)
- Garry's Mod
- Cities: Skylines
- Project Zomboid
- Don't Starve Together (DST)
- Arma 3
- ARK: Survival Evolved
- Euro Truck Simulator 2
- American Truck Simulator
- Factorio
- Stellaris
- Crusader Kings III
- Hearts of Iron IV
- Space Engineers
- Darkest Dungeon

Any other game can be added manually by AppID via "Manage games".

## FAQ

**Q: Windows says "Windows protected your PC" / AV flags it?**

See [About SmartScreen / antivirus warnings](#about-smartscreen--antivirus-warnings-unsigned): click "More info → Run anyway", verify the SHA256, or run the `.ps1` directly.

**Q: "Download failed"?**

- Check the SteamCMD path and account settings
- Check whether the game allows anonymous Workshop downloads
- Some games (CS2, Dota 2, ...) require owning the game to download
- Check your network, or that SteamCMD credentials have not expired

**Q: UI seems frozen?**

Downloads run on a background thread; the UI does not block. If nothing happens for a long time, check whether SteamCMD is waiting for a password prompt.

**Q: How do I update downloaded mods?**

Paste the Mod ID again and click Start download; existing files are overwritten.

**Q: "The file is empty"?**

The imported file has no content; you probably picked the wrong file.

## Related projects

- [steam-workshop-linker](https://github.com/DLW114/steam-workshop-linker) — browser script to extract all Mod IDs you subscribed to on Steam Workshop; outputs a standard SteamCMD script that "Import from file" recognizes.

## Disclaimer

This tool is for users who legitimately own the corresponding games, to batch download Workshop content.

Downloaded content remains the property of its original authors. Do not use it for copyright infringement.

## License

MIT License
