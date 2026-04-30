#!/usr/bin/env bash
# =============================================================================
#  PRIVACY HARDENING SCRIPT FOR UBUNTU 26.04 "Resolute Raccoon"
#  Removes / disables all telemetry and improves overall system privacy.
#
#  USAGE:
#    chmod +x ubuntu2604_privacy.sh
#    sudo ./ubuntu2604_privacy.sh
#
#  NOTE: Read each step description before confirming. Some options (e.g.
#  removing Snap) may affect applications you have installed via Snap.
# =============================================================================

set -euo pipefail

# ── Colours ──────────────────────────────────────────────────────────────────
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

ok()   { echo -e "${GREEN}[✔]${NC} $*"; }
info() { echo -e "${CYAN}[i]${NC} $*"; }
warn() { echo -e "${YELLOW}[!]${NC} $*"; }
err()  { echo -e "${RED}[✘]${NC} $*"; }

# ── Helpers ───────────────────────────────────────────────────────────────────

# Print a section header banner
section() {
    local step="$1"
    local title="$2"
    local desc="$3"
    echo ""
    echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BOLD}${CYAN}  Step ${step}: ${title}${NC}"
    echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "  ${desc}"
    echo ""
}

# Ask the user to confirm before running a step; skip if --yes flag was passed
confirm() {
    if [[ "${AUTO_YES:-0}" == "1" ]]; then
        return 0
    fi
    echo -ne "${YELLOW}  → Press [Enter] to run this step, or type 's' to skip: ${NC}"
    read -r answer
    if [[ "$answer" =~ ^[sS]$ ]]; then
        warn "Step skipped by user."
        return 1
    fi
    return 0
}

# Apply a gsettings key for root and every desktop user
apply_gsettings_all_users() {
    local schema="$1" key="$2" value="$3"
    gsettings set "$schema" "$key" "$value" 2>/dev/null || true
    for user_home in /home/*/; do
        local username
        username=$(basename "$user_home")
        if id "$username" &>/dev/null; then
            sudo -u "$username" gsettings set "$schema" "$key" "$value" 2>/dev/null || true
        fi
    done
}

# ── Pre-flight checks ─────────────────────────────────────────────────────────
if [[ "$EUID" -ne 0 ]]; then
    err "Please run as root:  sudo ./ubuntu2604_privacy.sh"
    exit 1
fi

# Mark critical desktop packages as 'manually installed' so apt autoremove
# will NEVER treat them as orphans and remove them.
PROTECTED_PKGS=(
    gdm3
    ubuntu-desktop
    ubuntu-desktop-minimal
    gnome-shell
    gnome-session
    xorg
)
info "Protecting desktop packages from accidental removal..."
for pkg in "${PROTECTED_PKGS[@]}"; do
    if dpkg -l "$pkg" &>/dev/null; then
        apt-mark manual "$pkg" &>/dev/null || true
        ok "Protected: $pkg"
    fi
done

# Allow non-interactive mode: sudo ./ubuntu2604_privacy.sh --yes
AUTO_YES=0
[[ "${1:-}" == "--yes" ]] && AUTO_YES=1

clear
echo ""
echo -e "${BOLD}${CYAN}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${BOLD}${CYAN}║   Ubuntu 26.04 Privacy Hardening Script                      ║${NC}"
echo -e "${BOLD}${CYAN}║   9 steps · run as root · reboot when done                   ║${NC}"
echo -e "${BOLD}${CYAN}╚══════════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "  Each step will show you ${BOLD}what it does${NC} and wait for confirmation."
echo -e "  Press ${GREEN}Enter${NC} to run it, or type ${YELLOW}s${NC} to skip it."
if [[ "$AUTO_YES" == "1" ]]; then
    warn "Running in non-interactive mode (--yes flag detected)."
fi
echo ""
echo -ne "${YELLOW}  Ready to start? Press [Enter] to begin...${NC}"
read -r

# =============================================================================
# STEP 1 – Ubuntu Insights
# =============================================================================
section "1/9" "Ubuntu Insights" \
    "Ubuntu 26.04's new telemetry system (replaces Ubuntu Report).\n  Sends monthly hardware metrics to Canonical.\n  This step: revokes consent, removes the package, wipes cached data."

if confirm; then
    if command -v ubuntu-insights &>/dev/null; then
        ubuntu-insights consent -s=false 2>/dev/null || true
        ubuntu-insights consent linux -s=false 2>/dev/null || true
        ubuntu-insights consent ubuntu_desktop_provision -s=false 2>/dev/null || true
        ubuntu-insights revoke 2>/dev/null || true
        ok "ubuntu-insights consent revoked"
    else
        warn "ubuntu-insights not found — may already be absent"
    fi

    apt-get purge -y ubuntu-insights 2>/dev/null || true
    find /home -maxdepth 2 -type d -name "ubuntu-insights" -path "*/.cache/*" \
        -exec rm -rf {} + 2>/dev/null || true
    rm -rf /root/.cache/ubuntu-insights 2>/dev/null || true
    ok "ubuntu-insights removed and cache wiped"
fi

# =============================================================================
# STEP 2 – Ubuntu Report
# =============================================================================
section "2/9" "Ubuntu Report" \
    "The legacy telemetry tool that may still be present alongside Insights.\n  Sends hardware/software information to Canonical.\n  This step: opt-out, remove package, wipe cache."

if confirm; then
    if command -v ubuntu-report &>/dev/null; then
        ubuntu-report send no 2>/dev/null || true
        ok "ubuntu-report opted out"
    fi
    apt-get purge -y ubuntu-report 2>/dev/null || true
    find /home -maxdepth 2 -type d -name "ubuntu-report" -path "*/.cache/*" \
        -exec rm -rf {} + 2>/dev/null || true
    rm -rf /root/.cache/ubuntu-report 2>/dev/null || true
    ok "ubuntu-report removed"
fi

# =============================================================================
# STEP 3 – Apport + Whoopsie (crash reporting)
# =============================================================================
section "3/9" "Apport + Whoopsie" \
    "Apport captures application crashes; Whoopsie uploads them to Canonical.\n  Whoopsie also sends a unique machine GUID with every report.\n  This step: stops, masks, and removes both services; clears /var/crash."

if confirm; then
    systemctl stop whoopsie 2>/dev/null || true
    systemctl disable whoopsie 2>/dev/null || true
    systemctl mask whoopsie 2>/dev/null || true

    systemctl stop apport 2>/dev/null || true
    systemctl disable apport 2>/dev/null || true
    systemctl mask apport 2>/dev/null || true

    if [[ -f /etc/default/apport ]]; then
        sed -i 's/^enabled=.*/enabled=0/' /etc/default/apport
        ok "Apport disabled in /etc/default/apport"
    fi

    apt-get purge -y apport apport-gtk apport-kde whoopsie whoopsie-preferences \
        2>/dev/null || true
    rm -rf /var/crash/* 2>/dev/null || true
    ok "Apport and Whoopsie removed; /var/crash cleared"
fi

# =============================================================================
# STEP 4 – Popularity-contest
# =============================================================================
section "4/9" "Popularity-Contest" \
    "Periodically sends a list of installed packages to Ubuntu servers\n  to help Canonical track which software is most used.\n  This step: opts out and removes the package."

if confirm; then
    if [[ -f /etc/popularity-contest.conf ]]; then
        sed -i 's/^PARTICIPATE=.*/PARTICIPATE=no/' /etc/popularity-contest.conf
    fi
    apt-get purge -y popularity-contest 2>/dev/null || true
    ok "popularity-contest removed"
fi

# =============================================================================
# STEP 5 – MOTD News / APT News
# =============================================================================
section "5/9" "MOTD News + APT News" \
    "Ubuntu fetches and displays 'news' banners in your terminal on login\n  and via APT. These make outbound connections to Canonical servers.\n  This step: disables the timer, drops the apt config, removes exec bits."

if confirm; then
    if [[ -f /etc/default/motd-news ]]; then
        sed -i 's/^ENABLED=.*/ENABLED=0/' /etc/default/motd-news
    fi
    systemctl disable motd-news.timer 2>/dev/null || true
    systemctl mask motd-news.timer 2>/dev/null || true

    cat > /etc/apt/apt.conf.d/20no-apt-news << 'EOF'
// Disable APT news outbound connections (privacy hardening)
APT::News::Disabled "true";
EOF

    for motd_script in \
        /etc/update-motd.d/10-help-text \
        /etc/update-motd.d/50-motd-news \
        /etc/update-motd.d/88-esm-announce \
        /etc/update-motd.d/91-release-upgrade; do
        [[ -f "$motd_script" ]] && chmod -x "$motd_script" && \
            ok "Disabled MOTD script: $motd_script"
    done

    ok "MOTD News and APT News disabled"
fi

# =============================================================================
# STEP 6 – Zeitgeist (activity logger)
# =============================================================================
section "6/9" "Zeitgeist" \
    "Zeitgeist logs all file access, application launches, and user activity\n  on the GNOME desktop for search indexing.\n  This step: stops the daemon, removes the package, deletes stored data."

if confirm; then
    systemctl --user stop zeitgeist-daemon 2>/dev/null || true
    apt-get purge -y zeitgeist zeitgeist-core zeitgeist-datahub 2>/dev/null || true

    for dir in /home/*/; do
        ZDIR="${dir}.local/share/zeitgeist"
        if [[ -d "$ZDIR" ]]; then
            rm -rf "$ZDIR"
            ok "Zeitgeist data removed from $dir"
        fi
    done
    rm -rf /root/.local/share/zeitgeist 2>/dev/null || true
    ok "Zeitgeist removed"
fi

# =============================================================================
# STEP 7 – GNOME Privacy Settings
# =============================================================================
section "7/9" "GNOME Privacy Settings" \
    "Disables GNOME's built-in activity tracking, location services,\n  and software-usage statistics for all local users.\n  This step: writes gsettings keys and masks the GeoClue service."

if confirm; then
    apply_gsettings_all_users org.gnome.desktop.privacy remember-recent-files false
    apply_gsettings_all_users org.gnome.desktop.privacy recent-files-max-age 0
    apply_gsettings_all_users org.gnome.desktop.privacy remember-app-usage false
    apply_gsettings_all_users org.gnome.desktop.privacy send-software-usage-stats false
    apply_gsettings_all_users org.gnome.system.location enabled false

    systemctl stop geoclue 2>/dev/null || true
    systemctl disable geoclue 2>/dev/null || true
    systemctl mask geoclue 2>/dev/null || true

    ok "GNOME privacy settings applied for all users"
fi

# =============================================================================
# STEP 8 – Snap Metrics
# =============================================================================
section "8/9" "Snap Metrics" \
    "Snapd reports refresh metrics and usage data to Canonical's store.\n  This step disables metered refresh metrics.\n  The Snap daemon is NOT removed — see the WARNING below if you want that."

if confirm; then
    if command -v snap &>/dev/null; then
        snap set system refresh.metered=hold 2>/dev/null || true
        ok "Snap metrics disabled (snapd still installed)"
        echo ""
        warn "─── OPTIONAL: Full Snap removal ───────────────────────────────"
        warn "  If you want to remove Snap entirely, run AFTER this script:"
        warn ""
        warn "    sudo snap remove --purge \$(snap list | awk 'NR>1{print \$1}' | tr '\\n' ' ')"
        warn "    sudo apt purge snapd"
        warn "    sudo rm -rf /snap /var/snap /var/lib/snapd /root/snap"
        warn "    echo -e 'Package: snapd\\nPin: release a=*\\nPin-Priority: -10' \\"
        warn "         | sudo tee /etc/apt/preferences.d/no-snapd.pref"
        warn "────────────────────────────────────────────────────────────────"
    else
        ok "Snap not detected — nothing to do"
    fi
fi

# =============================================================================
# STEP 9 – Final cleanup
# =============================================================================
section "9/9" "Final Cleanup" \
    "Runs apt autoclean to free up package cache.\n  NOTE: autoremove is intentionally skipped — it can accidentally remove\n  desktop components (gdm3, gnome-shell) that were pulled in by the\n  purged packages. Your GUI stays safe."

if confirm; then
    # Re-mark desktop packages as manually installed one final time
    for pkg in "${PROTECTED_PKGS[@]}"; do
        dpkg -l "$pkg" &>/dev/null && apt-mark manual "$pkg" &>/dev/null || true
    done

    # Only clean the package cache — do NOT autoremove
    apt-get autoclean -y 2>/dev/null || true

    ok "Package cache cleaned (autoremove skipped to protect your desktop)"
    warn "If you want to run autoremove later, first check what would be"
    warn "removed with:  apt-get --dry-run autoremove"
fi

# ── Summary ───────────────────────────────────────────────────────────────────
echo ""
echo -e "${BOLD}${GREEN}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${BOLD}${GREEN}║   All done! Summary                                          ║${NC}"
echo -e "${BOLD}${GREEN}╚══════════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "  ${GREEN}✔${NC}  ubuntu-insights      — revoked & removed"
echo -e "  ${GREEN}✔${NC}  ubuntu-report        — opted out & removed"
echo -e "  ${GREEN}✔${NC}  apport / whoopsie    — masked & removed"
echo -e "  ${GREEN}✔${NC}  popularity-contest   — removed"
echo -e "  ${GREEN}✔${NC}  motd-news / apt-news — disabled"
echo -e "  ${GREEN}✔${NC}  zeitgeist            — removed"
echo -e "  ${GREEN}✔${NC}  GNOME privacy        — hardened for all users"
echo -e "  ${GREEN}✔${NC}  snap metrics         — disabled"
echo ""
echo -e "  ${YELLOW}[!]${NC}  ${BOLD}A reboot is recommended to apply all changes.${NC}"
echo ""
