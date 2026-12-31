#!/usr/bin/env bash
#
# install.sh — one-key driver deployment for the Validity 138a:0094 fingerprint
# reader. Generic: it does not assume a particular user name or desktop setup.
#
# Supports:
#   - Fedora Silverblue / Kinoite / any rpm-ostree system (override replace)
#   - Plain Fedora / dnf-based systems (install local RPM)
#
# Atomic-system safety rules this script follows:
#   * On ostree systems the driver is deployed ONLY as `rpm-ostree override
#     replace` of the patched RPM — the single local override. `rpm-ostree
#     install` (layered packages) is never used.
#   * Before any rpm-ostree mutation the script requires a healthy second
#     (rollback) deployment and an idle ostree state, so a bad staged
#     deployment cannot be left behind.
#   * Rules are installed under /etc only (/etc/polkit-1/rules.d,
#     /etc/udev/rules.d); nothing is written to /usr and no persistent
#     usroverlay is created.
#   * PAM integration is performed only through `authselect enable-feature
#     with-fingerprint`; the core /etc/pam.d stack, fstab and bootloader are
#     never touched directly.
#   * This script never reboots, shuts down, or halts the machine. On ostree
#     systems the staged deployment activates only after the user's own manual
#     restart.
#
# Installs:
#   - patched libfprint RPM (VFS0090 driver for 138a:0094)
#   - generic polkit rule (active local session may enroll/verify)
#   - fixed udev rules (uaccess instead of the missing plugdev group)
#
# Usage:
#   sudo ./install.sh                 install (default)
#   sudo ./install.sh --uninstall     roll back driver + remove rules (+ PAM)
#   sudo ./install.sh --rollback      alias for --uninstall
#   sudo ./install.sh --dry-run       print actions, change nothing
#   sudo ./install.sh --enable-pam    also enable the fprintd PAM feature
#   ./install.sh --help
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RPM_DIR="$SCRIPT_DIR/rpm"
UDEV_RULE_DIR="$SCRIPT_DIR/rules/udev"
PK_RULE_DIR="$SCRIPT_DIR/rules/polkit"

POLKIT_RULE_NAME="40-fprint-active-session.rules"
UDEV_RULES=(
    "60-libfprint-2-vfs0090.rules"
    "99-validity-0094-no-autosuspend.rules"
)

# The prebuilt RPM is distributed as base64 text (rpm/<name>.rpm.b64) so the
# repository stays clone-friendly on any transport; it is decoded and
# SHA-256-verified on first install.
RPM_NAME="libfprint-1.94.100-2.fc44.vfs0090.x86_64.rpm"
RPM_SHA256="fa6713a2ad6a8a352851f62ed26fb60ca9077ffa52f41704836e1c11977357b0"

MODE="install"
DRY_RUN=0
ENABLE_PAM=0

log()  { echo "==> $*"; }
warn() { echo "!!  $*" >&2; }
die()  { echo "xx  $*" >&2; exit 1; }

usage() {
    sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//'
}

# Run a command, or print it under --dry-run.
run() {
    if [ "$DRY_RUN" -eq 1 ]; then
        echo "    [dry-run] $*"
    else
        "$@"
    fi
}

detect_ostree() {
    # /run/ostree-booted is the systemd marker for an ostree-booted system.
    if [ -e /run/ostree-booted ]; then
        return 0
    fi
    if command -v rpm-ostree >/dev/null 2>&1; then
        return 0
    fi
    return 1
}

find_rpm() {
    local rpm="$RPM_DIR/$RPM_NAME"
    if [ ! -f "$rpm" ] && [ -f "$rpm.b64" ]; then
        # Decode the bundled base64 artifact (messages to stderr: stdout is
        # captured by the caller as the RPM path).
        echo "==> Decoding bundled base64 RPM: $RPM_NAME.b64" >&2
        if [ "$DRY_RUN" -eq 1 ]; then
            echo "    [dry-run] base64 -d $rpm.b64 > $rpm" >&2
        else
            base64 -d "$rpm.b64" > "$rpm"
        fi
    fi
    if [ ! -f "$rpm" ]; then
        die "No patched libfprint RPM in $RPM_DIR (expected $RPM_NAME or $RPM_NAME.b64)."
    fi
    if [ "$DRY_RUN" -eq 0 ]; then
        local sum
        sum="$(sha256sum "$rpm" | awk '{print $1}')"
        if [ "$sum" != "$RPM_SHA256" ]; then
            die "RPM SHA-256 mismatch (got $sum, expected $RPM_SHA256)."
        fi
    fi
    echo "$rpm"
}

require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        die "This operation needs root. Re-run with sudo."
    fi
}

# ---- ostree health preflight ------------------------------------------------

ostree_deployment_count() {
    rpm-ostree status --json 2>/dev/null | grep -o '"checksum"' | wc -l | tr -d ' '
}

ostree_state_idle() {
    rpm-ostree status 2>/dev/null | grep -q 'State: idle'
}

# Refuse to mutate ostree unless a second rollback deployment exists and there
# is no pending staged deployment we would stack on top of. The checks are
# read-only, so they also run under --dry-run to validate against the real host.
ostree_preflight() {
    local n
    n="$(ostree_deployment_count)"
    if [ "${n:-0}" -lt 2 ]; then
        die "rpm-ostree has only ${n:-0} deployment(s). A second (rollback)" \
            "deployment is required before changing overrides; aborting to" \
            "protect rollback."
    fi
    if ! ostree_state_idle; then
        die "rpm-ostree State is not idle (a staged/pending deployment exists)." \
            "Finish or discard it before applying this override."
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
        echo "    [dry-run] preflight OK: ${n} deployments, State: idle"
    fi
}

print_ostree_rollback() {
    log "If the staged deployment misbehaves, roll back with:"
    echo "    rpm-ostree override reset libfprint"
    echo "    rpm-ostree rollback"
    echo "    or pick the older deployment in the boot menu."
}

# ---- rule installation (/etc only) -------------------------------------------

install_polkit_rule() {
    log "Installing generic polkit rule to /etc:"
    local src="$PK_RULE_DIR/$POLKIT_RULE_NAME"
    local dst="/etc/polkit-1/rules.d/$POLKIT_RULE_NAME"
    [ -f "$src" ] || die "Missing $src"
    echo "    $dst"
    if [ "$DRY_RUN" -eq 0 ]; then
        install -m 0644 -o root -g root "$src" "$dst"
    fi
    # polkit reloads rules lazily on the next check; no daemon restart needed.
}

install_udev_rules() {
    log "Installing udev rules to /etc:"
    local src dst
    for name in "${UDEV_RULES[@]}"; do
        src="$UDEV_RULE_DIR/$name"
        dst="/etc/udev/rules.d/$name"
        [ -f "$src" ] || die "Missing $src"
        echo "    $dst"
        if [ "$DRY_RUN" -eq 0 ]; then
            install -m 0644 -o root -g root "$src" "$dst"
        fi
    done
    if [ "$DRY_RUN" -eq 0 ]; then
        udevadm control --reload || warn "udevadm reload failed (continuing)."
        udevadm trigger --subsystem-match=usb --attr-match=idVendor=138a || true
    else
        echo "    [dry-run] udevadm control --reload"
        echo "    [dry-run] udevadm trigger --subsystem-match=usb --attr-match=idVendor=138a"
    fi
}

restart_fprintd() {
    if [ "$DRY_RUN" -eq 1 ]; then
        echo "    [dry-run] systemctl restart fprintd"
        return
    fi
    if command -v systemctl >/dev/null 2>&1; then
        systemctl restart fprintd || warn "Could not restart fprintd (continuing)."
    fi
}

# ---- driver install --------------------------------------------------------

install_ostree() {
    local rpm="$1"
    log "Detected rpm-ostree (Silverblue/Kinoite/...)."
    ostree_preflight
    log "Applying the single local override (override-replace) for patched libfprint:"
    echo "    $rpm"
    if [ "$DRY_RUN" -eq 0 ]; then
        rpm-ostree override replace "$rpm"
    else
        echo "    [dry-run] rpm-ostree override replace $rpm"
    fi
    log "No layered package (rpm-ostree install) is added; this override is"
    log "the only local change to the base image."
    log "The replacement is staged as a new deployment and activates after your"
    log "own manual restart; this script does not reboot."
    print_ostree_rollback
}

install_dnf() {
    local rpm="$1"
    log "Detected dnf-based system."
    log "Installing patched libfprint RPM:"
    echo "    $rpm"
    if [ "$DRY_RUN" -eq 0 ]; then
        dnf install -y "$rpm"
    else
        echo "    [dry-run] dnf install -y $rpm"
    fi
}

# ---- PAM (authselect only) -------------------------------------------------

pam_feature_enabled() {
    command -v authselect >/dev/null 2>&1 && \
        authselect current 2>/dev/null | grep -q 'with-fingerprint'
}

enable_pam() {
    if [ "$ENABLE_PAM" -eq 0 ]; then
        return
    fi
    log "Enabling fprintd PAM feature via authselect..."
    if command -v authselect >/dev/null 2>&1; then
        if [ "$DRY_RUN" -eq 0 ]; then
            authselect enable-feature with-fingerprint
            authselect apply-changes
        else
            echo "    [dry-run] authselect enable-feature with-fingerprint"
            echo "    [dry-run] authselect apply-changes"
        fi
    else
        warn "authselect not found; configure PAM manually (see README)."
    fi
}

disable_pam() {
    if ! command -v authselect >/dev/null 2>&1; then
        return
    fi
    if pam_feature_enabled; then
        log "Disabling fprintd PAM feature via authselect..."
        if [ "$DRY_RUN" -eq 0 ]; then
            authselect disable-feature with-fingerprint
            authselect apply-changes
        else
            echo "    [dry-run] authselect disable-feature with-fingerprint"
            echo "    [dry-run] authselect apply-changes"
        fi
    else
        log "fprintd PAM feature not enabled; leaving authselect as-is."
    fi
}

do_install() {
    require_root
    local rpm
    rpm="$(find_rpm)"

    log "Installing fp0094 driver stack (dry-run=$DRY_RUN)..."
    if detect_ostree; then
        install_ostree "$rpm"
    else
        install_dnf "$rpm"
    fi

    install_polkit_rule
    install_udev_rules
    enable_pam
    restart_fprintd

    log "Done. Verify with: fprintd-list \"\$USER\""
    log "Then enroll a finger from your graphical session: fprintd-enroll"
}

# ---- uninstall -------------------------------------------------------------

remove_polkit_rule() {
    local dst="/etc/polkit-1/rules.d/$POLKIT_RULE_NAME"
    if [ -e "$dst" ]; then
        log "Removing polkit rule: $dst"
        run rm -f "$dst"
    else
        log "No polkit rule installed at $dst."
    fi
}

remove_udev_rules() {
    local dst
    for name in "${UDEV_RULES[@]}"; do
        dst="/etc/udev/rules.d/$name"
        if [ -e "$dst" ]; then
            log "Removing udev rule: $dst"
            run rm -f "$dst"
        fi
    done
    if [ "$DRY_RUN" -eq 0 ]; then
        udevadm control --reload || true
    else
        echo "    [dry-run] udevadm control --reload"
    fi
}

uninstall_ostree() {
    log "Detected rpm-ostree: resetting the libfprint override."
    ostree_preflight
    if [ "$DRY_RUN" -eq 0 ]; then
        rpm-ostree override reset libfprint
    else
        echo "    [dry-run] rpm-ostree override reset libfprint"
    fi
    log "The stock libfprint returns after your own manual restart."
    print_ostree_rollback
}

uninstall_dnf() {
    log "Detected dnf-based system: restoring the stock libfprint."
    if [ "$DRY_RUN" -eq 0 ]; then
        if ! dnf downgrade -y libfprint; then
            warn "dnf downgrade failed; trying reinstall of stock libfprint."
            dnf reinstall -y libfprint
        fi
    else
        echo "    [dry-run] dnf downgrade -y libfprint  (fallback: dnf reinstall -y libfprint)"
    fi
}

do_uninstall() {
    require_root
    log "Uninstalling / rolling back fp0094 driver stack (dry-run=$DRY_RUN)..."

    remove_polkit_rule
    remove_udev_rules

    if detect_ostree; then
        uninstall_ostree
    else
        uninstall_dnf
    fi

    disable_pam
    restart_fprintd
    log "Done. The patched driver, local rules and PAM feature are removed."
}

# ---- argument parsing ------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --uninstall|--rollback|--remove)
            MODE="uninstall" ;;
        --dry-run)
            DRY_RUN=1 ;;
        --enable-pam)
            ENABLE_PAM=1 ;;
        --help|-h)
            usage; exit 0 ;;
        *)
            die "Unknown argument: $1 (see --help)" ;;
    esac
    shift
done

if [ "$MODE" = "uninstall" ]; then
    do_uninstall
else
    do_install
fi
