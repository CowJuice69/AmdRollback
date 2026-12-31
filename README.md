<div align="center">

# 🔄 AmdRollback

### Roll your AMD Adrenalin driver back to an earlier version.

[![Release](https://img.shields.io/github/v/release/CowJuice69/AmdRollback?include_prereleases&style=for-the-badge&color=ED1C24)](https://github.com/CowJuice69/AmdRollback/releases)
![Windows 10 | 11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?style=for-the-badge&logo=windows&logoColor=white)
![PowerShell](https://img.shields.io/badge/PowerShell-5391FE?style=for-the-badge&logo=powershell&logoColor=white)

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/cowjuice69)

<img src="docs/screenshot.png" alt="AmdRollback window with the list of driver versions" width="540">

</div>

## 💬 Why?

> "Since AMD likes to release unbaked drivers, I made this script to help AMD users roll back to a stable version easily."

AMD's installer removes the old driver, so Windows' own "Roll Back Driver" button often doesn't work.

## ✨ Features

- Small Windows tool written in PowerShell, with a simple window
- Detects your GPU automatically
- Lists the driver versions AMD publishes for your GPU (no hard-coded versions or links)
- Downloads the official AMD installer and verifies its digital signature
- Checks that the installer actually supports your GPU before installing
- Tries to create a restore point and confirms the chosen version is active afterwards
- Also works from the command line with `Quick rollback.bat`
- Optional update notice (never a download or install)

## 🚀 How to use

1. Download the ZIP from [Releases](https://github.com/CowJuice69/AmdRollback/releases) and extract the whole folder.
2. Open `AmdRollback.bat`. If Windows warns that the file came from the Internet, click **More info → Run anyway**.
3. The previous version is already selected; choose another one if you prefer. Close games and videos, then click **Install**.
4. Restart when it finishes, and turn off automatic updates in AMD Software so it doesn't install the newer version again.

Your GPU is detected automatically. If it isn't recognized, choose it from the list that appears.

> Tested end to end on an RX 7600 with Windows 11 (26.12.1 → 26.11.2). Other GPUs are detected the same way but have not been tested on real hardware.

## 🔔 Update notice

The window checks GitHub Releases in the background after it opens (never during a rollback) and, when a newer version exists, shows a small line with the version and a release-page link. The link opens through the full `explorer.exe` path from the Windows folder. Nothing is downloaded or installed automatically.

To turn the check off, set the environment variable `AMDROLLBACK_NO_UPDATE_CHECK=1` before starting the app. On the command line, `-CheckUpdate` prints the result and exits before any elevation, driver detection or log writing; no other rollback path uses this check, and a failed check never affects a rollback.

Versions up to v0.1.0 have no update check and must be updated by hand once by replacing the folder with the new ZIP. After that, the notice is informational only and updating stays manual.

## 🔍 What it does

1. Reads your GPU model and installed version.
2. Looks up the versions AMD publishes for that GPU. No versions or download links are hard-coded.
3. Downloads the official installer (600 MB to 1.7 GB) to the `installers` folder.
4. Checks AMD's digital signature and looks for your GPU's ID inside the installer. If your GPU isn't supported, it doesn't install.
5. Tries to create a restore point, installs, and confirms that the chosen version is active.

## ⌨️ Command line options

`Quick rollback.bat` goes straight to the previous version. It also accepts options:

| Option | Effect |
| --- | --- |
| `-List` | show the available versions |
| `-Version X.Y.Z` | install that version |
| `-DryRun` | show what it would do, without changing anything |
| `-DownloadOnly` | only download and verify the installer |
| `-Gpu "RX 7600"` | give the model, if detection fails |
| `-Yes` | don't ask for confirmation |
| `-Restart` | restart the PC when done |
| `-NoRestorePoint` | don't create a restore point |
| `-CheckUpdate` | check GitHub for a newer version and exit (no admin rights or driver access) |

## 📋 Requirements

- 64-bit Windows 10 or 11
- An AMD GPU or integrated graphics with Adrenalin drivers on AMD's website

## ❓ FAQ

**My GPU wasn't detected. What now?**
Choose it from the list that appears in the window, or pass `-Gpu "RX 7600"` on the command line.

**How big is the download?**
The official AMD installer is 600 MB to 1.7 GB. It is saved to the `installers` folder.

**Can I see what it will do first?**
Yes. Open a terminal in the folder and run `& ".\Quick rollback.bat" -DryRun` to see what it would do without changing anything.

**I have a laptop. Is the driver I need always on AMD's website?**
Not always. Laptop makers sometimes ship their own driver; if yours does, prefer that one.

## ☕ Support

If AmdRollback helped you, you can support the project on Ko-fi:

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/cowjuice69)

---

*Unofficial project, not affiliated with AMD. AMD's installer is not included.*
