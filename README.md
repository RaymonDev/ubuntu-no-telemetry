# 🔒 Ubuntu 26.04 Privacy Hardening Script

A step-by-step interactive Bash script that removes or disables all telemetry and tracking components in **Ubuntu 26.04 LTS "Resolute Raccoon"**. Each step explains what it does and waits for your confirmation before running.

---

## What it does

| Step | Component | Action |
|------|-----------|--------|
| 1 | **Ubuntu Insights** | Revokes consent, removes package, wipes cache |
| 2 | **Ubuntu Report** | Opts out, removes package, wipes cache |
| 3 | **Apport + Whoopsie** | Stops, masks, and removes crash-reporting services; clears `/var/crash` |
| 4 | **Popularity-Contest** | Opts out and removes package |
| 5 | **MOTD News / APT News** | Disables terminal login banners and outbound news connections |
| 6 | **Zeitgeist** | Stops daemon, removes package, deletes stored activity data |
| 7 | **GNOME Privacy** | Disables recent files, app usage tracking, location services, and GeoClue |
| 8 | **Snap Metrics** | Disables refresh metrics (optional full-removal instructions provided) |
| 9 | **Cleanup** | Runs `apt autoremove` + `autoclean` |

> The script applies GNOME settings for **all local users**, not just root.

---

## Usage

### Interactive (recommended)

```bash
git clone https://github.com/YOUR_USERNAME/ubuntu2604-privacy.git
cd ubuntu2604-privacy
chmod +x ubuntu2604_privacy.sh
sudo ./ubuntu2604_privacy.sh
```

At each step the script will display:
- What the component is and why it matters
- A prompt: **press Enter** to run, or type **`s`** to skip

### Non-interactive (skip all prompts)

```bash
sudo ./ubuntu2604_privacy.sh --yes
```

Useful for automated deployments or post-install scripts.

---

## Requirements

- Ubuntu 26.04 LTS (Resolute Raccoon)
- Root / sudo access
- Bash 5+

> The script is designed specifically for 26.04. Some steps (especially Ubuntu Insights) may not apply to earlier releases.

---

## After running

A **reboot** is recommended once the script finishes to ensure all disabled services are fully unloaded and all settings take effect.

---

## Optional: Full Snap removal

Step 8 disables Snap's metrics but intentionally does **not** remove Snapd, because doing so would break any apps you installed from the Snap Store. If you want to go further, the script prints the exact commands to remove Snap entirely after it finishes.

---

## What this script does NOT do

This script focuses on Ubuntu's built-in telemetry. It does not:

- Configure a firewall (consider `ufw`)
- Harden SSH
- Enable full-disk encryption
- Replace your browser or DNS resolver

For a more complete privacy setup, consider pairing this script with tools like [ufw](https://wiki.ubuntu.com/UncomplicatedFirewall), [Pi-hole](https://pi-hole.net/), or [Mullvad VPN](https://mullvad.net/).

---

## Compatibility

| Ubuntu Version | Status |
|----------------|--------|
| 26.04 LTS (Resolute Raccoon) | ✅ Tested target |
| 24.04 LTS (Noble Numbat) | ⚠️ Partial — Ubuntu Insights steps will be skipped gracefully |
| 22.04 LTS (Jammy) | ⚠️ Partial — same as above |

---

## Contributing

Pull requests are welcome. If a new telemetry component appears in a future Ubuntu release, open an issue or submit a PR adding a new step.

---

## License

[MIT](LICENSE)

---

## Disclaimer

This script modifies system packages and services. While all changes are reversible (packages can be reinstalled, gsettings keys reset), use it at your own risk. Always read through the script before running it on a production machine.
