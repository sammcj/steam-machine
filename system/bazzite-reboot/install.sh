#!/usr/bin/env bash
# One-click "Reboot to Bazzite" from the Desktop and from Steam (Game Mode).
#
#   ./install.sh              install the socket + service and the shortcuts
#   ./install.sh --boot       restore anything a SteamOS update removed
#   ./install.sh --status     report current state and exit
#   ./install.sh --uninstall
#
# Same design as system/windows-reboot: a deck-only socket starts a root
# oneshot that sets UEFI BootNext and reboots. See README.md.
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

SOCKET=steam-machine-bazzite.socket
SERVICE=steam-machine-bazzite@.service
UNIT_DIR=/etc/systemd/system
DESKTOP_SRC="$REPO_DIR/desktop/reboot-to-bazzite.desktop"
DESKTOP_DESTS=(/home/deck/Desktop/reboot-to-bazzite.desktop
               /home/deck/.local/share/applications/reboot-to-bazzite.desktop)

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
    log "done. Desktop and app-menu shortcut: 'Reboot to Bazzite'"
    log "Steam: Add a Non-Steam Game -> 'Reboot to Bazzite' (or see README)"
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
        local esp
        esp=$(lsblk -nrpo PKNAME,LABEL | awk '$2=="bazzite"{print $1;exit}')
        [[ -n $esp ]] && esp=$(lsblk -nro PARTUUID,PARTTYPE "$esp" | awk '$2=="c12a7328-f81f-11d2-ba4b-00a0c93ec93b"{print $1;exit}')
        printf '%-34s %s\n' "Bazzite boot entry" \
            "$(awk -v g="$esp" 'g != "" && index(tolower($0), g) && tolower($0) ~ /shimx64/ {print substr($0, 1, 8); f=1; exit} END {if (!f) print "NONE"}' < <(efibootmgr))"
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
