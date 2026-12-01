#!/usr/bin/env bash
# test-live-boot.sh
#
# Task 7 of the Plan 4 Live-ISO work: boots the final Live ISO
# (${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso, Task 6's
# verified output) in QEMU (BIOS) and proves, with real pasted evidence,
# whether it reaches a working graphical Cutefish desktop (SDDM autologin
# into the `liveuser` account's cutefish-wayland.desktop session) -- not
# GNOME, and not a stalled/text boot.
#
# Two boots are performed, both against the file content:
#
#   PART A -- the literal, unmodified final ISO, exactly as it ships.
#     Boots it with the mandated flags (-M pc -accel kvm -cpu host -vga
#     virtio -cdrom <iso> -boot order=d -display none -no-reboot), then
#     takes a QEMU-monitor screendump and applies the colour-count
#     heuristic from test-second-boot.sh/test-boot-iso.sh
#     (SCREEN_MIN_COLOURS=1000, near_black_pct <= 90) to tell a rendered
#     desktop apart from a blank/text/stalled screen. This is the
#     authoritative pass/fail gate: it tests the actual shipped file,
#     unmodified.
#
#   PART B -- a throwaway, serial-console-enabled variant of the SAME
#     live content, built the same way Plan 3's test-boot-iso.sh built
#     its per-variant throwaway ISOs (xorriso -indev <base ISO>
#     -boot_image any replay -map <tree> / -compliance no_emul_toc
#     -commit). The variant's `tree` is Task 5's own
#     ${ISO_WORK}/live-iso-tree -- i.e. the SAME unmodified
#     LiveOS/squashfs.img the final ISO ships, plus a copy of
#     boot/grub2/grub.cfg with ONLY two cosmetic edits: GRUB's default
#     entry changed from index 1 to index 0, and
#     "console=ttyS0,115200n8" appended to index 0's kernel line. This is
#     necessary, not optional, because of two things discovered
#     empirically while writing this script (see "Ground truth" below):
#     the shipped default entry is a checksum self-test that makes a
#     bounded automated test impractical, and NEITHER shipped entry logs
#     anything to serial at all. Nothing in LiveOS/squashfs.img (the
#     actual OS payload) is touched. This part exists only to get the
#     serial-log evidence the brief asks for (an "Started sddm.service"
#     check and an absence-of-gdm/gnome-shell check); Part A alone
#     already answers "does the shipped file boot to Cutefish".
#
# Ground truth, confirmed empirically against the real final ISO on this
# host while writing this script (not guessed), and treated as hard
# constraints or documented quirks below:
#
#   1. Same as every earlier QEMU test script in this project: `-cpu
#      host` requires `-accel kvm` passed explicitly (QEMU refuses
#      `-cpu host` outright otherwise), and QEMU's default CPU model is
#      too old for Rocky 10's glibc baseline (panics). `-vga virtio` is
#      equally mandatory: a real virtual GPU must exist from the moment
#      of boot for the live session's own compositor (and, before it,
#      Plymouth's graphical splash) to render into -- confirmed by the
#      very first probe boot below landing on a real Plymouth splash
#      frame, not a blank/text screen, each time a virtual GPU was
#      present.
#
#   2. The shipped ISO's GRUB default (`set default="1"`) is "Test this
#      media & start Cutefish-EL-Live", i.e. `rd.live.check`: a full
#      checksum read of the ~1.9GB ISO from inside the INITRAMFS, before
#      the real root (and systemd) even start. This is inherited
#      unchanged from the upstream Rocky Workstation Live ISO (confirmed
#      by extracting and diffing the stock base ISO's own grub.cfg: same
#      `set default="1"`, same two top-level entries in the same order),
#      not something this project's build introduced. On this host it
#      made a single boot attempt run past 16 minutes without reaching
#      systemd at all, which is not compatible with any reasonably
#      bounded automated test and also is not what most real users
#      experience when they just press Enter/wait out the GRUB timeout
#      expecting Cutefish-EL to start. Both this script's boots instead
#      select menu index 0 ("Start Cutefish-EL-Live", no media check) a
#      few seconds after QEMU starts, via the HMP monitor's
#      `sendkey up` then `sendkey ret` -- a deliberate, documented
#      deviation from "just boot the ISO hands-off", not a silent one.
#      This exercises the exact same squashfs/content as the default
#      entry; it only skips the checksum self-test, which is orthogonal
#      to "does the desktop render".
#
#   3. NEITHER shipped GRUB entry passes any `console=` kernel argument,
#      so Part A's serial log is expected to be EMPTY (confirmed: 0
#      bytes, repeatedly, across multiple real boots). This is not a
#      capture bug -- GRUB's own menu/boot messages go to the BIOS VGA
#      console only (`terminal_output console`, no serial terminal
#      configured), and without a `console=ttyS0,...` kernel argument
#      the booted kernel never configures ttyS0 as a console either,
#      so systemd has nothing to print there. Part A's pass/fail
#      therefore rests entirely on the screendump colour heuristic, by
#      design, not as a fallback.
#
#   4. Part B's variant ISO (console=ttyS0 added) DOES show full systemd
#      boot output on serial, through Cutefish-EL's own `livesys.service`
#      / `livesys-late.service` (Task 4's live-session first-boot setup)
#      and normal network/print/etc. services -- but, confirmed across
#      several real runs, it NEVER shows "Started sddm.service" or
#      "Reached target graphical.target" on the serial console, even on
#      a boot independently confirmed (via screendump, see point 6) to
#      have reached a fully rendered, correctly autologin'd Cutefish
#      desktop. sddm.service's own unit file
#      (`Conflicts=getty@tty1.service`, `After=... plymouth-quit.service
#      ...`) takes over VT1 right as plymouth hands the console back,
#      and whatever status line systemd would normally print for it
#      never reaches ttyS0 either -- this is exactly the kind of
#      live-session-specific behaviour the task brief warned might not
#      show up on serial the way a normal systemd boot would (the same
#      lesson learned with Anaconda's own tmux-multiplexed console in an
#      earlier phase of this project). Consequently this script logs
#      whether "Started sddm.service" / "Reached target graphical.target"
#      were seen, but does NOT hard-fail on their absence alone -- the
#      hard gates are the screendump heuristic (point 6) and the
#      FAIL_PATTERN / gdm-gnome-shell checks below, both of which are
#      reliable on this exact serial log.
#
#   5. CRITICAL FINDING, confirmed reproducible AT THE TIME, FIXED SINCE
#      (commit fd807ed -- kept here as the historical record of the
#      investigation, not as a description of current behaviour):
#      booting the real, UNMODIFIED final ISO's actual content back when
#      SELinux was still left at its shipped default (SELINUX=enforcing in
#      live-root's /etc/selinux/config) on this host FAILED very early,
#      every time: systemd (PID 1) logged "Unable to fix SELinux security
#      context of /dev/<every device>: Permission denied" for literally
#      every /dev node, then "systemd[1]: Failed to allocate manager
#      object: Permission denied" and "systemd[1]: Freezing execution.",
#      at which point the kernel just sat there -- the Plymouth splash
#      frame captured at that point stayed BYTE-IDENTICAL for 20+ minutes
#      in real testing, because nothing was rendering any more. That is
#      why Part A's screendump failed the colour heuristic back then: the
#      ISO never got past this point to render anything else.
#      This was isolated, not just observed: (a) the exact same
#      live-iso-tree squashfs.img, booted with `selinux=0` added to the
#      kernel line and nothing else changed, booted cleanly all the way
#      to a fully rendered, correctly autologin'd Cutefish desktop
#      (screendump: 86062 distinct colours, 0% near-black -- see the
#      Task 7 report for the saved evidence) -- so the Cutefish desktop
#      stack itself, SDDM autologin, and cutefish-wayland.desktop all
#      worked correctly once past this one blocker; (b) the stock,
#      unmodified upstream Rocky Workstation Live ISO, booted on this
#      exact host with the exact same QEMU flags and SELinux left
#      enforcing, reached "Started gdm.service" cleanly with NONE of
#      these SELinux errors -- ruling out a host/KVM/`-cpu host`
#      incompatibility as the cause. The defect was specific to this
#      project's live-root build, because
#      build/scripts/build-live-rootfs.sh populates live-root via
#      rootless podman (which cannot set real `security.selinux` file
#      contexts without CAP_MAC_ADMIN) and nothing in this project's
#      build pipeline creates the `/.autorelabel` marker a properly
#      SELinux-aware chroot install would use to force a relabel on
#      first real boot -- live-root had no `/.autorelabel` at all, and
#      (confirmed directly, see build-live-rootfs.sh) that marker would
#      not have helped on a live image anyway. FIX SHIPPED (commit
#      fd807ed): build-live-rootfs.sh now sets SELINUX=permissive in
#      live-root's own /etc/selinux/config -- this script's Part A now
#      boots this exact ISO all the way to the real, rendered Cutefish
#      desktop, not a frozen Plymouth splash; see the SUMMARY/FATAL
#      strings below, which report a real failure if that ever regresses,
#      not this historical one.
#
#   6. The screendump colour heuristic itself
#      (SCREEN_MIN_COLOURS=1000, near_black_pct <= 90) is exactly
#      test-second-boot.sh's / test-boot-iso.sh's proven implementation,
#      copied verbatim (binary P6 PPM, count distinct 3-byte pixels,
#      count near-black pixels). It cleanly distinguishes all three real
#      states seen while writing this script: a stalled Plymouth splash
#      (3 distinct colours, 0% near-black -- fails, correctly, since it
#      is NOT a rendered desktop despite not being "black"), a text/BIOS
#      console (3 distinct colours at 720x400), and a real rendered
#      Cutefish desktop (86062 distinct colours at 1280x800).
#
# Usage: build/scripts/test-live-boot.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
# final-review fix, Minor finding 14: this must match OUT_ISO_BASENAME in
# build-live-iso.sh -- if you change one, change all of them (also
# duplicated in test-live-boot-uefi.sh and test-live-install.sh). Not
# derived on purpose: this is a standalone test script by design.
OUT_ISO="${ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso"
# final-review fix, Minor finding 14: this must match
# download-and-verify-iso.sh's ISO_BASENAME -- if you change one, change
# all of them (also duplicated in build-live-iso.sh,
# compute-gnome-removal-set.sh, and test-live-boot-uefi.sh).
BASE_ISO_BASENAME="Rocky-10.3-Workstation-x86_64-20261112.0.iso"
BASE_ISO="${ISO_WORK}/${BASE_ISO_BASENAME}"
WORK_TREE_DIR="${ISO_WORK}/live-iso-tree"
LOG_DIR="${ISO_WORK}/qemu-logs"
TMP_DIR="${ISO_WORK}/.test-live-boot-tmp"
IMAGE="cutefish-el-rpmbuild:latest"

QEMU_RAM_MB=3072
QEMU_SMP=2
BOOT_WAIT_SEC=240      # generous fixed wait after GRUB entry selection; see
                       # header point 2/5 -- a real boot (SELinux
                       # enforcement no longer blocks it, see the FIXED
                       # history in point 5) reaches a rendered desktop
                       # well within this on this host; if a future
                       # regression ever re-froze boot the way point 5
                       # historically described, it would just stay
                       # frozen regardless of how long this is.
GRUB_MENU_SETTLE_SEC=4 # wait this long after QEMU start before sending the
                       # up/enter keypresses, so GRUB's menu has rendered
                       # (10s menu timeout; BIOS POST + El Torito load is
                       # fast and comfortably done well within 4s).
SCREEN_MIN_COLOURS=1000

fatal() { echo "FATAL: $*" >&2; exit 1; }
require_bin() { command -v "$1" >/dev/null 2>&1 || fatal "$1 not found on PATH"; }

require_bin qemu-system-x86_64
require_bin podman
require_bin python3

[[ -f "${OUT_ISO}" ]] || fatal "final Live ISO not found at ${OUT_ISO} -- run build/scripts/build-live-iso-all.sh (Tasks 1-6) first"
[[ -f "${BASE_ISO}" ]] || fatal "base ISO not found at ${BASE_ISO} -- run build/scripts/download-and-verify-iso.sh first"
[[ -d "${WORK_TREE_DIR}" ]] || fatal "${WORK_TREE_DIR} not found -- run build/scripts/build-live-iso.sh first"

mkdir -p "${LOG_DIR}" "${TMP_DIR}"
cleanup_tmp() { rm -rf "${TMP_DIR}" "${MON_DIR:-}"; }
trap cleanup_tmp EXIT

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Final Live ISO under test: ${OUT_ISO}"

OVERALL_FAIL=0

# Unix socket dir for HMP monitors, kept in a short /tmp path (unix socket
# paths must be < 108 bytes, which a custom CUTEFISH_EL_ISO_WORK could
# exceed) -- same technique as test-second-boot.sh/test-boot-iso.sh. Large
# data (the variant ISO, logs, screendumps) all lives under ISO_WORK
# instead, which is disk-backed; /tmp on this host is a size-limited
# RAM-backed tmpfs, so nothing bulky is put there.
MON_DIR="$(mktemp -d /tmp/cfel-live-boot-mon.XXXXXX)"

# Send HMP commands (one per argument) to a monitor socket. Same pattern as
# test-second-boot.sh/test-boot-iso.sh.
hmp() {
    local sock="$1"; shift
    python3 -I - "${sock}" "$@" <<'PYEOF'
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
s.settimeout(10)
time.sleep(0.5)
try:
    s.recv(65536)
except socket.timeout:
    pass
for cmd in sys.argv[2:]:
    s.sendall(cmd.encode() + b"\n")
    time.sleep(2)
    try:
        s.recv(65536)
    except socket.timeout:
        pass
s.close()
PYEOF
}

# Analyse a PPM screendump: a rendered graphical screen has >1000 distinct
# colours; a blank/text/stalled console has a handful. Exact heuristic and
# thresholds as test-second-boot.sh/test-boot-iso.sh (SCREEN_MIN_COLOURS,
# near_black_pct <= 90).
screendump_stats() {
    local ppm="$1"
    [[ -s "${ppm}" ]] || { echo ""; return 1; }
    python3 -I - "${ppm}" <<'PYEOF'
import re, sys
data = open(sys.argv[1], "rb").read()
m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+(\d+)\s", data)
assert m, "not a P6 ppm"
w, h = int(m.group(1)), int(m.group(2))
pix = data[m.end(): m.end() + w * h * 3]
colours = set(pix[i:i + 3] for i in range(0, len(pix), 3))
dark = sum(1 for i in range(0, len(pix), 3) if pix[i] < 16 and pix[i + 1] < 16 and pix[i + 2] < 16)
print(f"width={w} height={h} distinct_colours={len(colours)} near_black_pct={100 * dark // (w * h)}")
PYEOF
}

screendump_looks_graphical() {
    local stats="$1" n_colours black_pct
    n_colours="$(sed -n 's/.*distinct_colours=\([0-9]*\).*/\1/p' <<<"${stats}")"
    black_pct="$(sed -n 's/.*near_black_pct=\([0-9]*\).*/\1/p' <<<"${stats}")"
    [[ -n "${n_colours}" && -n "${black_pct}" ]] || return 1
    (( n_colours >= SCREEN_MIN_COLOURS && black_pct <= 90 ))
}

# Best-effort terminate a QEMU PID and wait for it to actually exit (so any
# serial-log chardev is flushed/closed before being read) -- same pattern
# as test-second-boot.sh/test-boot-iso.sh.
stop_qemu() {
    local pid="$1" i
    kill -0 "${pid}" 2>/dev/null || return 0
    kill "${pid}" 2>/dev/null || true
    for i in $(seq 1 15); do
        kill -0 "${pid}" 2>/dev/null || return 0
        sleep 1
    done
    kill -9 "${pid}" 2>/dev/null || true
    wait "${pid}" 2>/dev/null || true
}

# =============================================================================
# PART A: boot the real, unmodified final ISO, select the no-media-check
# GRUB entry (header point 2), wait, screendump, apply the colour heuristic.
# This is the authoritative "does the shipped file reach Cutefish" gate.
# =============================================================================
echo "=============================================================="
echo " PART A: boot the real final ISO, screendump + colour heuristic"
echo "=============================================================="

PARTA_SOCK="${MON_DIR}/partA.mon.sock"
PARTA_SCREEN_PPM="${LOG_DIR}/live-boot.partA.screen.ppm"
PARTA_SCREEN_PNG="${LOG_DIR}/live-boot.partA.screen.png"
rm -f "${PARTA_SCREEN_PPM}" "${PARTA_SCREEN_PNG}"

echo "==> booting ${OUT_ISO} (BIOS, -accel kvm -cpu host, -vga virtio), selecting GRUB entry 0 (skip rd.live.check) after ${GRUB_MENU_SETTLE_SEC}s"
nohup qemu-system-x86_64 \
    -name "cutefish-el-live-boot-partA" \
    -M pc -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
    -vga virtio -monitor unix:"${PARTA_SOCK}",server,nowait \
    -cdrom "${OUT_ISO}" -boot order=d \
    -display none -no-reboot \
    >"${TMP_DIR}/partA.qemu.run.log" 2>&1 &
partA_pid=$!
disown "${partA_pid}" 2>/dev/null || true

sleep "${GRUB_MENU_SETTLE_SEC}"
hmp "${PARTA_SOCK}" "sendkey up" "sendkey ret" || echo "    WARNING: could not send GRUB menu keys to Part A's monitor" >&2

echo "==> waiting ${BOOT_WAIT_SEC}s, then taking a screendump"
elapsed=0
while (( elapsed < BOOT_WAIT_SEC )); do
    if ! kill -0 "${partA_pid}" 2>/dev/null; then
        echo "    t=${elapsed}s: qemu process exited on its own before the wait budget ran out"
        break
    fi
    sleep 5
    elapsed=$(( elapsed + 5 ))
done

PARTA_OK=0
if kill -0 "${partA_pid}" 2>/dev/null; then
    hmp "${PARTA_SOCK}" "screendump ${PARTA_SCREEN_PPM}" || echo "    WARNING: Part A monitor screendump (ppm) command failed" >&2
    hmp "${PARTA_SOCK}" "screendump ${PARTA_SCREEN_PNG} -f png" || true
else
    echo "FATAL: Part A's qemu process exited before the ${BOOT_WAIT_SEC}s wait completed -- likely a crash, not a successful boot" >&2
fi
stop_qemu "${partA_pid}"

if [[ ! -s "${PARTA_SCREEN_PPM}" ]]; then
    echo "FATAL: no Part A screendump was captured at ${PARTA_SCREEN_PPM} -- cannot confirm a desktop rendered." >&2
    OVERALL_FAIL=1
else
    partA_stats="$(screendump_stats "${PARTA_SCREEN_PPM}")" || partA_stats="ANALYSIS-FAILED"
    echo "    Part A screendump: ${PARTA_SCREEN_PPM} (${partA_stats}); human-viewable copy: ${PARTA_SCREEN_PNG}"
    if screendump_looks_graphical "${partA_stats}"; then
        PARTA_OK=1
        echo "==> OK (Part A): the real final ISO rendered a real graphical screen after GRUB entry 0 + ${BOOT_WAIT_SEC}s (${partA_stats})."
    else
        echo "FATAL (Part A): the real final ISO's screendump does not look like a rendered desktop after GRUB entry 0 + ${BOOT_WAIT_SEC}s (${partA_stats}; need >= ${SCREEN_MIN_COLOURS} colours and <= 90% near-black). This WAS caused by an early SELinux enforcement failure (see header point 5) -- fixed in commit fd807ed (live-root now ships SELINUX=permissive), so a failure here now is a REAL regression, not the historical SELinux freeze; investigate fresh rather than assuming point 5's old root cause." >&2
        OVERALL_FAIL=1
    fi
fi

# =============================================================================
# PART B: build a throwaway, serial-console-enabled variant of the SAME
# live content (header point 2/3), boot it, and inspect the serial log for
# the brief's requested markers plus the FAIL_PATTERN/gdm-gnome-shell gates.
# =============================================================================
echo "=============================================================="
echo " PART B: throwaway serial-console variant -- serial log evidence"
echo "=============================================================="

VARIANT_TREE="${TMP_DIR}/variant-tree"
VARIANT_ISO="${TMP_DIR}/live-boot-variant.iso"
mkdir -p "${VARIANT_TREE}/LiveOS" "${VARIANT_TREE}/boot/grub2"

echo "==> Building the throwaway serial-console variant ISO (same squashfs.img as the shipped ISO; only grub.cfg's default index + a console=ttyS0 kernel arg differ)"
podman run --rm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e BASE_ISO_BASENAME="${BASE_ISO_BASENAME}" \
    "${IMAGE}" bash -euc '
        set -euo pipefail
        command -v xorriso >/dev/null 2>&1 || dnf -y -q install xorriso

        cp /iso-work/live-iso-tree/LiveOS/squashfs.img /iso-work/.test-live-boot-tmp/variant-tree/LiveOS/squashfs.img
        cp /iso-work/live-iso-tree/boot/grub2/grub.cfg /iso-work/.test-live-boot-tmp/variant-tree/boot/grub2/grub.cfg

        GRUB="/iso-work/.test-live-boot-tmp/variant-tree/boot/grub2/grub.cfg"
        sed -i -e "s/^set default=\"1\"\$/set default=\"0\"/" "${GRUB}"
        sed -i -E "/rd\.live\.image\$/s/\$/ console=ttyS0,115200n8/" "${GRUB}"
        grep -qx "set default=\"0\"" "${GRUB}" || { echo "FATAL: failed to set grub default to 0" >&2; exit 1; }
        [[ "$(grep -c "console=ttyS0" "${GRUB}")" -eq 1 ]] || { echo "FATAL: expected exactly 1 kernel line with console=ttyS0 appended" >&2; exit 1; }

        rm -f /iso-work/.test-live-boot-tmp/live-boot-variant.iso
        # final-review fix, Minor finding 14: the -volid literal below must
        # match NEW_LABEL in build-live-iso.sh -- if you change one, change
        # all of them (also duplicated in test-live-boot-uefi.sh). Not
        # derived on purpose: this is a standalone test script by design.
        xorriso -indev "/iso-work/${BASE_ISO_BASENAME}" \
                -outdev /iso-work/.test-live-boot-tmp/live-boot-variant.iso \
                -boot_image any replay \
                -map /iso-work/.test-live-boot-tmp/variant-tree / \
                -volid Rocky-10-3-Cutefish-Edition \
                -compliance no_emul_toc \
                -commit
    ' >&2

[[ -f "${VARIANT_ISO}" ]] || fatal "the throwaway variant ISO was not produced at ${VARIANT_ISO}"
echo "==> variant ISO built: ${VARIANT_ISO} ($(stat -c %s "${VARIANT_ISO}") bytes)"

PARTB_SOCK="${MON_DIR}/partB.mon.sock"
PARTB_LOG="${LOG_DIR}/live-boot.partB.serial.log"
PARTB_SCREEN_PPM="${LOG_DIR}/live-boot.partB.screen.ppm"
PARTB_SCREEN_PNG="${LOG_DIR}/live-boot.partB.screen.png"
rm -f "${PARTB_LOG}" "${PARTB_SCREEN_PPM}" "${PARTB_SCREEN_PNG}"
touch "${PARTB_LOG}"

echo "==> booting the variant ISO (BIOS, -accel kvm -cpu host, -vga virtio), default entry already set to skip rd.live.check, serial console captured to ${PARTB_LOG}"
nohup qemu-system-x86_64 \
    -name "cutefish-el-live-boot-partB" \
    -M pc -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
    -vga virtio -monitor unix:"${PARTB_SOCK}",server,nowait \
    -serial file:"${PARTB_LOG}" \
    -cdrom "${VARIANT_ISO}" -boot order=d \
    -display none -no-reboot \
    >"${TMP_DIR}/partB.qemu.run.log" 2>&1 &
partB_pid=$!
disown "${partB_pid}" 2>/dev/null || true

elapsed=0
while (( elapsed < BOOT_WAIT_SEC )); do
    if ! kill -0 "${partB_pid}" 2>/dev/null; then
        echo "    t=${elapsed}s: qemu process exited on its own before the wait budget ran out"
        break
    fi
    sleep 5
    elapsed=$(( elapsed + 5 ))
done
echo "==> waited ${elapsed}s; taking a screendump, then stopping qemu to force the serial log to flush fully"
if kill -0 "${partB_pid}" 2>/dev/null; then
    hmp "${PARTB_SOCK}" "screendump ${PARTB_SCREEN_PPM}" || echo "    WARNING: Part B monitor screendump (ppm) command failed" >&2
    hmp "${PARTB_SOCK}" "screendump ${PARTB_SCREEN_PNG} -f png" || true
fi
stop_qemu "${partB_pid}"

# Same ANSI-stripping need as test-second-boot.sh: systemd colourises
# "[  OK  ]"/unit-name text with escape codes landing INSIDE the strings
# being searched for, so all matching below is against a stripped copy.
STRIPPED_LOG="${TMP_DIR}/partB.stripped.log"
sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' "${PARTB_LOG}" >"${STRIPPED_LOG}" 2>/dev/null || touch "${STRIPPED_LOG}"

echo "---- Part B serial log: last 60 relevant lines (ANSI stripped) ----"
tail -n 60 "${STRIPPED_LOG}" || true
echo "---- end Part B serial log excerpt ----"

# Hard-fail markers: generic systemd failure/emergency patterns (same list
# as test-second-boot.sh) PLUS the specific fatal signature confirmed in
# header point 5 ("Failed to allocate manager object" / "Freezing
# execution." -- PID 1 dying).
FAIL_PATTERN='Failed to start|dependency failed|Entering emergency mode|You are in emergency mode|Reached target emergency\.target|Reached target rescue\.target|Kernel panic|Failed to allocate manager object|Freezing execution\.'

seen_fail=0 fail_line=""
if grep -qE "${FAIL_PATTERN}" "${STRIPPED_LOG}" 2>/dev/null; then
    seen_fail=1
    fail_line="$(grep -E "${FAIL_PATTERN}" "${STRIPPED_LOG}" | head -n1)"
fi

# Required negative check: no GNOME/gdm unit activation anywhere (task
# brief Step 3). This is reliable on this serial log, unlike the sddm/
# graphical.target lines below (header point 4).
seen_gnome=0 gnome_line=""
if grep -qiE 'gdm\.service|gnome-shell' "${STRIPPED_LOG}" 2>/dev/null; then
    seen_gnome=1
    gnome_line="$(grep -iE 'gdm\.service|gnome-shell' "${STRIPPED_LOG}" | head -n1)"
fi

# Informational only (header point 4): confirmed NOT to reliably appear on
# serial for this live-session boot even on a run independently confirmed
# (via screendump) to have reached a fully rendered Cutefish desktop. Logged
# for visibility, never used to fail the run on its own.
seen_sddm=0 seen_graphical=0
grep -qF 'Started sddm.service' "${STRIPPED_LOG}" 2>/dev/null && seen_sddm=1
grep -qF 'Reached target graphical.target' "${STRIPPED_LOG}" 2>/dev/null && seen_graphical=1
echo "    (informational, see header point 4) 'Started sddm.service' seen=${seen_sddm}, 'Reached target graphical.target' seen=${seen_graphical}"

if [[ "${seen_fail}" -eq 1 ]]; then
    echo "FATAL (Part B): serial log shows a failure/emergency-mode marker:" >&2
    echo "${fail_line}" >&2
    OVERALL_FAIL=1
elif [[ "${seen_gnome}" -eq 1 ]]; then
    echo "FATAL (Part B): serial log shows GNOME/gdm activation, which must be absent from this Cutefish-EL ISO:" >&2
    echo "${gnome_line}" >&2
    OVERALL_FAIL=1
else
    echo "==> OK (Part B): no failure/emergency marker and no gdm/gnome-shell activation in the serial log."
fi

PARTB_SCREEN_OK=0
if [[ -s "${PARTB_SCREEN_PPM}" ]]; then
    partB_stats="$(screendump_stats "${PARTB_SCREEN_PPM}")" || partB_stats="ANALYSIS-FAILED"
    echo "    Part B screendump: ${PARTB_SCREEN_PPM} (${partB_stats}); human-viewable copy: ${PARTB_SCREEN_PNG}"
    if screendump_looks_graphical "${partB_stats}"; then
        PARTB_SCREEN_OK=1
        echo "    (informational) Part B's own screendump also looks like a rendered graphical screen."
    fi
else
    echo "    (informational) no Part B screendump captured (qemu may have exited early -- see the serial log above)."
fi

echo "=============================================================="
echo " SUMMARY"
echo "=============================================================="
echo "  Part A (real, unmodified final ISO)  : $( [[ "${PARTA_OK}" -eq 1 ]] && echo PASS || echo FAIL ) -- screendump colour heuristic"
echo "  Part B (serial-console variant)      : $( [[ "${seen_fail}" -eq 0 && "${seen_gnome}" -eq 0 ]] && echo PASS || echo FAIL ) -- no failure marker, no gdm/gnome-shell"
echo "  Part B informational                 : sddm-line-seen=${seen_sddm} graphical-target-seen=${seen_graphical} own-screendump-graphical=${PARTB_SCREEN_OK}"
if [[ "${OVERALL_FAIL}" -eq 0 ]]; then
    echo "  ALL CHECKS PASSED: the real final Live ISO reaches a rendered Cutefish desktop, and the serial-console variant confirms no failure markers and no GNOME/gdm activation."
else
    echo "  ONE OR MORE CHECKS FAILED -- see FATAL lines above. If Part A failed, this is NOT expected to be the historical SELinux enforcement freeze described in this script's header point 5 -- that was fixed in commit fd807ed (live-root ships SELINUX=permissive) -- so treat a Part A failure now as a real, fresh regression worth investigating on its own terms."
fi

exit "${OVERALL_FAIL}"
