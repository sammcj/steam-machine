#!/usr/bin/env bash
# RustDesk on Bazzite: LAN-only, unattended, Desktop Mode only.
# Port of system/rustdesk (SteamOS). See README.md.
#
#   sudo ./install.sh              layer the RPM if needed (then reboot and re-run), install units/rules/helpers, write config
#   sudo ./install.sh --password   set the permanent password (needs Desktop Mode active)
#        ./install.sh --status
#   sudo ./install.sh --uninstall  remove our files and the layered RPM (reboot to finish)
#   (--prestart is run by rustdesk.service's ExecStartPre from the installed copy)
set -euo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
HERE="${SELF%/*}"

VERSION="1.5.3"
RPM="rustdesk-${VERSION}-0.x86_64.rpm"
URL="https://github.com/rustdesk/rustdesk/releases/download/${VERSION}/${RPM}"
# GitHub's own asset digest, recorded 2026-12-04.
SHA256="bd5d036392ba6197ece89232c52e71c570e1160f9ac3c1a895c8383ac5911c70"

# The desktop user: Bazzite's first user, UID 1000.
USER_NAME="$(getent passwd 1000 | cut -d: -f1)"
USER_HOME="$(getent passwd 1000 | cut -d: -f6)"
[[ -n $USER_NAME && -n $USER_HOME ]] || { echo "no UID 1000 user" >&2; exit 1; }
CACHE_DIR="$USER_HOME/.cache/steam-machine-rustdesk"

PORT="21118"
UNIT="rustdesk.service"
UNIT_DEST="/etc/systemd/system/$UNIT"
POLKIT_RULE="/etc/polkit-1/rules.d/60-steam-machine-rustdesk.rules"
LIBEXEC="/usr/local/libexec/steam-machine-rustdesk"
GATE="$LIBEXEC/rustdesk-in-desktop-mode"
CONF_DEST="/root/.config/rustdesk/RustDesk2.toml"
USER_CONF="$USER_HOME/.config/rustdesk/RustDesk2.toml"
USER_UNIT="rustdesk-desktop-mode.service"
USER_UNIT_DIR="$USER_HOME/.config/systemd/user"
USER_WANTS_LINK="$USER_UNIT_DIR/plasma-workspace.target.wants/$USER_UNIT"

# Running from the repo: template is the SteamOS one. Running installed: it was copied beside us.
if [[ -f $HERE/RustDesk2.toml.template ]]; then
    CONF_TMPL="$HERE/RustDesk2.toml.template"
else
    CONF_TMPL="$HERE/../../system/rustdesk/config/RustDesk2.toml.template"
fi

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }
need_root() { [[ $EUID -eq 0 ]] || die "run with sudo"; }

installed_ok() { [[ -x /usr/share/rustdesk/rustdesk && -e /usr/bin/rustdesk ]]; }

# --- LAN subnets (same derivation as system/rustdesk/install.sh lan_cidrs) ---
# Interface from the default route: the VM's virtio NIC and the real NIC differ.
iface() { ip -o route show default 2>/dev/null | awk '{for (i=1;i<NF;i++) if ($i=="dev") {print $(i+1); exit}}'; }

lan_cidrs() {
    local dev; dev="${RUSTDESK_IFACE:-$(iface)}"
    [[ -n $dev ]] || return 0
    {
        ip -o addr show "$dev" 2>/dev/null | awk '{print $4}'
        ip -o -6 route show dev "$dev" 2>/dev/null | awk '{print $1}'
        ip -o -4 route show dev "$dev" 2>/dev/null | awk '{print $1}'
    } | python3 -I -c '
import sys, ipaddress
seen = []
ula, ll = ipaddress.ip_network("fc00::/7"), ipaddress.ip_network("fe80::/10")
for line in sys.stdin:
    line = line.strip()
    if not line or line == "default":
        continue
    try:
        net = ipaddress.ip_interface(line).network
    except ValueError:
        continue
    if net.num_addresses == 1 or net.network_address.is_loopback:
        continue
    cidr = str(net)
    if net.version == 6:
        cidr = "fc00::/7" if net.subnet_of(ula) else "fe80::/10" if net.subnet_of(ll) else cidr
    if cidr not in seen:
        seen.append(cidr)
print(",".join(seen))
'
}

lan_cidrs_wait() {
    local deadline=$(( SECONDS + ${LAN_WAIT_SECS:-45} )) cidrs
    while :; do
        cidrs="$(lan_cidrs)"
        [[ -n $cidrs ]] && { echo "$cidrs"; return 0; }
        (( SECONDS >= deadline )) && return 0
        sleep 2
    done
}

# --- firewall ----------------------------------------------------------------
# FedoraWorkstation opens 1025-65535/tcp+udp, so 21118 is open to anything that
# can route here without these. Runtime rules, re-applied on every start:
# --permanent would write a zone file that shadows upstream changes to it.
fw_zone() {
    local z dev; dev="$(iface)"
    [[ -n $dev ]] && z="$(firewall-cmd --get-zone-of-interface="$dev" 2>/dev/null || true)"
    [[ -n ${z:-} ]] || z="$(firewall-cmd --get-default-zone 2>/dev/null || echo FedoraWorkstation)"
    echo "$z"
}

remove_firewall() {
    command -v firewall-cmd >/dev/null 2>&1 || return 0
    local zone r rules
    zone="$(fw_zone)"
    rules="$(firewall-cmd --zone="$zone" --list-rich-rules 2>/dev/null || true)"
    while IFS= read -r r; do
        [[ -n $r && $r == *"port=\"$PORT\""* ]] || continue
        firewall-cmd --quiet --zone="$zone" --remove-rich-rule "$r" || true
    done <<< "$rules"
}

apply_firewall() {
    local cidrs="$1" zone c fam
    command -v firewall-cmd >/dev/null 2>&1 || { warn "no firewalld; skipping"; return 0; }
    systemctl is-active --quiet firewalld || { warn "firewalld inactive; skipping"; return 0; }
    zone="$(fw_zone)"
    remove_firewall
    for c in ${cidrs//,/ }; do
        fam=ipv4; [[ $c == *:* ]] && fam=ipv6
        firewall-cmd --quiet --zone="$zone" --add-rich-rule \
            "rule priority=\"-100\" family=\"$fam\" source address=\"$c\" port port=\"$PORT\" protocol=\"tcp\" accept" \
            || warn "could not add accept rule for $c"
    done
    firewall-cmd --quiet --zone="$zone" --add-rich-rule \
        "rule priority=\"0\" port port=\"$PORT\" protocol=\"tcp\" drop" || warn "could not add the drop rule"
    log "firewall: $PORT/tcp restricted to $cidrs (runtime, zone $zone)"
}

# --- config (same merge as system/rustdesk) ----------------------------------
merge_options() {
    python3 -I - "$1" "$2" "$3" <<'PY'
import re, sys, pathlib
dest, cidrs, tmpl = sys.argv[1:4]
wanted = {}
for line in pathlib.Path(tmpl).read_text().splitlines():
    m = re.match(r'^\s*([A-Za-z0-9._-]+)\s*=\s*"(.*)"\s*$', line)
    if m:
        wanted[m.group(1)] = m.group(2).replace("@LAN_CIDRS@", cidrs)
head, opts, in_opts = [], {}, False
p = pathlib.Path(dest)
if p.exists():
    for line in p.read_text().splitlines():
        s = line.strip()
        if s.startswith("["):
            in_opts = (s == "[options]")
            if not in_opts:
                head.append(line)
            continue
        m = re.match(r"^\s*([A-Za-z0-9._-]+)\s*=\s*(.*)$", line)
        if in_opts and m:
            opts[m.group(1)] = m.group(2)
        elif not in_opts:
            head.append(line)
for k, v in wanted.items():
    opts[k] = f"'{v}'"
out = "\n".join(l for l in head if l.strip()) + "\n\n[options]\n"
out += "".join(f"{k} = {v}\n" for k, v in sorted(opts.items()))
p.write_text(out)
PY
}

# Both root's and the user's copy: --server (as the user) syncs its config up to
# root every 0.3 s, so writing root's alone gets overwritten.
write_config() {
    local cidrs="$1" was_active=0
    if [[ ${2:-} != prestart ]] && systemctl is-active --quiet "$UNIT"; then
        was_active=1; systemctl stop "$UNIT"; pkill -f 'rustdesk --server' || true; sleep 1
    fi
    install -d -m700 "${CONF_DEST%/*}"
    merge_options "$CONF_DEST" "$cidrs" "$CONF_TMPL"; chmod 600 "$CONF_DEST"
    install -d -o "$USER_NAME" -g "$USER_NAME" -m700 "${USER_CONF%/*}"
    merge_options "$USER_CONF" "$cidrs" "$CONF_TMPL"
    chown "$USER_NAME:$USER_NAME" "$USER_CONF"; chmod 600 "$USER_CONF"
    log "config: whitelist $cidrs"
    (( was_active )) && systemctl start "$UNIT" || true
}

# --- install pieces ----------------------------------------------------------
fetch_rpm() {
    local p="$CACHE_DIR/$RPM"
    if [[ ! -f $p ]] || ! echo "$SHA256  $p" | sha256sum -c --status; then
        install -d -o "$USER_NAME" -g "$USER_NAME" "$CACHE_DIR"
        log "downloading $RPM"
        curl -fsSL -o "$p.part" "$URL" || die "download failed"
        mv "$p.part" "$p"
        echo "$SHA256  $p" | sha256sum -c --status || die "checksum mismatch on $RPM"
        chown "$USER_NAME:$USER_NAME" "$p"
    fi
    echo "$p"
}

install_helpers() {
    install -d -m755 "$LIBEXEC"
    install -m755 "$SELF" "$LIBEXEC/install.sh"
    install -m755 "$HERE/bin/rustdesk-in-desktop-mode" "$GATE"
    install -m644 "$CONF_TMPL" "$LIBEXEC/RustDesk2.toml.template"
    restorecon -R "$(readlink -f /usr/local)/libexec" 2>/dev/null || true
}

install_etc() {
    install -Dm644 "$HERE/systemd/$UNIT" "$UNIT_DEST"
    sed "s/@USER@/$USER_NAME/" "$HERE/polkit-1/rules.d/60-steam-machine-rustdesk.rules" > "$POLKIT_RULE.tmp"
    install -Dm644 "$POLKIT_RULE.tmp" "$POLKIT_RULE"; rm -f "$POLKIT_RULE.tmp"
    restorecon "$UNIT_DEST" "$POLKIT_RULE" 2>/dev/null || true
    # The RPM's %post runs `systemctl enable rustdesk`. Our unit has no
    # [Install], so remove whatever symlink it left: a boot-time start means
    # RustDesk running in Game Mode.
    local w
    for w in /etc/systemd/system/*.wants/"$UNIT"; do
        [[ -L $w ]] || continue
        rm -f "$w"; log "removed boot-time start $w"
    done
    systemctl daemon-reload
}

install_user_unit() {
    install -d -o "$USER_NAME" -g "$USER_NAME" "$USER_UNIT_DIR" "${USER_WANTS_LINK%/*}"
    install -m644 -o "$USER_NAME" -g "$USER_NAME" "$HERE/systemd/user/$USER_UNIT" "$USER_UNIT_DIR/$USER_UNIT"
    ln -sfn "../$USER_UNIT" "$USER_WANTS_LINK"
    chown -h "$USER_NAME:$USER_NAME" "$USER_WANTS_LINK"
}

# --- modes -------------------------------------------------------------------
do_install() {
    need_root
    [[ -f $CONF_TMPL ]] || die "missing $CONF_TMPL"
    if ! installed_ok; then
        local rc=0; rpm-ostree status --pending-exit-77 >/dev/null || rc=$?
        (( rc == 77 )) && die "an rpm-ostree deployment is already pending: reboot, then re-run"
        local p; p="$(fetch_rpm)"
        log "layering $RPM (rpm-ostree)"
        rpm-ostree install "$p"
        log "staged. Reboot, then re-run this script to finish."
        return 0
    fi
    install_helpers
    install_etc
    install_user_unit
    local cidrs; cidrs="$(lan_cidrs_wait)"
    [[ -n $cidrs ]] || die "could not derive LAN subnets"
    write_config "$cidrs"
    apply_firewall "$cidrs"
    if "$GATE"; then
        systemctl restart "$UNIT" || warn "could not start $UNIT"
    else
        log "not in Desktop Mode: RustDesk starts on the next Desktop Mode login"
    fi
    log "done. Set the password from Desktop Mode: sudo $SELF --password"
}

# ExecStartPre. Never hangs (bounded wait), fails loudly if the binary is gone.
do_prestart() {
    installed_ok || die "rustdesk is not installed (rpm-ostree layering lost?)"
    local cidrs; cidrs="$(lan_cidrs_wait)"
    [[ -n $cidrs ]] || die "could not derive LAN subnets after ${LAN_WAIT_SECS:-45}s"
    write_config "$cidrs" prestart
    apply_firewall "$cidrs"
}

do_password() {
    need_root
    installed_ok || die "rustdesk is not installed"
    systemctl is-active --quiet "$UNIT" || die "$UNIT must be running (Desktop Mode)"
    read -rsp "New RustDesk password: " pw; echo
    [[ -n $pw ]] || die "empty password"
    /usr/bin/rustdesk --password "$pw" || die "rustdesk --password failed"
    log "password set"
}

do_status() {
    local w
    printf '%-28s %s\n' "rpm" "$(rpm -q rustdesk 2>/dev/null || echo 'not installed')"
    printf '%-28s %s\n' "binary" "$(installed_ok && echo ok || echo MISSING)"
    printf '%-28s %s\n' "unit" "$(cmp -s "$HERE/systemd/$UNIT" "$UNIT_DEST" 2>/dev/null && echo ours || { [[ -f $UNIT_DEST ]] && echo 'present (not ours, or running installed copy)' || echo MISSING; })"
    printf '%-28s %s\n' "boot-time start" "$(ls /etc/systemd/system/*.wants/$UNIT 2>/dev/null | tr '\n' ' ' | grep . || echo none)"
    printf '%-28s %s\n' "polkit rule" "$([[ -f $POLKIT_RULE ]] && echo yes || echo NO)"
    printf '%-28s %s\n' "helpers" "$([[ -x $GATE && -x $LIBEXEC/install.sh ]] && ls -Z "$GATE" | cut -d' ' -f1 || echo MISSING)"
    printf '%-28s %s\n' "user unit enabled" "$([[ -L $USER_WANTS_LINK ]] && echo yes || echo NO)"
    printf '%-28s %s\n' "desktop mode now" "$(if "$HERE/bin/rustdesk-in-desktop-mode"; then echo yes; else echo no; fi)"
    printf '%-28s %s\n' "service" "$(systemctl is-active "$UNIT" 2>/dev/null || true)"
    printf '%-28s %s\n' "LAN subnets now" "$(lan_cidrs)"
    if [[ $EUID -eq 0 ]]; then
        for w in "$CONF_DEST" "$USER_CONF"; do
            printf '%-28s %s\n' "whitelist ${w%%/.config*}" "$(grep -m1 '^whitelist' "$w" 2>/dev/null || echo none)"
        done
        printf '%-28s %s\n' "firewall rules ($(fw_zone))" "$(firewall-cmd --zone="$(fw_zone)" --list-rich-rules 2>/dev/null | grep -c "port=\"$PORT\"" || true)"
    fi
    printf '%-28s %s\n' "listening on $PORT" "$([[ -n $(ss -ltnH "sport = :$PORT" 2>/dev/null) ]] && echo yes || echo no)"
}

do_uninstall() {
    need_root
    systemctl stop "$UNIT" 2>/dev/null || true
    remove_firewall
    rm -f "$UNIT_DEST" "$POLKIT_RULE" /etc/systemd/system/*.wants/"$UNIT"
    rm -rf "$LIBEXEC"
    rm -f "$USER_WANTS_LINK" "$USER_UNIT_DIR/$USER_UNIT"
    systemctl daemon-reload
    rpm -q rustdesk >/dev/null 2>&1 && rpm-ostree uninstall rustdesk || true
    log "removed. Reboot to finish removing the layered RPM."
}

case "${1:-}" in
    "")          do_install ;;
    --prestart)  do_prestart ;;
    --password)  do_password ;;
    --status)    do_status ;;
    --uninstall) do_uninstall ;;
    *)           die "unknown option: $1" ;;
esac
