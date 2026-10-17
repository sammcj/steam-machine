#!/usr/bin/env bash
# One-click "Reboot to Windows" from the Desktop and from Steam (Game Mode).
#
#   ./install.sh              install the socket + service and the shortcuts
#   ./install.sh --boot       restore anything a SteamOS update removed
#   ./install.sh --status     report current state and exit
#   ./install.sh --uninstall
#
# ---------------------------------------------------------------------------
# HOW IT WORKS
#
# Setting UEFI BootNext needs root, and Game Mode has no way to show a sudo
# askpass dialog. So a root-owned socket-activated unit does the privileged
# part: connecting to /run/steam-machine-windows.sock (mode 0600, owner deck)
# starts steam-machine-windows@.service, which sets BootNext to the firmware's
# "Windows Boot Manager" entry and reboots. bin/reboot-to-windows is the client.
#
# BootNext rather than GRUB's next_entry: the firmware consumes it on the next
# boot, so Windows boots once and every boot after that is SteamOS again, and
# it does not depend on GRUB or custom.cfg at all. GRUB's next_entry was tried
# for the kernel subsystem and did not take on this ESP (see
# hardware/kernel/grub/custom.cfg.in).
#
# WHAT IT COSTS
#
# Any process running as deck can reboot the machine into Windows, without a
# password. Accepted deliberately: it is a single-user console, and the action
# is a reboot, not code execution as root. The service runs only inline,
# root-owned logic from /etc; it never execs anything from this deck-owned repo.
#
# PERSISTENCE
#
# *.socket, *.service and *.wants/** under /etc/systemd/system are all on
# Valve's default keep list, so no atomic-update.conf.d entry is needed.
# --boot still restores the files by content, like every other subsystem.
# ---------------------------------------------------------------------------
set -euo pipefail

_lib() {
    local d; d=$(readlink -f "${BASH_SOURCE[0]}"); d=${d%/*}
    while [[ $d != / ]]; do
        [[ -r $d/lib/elevate.sh ]] && { printf '%s\n' "$d/lib/elevate.sh"; return 0; }
        d=${d%/*}
    done
    return 1
}
_l=$(_lib) && source "$_l"

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

SOCKET=steam-machine-windows.socket
SERVICE=steam-machine-windows@.service
UNIT_DIR=/etc/systemd/system
DESKTOP_SRC="$REPO_DIR/desktop/reboot-to-windows.desktop"
DESKTOP_DESTS=(/home/deck/Desktop/reboot-to-windows.desktop
               /home/deck/.local/share/applications/reboot-to-windows.desktop)

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

# Returns 0 when something had to be (re)installed.
ensure_units() {
    local u changed=1
    for u in "$SOCKET" "$SERVICE"; do
        if ! cmp -s "$REPO_DIR/systemd/$u" "$UNIT_DIR/$u"; then
            install -Dm644 "$REPO_DIR/systemd/$u" "$UNIT_DIR/$u"
            warn "restored $UNIT_DIR/$u (was missing or modified)"
            changed=0
        fi
    done
    return $changed
}

# Shortcuts live in /home, so an OS update cannot remove them; written as deck.
ensure_shortcuts() {
    local d
    for d in "${DESKTOP_DESTS[@]}"; do
        cmp -s "$DESKTOP_SRC" "$d" && continue
        install -D -o deck -g deck -m755 "$DESKTOP_SRC" "$d"
        log "installed $d"
    done
}

do_install() {
    need_root
    ensure_units || true
    systemctl daemon-reload
    systemctl enable "$SOCKET" >/dev/null 2>&1 || warn "could not enable $SOCKET"
    # Restart, not start: picks up a changed socket file on a re-install.
    systemctl restart "$SOCKET" || die "could not start $SOCKET"
    ensure_shortcuts
    log "done. Desktop and app-menu shortcut: 'Reboot to Windows'"
    log "Steam: Add a Non-Steam Game -> 'Reboot to Windows' (or see README)"
}

do_boot() {
    need_root --boot
    if ensure_units; then
        systemctl daemon-reload
        systemctl enable "$SOCKET" >/dev/null 2>&1 || true
        # --no-block under systemd: never a blocking start from a unit's ExecStart.
        if [[ -n ${INVOCATION_ID:-} ]]; then
            systemctl --no-block restart "$SOCKET"
        else
            systemctl restart "$SOCKET"
        fi
    fi
    ensure_shortcuts
}

do_status() {
    elevate --status || true    # best effort: firmware lines need root
    local u
    for u in "$SOCKET" "$SERVICE"; do
        printf '%-34s %s\n' "$u" "$(cmp -s "$REPO_DIR/systemd/$u" "$UNIT_DIR/$u" && echo installed || echo 'MISSING or modified')"
    done
    printf '%-34s %s\n' "socket enabled / active" "$(systemctl is-enabled "$SOCKET" 2>/dev/null || echo no) / $(systemctl is-active "$SOCKET" 2>/dev/null || echo no)"
    for u in "${DESKTOP_DESTS[@]}"; do
        printf '%-34s %s\n' "${u##*/} (${u%/*})" "$(cmp -s "$DESKTOP_SRC" "$u" && echo yes || echo NO)"
    done
    if [[ $EUID -eq 0 ]]; then
        printf '%-34s %s\n' "Windows Boot Manager entry" \
            "$(efibootmgr | grep -E -m1 '^Boot[0-9A-Fa-f]{4}[*]? Windows Boot Manager' | cut -c1-8 || echo NONE)"
        printf '%-34s %s\n' "BootNext pending" "$(efibootmgr | sed -n 's/^BootNext: //p' | grep . || echo none)"
    fi
}

do_uninstall() {
    need_root --uninstall
    systemctl disable --now "$SOCKET" >/dev/null 2>&1 || true
    rm -f "$UNIT_DIR/$SOCKET" "$UNIT_DIR/$SERVICE"
    systemctl daemon-reload
    rm -f "${DESKTOP_DESTS[@]}"
    log "removed. Remove the Steam shortcut from the library by hand."
}

case "${1:-}" in
    "")          do_install ;;
    --boot)      do_boot ;;
    --status)    do_status ;;
    --uninstall) do_uninstall ;;
    *)           die "unknown option: $1" ;;
esac
