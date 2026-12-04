#!/usr/bin/env bash
# Boot the Bazzite NVMe in a QEMU/KVM VM from SteamOS, for updates and setup
# (not gaming: the VM has a virtual GPU). See README.md.
#
#   ./run.sh                    GTK window, boots to a text console
#   GUI=1 ./run.sh              normal boot (Game Mode: shows nothing on the virtual GPU)
#   GL=1 ./run.sh               normal boot with a 3D (virgl) virtual GPU, for a graphical session.
#                               Uses the Virt-Manager Flatpak's QEMU (org.virt_manager.virt_manager.Extension.Qemu):
#                               Homebrew's QEMU is built without virgl.
#   DISPLAY_MODE=vnc ./run.sh   VNC on 127.0.0.1:5901 instead of a window
#   ./run.sh -snapshot          extra args go to QEMU (-snapshot: discard all writes)
#
# SSH into the VM (once sshd is enabled in Bazzite): ssh -p 2222 <user>@127.0.0.1
# Shut down from inside: sudo poweroff (Bazzite ignores the ACPI power button).
#
# NEVER boot Bazzite natively while this runs, and never run it while any
# Bazzite partition is mounted here: two kernels writing one btrfs corrupts it.
set -euo pipefail

BREW=/home/linuxbrew/.linuxbrew
QEMU=("$BREW/bin/qemu-system-x86_64")
FW=$BREW/share/qemu/edk2-x86_64-code.fd
VARS_TMPL=$BREW/share/qemu/edk2-i386-vars.fd
# Pinned by serial so it can never drift to another drive.
DISK=/dev/disk/by-id/nvme-MiWhole_CT300_1TGB_09F15000000000000038
STATE=/home/deck/.local/share/bazzite-vm
DISPLAY_MODE=${DISPLAY_MODE:-gtk}
GL=${GL:-0}
GUI=${GUI:-$GL}
HERE=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")

die() { printf '[error] %s\n' "$*" >&2; exit 1; }

[[ $EUID -ne 0 ]] || die "run as deck, not root"
[[ -b $DISK ]] || die "$DISK not present"
dev=$(readlink -f "$DISK")
grep -qx bazzite <<<"$(lsblk -nrpo LABEL "$dev")" || die "$dev has no 'bazzite' filesystem, refusing"
mounted=$(lsblk -nrpo MOUNTPOINTS "$dev" | grep . || true)
[[ -z $mounted ]] || die "Bazzite partitions are mounted here ($mounted): unmount first"

mkdir -p "$STATE"
# One VM at a time: a second QEMU on the same disk would corrupt it too.
exec 9>"$STATE/lock"
flock -n 9 || die "already running"

# The device node is root:disk. Hand it to deck for this run only; udev resets
# it on reboot anyway, and it is handed back on exit.
restore() { SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A chown root:disk "$dev" || true; }
if [[ ! -w $dev ]]; then
    SUDO_ASKPASS=/usr/bin/ksshaskpass sudo -A chown deck "$dev" || die "could not get write access to $dev"
    trap restore EXIT
fi

# The VM's own UEFI variable store. Its boot entries live here, not in the
# real firmware, so nothing the VM does touches the machine's NVRAM. Separate
# stores per firmware build: the Flatpak's edk2 is not the Homebrew one.
VARS=$STATE/OVMF_VARS.fd
GPU=virtio-vga
if [[ $GL == 1 ]]; then
    FP_APP=org.virt_manager.virt-manager
    FP_QEMU=/app/lib/extensions/bin/qemu-system-x86_64
    FP_SHARE=/app/lib/extensions/share/qemu
    fp() { flatpak run --filesystem="$STATE" --command="$1" "$FP_APP" "${@:2}"; }
    fp test -x "$FP_QEMU" || die "install the QEMU extension: flatpak install flathub org.virt_manager.virt_manager.Extension.Qemu"
    QEMU=(fp "$FP_QEMU")
    FW=$FP_SHARE/edk2-x86_64-code.fd
    VARS=$STATE/OVMF_VARS-flatpak.fd
    [[ -f $VARS ]] || fp cp "$FP_SHARE/edk2-i386-vars.fd" "$VARS"
    GPU=virtio-vga-gl,xres=1920,yres=1080  # preferred EDID mode; default is 1280x800
else
    [[ -f $VARS ]] || cp "$VARS_TMPL" "$VARS"
fi

# shellcheck disable=SC2054  # commas are QEMU option syntax
case $DISPLAY_MODE:$GL in
    gtk:0) disp=(-display gtk,zoom-to-fit=on) ;;
    gtk:1) disp=(-display gtk,gl=on,zoom-to-fit=on) ;;
    vnc:0) disp=(-display vnc=127.0.0.1:1) ;;
    vnc:1) disp=(-display egl-headless -vnc 127.0.0.1:1) ;;
    *)     die "DISPLAY_MODE must be gtk or vnc" ;;
esac

rm -f "$STATE/monitor.sock"
# Types the one-off GRUB edit for a text-console boot. Background; exits once done.
[[ $GUI == 1 ]] || python3 -I "$HERE/grub-text-mode.py" "$STATE/monitor.sock" &

"${QEMU[@]}" \
    -name bazzite -machine q35,accel=kvm -cpu host -smp 8 -m 8G \
    -drive if=pflash,format=raw,unit=0,readonly=on,file="$FW" \
    -drive if=pflash,format=raw,unit=1,file="$VARS" \
    -drive file="$dev",format=raw,if=virtio,cache=none,aio=threads,discard=unmap \
    -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2222-:22 \
    -device "$GPU" \
    -device qemu-xhci -device usb-tablet -device usb-kbd \
    -monitor unix:"$STATE/monitor.sock",server,nowait \
    "${disp[@]}" \
    "$@"
