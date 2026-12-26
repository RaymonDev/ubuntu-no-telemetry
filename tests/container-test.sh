#!/usr/bin/env bash
# =============================================================================
#  Integration test for ubuntu-no-telemetry.sh
#
#  It REALLY removes packages, so it only runs inside a throwaway container:
#
#    docker run --rm -v "$PWD":/src:ro ubuntu:26.04 bash /src/tests/container-test.sh
#
#  Covers: --check, --dry-run, interactive prompts, a full --yes run,
#  idempotency, defaults for new users, and --restore.
# =============================================================================

set -uo pipefail

SCRIPT=${SCRIPT:-/src/ubuntu-no-telemetry.sh}
PASS=0
FAIL=0

if [[ ! -f /.dockerenv && ! -f /run/.containerenv ]]; then
    echo "Refusing to run outside a container: this test removes system packages." >&2
    exit 1
fi
[[ $EUID -eq 0 ]] || { echo "Run as root inside the container." >&2; exit 1; }

# ── helpers ──────────────────────────────────────────────────────────────────
pass()    { PASS=$((PASS + 1)); printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail()    { FAIL=$((FAIL + 1)); printf '  \033[31mFAIL\033[0m %s\n' "$*"; }
section() { printf '\n\033[1m== %s ==\033[0m\n' "$*"; }
check()     { local d=$1; shift; if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi; }
check_not() { local d=$1; shift; if "$@" >/dev/null 2>&1; then fail "$d"; else pass "$d"; fi; }
expect_eq() { if [[ $2 == "$3" ]]; then pass "$1"; else fail "$1 (expected '$3', got '$2')"; fi; }

installed()   { [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) == installed ]]; }
home_of()     { getent passwd "$1" | cut -d: -f6; }
as()          { local u=$1; shift; runuser -u "$u" -- env -i HOME="$(home_of "$u")" PATH=/usr/bin:/bin "$@"; }
gs_get()      { as "$1" dbus-run-session -- gsettings get "$2" "$3" 2>/dev/null; }
gs_set()      { as "$1" dbus-run-session -- gsettings set "$2" "$3" "$4"; }
userdb_read() { as "$1" env DCONF_PROFILE=/tmp/userdb.profile dconf read "$2" 2>/dev/null; }
run_script()  { bash "$SCRIPT" --no-color "$@"; }
indent()      { sed "s/^/    | /"; }
masked()      { [[ $(systemctl "$@" 2>/dev/null) == masked* ]]; }

TELEMETRY=(apport whoopsie popularity-contest ubuntu-report ubuntu-insights zeitgeist-core)

# ── setup ────────────────────────────────────────────────────────────────────
section "Setup"
export DEBIAN_FRONTEND=noninteractive
if [[ ${SKIP_SETUP:-0} != 1 ]]; then
    apt-get update -qq >/dev/null
    apt-get install -y -qq --no-install-recommends \
        "${TELEMETRY[@]}" network-manager network-manager-config-connectivity-ubuntu \
        ubuntu-pro-client motd-news-config dconf-cli dconf-gsettings-backend dbus \
        libglib2.0-bin gsettings-desktop-schemas python3 systemd geoclue-2.0 >/dev/null 2>&1 \
        || { echo "package installation failed" >&2; exit 1; }
fi
id ubuntu >/dev/null 2>&1 || useradd -m -u 1000 -s /bin/bash ubuntu
id alice  >/dev/null 2>&1 || useradd -m -u 1001 -s /bin/bash alice
printf 'user-db:user\n' >/tmp/userdb.profile
chmod 644 /tmp/userdb.profile

sed -i 's/^PARTICIPATE=.*/PARTICIPATE="yes"/' /etc/popularity-contest.conf
gs_set alice org.gnome.desktop.privacy remember-app-usage true   # alice changed this herself
mkdir -p /etc/firefox/policies
printf '{"policies": {"DisableAppUpdate": true}}\n' >/etc/firefox/policies/policies.json
cp /etc/firefox/policies/policies.json /tmp/policies.orig
mkdir -p "$(home_of alice)/.cache/ubuntu-insights" && touch "$(home_of alice)/.cache/ubuntu-insights/report.json"
chown -R alice: "$(home_of alice)/.cache"
mkdir -p /var/crash && touch /var/crash/test.crash
for p in "${TELEMETRY[@]}"; do check "precondition: $p installed" installed "$p"; done

# ── CLI basics ───────────────────────────────────────────────────────────────
section "CLI"
check     "--help exits 0"               run_script --help
check     "--version exits 0"            run_script --version
check     "--list exits 0"               run_script --list
check_not "unknown option is rejected"   run_script --bogus
check_not "unknown step is rejected"     run_script --only nope --yes
out=$(run_script --only popcon </dev/null 2>&1); rc=$?
expect_eq "no terminal and no --yes is refused" "$rc" 1
check "…with a helpful message" grep -q -- "--yes" <<<"$out"

# ── check (before) ───────────────────────────────────────────────────────────
section "--check before"
out=$(run_script --check 2>&1); rc=$?
expect_eq "--check exits 2 when telemetry is present" "$rc" 2
check "--check reports Ubuntu Insights" grep -q "Ubuntu Insights.*installed" <<<"$out"
check "--check reports connectivity check on" grep -q "Connectivity check.*on" <<<"$out"
out=$(runuser -u ubuntu -- bash "$SCRIPT" --no-color --check 2>&1); rc=$?
expect_eq "--check works without root" "$rc" 2

# ── dry run ──────────────────────────────────────────────────────────────────
section "--dry-run"
touch /tmp/marker
sleep 1
out=$(run_script --dry-run --yes 2>&1); rc=$?
expect_eq "--dry-run exits 0" "$rc" 0
check "--dry-run prints planned commands" grep -q "would run" <<<"$out"
changed=$(find /etc /home /var/lib/ubuntu-no-telemetry /var/crash -newer /tmp/marker 2>/dev/null | head -5)
expect_eq "--dry-run changes no files" "$changed" ""
for p in "${TELEMETRY[@]}"; do check "--dry-run kept $p" installed "$p"; done

# ── interactive prompts (through a pseudo-terminal) ──────────────────────────
section "Interactive"
out=$(printf '\ns\n' | script -qec "bash $SCRIPT --no-color --only popcon" /dev/null 2>&1)
check "answering 's' skips the step"       grep -q "Skipped" <<<"$out"
check "…and popcon stays installed"         installed popularity-contest
out=$(printf '\nq\n' | script -qec "bash $SCRIPT --no-color --only popcon,zeitgeist" /dev/null 2>&1)
check "answering 'q' stops"                 grep -q "not run" <<<"$out"
check "…and zeitgeist stays installed"      installed zeitgeist-core

# ── full run ─────────────────────────────────────────────────────────────────
section "Full run (--yes)"
out=$(run_script --yes 2>&1); rc=$?
indent <<<"$out" | tail -n 30
expect_eq "full run exits 0" "$rc" 0
for p in "${TELEMETRY[@]}"; do check_not "$p removed" installed "$p"; done
check     "apt pin blocks apport"         bash -c "apt-cache policy apport | grep -q 'Candidate: (none)'"
check     "NM connectivity check off"     bash -c "NetworkManager --print-config | grep -qx 'enabled=false'"
check     "pro apt_news off"              bash -c "pro config show | grep -Eiq '^apt_news +false'"
check     "motd-news disabled"            grep -qx 'ENABLED=0' /etc/default/motd-news
check_not "50-motd-news not executable"   test -x /etc/update-motd.d/50-motd-news
check     "…kept by dpkg-statoverride"    dpkg-statoverride --list /etc/update-motd.d/50-motd-news
check     "insights user timer masked"    masked --global is-enabled ubuntu-insights-upload.timer
check     "geoclue masked"                masked is-enabled geoclue.service
check     "apt-news.service masked"       masked is-enabled apt-news.service
check_not "insights reports deleted"      test -e "$(home_of alice)/.cache/ubuntu-insights"
check_not "crash reports deleted"         test -e /var/crash/test.crash
expect_eq "alice: remember-app-usage off"  "$(gs_get alice org.gnome.desktop.privacy remember-app-usage)" false
expect_eq "ubuntu: location off"           "$(gs_get ubuntu org.gnome.system.location enabled)" false
expect_eq "ubuntu: tech problem reports off" "$(gs_get ubuntu org.gnome.desktop.privacy report-technical-problems)" false
useradd -m -u 1002 -s /bin/bash bob
expect_eq "new user bob gets private defaults" "$(gs_get bob org.gnome.desktop.privacy remember-app-usage)" false
check "Firefox policy disables telemetry" python3 -c 'import json,sys; p=json.load(open("/etc/firefox/policies/policies.json"))["policies"]; sys.exit(0 if p["DisableTelemetry"] and p["DisableFirefoxStudies"] else 1)'
check "Firefox policy keeps existing policies" python3 -c 'import json,sys; sys.exit(0 if json.load(open("/etc/firefox/policies/policies.json"))["policies"]["DisableAppUpdate"] else 1)'

out=$(run_script --check 2>&1); rc=$?
expect_eq "--check exits 0 afterwards" "$rc" 0
[[ $rc -eq 0 ]] || indent <<<"$out"

section "Second run (idempotent)"
out=$(run_script --yes 2>&1); rc=$?
expect_eq "second run exits 0" "$rc" 0
check "second run finds nothing to remove" grep -q "Not installed: ubuntu-insights" <<<"$out"

# ── restore ──────────────────────────────────────────────────────────────────
section "--restore"
out=$(run_script --restore --yes 2>&1); rc=$?
indent <<<"$out" | tail -n 15
expect_eq "restore exits 0" "$rc" 0
for p in "${TELEMETRY[@]}"; do check "$p reinstalled" installed "$p"; done
check_not "pin file removed"               test -e /etc/apt/preferences.d/ubuntu-no-telemetry.pref
check_not "NM override removed"            test -e /etc/NetworkManager/conf.d/99-ubuntu-no-telemetry.conf
check_not "dconf defaults removed"         test -e /etc/dconf/db/local.d/00-ubuntu-no-telemetry
check     "pro apt_news back on"           bash -c "pro config show | grep -Eiq '^apt_news +true'"
check     "motd-news re-enabled"           grep -qx 'ENABLED=1' /etc/default/motd-news
check     "50-motd-news executable again"  test -x /etc/update-motd.d/50-motd-news
check_not "statoverride removed"           dpkg-statoverride --list /etc/update-motd.d/50-motd-news
check     "popcon setting restored"        grep -qx 'PARTICIPATE="yes"' /etc/popularity-contest.conf
check     "Firefox policies restored"      cmp -s /etc/firefox/policies/policies.json /tmp/policies.orig
check_not "insights timer unmasked"        masked --global is-enabled ubuntu-insights-upload.timer
check_not "geoclue unmasked"               masked is-enabled geoclue.service
expect_eq "alice keeps her own value"      "$(gs_get alice org.gnome.desktop.privacy remember-app-usage)" true
expect_eq "ubuntu's value is reset"        "$(userdb_read ubuntu /org/gnome/system/location/enabled)" ""
check_not "state file archived"            test -e /var/lib/ubuntu-no-telemetry/state
out=$(run_script --check 2>&1); rc=$?
expect_eq "--check exits 2 again" "$rc" 2

# ── metapackages that depend on telemetry (Ubuntu Server depends on apport) ──
section "Metapackage protection"
if apt-get install -y -qq --no-install-recommends ubuntu-server-minimal >/dev/null 2>&1; then
    out=$(run_script --yes --only crash 2>&1); rc=$?
    expect_eq "run with a dependent metapackage exits 0" "$rc" 0
    check "it warns about ubuntu-server-minimal"  grep -q "ubuntu-server-minimal" <<<"$out"
    check "--yes keeps apport"                    installed apport
    check "--yes keeps ubuntu-server-minimal"     installed ubuntu-server-minimal
    printf '\n\ny\n' | script -qec "bash $SCRIPT --no-color --only crash" /dev/null >/dev/null 2>&1
    check_not "answering y removes apport"        installed apport
    orphans=$(apt-get -s autoremove 2>/dev/null | awk '/^Remv/{print $2}' | grep -Ev '^(python3-|libwhoopsie|apport-)' | tr '\n' ' ')
    expect_eq "nothing the server needs is left for autoremove" "$orphans" ""
    run_script --restore --yes >/dev/null 2>&1
    check "restore brings ubuntu-server-minimal back" installed ubuntu-server-minimal
else
    fail "could not install ubuntu-server-minimal"
fi
apt-get purge -y -qq ubuntu-server-minimal >/dev/null 2>&1

# ── the desktop is never removed, whatever the answer ───────────────────────
# Dummy packages stand in for desktop components that depend on telemetry.
make_dummy() {   # make_dummy NAME "Field: value"...
    local name=$1 dir
    shift
    dir=$(mktemp -d)
    mkdir -p "$dir/DEBIAN"
    {
        printf 'Package: %s\nVersion: 99.0\nArchitecture: all\n' "$name"
        printf 'Maintainer: test <test@example.invalid>\nDescription: dummy test package\n'
        printf '%s\n' "$@"
    } >"$dir/DEBIAN/control"
    dpkg-deb --build "$dir" "/tmp/$name.deb" >/dev/null && dpkg -i "/tmp/$name.deb" >/dev/null
}

section "Desktop protection"
make_dummy lightdm "Depends: whoopsie"
out=$(printf '\n\ny\n' | script -qec "bash $SCRIPT --no-color --only crash" /dev/null 2>&1)
check "explains that the desktop is protected" grep -q "part of your desktop" <<<"$out"
check "whoopsie kept even after answering y"   installed whoopsie
check "the desktop package is untouched"       installed lightdm
dpkg --purge lightdm >/dev/null 2>&1
run_script --restore --yes >/dev/null 2>&1

section "Restore never removes packages"
run_script --yes --only popcon >/dev/null 2>&1
make_dummy popcon-blocker "Conflicts: popularity-contest"
out=$(run_script --restore --yes 2>&1); rc=$?
expect_eq "restore reports the problem (exit 1)" "$rc" 1
check     "it says why"                        grep -q "Not reinstalling popularity-contest" <<<"$out"
check     "the conflicting package is kept"    installed popcon-blocker
check_not "popcon was not forced back"         installed popularity-contest
dpkg --purge popcon-blocker >/dev/null 2>&1

section "--remove-snap"
if apt-get install -y -qq --no-install-recommends snapd >/dev/null 2>&1; then
    make_dummy budgie-desktop "Depends: snapd"
    out=$(run_script --yes --only snap --remove-snap 2>&1)
    check "refuses when a desktop package needs snapd" grep -q "Snap was left alone" <<<"$out"
    check "snapd kept"                                 installed snapd
    check "snapd data kept"                            test -d /var/lib/snapd
    dpkg --purge budgie-desktop >/dev/null 2>&1
    make_dummy snap-wrapper-test "Depends: snapd"
    out=$(run_script --yes --only snap --remove-snap 2>&1); rc=$?
    expect_eq "--remove-snap exits 0" "$rc" 0
    check_not "snapd removed"                          installed snapd
    check_not "the wrapper .deb that needs it removed" installed snap-wrapper-test
    check     "snapd blocked by an apt pin" bash -c "apt-cache policy snapd | grep -q 'Candidate: (none)'"
    run_script --restore --yes >/dev/null 2>&1
    check     "restore brings snapd back"              installed snapd
else
    fail "could not install snapd"
fi

# ── result ───────────────────────────────────────────────────────────────────
section "Result"
printf '  %d passed, %d failed\n\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
