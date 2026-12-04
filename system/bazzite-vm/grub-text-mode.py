#!/usr/bin/env python3
"""Watch Bazzite's GRUB menu in the VM and boot the default entry with
systemd.unit=multi-user.target (text console, no Game Mode session), every time
the menu appears, until QEMU exits. So reboots inside the VM (after an update,
say) come back to the text console too.

Drives QEMU's monitor socket: screendump to spot GRUB's menu frame, sendkey to
edit the entry. Edits are one-off: GRUB discards them, nothing is written.
Connects per poll and disconnects again, so the monitor stays free for anyone
else between polls.

Must run as the user QEMU runs as (deck): QEMU writes the screendump file.

    grub-text-mode.py <monitor.sock> [startup_timeout_seconds]
"""
import os
import socket
import sys
import tempfile
import time

ARG = " systemd.unit=multi-user.target"
KEYS = {" ": "spc", ".": "dot", "=": "equal", "-": "minus"}


class Gone(Exception):
    """QEMU has exited."""


def monitor(sock_path):
    s = socket.socket(socket.AF_UNIX)
    try:
        s.connect(sock_path)
    except OSError as e:
        raise Gone from e
    s.settimeout(0.3)
    return s


def drain(s):
    try:
        while s.recv(65536):
            pass
    except OSError:
        pass


def cmd(s, c, wait=0.15):
    try:
        s.send(c.encode() + b"\n")
    except OSError as e:
        raise Gone from e
    time.sleep(wait)
    drain(s)


def at_grub(sock_path, dump):
    s = monitor(sock_path)
    try:
        drain(s)
        cmd(s, f"screendump {dump}", 0.4)
    finally:
        s.close()
    try:
        data = open(dump, "rb").read()
        os.remove(dump)
    except OSError:
        return False
    parts = data.split(b"\n", 3)
    w, h = map(int, parts[1].split())
    px = parts[3]
    # GRUB's menu box: a light vertical line near the left edge, spanning the
    # middle of the screen. Searched for rather than fixed: GRUB inherits the
    # mode the previous boot left (1280x800 cold, 640x480 after an in-VM reboot).
    rows = range(h // 4, 3 * h // 4, max(1, h // 16))
    return any(all(px[(y * w + x) * 3] > 150 for y in rows) for x in range(2, w // 10))


def edit_and_boot(sock_path):
    s = monitor(sock_path)
    try:
        drain(s)
        # 'e' edits the highlighted (default) entry. Lines: load_video,
        # set gfxpayload, insmod gzio, linux ... -> three downs, end of line.
        cmd(s, "sendkey e", 0.5)
        for k in ["down"] * 3 + ["ctrl-e"]:
            cmd(s, f"sendkey {k}")
        for ch in ARG:
            cmd(s, f"sendkey {KEYS.get(ch, ch)}", 0.05)
        cmd(s, "sendkey ctrl-x")
    finally:
        s.close()


def main(sock_path, timeout=120.0):
    deadline = time.time() + timeout
    while not os.path.exists(sock_path):
        if time.time() > deadline:
            sys.exit("monitor socket never appeared")
        time.sleep(0.2)
    tmp = tempfile.mkdtemp(prefix="bazzite-vm-")
    dump = os.path.join(tmp, "screen.ppm")
    try:
        while True:
            if at_grub(sock_path, dump):
                edit_and_boot(sock_path)
                print("bazzite-vm: booting to text console (multi-user.target)", file=sys.stderr)
                time.sleep(20)  # well past GRUB before watching again
            time.sleep(0.5)
    except Gone:
        pass
    finally:
        try:
            os.remove(dump)
        except OSError:
            pass
        os.rmdir(tmp)


if __name__ == "__main__":
    main(sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 120.0)
