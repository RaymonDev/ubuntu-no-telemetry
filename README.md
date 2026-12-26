<div align="center">

# 🔒 ubuntu-no-telemetry

**Turn off telemetry and data collection on Ubuntu 26.04 LTS: one step at a time, fully reversible, without touching your desktop.**

[![Ubuntu 26.04 LTS](https://img.shields.io/badge/Ubuntu-26.04_LTS-E95420?logo=ubuntu&logoColor=white)](https://releases.ubuntu.com/26.04/)
[![CI](https://github.com/RaymonDev/ubuntu-no-telemetry/actions/workflows/ci.yml/badge.svg)](https://github.com/RaymonDev/ubuntu-no-telemetry/actions/workflows/ci.yml)
[![Shell: bash](https://img.shields.io/badge/shell-bash-89e051?logo=gnubash&logoColor=white)](ubuntu-no-telemetry.sh)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[Quick start](#-quick-start) · [What it turns off](#-what-it-turns-off) · [Your desktop is safe](#%EF%B8%8F-your-desktop-is-safe) · [Options](#%EF%B8%8F-options) · [Undo](#%EF%B8%8F-undo-everything) · [FAQ](#-faq)

</div>

---

- **Audit first.** `--check` shows what on your machine is still sending data, and changes nothing.
- **You stay in control.** Every step explains what it does and waits for you (Enter = run, `s` = skip, `q` = stop).
- **Nothing is permanent.** Every change is recorded, and `--restore` puts it all back.
- **Your desktop is never removed.** The script refuses any change that would take GNOME, GDM or another desktop component with it. [Details below](#%EF%B8%8F-your-desktop-is-safe).

> [!NOTE]
> **Looking for `ubuntu2604_privacy.sh`?** This is the same project. The repository used to be called `ubuntu2604-privacy`, and the script is now `ubuntu-no-telemetry.sh`. Download it below.

---

## 🚀 Quick start

**1. Download** (pick one)

```bash
# With git
git clone https://github.com/RaymonDev/ubuntu-no-telemetry.git
cd ubuntu-no-telemetry

# Or just the script
wget https://raw.githubusercontent.com/RaymonDev/ubuntu-no-telemetry/main/ubuntu-no-telemetry.sh
```

Or [download the ZIP](https://github.com/RaymonDev/ubuntu-no-telemetry/archive/refs/heads/main.zip) and extract it. Whichever you chose, make the script executable:

```bash
chmod +x ubuntu-no-telemetry.sh
```

**2. See what is collecting data** (read-only)

```bash
sudo ./ubuntu-no-telemetry.sh --check
```

**3. Turn it off**

```bash
sudo ./ubuntu-no-telemetry.sh
```

**4. Reboot**, then run `--check` again to confirm.

> [!TIP]
> The script runs as root, so read it before you run it, and only download it from this repository.
> To preview every command without changing anything, add `--dry-run`.

---

## 🧭 What it turns off

| # | Step (`--only` ID) | What it collects / sends | What the script does |
|---|---|---|---|
| 1 | **Ubuntu Insights** (`insights`) | Hardware and system details, uploaded to Canonical | Revokes consent for every user, masks its timers, removes it, deletes stored reports |
| 2 | **Ubuntu Report** (`report`) | Older hardware/software report sent to Canonical | Opts every user out, removes it, deletes its cache |
| 3 | **Apport, Whoopsie, Kerneloops** (`crash`) | Crash reports and a machine identifier, sent to errors.ubuntu.com | Masks the services, removes the packages, deletes `/var/crash` |
| 4 | **Popularity Contest** (`popcon`) | The list of installed packages | Opts out and removes it |
| 5 | **MOTD news, APT news, Ubuntu Pro ads** (`motd`) | Periodic downloads of "news" and adverts from Canonical | Turns off `motd-news` and Pro's `apt_news`, masks `apt-news`/`esm-cache`, disables the banner scripts |
| 6 | **Connectivity check** (`connectivity`) | Contacts `connectivity-check.ubuntu.com` every 5 minutes | Disables NetworkManager's check |
| 7 | **Zeitgeist** (`zeitgeist`) | A log of the files you open and the apps you start | Stops it, removes it, deletes its database |
| 8 | **GNOME privacy & location** (`gnome`) | Recent files, app usage, problem reports, location via GeoClue | Turns them off for every user (and for new ones), masks GeoClue |
| 9 | **Firefox telemetry** (`firefox`) | Telemetry, remote "studies", sponsored shortcuts | Writes a system-wide Firefox policy (your existing policies are kept) |
| 10 | **Snap** (`snap`) | Installed snaps and a device serial, sent to the Snap Store | Nothing by default; `--remove-snap` removes it completely |
| 11 | **Block reinstallation** (`pin`) | — | APT pin so that release upgrades can't bring removed telemetry back |
| 12 | **Cleanup** (`cleanup`) | — | `apt-get autoclean`, protects desktop packages from `autoremove` |

Every step checks what is actually installed and skips what is missing, so running the script twice is harmless.

---

## 🛡️ Your desktop is safe

Older versions of this script ran `apt autoremove` after removing telemetry packages, and on some systems that also removed `gdm3` and `gnome-shell`, leaving only a text console. **Version 2 was rebuilt so this cannot happen:**

1. **`apt autoremove` is never run.**
2. **Every removal is simulated first.** If apt would remove anything other than the telemetry package itself, the script stops and tells you. With `--yes` it never agrees to that; it keeps the package and only turns off its services.
3. **Desktop components are untouchable.** If a removal would take GDM, GNOME Shell, the Ubuntu session, any `*-desktop*` package, NetworkManager, systemd, sudo or apt with it, the script refuses, whatever you answer. Kubuntu, Lubuntu and Budgie depend on `whoopsie`, for example: there it is disabled, not removed.
4. **Nothing gets orphaned.** Core desktop packages are marked "manually installed". If you agree to remove a metapackage (for example `ubuntu-server-minimal`, which depends on `apport`), everything it installed is marked too, so a later `apt autoremove` can't take it away.
5. **Restoring never removes anything either.** `--restore` reinstalls with `apt-get --no-remove` and skips any package whose reinstallation would remove something else.

Every rule above is covered by the [integration test](tests/container-test.sh), which runs on each push.

---

## ⚙️ Options

```text
sudo ./ubuntu-no-telemetry.sh [mode] [options]
```

| Mode | |
|---|---|
| *(none)* | Apply the steps one by one, asking before each |
| `-c`, `--check` | Audit only. Changes nothing, works without root, exits `2` if something is still collecting data |
| `-r`, `--restore` | Undo everything previous runs changed |
| `-l`, `--list` | List the steps and their IDs |

| Option | |
|---|---|
| `-y`, `--yes` | Don't ask; run every selected step (for scripts and fresh installs) |
| `-n`, `--dry-run` | Print what would be done; change nothing |
| `--only IDS` | Run only these steps, e.g. `--only crash,gnome` |
| `--skip IDS` | Skip these steps, e.g. `--skip firefox,connectivity` |
| `--remove-snap` | Also remove snapd and every snap ([read this first](#-snap)) |
| `--force` | Run on a system that isn't Ubuntu |
| `--no-color` | Plain output |
| `-h`, `--help` / `-V`, `--version` | Help / version |

**Examples**

```bash
sudo ./ubuntu-no-telemetry.sh --check                 # what is still sending data?
sudo ./ubuntu-no-telemetry.sh --dry-run --yes         # preview everything
sudo ./ubuntu-no-telemetry.sh --yes --skip connectivity
sudo ./ubuntu-no-telemetry.sh --only gnome,firefox
```

---

## ↩️ Undo everything

```bash
sudo ./ubuntu-no-telemetry.sh --restore
```

Each run records its changes in `/var/lib/ubuntu-no-telemetry/` and backs up every file before editing it. Restore then:

- reinstalls the packages that were removed,
- unmasks the services, removes the APT pin and the NetworkManager, dconf and Firefox files (restoring your originals where they existed),
- puts each user's GNOME settings back to exactly what they were,
- turns APT news and the MOTD scripts back on.

Snaps removed with `--remove-snap` are not reinstalled automatically, but snapd is; reinstall your apps with `sudo snap install firefox snap-store firmware-updater`.

A log of every run is kept in `/var/log/ubuntu-no-telemetry.log`.

---

## ⚠️ Side effects

| Change | What you'll notice | Avoid it with |
|---|---|---|
| Connectivity check off | Hotel/airport Wi-Fi login pages don't open by themselves. Open any `http://` site to reach them. | `--skip connectivity` |
| GeoClue masked | Automatic time zone and location in apps like Weather stop working. Set them by hand. | `--skip gnome` |
| Crash reporting removed | No crash pop-ups, and no crash files for bug reports. | `--skip crash` |
| Firefox policy | Firefox shows *"Your browser is being managed by your organization"* (that's the policy file). | `--skip firefox` |

---

## 📦 Snap

snapd has no telemetry switch: when it refreshes snaps, it tells the Snap Store which snaps you have, along with a device serial. By default the script leaves Snap alone.

`--remove-snap` removes **every** snap (including Firefox, App Center and Firmware Updater), purges snapd and blocks it from coming back. Your data in `~/snap` is kept. It refuses to run if:

- a kernel/gadget snap is installed (machines with TPM-backed disk encryption need snapd), or
- removing snapd would take a desktop package with it.

Afterwards, install Firefox from [Mozilla's APT repository](https://support.mozilla.org/kb/install-firefox-linux).

```bash
sudo ./ubuntu-no-telemetry.sh --only snap --remove-snap
```

---

## 🖥️ Compatibility

| System | Status |
|---|---|
| Ubuntu 26.04 LTS (Resolute Raccoon) | ✅ Target; tested in CI |
| Ubuntu 24.04 LTS (Noble Numbat) | ✅ Tested (Ubuntu Insights doesn't exist there and is skipped) |
| Ubuntu 25.04 / 25.10 | 🟡 Should work: every step detects what is installed |
| Kubuntu, Xubuntu, Lubuntu, Budgie... | 🟡 Should work; GNOME settings only apply where GNOME is installed |
| Linux Mint, Pop!_OS, Zorin (Ubuntu-based) | ⚠️ Asks before running; most steps apply |
| Debian and others | ❌ Refused unless you pass `--force` |

Requirements: root (sudo) and bash. Python 3 is used for the Firefox policy (installed by default on Ubuntu).

---

## ❓ FAQ

<details>
<summary><b>Will this break updates?</b></summary>

No. Security and regular updates are untouched. The APT pin only blocks the specific telemetry packages that were removed, and the Ubuntu Pro client stays installed (`ubuntu-minimal` depends on it).
</details>

<details>
<summary><b>Will telemetry come back after a release upgrade?</b></summary>

The desktop metapackages "recommend" the telemetry packages, so a release upgrade can try to reinstall them. Step 11 adds an APT pin that prevents this. GNOME settings, masked services and config files persist across upgrades. Run `--check` after upgrading to be sure.
</details>

<details>
<summary><b>Can I run it on a fresh install, unattended?</b></summary>

Yes: `sudo ./ubuntu-no-telemetry.sh --yes`. In `--yes` mode the script never agrees to remove anything beyond the telemetry packages themselves.
</details>

<details>
<summary><b>I ran the old version (<code>ubuntu2604_privacy.sh</code>). Should I run this one?</b></summary>

Yes. Several steps of the old version didn't actually work: the crash-reporting removal, cache cleanup, GNOME settings for other users and the APT news setting. Version 2 also adds new steps. It removes the useless `/etc/apt/apt.conf.d/20no-apt-news` file the old version created. See the [changelog](CHANGELOG.md).
</details>

<details>
<summary><b>Where does it store things?</b></summary>

| Path | Purpose |
|---|---|
| `/var/lib/ubuntu-no-telemetry/` | Record of changes and file backups (used by `--restore`) |
| `/var/log/ubuntu-no-telemetry.log` | Log of every run |
| `/etc/apt/preferences.d/ubuntu-no-telemetry.pref` | APT pin |
| `/etc/NetworkManager/conf.d/99-ubuntu-no-telemetry.conf` | Connectivity check off |
| `/etc/dconf/db/local.d/00-ubuntu-no-telemetry` | GNOME defaults for new users |
| `/etc/firefox/policies/policies.json` | Firefox policy |
</details>

<details>
<summary><b>What doesn't it do?</b></summary>

It only stops data collection. It doesn't configure a firewall, harden SSH, set up disk encryption, or change your DNS or browser. For a broader setup, see [Privacy Guides](https://www.privacyguides.org/).
</details>

---

## 🧪 How it's tested

[`tests/container-test.sh`](tests/container-test.sh) installs the real telemetry packages in a throwaway Ubuntu 26.04 container and runs the script against them. It covers `--check`, `--dry-run`, the interactive prompts, a full run, a second run, new users, `--restore`, and every rule in [Your desktop is safe](#%EF%B8%8F-your-desktop-is-safe). CI runs it, together with ShellCheck, on every push.

```bash
docker run --rm -v "$PWD":/src:ro ubuntu:26.04 bash /src/tests/container-test.sh
```

> [!CAUTION]
> The test really removes packages. Only run it in a container.

---

## 🤝 Contributing

Found a telemetry component that isn't covered, or something that doesn't work on your release? [Open an issue](https://github.com/RaymonDev/ubuntu-no-telemetry/issues) or send a pull request. New steps should detect what's installed, record their changes for `--restore`, and come with a test.

## 📄 License

[MIT](LICENSE) © 2026 Raymon

## ⚖️ Disclaimer

This script changes system packages and services. Every change can be undone with `--restore`, and the safeguards above protect your desktop, but use it at your own risk and read it before running it on an important machine.
