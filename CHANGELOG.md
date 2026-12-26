# Changelog

## 2.0.0 — 2026-12-26

A rewrite. The script is now `ubuntu-no-telemetry.sh` (previously `ubuntu2604_privacy.sh`).

### Your desktop is protected
- `apt autoremove` is never run.
- Every package removal is simulated first. Anything apt would remove beyond the telemetry package needs an explicit "yes", which `--yes` never gives.
- Desktop and system components (GDM, GNOME Shell, sessions, any `*-desktop*` package, NetworkManager, systemd, sudo, apt) are never removed, whatever the answer.
- When a metapackage is removed with your consent (e.g. `ubuntu-server-minimal`, which depends on `apport`), everything it installed is marked as manually installed.
- `--restore` never removes packages to reinstall others.

### Added
- `--check`: read-only audit of everything that still collects or sends data (works without root; exit code 2 if something is found).
- `--restore`: undoes every recorded change: reinstalls packages, unmasks services, restores files from backup and puts each user's GNOME settings back to their previous values.
- `--dry-run`, `--only`, `--skip`, `--list`, `--help`, `--version`, `--no-color`, `--force`.
- New steps: NetworkManager connectivity check, Firefox telemetry policy, APT pin against reinstallation, and optional complete Snap removal (`--remove-snap`).
- Ubuntu Insights: per-user consent revocation and masking of its collect/upload timers.
- Crash reporting: also covers Kerneloops, `apport-noui`, `apport-core-dump-handler` and the newer apport systemd units.
- GNOME: problem reporting and automatic time zone are turned off too, and private defaults apply to users created later (system dconf database).
- Ubuntu Pro adverts: `apt_news` turned off, `apt-news`/`esm-cache` services masked.
- MOTD scripts are disabled with `dpkg-statoverride`, so package updates don't re-enable them.
- Accurate end-of-run summary, log file (`/var/log/ubuntu-no-telemetry.log`), lock against parallel runs, release check.
- Integration test in an Ubuntu 26.04 container plus ShellCheck, run in CI.

### Fixed
- **Crash reporting was never removed**: `apt-get purge` aborted on package names missing from the archive, and the error was hidden. Only installed packages are passed to apt now, and apt errors are shown.
- **Insights/Report caches were never deleted**: the `find -maxdepth 2` couldn't reach `~/.cache/…`.
- **GNOME settings were not saved for other users**: `gsettings` ran without a D-Bus session. It now uses the user's session, or a private one.
- **APT news wasn't disabled**: `APT::News::Disabled` is not an apt option. It now uses `pro config set apt_news=false` and removes the old file.
- **"Snap metrics" did nothing for privacy**: `refresh.metered=hold` only pauses updates on metered connections. Removed.
- `--yes` still waited for Enter, and `clear` could abort the script when `TERM` was unset.
- End of input at a prompt ran every step; it now stops.
- The summary showed ✔ for steps that were skipped.
- Packages were changed before you agreed to start.

## 1.0.0 — 2026-04-30

First release as `ubuntu2604_privacy.sh`.
