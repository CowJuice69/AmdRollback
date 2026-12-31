Since AMD likes to release unbaked drivers, this helps you roll back to an earlier one.

**How to use:** download the `AmdRollback-…zip` file below, extract it and open `AmdRollback.bat`.

**Changes since v0.1.0**

- New: the window tells you when a newer version exists and links to it. It never downloads or installs anything by itself. Set `AMDROLLBACK_NO_UPDATE_CHECK=1` to turn it off.
- New: `AmdRollback.ps1 -CheckUpdate` does the same check from the command line.
- Safer: AMD's signature on the installer is checked again right before it runs.
- Safer: Windows tools are always taken from the real system folder.

**Upgrading:** v0.1.0 cannot tell you about this version. Replace the old folder with the new one by hand.

**Not tested yet**

- A complete rollback with this version. v0.1.0 was tested end to end on an RX 7600 with Windows 11 (26.12.1 → 26.11.2), and the installation steps are otherwise the same.
- Other GPUs. They are detected the same way but have not been tested on real hardware.

Requires 64-bit Windows 10 or 11. Unofficial project, not affiliated with AMD.
