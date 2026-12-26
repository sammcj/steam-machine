#!/usr/bin/env bash
# "Set Default Boot" shortcuts for Windows and Linux (SteamOS).
#
#   ./install.sh              install the sockets + services and the shortcuts
#   ./install.sh --boot       restore anything a SteamOS update removed
#   ./install.sh --status     report current state and exit
#   ./install.sh --uninstall
#
# Same design as system/windows-reboot: a deck-only socket starts a root
# oneshot, here reordering UEFI BootOrder without rebooting. See README.md.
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

SOCKETS=(steam-machine-default-windows.socket steam-machine-default-steamos.socket)
SERVICES=(steam-machine-default-windows@.service steam-machine-default-steamos@.service)
UNIT_DIR=/etc/systemd/system
DESKTOP_FILES=(default-boot-windows.desktop default-boot-steamos.desktop)
DESKTOP_DIRS=(/home/deck/Desktop /home/deck/.local/share/applications)

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

# Returns 0 when something had to be (re)installed.
ensure_units() {
    local u changed=1
    for u in "${SOCKETS[@]}" "${SERVICES[@]}"; do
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
    local d f
    for d in "${DESKTOP_DIRS[@]}"; do
        for f in "${DESKTOP_FILES[@]}"; do
            cmp -s "$REPO_DIR/desktop/$f" "$d/$f" && continue
            install -D -o deck -g deck -m755 "$REPO_DIR/desktop/$f" "$d/$f"
            log "installed $d/$f"
        done
    done
}

do_install() {
    need_root
    ensure_units || true
    systemctl daemon-reload
    systemctl enable "${SOCKETS[@]}" >/dev/null 2>&1 || warn "could not enable the sockets"
    # Restart, not start: picks up a changed socket file on a re-install.
    systemctl restart "${SOCKETS[@]}" || die "could not start the sockets"
    ensure_shortcuts
    log "done. Desktop and app-menu shortcuts: 'Set Default Boot: ...'"
}

do_boot() {
    need_root --boot
    if ensure_units; then
        systemctl daemon-reload
        systemctl enable "${SOCKETS[@]}" >/dev/null 2>&1 || true
        # --no-block under systemd: never a blocking start from a unit's ExecStart.
        if [[ -n ${INVOCATION_ID:-} ]]; then
            systemctl --no-block restart "${SOCKETS[@]}"
        else
            systemctl restart "${SOCKETS[@]}"
        fi
    fi
    ensure_shortcuts
}

do_status() {
    elevate --status || true    # best effort: firmware lines need root
    local u
    for u in "${SOCKETS[@]}" "${SERVICES[@]}"; do
        printf '%-42s %s\n' "$u" "$(cmp -s "$REPO_DIR/systemd/$u" "$UNIT_DIR/$u" && echo installed || echo 'MISSING or modified')"
    done
    for u in "${SOCKETS[@]}"; do
        printf '%-42s %s\n' "$u" "$(systemctl is-enabled "$u" 2>/dev/null || echo no) / $(systemctl is-active "$u" 2>/dev/null || echo no)"
    done
    local d
    for d in "${DESKTOP_DIRS[@]}"; do
        for u in "${DESKTOP_FILES[@]}"; do
            printf '%-42s %s\n' "$u" "$(cmp -s "$REPO_DIR/desktop/$u" "$d/$u" && echo "yes ($d)" || echo "NO ($d)")"
        done
    done
    if [[ $EUID -eq 0 ]]; then
        local first
        first=$(efibootmgr | sed -n 's/^BootOrder: \([^,]*\).*/\1/p')
        printf '%-42s %s\n' "current default" "$(efibootmgr | grep "^Boot$first" | cut -f1 || echo unknown)"
    fi
}

do_uninstall() {
    need_root --uninstall
    systemctl disable --now "${SOCKETS[@]}" >/dev/null 2>&1 || true
    local u d
    for u in "${SOCKETS[@]}" "${SERVICES[@]}"; do rm -f "$UNIT_DIR/$u"; done
    systemctl daemon-reload
    for d in "${DESKTOP_DIRS[@]}"; do
        for u in "${DESKTOP_FILES[@]}"; do rm -f "$d/$u"; done
    done
    log "removed"
}

case "${1:-}" in
    "")          do_install ;;
    --boot)      do_boot ;;
    --status)    do_status ;;
    --uninstall) do_uninstall ;;
    *)           die "unknown option: $1" ;;
esac
