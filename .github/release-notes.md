Since AMD likes to release unbaked drivers, this helps you roll back to an earlier Adrenalin version: pick it from a list and it does the rest.

**How to use:** download the `AmdRollback-…zip` file below, extract it and open `AmdRollback.bat`.

**What's new in v0.2.0**

- Optional update notice (never a download or install): when the window opens it checks GitHub Releases in the background and shows a small line with the newer version and a release-page link. The link opens through the full `explorer.exe` path from the Windows folder. Set `AMDROLLBACK_NO_UPDATE_CHECK=1` to turn the check off.
- Command line: `-CheckUpdate` prints whether a newer version exists and exits before any elevation, driver detection or log writing. Nothing else uses this update check, and a failed check never affects a rollback.
- Safe selection: one HTTPS request to the fixed GitHub Releases endpoint (TLS 1.2, no redirects, 5 second timeout, 512 KiB cap, generic User-Agent, no user data). Drafts and unparsable tags are ignored; the highest strict semantic version wins and pre-releases are labelled "pre-release".
- The release workflow now fails if the tag differs from the single version constant in `UpdateCheck.ps1`, and verifies that the ZIP contains `UpdateCheck.ps1`.

**Upgrading from v0.1.0**

- Replace the whole extracted folder with the new ZIP by hand. This manual one-time update is required because v0.1.0 has no update check or `-CheckUpdate` switch. No driver reinstall is part of this update, and no settings are stored by the old version.

**Tested**

- Offline tests under Windows PowerShell 5.1 (`powershell.exe -NoProfile`): 55 checks pass, covering version ordering, drafts, pre-releases, garbage, wrong types and oversized input using local fixtures, plus PowerShell parser checks for every script (no syntax errors).
- One real call of the new update function against the GitHub API succeeded and reported the current public release correctly.
- The release workflow checks (tag/version match, ZIP contains `UpdateCheck.ps1`) were run locally.

**Not tested / Known limitations**

- **The window itself was not opened.** The update line, its release link button (`explorer.exe` full-path launch), the background runspace, the install-wait gate and the `AMDROLLBACK_NO_UPDATE_CHECK` switch were not exercised on screen.
- `AmdRollback.ps1 -CheckUpdate` was checked by the PowerShell parser only; it was not executed, and no rollback, uninstall/install, driver, restore-point or download flow was run.
- The real API check saw only the current public releases (no newer release or pre-release was live); pre-release, draft, invalid, oversized and error cases are covered by local fixtures only.
- **Carried forward from v0.1.0:** the rollback was tested end to end only on an RX 7600 with Windows 11; other GPUs are detected the same way but have not been tested on real hardware.

Requires 64-bit Windows 10 or 11. Unofficial project, not affiliated with AMD.

☕ [Support me on Ko-fi](https://ko-fi.com/cowjuice69)
