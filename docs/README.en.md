# Clash TUN Guard v0.2.0-preview

A Windows companion installed alongside Clash Verge Rev/Mihomo, not an in-app extension. It watches the Codex Fake-IP route every three minutes without a PowerShell window. It neither restarts Clash nor edits its configuration, default routing, or other application rules.

On two consistent samples of this particular route loss, with an enabled TUN, the expected adapter and a healthy local proxy, it can temporarily restore only that Codex destination, recheck the selected route and HTTPS, and remove its own addition if verification fails. It uses a five-minute active-only host route and a two-attempt hourly limit. It is not a general Internet repair tool.

## Install
Keep all files together. On a compatible Windows machine, turn on TUN normally and run `Setup.ps1` in Windows PowerShell as Administrator. Installation verifies a healthy baseline before registering a hidden task. The script expects the Clash Verge Rev TUN-enabled preference, adapter name Mihomo, and local proxy port 7897. It does not overwrite an existing installation. Install takes effect at once, on logon/resume, and every three minutes while logged on. A matching existing portable installation can be unregistered with `Setup.ps1 -Mode Uninstall`; logs and files are retained.

## Status
Run `ClashTunGuard.ps1 -Mode SelfTest` for simulation. On the workstation the scheduled repair mode and healthy check were verified, and Windows temporary route addition/cleanup were verified separately on a loopback address. End-to-end recovery of a real TUN fault is not yet verified. Review the bounded `repair.log` in the install directory. No account, settings, credentials, logs, or adapter identifiers are included.

