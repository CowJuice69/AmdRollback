# AmdRollback

A small Windows tool that rolls the AMD Adrenalin driver back to an earlier version. Pick a version from a list and it does the rest.

AMD's installer removes the old driver, so Windows' own "Roll Back Driver" button often doesn't work.

> **Status:** detection, the version list, download and verification were tested on an RX 7600 with Windows 11. The installation step has not been tested yet.

## How to use

1. Download the ZIP from [Releases](https://github.com/CowJuice69/AmdRollback/releases) and extract the whole folder.
2. Open `AmdRollback.bat`. If Windows warns that the file came from the Internet, click **More info → Run anyway**.
3. The previous version is already selected; choose another one if you prefer. Close games and videos, then click **Install**.
4. Restart when it finishes, and turn off automatic updates in AMD Software so it doesn't install the newer version again.

Your GPU is detected automatically. If it isn't recognized, choose it from the list that appears.

## What it does

1. Reads your GPU model and installed version.
2. Looks up the versions AMD publishes for that GPU. No versions or download links are hard-coded.
3. Downloads the official installer (600 MB to 1.7 GB) to the `installers` folder.
4. Checks AMD's digital signature and looks for your GPU's ID inside the installer. If your GPU isn't supported, it doesn't install.
5. Tries to create a restore point, installs, and confirms that the chosen version is active.

## Without the window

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

## Requirements

- 64-bit Windows 10 or 11
- An AMD GPU or integrated graphics with Adrenalin drivers on AMD's website

Laptop makers sometimes ship their own driver; if yours does, prefer that one.

Unofficial project, not affiliated with AMD. AMD's installer is not included.
