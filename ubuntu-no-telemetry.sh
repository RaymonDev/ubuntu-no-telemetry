#!/usr/bin/env bash
# =============================================================================
#  ubuntu-no-telemetry
#  Turn off telemetry and data collection on Ubuntu 26.04 LTS "Resolute Raccoon"
#
#  https://github.com/RaymonDev/ubuntu-no-telemetry   ·   MIT License
#  (formerly distributed as "ubuntu2604_privacy.sh")
#
#  Quick start:
#    sudo ./ubuntu-no-telemetry.sh --check     # audit only, changes nothing
#    sudo ./ubuntu-no-telemetry.sh             # interactive, step by step
#    sudo ./ubuntu-no-telemetry.sh --restore   # undo a previous run
#    ./ubuntu-no-telemetry.sh --help           # every option
# =============================================================================
# Steps are called indirectly ("step_$id"), which shellcheck cannot follow:
# shellcheck disable=SC2329

set -Eeuo pipefail
shopt -s nullglob

VERSION="2.0.0"
REPO_URL="https://github.com/RaymonDev/ubuntu-no-telemetry"
TARGET_VERSION="26.04"

# ── Files this script manages ────────────────────────────────────────────────
STATE_DIR="/var/lib/ubuntu-no-telemetry"
STATE_FILE="$STATE_DIR/state"
BACKUP_DIR="$STATE_DIR/backup"
LOG_FILE="/var/log/ubuntu-no-telemetry.log"
LOCK_FILE="/run/ubuntu-no-telemetry.lock"

PIN_FILE="/etc/apt/preferences.d/ubuntu-no-telemetry.pref"
SNAPD_PIN_FILE="/etc/apt/preferences.d/ubuntu-no-telemetry-snapd.pref"
NM_CONF="/etc/NetworkManager/conf.d/99-ubuntu-no-telemetry.conf"
DCONF_PROFILE="/etc/dconf/profile/user"
DCONF_KEYFILE="/etc/dconf/db/local.d/00-ubuntu-no-telemetry"
FIREFOX_POLICIES="/etc/firefox/policies/policies.json"
LEGACY_APT_NEWS_CONF="/etc/apt/apt.conf.d/20no-apt-news"   # written by v1; had no effect

# ── What gets removed / disabled ─────────────────────────────────────────────
INSIGHTS_PKGS=(ubuntu-insights)
REPORT_PKGS=(ubuntu-report)
CRASH_PKGS=(apport apport-gtk apport-kde apport-noui apport-core-dump-handler
            whoopsie whoopsie-preferences kerneloops)
POPCON_PKGS=(popularity-contest)
ZEITGEIST_PKGS=(zeitgeist zeitgeist-core zeitgeist-datahub)
TELEMETRY_PKGS=("${INSIGHTS_PKGS[@]}" "${REPORT_PKGS[@]}" "${CRASH_PKGS[@]}"
                "${POPCON_PKGS[@]}" "${ZEITGEIST_PKGS[@]}")

INSIGHTS_USER_UNITS=(ubuntu-insights-collect.timer ubuntu-insights-upload.timer
                     ubuntu-insights-collect.service ubuntu-insights-upload.service)
CRASH_UNITS=(whoopsie.service whoopsie.path apport.service apport-autoreport.path
             apport-autoreport.timer apport-autoreport.service apport-forward.socket
             kerneloops.service)
MOTD_UNITS=(motd-news.timer motd-news.service)
PRO_NEWS_UNITS=(apt-news.service esm-cache.service)
MOTD_SCRIPTS=(/etc/update-motd.d/50-motd-news
              /etc/update-motd.d/88-esm-announce
              /etc/update-motd.d/91-contract-ua-esm-status
              /etc/update-motd.d/91-release-upgrade)

# Marked as "manually installed" so that a later `apt autoremove` can never
# take the desktop away.
PROTECTED_PKGS=(ubuntu-desktop ubuntu-desktop-minimal gdm3 gnome-shell
                gnome-session ubuntu-session xorg)

# Never removed, whatever the user answers: if removing a telemetry package
# would take one of these (or any "*-desktop*" package) with it, the telemetry
# package is kept and only its services/settings are turned off.
CRITICAL_PKGS=("${PROTECTED_PKGS[@]}" gnome-session-bin gnome-settings-daemon
               gnome-control-center ubuntu-settings mutter nautilus xwayland
               xserver-xorg-core sddm lightdm plasma-workspace plasma-desktop
               kwin-wayland kwin-x11 xfce4-session xfwm4 lxqt-session cinnamon
               cinnamon-session budgie-desktop mate-session-manager
               network-manager systemd sudo sudo-rs apt dpkg)

# schema  key  private-value
GNOME_SETTINGS=(
    "org.gnome.desktop.privacy remember-recent-files false"
    "org.gnome.desktop.privacy recent-files-max-age 0"
    "org.gnome.desktop.privacy remember-app-usage false"
    "org.gnome.desktop.privacy send-software-usage-stats false"
    "org.gnome.desktop.privacy report-technical-problems false"
    "org.gnome.system.location enabled false"
    "org.gnome.desktop.datetime automatic-timezone false"
)

# ── Steps ────────────────────────────────────────────────────────────────────
STEP_IDS=(insights report crash popcon motd connectivity zeitgeist gnome firefox snap pin cleanup)
declare -A STEP_TITLE=(
    [insights]="Ubuntu Insights"
    [report]="Ubuntu Report"
    [crash]="Crash reporting (Apport, Whoopsie, Kerneloops)"
    [popcon]="Popularity Contest"
    [motd]="MOTD news, APT news & Ubuntu Pro ads"
    [connectivity]="NetworkManager connectivity check"
    [zeitgeist]="Zeitgeist activity log"
    [gnome]="GNOME privacy settings & location"
    [firefox]="Firefox telemetry"
    [snap]="Snap"
    [pin]="Block reinstallation"
    [cleanup]="Final cleanup"
)
declare -A STEP_RESULT=()
declare -A STEP_DETAIL=()
STEPS_TODO=()

# ── Runtime settings ─────────────────────────────────────────────────────────
MODE="apply"            # apply | check | restore | list | help | version
AUTO_YES=0
DRY_RUN=0
REMOVE_SNAP=0
FORCE=0
USE_COLOR=1
ONLY_STEPS=""
SKIP_STEPS=""
LOG_TARGET="/dev/null"
STEP_NOTE=""
STEP_ANSWER=""
DESKTOP_PROTECTED=0
PREAPPROVED_EXTRAS=()
CHECK_OK=0
CHECK_BAD=0
FAILED_STEPS=0
OS_ID="" OS_VERSION="" OS_PRETTY="unknown system" OS_LIKE=""
GREEN="" YELLOW="" RED="" CYAN="" BOLD="" DIM="" NC=""
RULE="━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
APT_OPTS=(-y -o DPkg::Lock::Timeout=300
          -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

SELF="./ubuntu-no-telemetry.sh"
[[ ${0##*/} == *.sh ]] && SELF="./${0##*/}"

# =============================================================================
#  Output helpers
# =============================================================================

setup_colors() {
    if (( USE_COLOR )) && [[ -t 1 && -z ${NO_COLOR:-} && ${TERM:-dumb} != dumb ]]; then
        GREEN=$'\033[0;32m' YELLOW=$'\033[1;33m' RED=$'\033[0;31m'
        CYAN=$'\033[0;36m'  BOLD=$'\033[1m'      DIM=$'\033[2m'  NC=$'\033[0m'
    fi
}

ok()   { printf '  %s[✔]%s %s\n' "$GREEN"  "$NC" "$*"; }
info() { printf '  %s[i]%s %s\n' "$CYAN"   "$NC" "$*"; }
warn() { printf '  %s[!]%s %s\n' "$YELLOW" "$NC" "$*"; }
err()  { printf '  %s[✘]%s %s\n' "$RED"    "$NC" "$*" >&2; }
die()  { err "$*"; exit 1; }

heading() {
    printf '\n%s%s%s%s\n' "$BOLD" "$CYAN" "$RULE" "$NC"
    printf '%s%s  %s%s\n' "$BOLD" "$CYAN" "$1" "$NC"
    printf '%s%s%s\n\n' "$CYAN" "$RULE" "$NC"
}

banner() {
    printf '\n%s%s' "$BOLD" "$CYAN"
    printf '  ╔════════════════════════════════════════════════════════════╗\n'
    printf '  ║  %-58s║\n' "ubuntu-no-telemetry $VERSION"
    printf '  ║  %-58s║\n' "Turn off telemetry and data collection on Ubuntu"
    printf '  ╚════════════════════════════════════════════════════════════╝\n'
    printf '%s\n' "$NC"
}

quote_cmd() {
    local out="" arg safe='^[][A-Za-z0-9_./:=@%+,-]+$'
    for arg in "$@"; do
        if [[ $arg =~ $safe ]]; then out+="$arg "; else out+="$(printf '%q' "$arg") "; fi
    done
    printf '%s' "${out% }"
}

say_would() { printf '      %s↳ would run:%s %s\n' "$DIM" "$NC" "$(quote_cmd "$@")"; }

on_error() {
    err "Unexpected error on line $1 (command: $2)."
    err "Please report it at $REPO_URL/issues"
}

# =============================================================================
#  Running commands (dry-run aware)
# =============================================================================

# run CMD...   – execute (or only print in --dry-run); output is shown
run() {
    if (( DRY_RUN )); then say_would "$@"; return 0; fi
    "$@"
}

# runq CMD...  – like run, but output goes to the log; returns the exit status
runq() {
    if (( DRY_RUN )); then say_would "$@"; return 0; fi
    "$@" >>"$LOG_TARGET" 2>&1
}

in_list() {
    local needle=$1 item; shift
    for item in "$@"; do [[ $item == "$needle" ]] && return 0; done
    return 1
}

prompt_yes_no() {   # interactive question, default No. Always "No" with --yes.
    (( AUTO_YES )) && return 1
    local reply
    printf '  %s→ %s [y/N]:%s ' "$YELLOW" "$1" "$NC"
    read -r reply || return 1
    [[ $reply =~ ^[yY] ]]
}

# =============================================================================
#  State: what we changed, so --restore can undo it
#  One change per line: TYPE<TAB>VALUE[<TAB>VALUE...]
# =============================================================================

state_add() {
    (( DRY_RUN )) && return 0
    [[ $EUID -eq 0 ]] || return 0
    if [[ ! -d $STATE_DIR ]]; then
        mkdir -p "$STATE_DIR"
        chmod 755 "$STATE_DIR"
    fi
    if [[ ! -f $STATE_FILE ]] || ! grep -qxF -- "$1" "$STATE_FILE"; then
        printf '%s\n' "$1" >>"$STATE_FILE"
        chmod 600 "$STATE_FILE"
    fi
}

state_has() { [[ -f $STATE_FILE ]] && grep -qxF -- "$1" "$STATE_FILE"; }

state_has_prefix() {
    local line
    [[ -f $STATE_FILE ]] || return 1
    while IFS= read -r line; do
        [[ $line == "$1"* ]] && return 0
    done <"$STATE_FILE"
    return 1
}

# Before changing a file: back it up once, or note that we are creating it.
remember_original() {
    local path=$1
    (( DRY_RUN )) && return 0
    state_has "created"$'\t'"$path" && return 0
    state_has "backup"$'\t'"$path" && return 0
    if [[ -e $path ]]; then
        mkdir -p "$BACKUP_DIR$(dirname -- "$path")"
        chmod 700 "$BACKUP_DIR"
        cp -a -- "$path" "$BACKUP_DIR$path"
        state_add "backup"$'\t'"$path"
    else
        state_add "created"$'\t'"$path"
    fi
}

# write_file PATH MODE  < content
write_file() {
    local path=$1 mode=$2 content
    content=$(cat)
    if (( DRY_RUN )); then
        printf '      %s↳ would write %s:%s\n' "$DIM" "$path" "$NC"
        while IFS= read -r line; do printf '        %s│%s %s\n' "$DIM" "$NC" "$line"; done <<<"$content"
        return 0
    fi
    remember_original "$path"
    mkdir -p -- "$(dirname -- "$path")"
    printf '%s\n' "$content" >"$path"
    chmod "$mode" "$path"
}

# set_conf_value FILE KEY VALUE  – for simple KEY=VALUE files
set_conf_value() {
    local file=$1 key=$2 value=$3
    [[ -f $file ]] || return 0
    if grep -qx -- "${key}=${value}" "$file"; then
        ok "$file already has ${key}=${value}"
        return 0
    fi
    remember_original "$file"
    if grep -q -- "^${key}=" "$file"; then
        run sed -i "s|^${key}=.*|${key}=${value}|" "$file"
    else
        run sed -i "\$a ${key}=${value}" "$file"
    fi
    ok "Set ${key}=${value} in $file"
}

# =============================================================================
#  Packages
# =============================================================================

is_installed() {
    local status
    status=$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) || return 1
    [[ $status == installed* ]]
}

apt_run() {
    if (( DRY_RUN )); then say_would apt-get "$@"; return 0; fi
    DEBIAN_FRONTEND=noninteractive apt-get "${APT_OPTS[@]}" "$@" 2>&1 \
        | tee -a "$LOG_TARGET" \
        | awk -v dim="$DIM" -v nc="$NC" \
            '/^(Removing|Purging|Waiting for|E:|W:)/ { print "      " dim $0 nc; fflush() }'
}

protect_desktop() {
    (( DESKTOP_PROTECTED )) && return 0
    DESKTOP_PROTECTED=1
    local pkg
    for pkg in "${PROTECTED_PKGS[@]}"; do
        is_installed "$pkg" || continue
        if [[ $(apt-mark showauto "$pkg" 2>/dev/null) == "$pkg" ]]; then
            if runq apt-mark manual "$pkg"; then
                state_add "manual"$'\t'"$pkg"
                ok "Protected $pkg from autoremove"
            fi
        fi
    done
}

# Marks everything the given packages pulled in as manually installed, so that
# removing them (e.g. a metapackage such as ubuntu-server, which depends on
# apport) never lets a later `apt autoremove` take the rest with it.
protect_dependencies() {
    local -a deps=() to_mark=()
    local -A auto=()
    local dep
    mapfile -t deps < <(apt-cache depends --installed --no-suggests --no-conflicts \
            --no-breaks --no-replaces --no-enhances "$@" 2>/dev/null \
        | awk '$1 ~ /^\|?(Pre)?Depends:$|^\|?Recommends:$/ && $2 !~ /^</ {print $2}' \
        | sort -u)
    while IFS= read -r dep; do auto[$dep]=1; done < <(apt-mark showauto 2>/dev/null)
    for dep in "${deps[@]}"; do
        dep=${dep%%:*}
        in_list "$dep" "${TELEMETRY_PKGS[@]}" "$@" && continue
        if [[ -n ${auto[$dep]:-} ]]; then to_mark+=("$dep"); fi
    done
    (( ${#to_mark[@]} )) || return 0
    if runq apt-mark manual "${to_mark[@]}"; then
        for dep in "${to_mark[@]}"; do state_add "manual"$'\t'"$dep"; done
        ok "Kept the ${#to_mark[@]} package(s) they had pulled in"
    fi
}

is_critical() {
    [[ $1 == *-desktop* ]] || in_list "$1" "${CRITICAL_PKGS[@]}"
}

# Prints the packages apt would remove (one per line) for: apt-get -s ARGS...
# Returns 1 if apt cannot plan the operation at all.
apt_removals() {
    local sim line pkg
    sim=$(apt-get -s "$@" 2>&1) || { printf '%s\n' "$sim" | tail -n 5 >&2; return 1; }
    while IFS= read -r line; do
        [[ $line == "Purg "* || $line == "Remv "* ]] || continue
        pkg=${line#* }
        pkg=${pkg%% *}
        printf '%s\n' "${pkg%%:*}"
    done <<<"$sim"
}

# purge_packages PKG...  – removes the installed ones. Anything else apt would
# remove along with them needs an explicit "yes" (never given by --yes), and
# desktop/system components are never removed at all.
purge_packages() {
    local -a pkgs=() extra=() all=() critical=()
    local pkg removals
    for pkg in "$@"; do is_installed "$pkg" && pkgs+=("$pkg"); done
    if (( ${#pkgs[@]} == 0 )); then
        ok "Not installed: $*"
        return 0
    fi

    if ! removals=$(apt_removals purge "${pkgs[@]}" 2>&1); then
        err "apt cannot remove ${pkgs[*]}:"
        printf '%s\n' "$removals" | sed 's/^/      /' >&2
        return 1
    fi
    while IFS= read -r pkg; do
        [[ -n $pkg ]] || continue
        all+=("$pkg")
        in_list "$pkg" "${pkgs[@]}" && continue
        extra+=("$pkg")
        if is_critical "$pkg"; then critical+=("$pkg"); fi
    done <<<"$removals"
    (( ${#all[@]} )) || all=("${pkgs[@]}")

    if (( ${#critical[@]} )); then
        warn "Removing ${pkgs[*]} would also remove part of your desktop or system:"
        printf '        %s\n' "${critical[@]}"
        warn "This script never does that. The packages stay installed; their"
        warn "services and settings are still turned off."
        STEP_NOTE="services off, packages kept (desktop protected)"
        return 0
    fi

    local -a unapproved=()
    for pkg in "${extra[@]}"; do
        in_list "$pkg" "${PREAPPROVED_EXTRAS[@]}" || unapproved+=("$pkg")
    done
    if (( ${#unapproved[@]} )); then
        warn "Removing ${pkgs[*]} would also remove packages that depend on them:"
        printf '        %s\n' "${unapproved[@]}"
        warn "If these are metapackages (such as ubuntu-server-minimal), removing them"
        warn "is safe: everything they installed is kept."
        if ! prompt_yes_no "Remove those as well?"; then
            warn "Kept the packages installed. Their services and settings are still turned off."
            STEP_NOTE="services off, packages kept"
            return 0
        fi
    fi
    if (( ${#extra[@]} )); then protect_dependencies "${extra[@]}"; fi

    protect_desktop
    info "Removing: ${all[*]}"
    if apt_run purge "${all[@]}"; then
        for pkg in "${all[@]}"; do state_add "pkg"$'\t'"$pkg"; done
        ok "Removed: ${all[*]}"
    else
        err "apt-get could not remove ${all[*]} (details in $LOG_FILE)"
        return 1
    fi
}

# =============================================================================
#  systemd units
# =============================================================================

unit_exists() {   # unit_exists system|user UNIT
    local scope=$1 unit=$2 dir
    for dir in /usr/lib/systemd/"$scope" /lib/systemd/"$scope" /etc/systemd/"$scope"; do
        [[ -f $dir/$unit ]] && return 0
    done
    return 1
}

mask_units() {
    local unit state
    for unit in "$@"; do
        unit_exists system "$unit" || continue
        state=$(systemctl is-enabled "$unit" 2>/dev/null || true)
        if [[ $state == masked* ]]; then
            ok "$unit is already masked"
            continue
        fi
        runq systemctl stop "$unit" || true
        runq systemctl disable "$unit" || true
        if runq systemctl mask "$unit"; then
            state_add "unit"$'\t'"$unit"
            ok "Stopped and masked $unit"
        else
            warn "Could not mask $unit"
        fi
    done
}

mask_user_units() {   # masks user units for every user (systemctl --global)
    local unit state
    for unit in "$@"; do
        unit_exists user "$unit" || continue
        stop_user_unit_in_sessions "$unit"
        state=$(systemctl --global is-enabled "$unit" 2>/dev/null || true)
        if [[ $state == masked* ]]; then
            ok "$unit (user unit) is already masked"
            continue
        fi
        if runq systemctl --global mask "$unit"; then
            state_add "userunit"$'\t'"$unit"
            ok "Masked $unit for all users"
        else
            warn "Could not mask user unit $unit"
        fi
    done
}

stop_user_unit_in_sessions() {
    local unit=$1 name uid home
    while IFS=: read -r name uid home; do
        [[ -S /run/user/$uid/bus ]] || continue
        user_runq "$name" "$uid" "$home" bus systemctl --user stop "$unit" || true
    done < <(list_users)
}

# =============================================================================
#  Users
# =============================================================================

# Prints "name:uid:home" for every regular user with an existing home folder.
# When not running as root, only the current user.
list_users() {
    local min max name uid home me
    min=$(awk '$1=="UID_MIN"{print $2}' /etc/login.defs 2>/dev/null) || true
    max=$(awk '$1=="UID_MAX"{print $2}' /etc/login.defs 2>/dev/null) || true
    [[ $min =~ ^[0-9]+$ ]] || min=1000
    [[ $max =~ ^[0-9]+$ ]] || max=60000
    me=$(id -un)
    while IFS=: read -r name _ uid _ _ home _; do
        [[ $uid =~ ^[0-9]+$ ]] || continue
        (( uid >= min && uid <= max )) || continue
        [[ -n $home && $home != / && -d $home ]] || continue
        [[ $EUID -eq 0 || $name == "$me" ]] || continue
        printf '%s:%s:%s\n' "$name" "$uid" "$home"
    done < <(getent passwd)
}

# as_user NAME UID HOME plain|bus CMD...
# "bus" gives the command a D-Bus session: the user's running one when they
# are logged in, otherwise a private one (needed for gsettings to save).
as_user() {
    local name=$1 uid=$2 home=$3 mode=$4
    shift 4
    if [[ $EUID -ne 0 ]]; then
        [[ $name == "$(id -un)" ]] || return 1
        "$@" </dev/null
        return
    fi
    local -a envv=("HOME=$home" "USER=$name" "LOGNAME=$name"
                   "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
    local -a cmd=("$@")
    if [[ $mode == bus ]]; then
        if [[ -S /run/user/$uid/bus ]]; then
            envv+=("XDG_RUNTIME_DIR=/run/user/$uid"
                   "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus")
        elif command -v dbus-run-session >/dev/null 2>&1; then
            cmd=(dbus-run-session -- "${cmd[@]}")
        fi
    fi
    ( cd / && runuser -u "$name" -- env -i "${envv[@]}" "${cmd[@]}" </dev/null )
}

user_runq() {   # quiet as_user, dry-run aware
    local name=$1
    if (( DRY_RUN )); then
        printf '      %s↳ would run as %s:%s %s\n' "$DIM" "$name" "$NC" "$(quote_cmd "${@:5}")"
        return 0
    fi
    as_user "$@" >>"$LOG_TARGET" 2>&1
}

# Deletes HOME/RELPATH for every user (and root).
wipe_user_paths() {
    local rel name uid home target
    for rel in "$@"; do
        while IFS=: read -r name uid home; do
            target="$home/$rel"
            if [[ -e $target || -L $target ]]; then
                run rm -rf -- "$target" && ok "Deleted $target"
            fi
        done < <(list_users; [[ $EUID -eq 0 ]] && printf 'root:0:/root\n')
    done
    return 0
}

# =============================================================================
#  Step descriptions
# =============================================================================

step_description() {
    case $1 in
    insights) cat <<'EOF'
Ubuntu Insights is Ubuntu's current telemetry tool (it replaced Ubuntu
Report). It collects hardware and system details and uploads them to
Canonical when consent has been given.
→ Revokes consent for every user, masks its collect/upload timers,
  removes the package and deletes the reports kept in home folders.
EOF
    ;;
    report) cat <<'EOF'
Ubuntu Report is the older telemetry tool, used by the installer of
earlier releases to send a hardware/software report to Canonical.
→ Opts every user out, removes the package and deletes its cache.
EOF
    ;;
    crash) cat <<'EOF'
Apport catches crashing programs and writes reports to /var/crash.
Whoopsie uploads those reports to errors.ubuntu.com together with an
identifier derived from your machine; Kerneloops uploads kernel crashes.
→ Disables and masks their services, removes the packages and deletes
  the crash reports already on disk (they can contain memory contents).
EOF
    ;;
    popcon) cat <<'EOF'
Popularity Contest regularly sends the list of installed packages to
popcon.ubuntu.com. It is opt-in, but often installed.
→ Opts out and removes the package.
EOF
    ;;
    motd) cat <<'EOF'
Ubuntu downloads "news" for the terminal login banner (motd-news) and
shows Ubuntu Pro adverts in apt (apt news, ESM notices). Both contact
Canonical servers on a timer and during apt update.
→ Turns off motd-news and apt_news, masks the services that fetch them
  and disables the banner scripts. The Ubuntu Pro client stays installed
  (ubuntu-minimal depends on it).
EOF
    ;;
    connectivity) cat <<'EOF'
NetworkManager requests http://connectivity-check.ubuntu.com/ every
5 minutes to find out whether you are online, which tells Canonical
your IP address and when the machine is up.
→ Turns the check off.
  Side effect: hotel/airport Wi-Fi login pages no longer pop up on their
  own; open any http:// website to reach them.
EOF
    ;;
    zeitgeist) cat <<'EOF'
Zeitgeist logs which files you open and which applications you start.
Recent Ubuntu releases do not install it, but some apps pull it in.
→ Stops it, removes the package and deletes its activity database.
EOF
    ;;
    gnome) cat <<'EOF'
GNOME keeps a history of recent files and app usage, can send technical
problem reports, and offers your location to apps through GeoClue.
→ Turns these off for every existing user, makes "off" the default for
  new users, and masks the GeoClue location service.
  Side effect: automatic time zone and location detection in apps like
  Weather stop working (you can still set both by hand).
EOF
    ;;
    firefox) cat <<'EOF'
Firefox, Ubuntu's default browser, sends telemetry to Mozilla, runs
remote "studies" and shows sponsored shortcuts.
→ Installs a system-wide policy (/etc/firefox/policies/policies.json)
  that turns these off. Existing policies are kept. Works for the snap
  and the .deb version; restart Firefox to apply.
EOF
    ;;
    snap)
        if (( REMOVE_SNAP )); then cat <<'EOF'
--remove-snap was given: removes EVERY snap (including Firefox, App
Center and Firmware Updater), purges snapd and stops apt from
reinstalling it. Your data in ~/snap is kept.
Afterwards, install Firefox from Mozilla's APT repository.
EOF
        else cat <<'EOF'
snapd has no telemetry switch. When it checks for updates it sends the
Snap Store your installed snaps and a device serial number.
This step changes nothing by default. To remove Snap completely, run the
script again with --remove-snap (read the README first).
EOF
        fi
    ;;
    pin) cat <<'EOF'
A release upgrade can bring removed packages back, because the Ubuntu
desktop metapackages "recommend" them.
→ Adds an APT pin so that the telemetry packages that are not installed
  now cannot be installed again (until you run --restore).
EOF
    ;;
    cleanup) cat <<'EOF'
→ Cleans the APT package cache (apt-get autoclean) and marks core
  desktop packages as manually installed, so a later "apt autoremove"
  can never take your desktop away. autoremove itself is not run.
EOF
    ;;
    esac
}

# =============================================================================
#  Steps
#  Each returns 0 on success, 1 on failure, and may set STEP_NOTE.
# =============================================================================

step_insights() {
    local name uid home file src
    if command -v ubuntu-insights >/dev/null 2>&1; then
        while IFS=: read -r name uid home; do
            user_runq "$name" "$uid" "$home" plain ubuntu-insights consent -s=false || true
            for file in "$home"/.config/ubuntu-insights/*-consent.toml; do
                src=${file##*/}
                src=${src%-consent.toml}
                user_runq "$name" "$uid" "$home" plain ubuntu-insights consent "$src" -s=false || true
            done
        done < <(list_users)
        ok "Consent revoked for every user"
    fi
    mask_user_units "${INSIGHTS_USER_UNITS[@]}"
    purge_packages "${INSIGHTS_PKGS[@]}" || return 1
    wipe_user_paths .cache/ubuntu-insights .config/ubuntu-insights
}

step_report() {
    local name uid home
    if command -v ubuntu-report >/dev/null 2>&1; then
        while IFS=: read -r name uid home; do
            user_runq "$name" "$uid" "$home" plain ubuntu-report -f send no || true
        done < <(list_users)
        ok "Opted out for every user"
    fi
    purge_packages "${REPORT_PKGS[@]}" || return 1
    wipe_user_paths .cache/ubuntu-report
}

step_crash() {
    mask_units "${CRASH_UNITS[@]}"
    set_conf_value /etc/default/apport enabled 0
    purge_packages "${CRASH_PKGS[@]}" || return 1
    if [[ -d /var/crash ]] && [[ -n $(find /var/crash -mindepth 1 -print -quit 2>/dev/null) ]]; then
        run find /var/crash -mindepth 1 -delete && ok "Deleted the crash reports in /var/crash"
    fi
    return 0
}

step_popcon() {
    set_conf_value /etc/popularity-contest.conf PARTICIPATE '"no"'
    purge_packages "${POPCON_PKGS[@]}"
}

disable_motd_script() {
    local file=$1 mode
    [[ -f $file ]] || return 0
    if [[ ! -x $file ]]; then
        ok "$file is already disabled"
        return 0
    fi
    mode=$(stat -c '%a' "$file")
    # A dpkg stat-override keeps the script non-executable across package updates.
    if ! dpkg-statoverride --list "$file" >/dev/null 2>&1 \
        && runq dpkg-statoverride --update --add root root 0644 "$file"; then
        state_add "statoverride"$'\t'"$file"$'\t'"$mode"
    else
        run chmod a-x "$file"
        state_add "chmod"$'\t'"$file"$'\t'"$mode"
    fi
    ok "Disabled $file"
}

step_motd() {
    local current script
    set_conf_value /etc/default/motd-news ENABLED 0
    mask_units "${MOTD_UNITS[@]}"

    if command -v pro >/dev/null 2>&1; then
        current=$(pro config show 2>/dev/null | awk '$1=="apt_news"{print tolower($2)}') || true
        if [[ $current == false ]]; then
            ok "Ubuntu Pro apt_news is already off"
        elif runq pro config set apt_news=false; then
            state_add "pro_apt_news"$'\t'"${current:-true}"
            ok "Ubuntu Pro apt_news turned off"
        else
            warn "Could not change the Ubuntu Pro apt_news setting"
        fi
    fi
    mask_units "${PRO_NEWS_UNITS[@]}"

    for script in "${MOTD_SCRIPTS[@]}"; do disable_motd_script "$script"; done

    if [[ -f $LEGACY_APT_NEWS_CONF ]] && grep -q 'privacy hardening' "$LEGACY_APT_NEWS_CONF"; then
        run rm -f -- "$LEGACY_APT_NEWS_CONF" \
            && ok "Removed $LEGACY_APT_NEWS_CONF from the old script (it had no effect)"
    fi
    return 0
}

step_connectivity() {
    if ! command -v NetworkManager >/dev/null 2>&1 && [[ ! -d /etc/NetworkManager ]]; then
        ok "NetworkManager is not installed: nothing to do"
        STEP_NOTE="NetworkManager not installed"
        return 0
    fi
    write_file "$NM_CONF" 0644 <<EOF
# Written by ubuntu-no-telemetry ($REPO_URL)
# Stops NetworkManager from contacting connectivity-check.ubuntu.com.
# Delete this file (or run the script with --restore) to turn the check back on.
[connectivity]
enabled=false
EOF
    if systemctl is-active --quiet NetworkManager 2>/dev/null; then
        runq systemctl reload NetworkManager || runq nmcli general reload conf || true
    fi
    ok "Connectivity check turned off"
}

step_zeitgeist() {
    local proc
    for proc in zeitgeist-daemon zeitgeist-datahub zeitgeist-fts; do
        if pgrep -x "$proc" >/dev/null 2>&1; then runq pkill -x "$proc" || true; fi
    done
    purge_packages "${ZEITGEIST_PKGS[@]}" || return 1
    wipe_user_paths .local/share/zeitgeist
}

ensure_dconf_profile() {
    local base="user-db:user"
    if [[ -f $DCONF_PROFILE ]]; then
        grep -qx 'system-db:local' "$DCONF_PROFILE" && return 0
        remember_original "$DCONF_PROFILE"
        run sed -i '$a system-db:local' "$DCONF_PROFILE"
    else
        [[ -f /usr/share/dconf/profile/user ]] && base=$(cat /usr/share/dconf/profile/user)
        if grep -qx 'system-db:local' <<<"$base"; then
            printf '%s\n' "$base" | write_file "$DCONF_PROFILE" 0644
        else
            printf '%s\nsystem-db:local\n' "$base" | write_file "$DCONF_PROFILE" 0644
        fi
    fi
}

# Builds a bash script that, run as a user, prints "schema<TAB>key<TAB>old"
# for each setting (old is empty when the user never changed it) and then
# applies the private value.
gnome_apply_script() {
    local profile=$1 entry schema key value path script=""
    for entry in "${GNOME_SETTINGS[@]}"; do
        read -r schema key value <<<"$entry"
        path="/${schema//./\/}/$key"
        script+="if gsettings writable $schema $key >/dev/null 2>&1; then "
        if [[ -n $profile ]]; then
            script+="old=\$(DCONF_PROFILE=$profile dconf read $path 2>/dev/null); "
        else
            script+="old=\$(gsettings get $schema $key 2>/dev/null); "
        fi
        script+="printf '%s\\t%s\\t%s\\n' $schema $key \"\$old\"; "
        script+="gsettings set $schema $key $value; fi"$'\n'
    done
    printf '%s' "$script"
}

apply_gnome_user() {
    local name=$1 uid=$2 home=$3 profile=$4 out schema key old
    if (( DRY_RUN )); then
        printf '      %s↳ would set %s GNOME privacy keys for user %s%s\n' \
            "$DIM" "${#GNOME_SETTINGS[@]}" "$name" "$NC"
        return 0
    fi
    if ! out=$(as_user "$name" "$uid" "$home" bus bash -c "$(gnome_apply_script "$profile")" 2>>"$LOG_TARGET"); then
        warn "Could not apply GNOME settings for $name"
        return 1
    fi
    if [[ -z $out ]]; then
        info "No GNOME settings found for $name (GNOME not installed?)"
        return 0
    fi
    while IFS=$'\t' read -r schema key old; do
        [[ -n $schema ]] || continue
        state_has_prefix "gsetting"$'\t'"$name"$'\t'"$schema"$'\t'"$key"$'\t' \
            || state_add "gsetting"$'\t'"$name"$'\t'"$schema"$'\t'"$key"$'\t'"$old"
    done <<<"$out"
    ok "GNOME privacy settings applied for $name"
}

step_gnome() {
    local name uid home profile="" failed=0

    # 1. System-wide defaults: new users, and users who never touched these.
    if command -v dconf >/dev/null 2>&1; then
        ensure_dconf_profile
        write_file "$DCONF_KEYFILE" 0644 <<EOF
# Written by ubuntu-no-telemetry ($REPO_URL)
[org/gnome/desktop/privacy]
remember-recent-files=false
recent-files-max-age=0
remember-app-usage=false
send-software-usage-stats=false
report-technical-problems=false

[org/gnome/system/location]
enabled=false

[org/gnome/desktop/datetime]
automatic-timezone=false
EOF
        if runq dconf update; then
            ok "Private defaults installed for new users"
        else
            warn "dconf update failed"
        fi
        if (( ! DRY_RUN )); then
            # dconf profile that reads only the user's own database, so we can
            # tell "never changed" apart from "changed to the default".
            profile=$(mktemp)
            printf 'user-db:user\n' >"$profile"
            chmod 644 "$profile"
        fi
    else
        warn "dconf is not installed: skipping defaults for new users"
    fi

    # 2. Every existing user.
    if command -v gsettings >/dev/null 2>&1; then
        while IFS=: read -r name uid home; do
            apply_gnome_user "$name" "$uid" "$home" "$profile" || failed=1
        done < <(list_users)
    else
        info "gsettings not found: GNOME does not seem to be installed"
    fi
    if [[ -n $profile ]]; then rm -f "$profile"; fi

    # 3. GeoClue location service.
    mask_units geoclue.service
    return "$failed"
}

FIREFOX_MERGE_PY='
import json, os, sys
path = sys.argv[1]
data = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as fh:
        text = fh.read().strip()
    if text:
        data = json.loads(text)
policies = data.setdefault("policies", {})
policies["DisableTelemetry"] = True
policies["DisableFirefoxStudies"] = True
policies["DisableFeedbackCommands"] = True
policies.setdefault("FirefoxHome", {}).update(
    {"SponsoredTopSites": False, "SponsoredPocket": False})
policies.setdefault("UserMessaging", {}).update(
    {"ExtensionRecommendations": False, "FeatureRecommendations": False,
     "MoreFromMozilla": False, "SkipOnboarding": True})
prefs = policies.setdefault("Preferences", {})
for name in ("browser.newtabpage.activity-stream.feeds.telemetry",
             "browser.newtabpage.activity-stream.telemetry",
             "browser.crashReports.unsubmittedCheck.autoSubmit2"):
    prefs[name] = {"Value": False, "Status": "locked"}
os.makedirs(os.path.dirname(path), exist_ok=True)
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
os.chmod(tmp, 0o644)
os.replace(tmp, path)
'

step_firefox() {
    if ! command -v python3 >/dev/null 2>&1; then
        warn "python3 is needed to write the Firefox policy safely: skipped"
        STEP_NOTE="skipped (python3 missing)"
        return 0
    fi
    if (( DRY_RUN )); then
        printf '      %s↳ would merge into %s:%s DisableTelemetry, DisableFirefoxStudies,\n' "$DIM" "$FIREFOX_POLICIES" "$NC"
        printf '        DisableFeedbackCommands, no sponsored shortcuts/stories, no recommendations\n'
        return 0
    fi
    remember_original "$FIREFOX_POLICIES"
    if ! python3 -I -c "$FIREFOX_MERGE_PY" "$FIREFOX_POLICIES" 2>>"$LOG_TARGET"; then
        err "Could not update $FIREFOX_POLICIES (is it valid JSON?)"
        return 1
    fi
    ok "Firefox policy written to $FIREFOX_POLICIES"
    if ! command -v firefox >/dev/null 2>&1 && [[ ! -e /snap/bin/firefox ]]; then
        info "Firefox is not installed; the policy will apply if you install it"
    fi
}

remove_all_snaps() {
    local -a snaps=() remaining=() left=() deb_extra=()
    local name pass reply removals
    while read -r name _; do
        [[ -n $name && $name != Name ]] && snaps+=("$name")
    done < <(snap list 2>/dev/null || true)

    for name in "${snaps[@]}"; do
        if [[ $name == pc || $name == pc-kernel* || $name == *-kernel ]]; then
            err "A kernel/gadget snap ($name) is installed. This machine probably uses"
            err "TPM-backed disk encryption, which needs snapd. Refusing to remove Snap."
            return 1
        fi
    done

    # Decide before touching anything whether snapd itself can go safely.
    if is_installed snapd; then
        if ! removals=$(apt_removals purge snapd 2>/dev/null); then
            err "apt cannot remove snapd. Nothing was changed."
            return 1
        fi
        while IFS= read -r name; do
            [[ -n $name && $name != snapd ]] || continue
            if is_critical "$name"; then
                warn "Removing snapd would also remove $name, part of your desktop or"
                warn "system. This script never does that, so Snap was left alone."
                STEP_NOTE="left alone (desktop protected)"
                return 0
            fi
            deb_extra+=("$name")
        done <<<"$removals"
    fi

    if (( ${#snaps[@]} )); then
        warn "These snaps will be removed: ${snaps[*]}"
    fi
    if (( ${#deb_extra[@]} )); then
        warn "These .deb packages need snapd and will be removed too: ${deb_extra[*]}"
    fi
    warn "Data in ~/snap is kept."
    if (( ! AUTO_YES && ! DRY_RUN )); then
        printf '  %s→ Type "remove" to remove Snap completely:%s ' "$YELLOW" "$NC"
        read -r reply || reply=""
        if [[ $reply != remove ]]; then
            warn "Cancelled. Snap was left alone."
            STEP_NOTE="cancelled"
            return 0
        fi
    fi

    for name in "${snaps[@]}"; do [[ $name == snapd ]] || remaining+=("$name"); done
    # Apps first; bases and content snaps can only go once nothing uses them,
    # so retry a few rounds.
    for pass in 1 2 3 4 5; do
        (( ${#remaining[@]} )) || break
        left=()
        for name in "${remaining[@]}"; do
            if runq snap remove --purge "$name"; then
                ok "Removed snap $name"
            else
                left+=("$name")
            fi
        done
        remaining=("${left[@]}")
        if (( pass < 5 && ${#remaining[@]} > 0 )); then info "Retrying: ${remaining[*]}"; fi
    done
    if (( ${#remaining[@]} )); then
        err "Could not remove these snaps: ${remaining[*]} (snapd kept)"
        return 1
    fi
    if in_list snapd "${snaps[@]}"; then runq snap remove --purge snapd || true; fi

    PREAPPROVED_EXTRAS=("${deb_extra[@]}")
    purge_packages snapd || return 1
    PREAPPROVED_EXTRAS=()
    if (( ! DRY_RUN )) && is_installed snapd; then
        err "snapd is still installed, so its folders were left in place."
        return 1
    fi
    local dir
    for dir in /snap /var/snap /var/lib/snapd /var/cache/snapd; do
        if [[ -e $dir ]]; then run rm -rf -- "$dir" && ok "Deleted $dir"; fi
    done
    write_file "$SNAPD_PIN_FILE" 0644 <<EOF
Explanation: Written by ubuntu-no-telemetry ($REPO_URL)
Explanation: Stops apt from installing snapd again. Delete this file to allow it.
Package: snapd
Pin: version *
Pin-Priority: -1
EOF
    state_add "snap_removed"$'\t'"yes"
    ok "Snap removed and blocked"
    info "Get Firefox as a .deb from Mozilla: https://support.mozilla.org/kb/install-firefox-linux"
}

step_snap() {
    local count
    if ! is_installed snapd && ! command -v snap >/dev/null 2>&1; then
        ok "snapd is not installed"
        STEP_NOTE="not installed"
        return 0
    fi
    if (( ! REMOVE_SNAP )); then
        count=$(snap list 2>/dev/null | awk 'NR>1' | wc -l) || count="?"
        info "snapd is installed with ${count// /} snaps. Nothing changed."
        info "To remove Snap completely: sudo $SELF --only snap --remove-snap"
        STEP_NOTE="left alone (see --remove-snap)"
        return 0
    fi
    remove_all_snaps
}

step_pin() {
    local -a absent=() present=()
    local pkg
    for pkg in "${TELEMETRY_PKGS[@]}"; do
        if is_installed "$pkg"; then present+=("$pkg"); else absent+=("$pkg"); fi
    done
    if (( ${#absent[@]} == 0 )); then
        warn "All telemetry packages are still installed, so there is nothing to block"
        STEP_NOTE="nothing to block"
        return 0
    fi
    write_file "$PIN_FILE" 0644 <<EOF
Explanation: Written by ubuntu-no-telemetry ($REPO_URL)
Explanation: Stops apt from installing these telemetry packages again, for
Explanation: example as "recommended" packages during a release upgrade.
Explanation: Delete this file (or run the script with --restore) to allow them.
Package: ${absent[*]}
Pin: version *
Pin-Priority: -1
EOF
    ok "Blocked: ${absent[*]}"
    if (( ${#present[@]} )); then
        info "Not blocked because still installed: ${present[*]}"
    fi
}

step_cleanup() {
    protect_desktop
    if runq apt-get autoclean -y; then
        ok "Package cache cleaned"
    else
        warn "apt-get autoclean failed"
    fi
    info "apt autoremove was not run. If you run it later, preview it first:"
    info "  apt-get --dry-run autoremove"
}

# =============================================================================
#  Mode: apply
# =============================================================================

step_selected() {
    local id=$1
    if [[ -n $ONLY_STEPS && ",$ONLY_STEPS," != *",$id,"* ]]; then return 1; fi
    if [[ -n $SKIP_STEPS && ",$SKIP_STEPS," == *",$id,"* ]]; then return 1; fi
    return 0
}

ask_step() {
    STEP_ANSWER=run
    (( AUTO_YES )) && return 0
    local reply
    while true; do
        printf '  %s→ [Enter] run this step   [s] skip   [q] quit:%s ' "$YELLOW" "$NC"
        if ! read -r reply; then
            echo
            STEP_ANSWER=quit
            return 0
        fi
        case ${reply,,} in
            ""|y|yes)    STEP_ANSWER=run;  return 0 ;;
            s|skip|n|no) STEP_ANSWER=skip; return 0 ;;
            q|quit)      STEP_ANSWER=quit; return 0 ;;
            *) warn "Please press Enter, s or q." ;;
        esac
    done
}

print_summary() {
    local id mark detail
    heading "Summary"
    for id in "${STEPS_TODO[@]}"; do
        detail=${STEP_DETAIL[$id]:-}
        case ${STEP_RESULT[$id]:-skipped} in
            done)
                mark="${GREEN}✔${NC}"
                if [[ -z $detail ]]; then
                    detail="done"
                    (( DRY_RUN )) && detail="would run"
                fi ;;
            failed)  mark="${RED}✘${NC}";    detail=${detail:-failed} ;;
            *)       mark="${YELLOW}–${NC}"; detail=${detail:-skipped} ;;
        esac
        printf '  %s  %-48s %s\n' "$mark" "${STEP_TITLE[$id]}" "$detail"
    done
    echo
    if (( DRY_RUN )); then
        info "Dry run: nothing was changed."
        return 0
    fi
    if (( FAILED_STEPS )); then
        warn "$FAILED_STEPS step(s) failed. Details: $LOG_FILE"
    fi
    printf '  %s[!]%s %sReboot to make sure every change is applied.%s\n' "$YELLOW" "$NC" "$BOLD" "$NC"
    info "Check the result:  sudo $SELF --check"
    info "Undo everything:   sudo $SELF --restore"
    info "Log file:          $LOG_FILE"
    echo
}

run_apply() {
    local id i=0 total quit=0
    banner
    info "System: $OS_PRETTY"
    (( DRY_RUN )) && warn "Dry run: commands are only printed, nothing is changed."
    (( AUTO_YES )) && warn "Unattended mode (--yes): every selected step runs without asking."

    for id in "${STEP_IDS[@]}"; do
        if step_selected "$id"; then STEPS_TODO+=("$id"); fi
    done
    total=${#STEPS_TODO[@]}
    (( total > 0 )) || die "No steps selected (check --only / --skip)."
    if (( REMOVE_SNAP )) && ! in_list snap "${STEPS_TODO[@]}"; then
        warn "--remove-snap has no effect because the snap step is not selected."
    fi

    if (( ! AUTO_YES )); then
        echo
        echo "  Each step explains what it does and waits for you:"
        printf '  %sEnter%s runs it, %ss%s skips it, %sq%s stops.\n' "$GREEN" "$NC" "$YELLOW" "$NC" "$YELLOW" "$NC"
        printf '\n  %s→ Press [Enter] to begin (Ctrl+C to cancel)...%s ' "$YELLOW" "$NC"
        read -r _ || die "No input. Run with --yes for unattended mode."
    fi

    for id in "${STEPS_TODO[@]}"; do
        i=$((i + 1))
        if (( quit )); then
            STEP_RESULT[$id]=skipped
            STEP_DETAIL[$id]="not run"
            continue
        fi
        heading "Step $i/$total · ${STEP_TITLE[$id]}"
        step_description "$id" | sed 's/^/  /'
        echo
        if [[ $id != snap || $REMOVE_SNAP -eq 1 ]]; then
            ask_step
            case $STEP_ANSWER in
                skip) warn "Skipped."; STEP_RESULT[$id]=skipped; STEP_DETAIL[$id]="skipped by you"; continue ;;
                quit) quit=1; STEP_RESULT[$id]=skipped; STEP_DETAIL[$id]="not run"; continue ;;
            esac
        fi
        STEP_NOTE=""
        if "step_$id"; then
            STEP_RESULT[$id]="done"
        else
            STEP_RESULT[$id]=failed
            FAILED_STEPS=$((FAILED_STEPS + 1))
        fi
        STEP_DETAIL[$id]=$STEP_NOTE
    done
    print_summary
}

# =============================================================================
#  Mode: check (read-only audit)
# =============================================================================

check_line() {   # check_line ok|bad|info LABEL DETAIL
    local mark
    case $1 in
        ok)   mark="${GREEN}✔${NC}"; CHECK_OK=$((CHECK_OK + 1)) ;;
        bad)  mark="${RED}✘${NC}";   CHECK_BAD=$((CHECK_BAD + 1)) ;;
        *)    mark="${YELLOW}•${NC}" ;;
    esac
    printf '  %s  %-36s %s\n' "$mark" "$2" "$3"
}

check_pkg() {   # check_pkg LABEL PKG...
    local label=$1 pkg
    local -a found=()
    shift
    for pkg in "$@"; do is_installed "$pkg" && found+=("$pkg"); done
    if (( ${#found[@]} )); then
        check_line bad "$label" "installed: ${found[*]}"
    else
        check_line ok "$label" "not installed"
    fi
}

check_connectivity() {
    local conf enabled uri
    if ! command -v NetworkManager >/dev/null 2>&1; then
        check_line ok "Connectivity check" "NetworkManager not installed"
        return
    fi
    conf=$(NetworkManager --print-config 2>/dev/null) || conf=""
    if [[ -z $conf ]]; then
        if [[ -f $NM_CONF ]]; then
            check_line ok "Connectivity check" "off"
        else
            check_line info "Connectivity check" "could not read NetworkManager config"
        fi
        return
    fi
    enabled=$(awk -F= '/^\[/{s=$0} s=="[connectivity]" && $1=="enabled"{print $2}' <<<"$conf")
    uri=$(awk -F= '/^\[/{s=$0} s=="[connectivity]" && $1=="uri"{print substr($0, 5)}' <<<"$conf")
    if [[ $enabled == false || -z $uri ]]; then
        check_line ok "Connectivity check" "off"
    else
        check_line bad "Connectivity check" "on ($uri)"
    fi
}

check_gnome() {
    local name uid home out key want have script="" entry schema value any_user=0
    local -a on=()
    if ! command -v gsettings >/dev/null 2>&1; then
        check_line info "GNOME privacy settings" "GNOME not installed"
        return
    fi
    for entry in "${GNOME_SETTINGS[@]}"; do
        read -r schema key value <<<"$entry"
        script+="printf '%s %s %s\\n' $key $value \"\$(gsettings get $schema $key 2>/dev/null)\";"
    done
    while IFS=: read -r name uid home; do
        any_user=1
        if ! out=$(as_user "$name" "$uid" "$home" bus bash -c "$script" 2>/dev/null); then
            check_line info "GNOME privacy ($name)" "could not read settings"
            continue
        fi
        on=()
        while read -r key want have; do
            [[ -z $have || $have == "$want" ]] || on+=("$key")
        done <<<"$out"
        if (( ${#on[@]} )); then
            check_line bad "GNOME privacy ($name)" "on: ${on[*]}"
        else
            check_line ok "GNOME privacy ($name)" "all off"
        fi
    done < <(list_users)
    if (( ! any_user )); then
        check_line info "GNOME privacy settings" "no regular users found"
    fi
}

check_firefox() {
    local has_firefox=0
    if command -v firefox >/dev/null 2>&1 || [[ -e /snap/bin/firefox ]]; then has_firefox=1; fi
    if [[ -f $FIREFOX_POLICIES ]] && command -v python3 >/dev/null 2>&1 \
        && python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
sys.exit(0 if d.get("policies", {}).get("DisableTelemetry") is True else 1)' "$FIREFOX_POLICIES" 2>/dev/null; then
        check_line ok "Firefox telemetry" "disabled by policy"
    elif (( has_firefox )); then
        check_line bad "Firefox telemetry" "on (no policy in $FIREFOX_POLICIES)"
    else
        check_line ok "Firefox telemetry" "Firefox not installed"
    fi
}

run_check() {
    local value crash_count
    banner
    info "System: $OS_PRETTY"
    if [[ $EUID -ne 0 ]]; then
        info "Not running as root: GNOME settings are only checked for $(id -un)."
    fi
    heading "Telemetry & data collection on this machine"

    check_pkg "Ubuntu Insights" "${INSIGHTS_PKGS[@]}"
    check_pkg "Ubuntu Report" "${REPORT_PKGS[@]}"
    check_pkg "Crash reporting" apport apport-core-dump-handler whoopsie kerneloops

    if ! is_installed popularity-contest; then
        check_line ok "Popularity Contest" "not installed"
    elif grep -qE '^PARTICIPATE="?yes' /etc/popularity-contest.conf 2>/dev/null; then
        check_line bad "Popularity Contest" "installed and participating"
    else
        check_line info "Popularity Contest" "installed, not participating"
    fi

    if [[ -f /etc/default/motd-news ]] && grep -q '^ENABLED=1' /etc/default/motd-news; then
        check_line bad "MOTD news" "on"
    else
        check_line ok "MOTD news" "off"
    fi

    if command -v pro >/dev/null 2>&1; then
        value=$(pro config show 2>/dev/null | awk '$1=="apt_news"{print tolower($2)}') || true
        if [[ $value == false ]]; then
            check_line ok "APT news (Ubuntu Pro)" "off"
        else
            check_line bad "APT news (Ubuntu Pro)" "on"
        fi
    else
        check_line ok "APT news (Ubuntu Pro)" "Ubuntu Pro client not installed"
    fi

    check_connectivity
    check_pkg "Zeitgeist" "${ZEITGEIST_PKGS[@]}"
    check_gnome

    if unit_exists system geoclue.service; then
        value=$(systemctl is-enabled geoclue.service 2>/dev/null || true)
        if [[ $value == masked* ]]; then
            check_line ok "Location service (GeoClue)" "masked"
        else
            check_line bad "Location service (GeoClue)" "available to apps"
        fi
    else
        check_line ok "Location service (GeoClue)" "not installed"
    fi

    check_firefox

    if is_installed snapd; then
        check_line info "Snap" "installed (talks to the Snap Store)"
    else
        check_line ok "Snap" "not installed"
    fi

    crash_count=$(find /var/crash -mindepth 1 -maxdepth 1 2>/dev/null | wc -l) || crash_count=0
    crash_count=${crash_count// /}
    if (( crash_count > 0 )); then
        check_line info "Stored crash reports" "$crash_count file(s) in /var/crash"
    fi

    if [[ -f $PIN_FILE ]]; then
        check_line ok "Reinstall protection" "active ($PIN_FILE)"
    else
        check_line info "Reinstall protection" "not set"
    fi

    echo
    if (( CHECK_BAD == 0 )); then
        ok "${BOLD}No active telemetry found${NC} ($CHECK_OK checks passed)."
    else
        warn "${BOLD}$CHECK_BAD item(s) still collecting or sending data.${NC} Fix them with:  sudo $SELF"
    fi
    echo
}

# =============================================================================
#  Mode: restore
# =============================================================================

restore_gnome_user() {   # restore_gnome_user NAME "schema<TAB>key<TAB>old" ...
    local name=$1 entry schema key old uid home script=""
    shift
    IFS=: read -r _ _ uid _ _ home _ < <(getent passwd "$name") || true
    if [[ -z ${uid:-} || -z ${home:-} ]]; then
        warn "User $name no longer exists: skipping their GNOME settings"
        return 0
    fi
    for entry in "$@"; do
        IFS=$'\t' read -r schema key old <<<"$entry"
        if [[ -z $old ]]; then
            script+="gsettings reset $schema $key;"$'\n'
        else
            script+="gsettings set $schema $key $(printf '%q' "$old");"$'\n'
        fi
    done
    if user_runq "$name" "$uid" "$home" bus bash -c "$script"; then
        ok "GNOME settings restored for $name"
    else
        warn "Could not restore GNOME settings for $name"
    fi
}

run_restore() {
    local -a entries=() pkgs=() available=() gs_users=()
    local -A gs_entries=()
    local i type a b c d user stamp snap_removed=0 nm_changed=0 dconf_changed=0
    banner
    if [[ ! -f $STATE_FILE ]]; then
        info "Nothing to restore: no changes recorded in $STATE_FILE."
        return 0
    fi
    mapfile -t entries <"$STATE_FILE"

    heading "Undo the changes recorded on this machine"
    local n_files=0 n_units=0 n_pkgs=0 n_gs=0
    for i in "${!entries[@]}"; do
        case ${entries[i]%%$'\t'*} in
            created|backup|statoverride|chmod) n_files=$((n_files + 1)) ;;
            unit|userunit) n_units=$((n_units + 1)) ;;
            pkg) n_pkgs=$((n_pkgs + 1)) ;;
            gsetting) n_gs=$((n_gs + 1)) ;;
        esac
    done
    info "$n_files file change(s), $n_units masked service(s), $n_gs GNOME setting(s), $n_pkgs package(s) to reinstall"
    if (( ! AUTO_YES && ! DRY_RUN )); then
        printf '  %s→ Restore now? [y/N]:%s ' "$YELLOW" "$NC"
        local reply
        read -r reply || reply=""
        [[ $reply =~ ^[yY] ]] || { info "Nothing changed."; return 0; }
    fi
    echo

    for (( i = ${#entries[@]} - 1; i >= 0; i-- )); do
        IFS=$'\t' read -r type a b c d <<<"${entries[i]}"
        case $type in
            created)
                if [[ -e $a || -L $a ]]; then run rm -f -- "$a" && ok "Removed $a"; fi ;;
            backup)
                if [[ -e $BACKUP_DIR$a ]]; then
                    run mkdir -p -- "$(dirname -- "$a")"
                    run cp -a -- "$BACKUP_DIR$a" "$a" && ok "Restored $a"
                fi ;;
            statoverride)
                runq dpkg-statoverride --remove "$a" || true
                if [[ -e $a ]]; then run chmod "$b" "$a" && ok "Re-enabled $a"; fi ;;
            chmod)
                if [[ -e $a ]]; then run chmod "$b" "$a" && ok "Re-enabled $a"; fi ;;
            unit)
                runq systemctl unmask "$a" && ok "Unmasked $a" ;;
            userunit)
                runq systemctl --global unmask "$a" && ok "Unmasked user unit $a" ;;
            pro_apt_news)
                runq pro config set "apt_news=$a" && ok "Ubuntu Pro apt_news set back to $a" ;;
            manual)
                runq apt-mark auto "$a" || true ;;
            pkg)
                in_list "$a" "${pkgs[@]}" || pkgs+=("$a") ;;
            gsetting)
                in_list "$a" "${gs_users[@]}" || gs_users+=("$a")
                gs_entries[$a]+="$b"$'\t'"$c"$'\t'"$d"$'\n' ;;
            snap_removed)
                snap_removed=1 ;;
        esac
        case $a in
            "$NM_CONF") nm_changed=1 ;;
            /etc/dconf/*) dconf_changed=1 ;;
        esac
    done

    if (( dconf_changed )) && command -v dconf >/dev/null 2>&1; then
        runq dconf update && ok "dconf database updated"
    fi
    if (( nm_changed )) && systemctl is-active --quiet NetworkManager 2>/dev/null; then
        runq systemctl reload NetworkManager || true
    fi

    if (( ${#gs_users[@]} )) && command -v gsettings >/dev/null 2>&1; then
        local -a lines=()
        for user in "${gs_users[@]}"; do
            mapfile -t lines < <(printf '%s' "${gs_entries[$user]}")
            restore_gnome_user "$user" "${lines[@]}"
        done
    fi

    if (( ${#pkgs[@]} )); then
        info "Reinstalling packages..."
        runq apt-get update || warn "apt-get update failed; trying with the current package lists"
        local pkg cand removals
        for pkg in "${pkgs[@]}"; do
            cand=$(apt-cache policy "$pkg" 2>/dev/null | awk '/Candidate:/{print $2}') || cand=""
            if [[ -z $cand || $cand == "(none)" ]]; then
                warn "$pkg is no longer available from your APT sources"
                continue
            fi
            # Installing can make apt remove conflicting packages: never allow that.
            if ! removals=$(apt_removals install "$pkg" 2>/dev/null); then
                warn "apt cannot reinstall $pkg right now"
                FAILED_STEPS=$((FAILED_STEPS + 1))
                continue
            fi
            if [[ -n $removals ]]; then
                warn "Not reinstalling $pkg: apt would remove ${removals//$'\n'/ } to do it"
                FAILED_STEPS=$((FAILED_STEPS + 1))
                continue
            fi
            available+=("$pkg")
        done
        if (( ${#available[@]} )); then
            if apt_run install --no-remove "${available[@]}"; then
                ok "Reinstalled: ${available[*]}"
            else
                err "apt-get install failed (details in $LOG_FILE)"
                FAILED_STEPS=$((FAILED_STEPS + 1))
            fi
        fi
    fi

    if (( snap_removed )); then
        info "Snap was removed earlier. snapd is back; reinstall your apps, for example:"
        info "  sudo snap install firefox snap-store firmware-updater"
    fi

    if (( ! DRY_RUN )); then
        stamp=$(date +%Y%m%d-%H%M%S)
        mv -- "$STATE_FILE" "$STATE_FILE.restored-$stamp"
        [[ -d $BACKUP_DIR ]] && mv -- "$BACKUP_DIR" "$BACKUP_DIR.restored-$stamp"
        echo
        ok "${BOLD}Restore finished.${NC} Reboot to make sure every change is applied."
    else
        echo
        info "Dry run: nothing was changed."
    fi
    echo
}

# =============================================================================
#  CLI
# =============================================================================

usage() {
    cat <<EOF
ubuntu-no-telemetry $VERSION
Turn off telemetry and data collection on Ubuntu $TARGET_VERSION LTS.

Usage: sudo $SELF [mode] [options]

Modes:
  (none)             Apply the privacy steps one by one, asking before each
  -c, --check        Audit the system and report what still collects data
                     (read-only; exits 2 if something was found)
  -r, --restore      Undo the changes made by previous runs
  -l, --list         List the steps and their IDs

Options:
  -y, --yes          Don't ask: run every selected step
  -n, --dry-run      Only print what would be done; change nothing
      --only IDS     Run only these steps, comma-separated (see --list)
      --skip IDS     Skip these steps, comma-separated
      --remove-snap  Also remove snapd and every snap (Firefox, App Center...)
      --force        Run on systems other than Ubuntu without asking
      --no-color     Plain output without colours
  -h, --help         Show this help
  -V, --version      Show the version

Examples:
  sudo $SELF --check
  sudo $SELF
  sudo $SELF --yes --skip firefox,connectivity
  sudo $SELF --dry-run --yes
  sudo $SELF --restore

More: $REPO_URL
EOF
}

list_steps() {
    local id
    printf '%-14s %s\n' "ID" "STEP"
    for id in "${STEP_IDS[@]}"; do printf '%-14s %s\n' "$id" "${STEP_TITLE[$id]}"; done
}

validate_steps() {   # validate_steps LIST OPTION
    local id
    local -a ids=()
    IFS=, read -r -a ids <<<"$1"
    for id in "${ids[@]}"; do
        in_list "$id" "${STEP_IDS[@]}" || die "Unknown step '$id' in $2. Valid steps: ${STEP_IDS[*]}"
    done
}

parse_args() {
    while (( $# )); do
        case $1 in
            -y|--yes)            AUTO_YES=1 ;;
            -n|--dry-run)        DRY_RUN=1 ;;
            -c|--check|--status) MODE=check ;;
            -r|--restore|--undo) MODE=restore ;;
            -l|--list)           MODE=list ;;
            --only)              [[ $# -ge 2 ]] || die "--only needs a list of steps"; ONLY_STEPS=$2; shift ;;
            --only=*)            ONLY_STEPS=${1#*=} ;;
            --skip)              [[ $# -ge 2 ]] || die "--skip needs a list of steps"; SKIP_STEPS=$2; shift ;;
            --skip=*)            SKIP_STEPS=${1#*=} ;;
            --remove-snap)       REMOVE_SNAP=1 ;;
            --force)             FORCE=1 ;;
            --no-color|--no-colour) USE_COLOR=0 ;;
            -h|--help)           MODE=help ;;
            -V|--version)        MODE=version ;;
            *)                   die "Unknown option: $1 (see --help)" ;;
        esac
        shift
    done
    if [[ -n $ONLY_STEPS ]]; then validate_steps "$ONLY_STEPS" --only; fi
    if [[ -n $SKIP_STEPS ]]; then validate_steps "$SKIP_STEPS" --skip; fi
    return 0
}

detect_os() {
    [[ -r /etc/os-release ]] || return 0
    # shellcheck disable=SC1091
    OS_ID=$(. /etc/os-release && printf '%s' "${ID:-}")
    # shellcheck disable=SC1091
    OS_VERSION=$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")
    # shellcheck disable=SC1091
    OS_PRETTY=$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-unknown system}")
    # shellcheck disable=SC1091
    OS_LIKE=$(. /etc/os-release && printf '%s' "${ID_LIKE:-}")
}

check_os() {
    if [[ $OS_ID == ubuntu && $OS_VERSION == "$TARGET_VERSION" ]]; then
        return 0
    fi
    if [[ $OS_ID == ubuntu || " $OS_LIKE " == *" ubuntu "* ]]; then
        warn "This script targets Ubuntu $TARGET_VERSION; this system is $OS_PRETTY."
        warn "Every step checks what is installed and skips what is missing, so it"
        warn "normally works on 24.04 and later and on Ubuntu-based systems too."
        (( FORCE || AUTO_YES || DRY_RUN )) && return 0
        printf '  %s→ Continue anyway? [y/N]:%s ' "$YELLOW" "$NC"
        local reply
        read -r reply || reply=""
        [[ $reply =~ ^[yY] ]] || exit 0
        return 0
    fi
    (( FORCE )) && { warn "Not Ubuntu ($OS_PRETTY); continuing because of --force."; return 0; }
    die "This system ($OS_PRETTY) is not Ubuntu. Use --force to run anyway."
}

preflight() {
    command -v dpkg-query >/dev/null 2>&1 || die "dpkg not found: this script only works on Ubuntu/Debian systems."

    if [[ $MODE == apply || $MODE == restore ]]; then
        if [[ $EUID -ne 0 ]] && (( ! DRY_RUN )); then
            die "Please run as root:  sudo $SELF $*"
        fi
        if (( ! AUTO_YES && ! DRY_RUN )) && [[ ! -t 0 ]]; then
            die "No terminal to ask questions on. Use --yes to run unattended."
        fi
        check_os
    fi

    if [[ $EUID -eq 0 && $MODE != check ]] && (( ! DRY_RUN )); then
        exec 9>"$LOCK_FILE"
        flock -n 9 || die "Another copy of this script is already running."
        LOG_TARGET=$LOG_FILE
        printf '\n===== %s  ubuntu-no-telemetry %s  mode=%s =====\n' \
            "$(date '+%F %T')" "$VERSION" "$MODE" >>"$LOG_FILE"
    fi
}

main() {
    parse_args "$@"
    setup_colors
    case $MODE in
        help)    usage; exit 0 ;;
        version) echo "ubuntu-no-telemetry $VERSION"; exit 0 ;;
        list)    list_steps; exit 0 ;;
    esac

    trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR
    trap 'echo; warn "Interrupted."; exit 130' INT

    detect_os
    preflight "$@"

    case $MODE in
        check)
            run_check
            (( CHECK_BAD == 0 )) || exit 2 ;;
        restore)
            run_restore ;;
        apply)
            run_apply ;;
    esac
    (( FAILED_STEPS == 0 )) || exit 1
    exit 0
}

main "$@"
