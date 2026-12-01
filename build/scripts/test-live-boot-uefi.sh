#!/usr/bin/env bash
# test-live-boot-uefi.sh
#
# Task 9 of the Plan 4 Live-ISO work: the UEFI/OVMF counterpart to Task 7's
# test-live-boot.sh. Boots the SAME final Live ISO
# (${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso, Task 6's
# verified output) in QEMU under OVMF (UEFI) firmware instead of `-M pc`
# BIOS, and proves, with real pasted evidence, that it reaches the same
# working graphical Cutefish desktop there too -- not GNOME, and not a
# stalled/text boot. This is scope-equivalent to Task 7: same ISO, same
# live-desktop-render goal, different firmware only. The screendump colour
# heuristic, HMP monitor plumbing, GRUB-entry-selection technique, and
# FAIL_PATTERN serial-log gate are PORTED VERBATIM from test-live-boot.sh,
# not redesigned -- see that script's header for the original derivation of
# each threshold/pattern. The OVMF firmware auto-detection block is ported
# verbatim from Plan 3's test-boot-uefi.sh (its UEFI-detection logic only;
# none of that script's kickstart/unattended-install logic applies here --
# Plan 4's live ISO has no kickstart path at all).
#
# Two boots are performed, both against the file content, exactly mirroring
# test-live-boot.sh's Part A / Part B split:
#
#   PART A -- the literal, unmodified final ISO, exactly as it ships,
#     booted with OVMF instead of SeaBIOS. Same colour-count heuristic
#     (SCREEN_MIN_COLOURS=1000, near_black_pct <= 90) as the authoritative
#     pass/fail gate.
#
#   PART B -- the same throwaway, serial-console-enabled variant recipe as
#     test-live-boot.sh's Part B (same WORK_TREE_DIR squashfs.img, same
#     grub.cfg edits: default index 0, console=ttyS0,115200n8 appended),
#     also booted under OVMF, for the serial-log evidence (FAIL_PATTERN
#     gate, gdm/gnome-shell absence check).
#
# Ground truth confirmed empirically on this host while writing this
# script (not guessed):
#
#   1. Everything test-live-boot.sh's header documents about `-cpu host`
#      needing `-accel kvm` explicitly, and about QEMU's default CPU model
#      being too old for Rocky 10's glibc baseline, applies unchanged here.
#      `-vga virtio` is equally mandatory for the same reason (a real
#      virtual GPU must exist from boot for Plymouth/the compositor to
#      render into).
#
#   2. UEFI-specific firmware flags: `-M q35` (OVMF targets q35, not the
#      legacy `pc` i440fx chipset) and `-bios <OVMF_PATH>` in place of the
#      BIOS script's `-M pc` with no `-bios`. OVMF firmware detection is
#      the exact candidate-path list and hard-fail-with-actionable-message
#      pattern from Plan 3's test-boot-uefi.sh. On this host the combined
#      (CODE+VARS in one file) image resolves at /usr/share/ovmf/OVMF.fd
#      (also symlinked at /usr/share/qemu/OVMF.fd).
#
#   3. CONFIRMED UEFI-SPECIFIC TIMING DIFFERENCE, not present under BIOS:
#      between QEMU start and GRUB's menu rendering, OVMF displays its own
#      firmware splash -- a "TianoCore" logo box plus a Rocky Linux logo
#      and a spinning throbber -- for several real seconds while it
#      enumerates boot devices (confirmed via repeated screendumps: a
#      plain black frame at t=8s, the TianoCore/Rocky/spinner frame
#      already visible by t=13s). This never appears under BIOS (SeaBIOS
#      has no such splash/BGRT passthrough). The GRUB text menu itself was
#      confirmed on screen (via screendump) with "3s" remaining on its
#      10s timeout by t=8s wall-clock, meaning the menu itself renders
#      only slightly later under OVMF than under BIOS (test-live-boot.sh
#      uses GRUB_MENU_SETTLE_SEC=4). This script uses
#      GRUB_MENU_SETTLE_SEC=6 to keep a safety margin against that
#      slightly slower OVMF boot-device enumeration while still sending
#      the up/enter keypresses comfortably inside the 10s timeout. Also
#      confirmed: after GRUB hands off to the kernel, the TianoCore/Rocky
#      splash image reappears briefly UNDER Plymouth's spinner before the
#      live session's own compositor takes over -- the firmware's own
#      boot-logo framebuffer contents are not cleared before Plymouth
#      starts drawing, so the static TianoCore/Rocky logo bitmap is
#      visible underneath Plymouth's throbber for a few frames. This is a
#      cosmetic OVMF/BGRT-handoff quirk, not a defect in this project's
#      live content, and does not affect the pass/fail gate below (the
#      colour heuristic is only ever evaluated against the FINAL
#      screendump, taken well after this transient has passed).
#
#   4. The GRUB menu entry selection itself behaves identically to BIOS:
#      the shipped ISO's GRUB default (`set default="1"`, "Test this
#      media & start Cutefish-EL-Live" / `rd.live.check`, inherited
#      unchanged from upstream Rocky) is still the default under UEFI --
#      confirmed by letting one probe boot run hands-off and observing it
#      land on dracut's cmdline-parsing output a few seconds in, never
#      progressing to a desktop within a bounded wait. Exactly as
#      test-live-boot.sh does for BIOS, this script selects GRUB menu
#      index 0 ("Start Cutefish-EL-Live", no media check) via the HMP
#      monitor's `sendkey up` then `sendkey ret`, a deliberate, documented
#      deviation from "just boot the ISO hands-off", not a silent one.
#
#   5. IMPORTANT CROSS-TASK NOTE: at the time test-live-boot.sh's own
#      header comment was written (Task 7), Part A against the real
#      unmodified final ISO FAILED, root-caused to live-root shipping
#      SELinux enforcing while this project's rootless-podman build could
#      never set real security.selinux file contexts on anything it
#      installed/rewrote. That was fixed the same day in a follow-up
#      commit (build-live-rootfs.sh: `SELINUX=permissive` written into
#      live-root's /etc/selinux/config) -- test-live-boot.sh's own header
#      prose was never updated afterwards to say so, which reads as if
#      Part A still fails; it does not, against the current build. This
#      script's own Part A result below, run against the SAME current
#      ${OUT_ISO} (SELinux permissive baked in), is the live, current
#      ground truth for this task: confirmed empirically here to reach a
#      fully rendered Cutefish desktop (see the report for the exact
#      colour-count evidence), under OVMF just as it does under BIOS.
#
#   6. NEITHER shipped GRUB entry passes any `console=` kernel argument
#      (same as BIOS), so Part A's serial log is expected to be EMPTY.
#      Part A's pass/fail rests entirely on the screendump colour
#      heuristic, by design.
#
#   7. The screendump colour heuristic itself (SCREEN_MIN_COLOURS=1000,
#      near_black_pct <= 90) and the FAIL_PATTERN serial-log regex are
#      copied verbatim from test-live-boot.sh, which in turn copied them
#      verbatim from test-second-boot.sh/test-boot-iso.sh.
#
# Usage: build/scripts/test-live-boot-uefi.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
# final-review fix, Minor finding 14: this must match OUT_ISO_BASENAME in
# build-live-iso.sh -- if you change one, change all of them (also
# duplicated in test-live-boot.sh and test-live-install.sh). Not derived
# on purpose: this is a standalone test script by design.
OUT_ISO="${ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso"
# final-review fix, Minor finding 14: this must match
# download-and-verify-iso.sh's ISO_BASENAME -- if you change one, change
# all of them (also duplicated in build-live-iso.sh,
# compute-gnome-removal-set.sh, and test-live-boot.sh).
BASE_ISO_BASENAME="Rocky-10.3-Workstation-x86_64-20261112.0.iso"
BASE_ISO="${ISO_WORK}/${BASE_ISO_BASENAME}"
WORK_TREE_DIR="${ISO_WORK}/live-iso-tree"
LOG_DIR="${ISO_WORK}/qemu-logs"
TMP_DIR="${ISO_WORK}/.test-live-boot-uefi-tmp"
IMAGE="cutefish-el-rpmbuild:latest"

QEMU_RAM_MB=3072
QEMU_SMP=2
BOOT_WAIT_SEC=240      # same generous fixed wait as test-live-boot.sh; see
                       # header point 5 -- a real, non-SELinux-blocked boot
                       # reaches a rendered desktop well within this.
GRUB_MENU_SETTLE_SEC=6 # confirmed via real screendumps (header point 3):
                       # OVMF's own boot-device-enumeration splash takes
                       # slightly longer than BIOS's POST before GRUB's
                       # menu renders; 6s (vs test-live-boot.sh's 4s for
                       # BIOS) keeps margin while still comfortably inside
                       # GRUB's 10s menu timeout.
SCREEN_MIN_COLOURS=1000

fatal() { echo "FATAL: $*" >&2; exit 1; }
require_bin() { command -v "$1" >/dev/null 2>&1 || fatal "$1 not found on PATH"; }

require_bin qemu-system-x86_64
require_bin podman
require_bin python3

[[ -f "${OUT_ISO}" ]] || fatal "final Live ISO not found at ${OUT_ISO} -- run build/scripts/build-live-iso-all.sh (Tasks 1-6) first"
[[ -f "${BASE_ISO}" ]] || fatal "base ISO not found at ${BASE_ISO} -- run build/scripts/download-and-verify-iso.sh first"
[[ -d "${WORK_TREE_DIR}" ]] || fatal "${WORK_TREE_DIR} not found -- run build/scripts/build-live-iso.sh first"

# --- Detect a usable OVMF combined firmware image. ---
# Ported verbatim from Plan 3's test-boot-uefi.sh: candidate paths are
# real-world package locations for the *combined* (single-file, CODE+VARS)
# OVMF image that works directly with `-bios`, across common distros. The
# first existing, readable, non-empty file wins; a hard fail with an
# actionable message follows if none exist, rather than silently falling
# back to BIOS.
OVMF_CANDIDATES=(
    "/usr/share/ovmf/OVMF.fd"
    "/usr/share/OVMF/OVMF.fd"
    "/usr/share/qemu/OVMF.fd"
    "/usr/share/edk2/ovmf/OVMF_CODE.fd"
    "/usr/share/edk2-ovmf/x64/OVMF_CODE.fd"
)
OVMF_PATH=""
for cand in "${OVMF_CANDIDATES[@]}"; do
    if [[ -r "${cand}" && -s "${cand}" ]]; then
        OVMF_PATH="${cand}"
        break
    fi
done

if [[ -z "${OVMF_PATH}" ]]; then
    fatal "no OVMF UEFI firmware found on this host (checked: ${OVMF_CANDIDATES[*]}) -- install an OVMF package (e.g. 'apt install ovmf' on Debian/Ubuntu, 'dnf install edk2-ovmf' on Fedora/RHEL-family) and re-run this script. This is an environment gap, not something this script can work around."
fi
echo "==> Using OVMF UEFI firmware: ${OVMF_PATH}"

mkdir -p "${LOG_DIR}" "${TMP_DIR}"
cleanup_tmp() { rm -rf "${TMP_DIR}" "${MON_DIR:-}"; }
trap cleanup_tmp EXIT

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Final Live ISO under test: ${OUT_ISO}"

OVERALL_FAIL=0

# Unix socket dir for HMP monitors, kept in a short /tmp path (unix socket
# paths must be < 108 bytes, which a custom CUTEFISH_EL_ISO_WORK could
# exceed) -- same technique as test-live-boot.sh.
MON_DIR="$(mktemp -d /tmp/cfel-live-boot-uefi-mon.XXXXXX)"

# Send HMP commands (one per argument) to a monitor socket. Same pattern as
# test-live-boot.sh.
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
# thresholds as test-live-boot.sh (SCREEN_MIN_COLOURS, near_black_pct <=
# 90).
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
# as test-live-boot.sh.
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
# PART A: boot the real, unmodified final ISO under OVMF, select the
# no-media-check GRUB entry (header point 4), wait, screendump, apply the
# colour heuristic. This is the authoritative "does the shipped file reach
# Cutefish under UEFI" gate.
# =============================================================================
echo "=============================================================="
echo " PART A: boot the real final ISO under OVMF, screendump + colour heuristic"
echo "=============================================================="

PARTA_SOCK="${MON_DIR}/partA.mon.sock"
PARTA_SCREEN_PPM="${LOG_DIR}/live-boot-uefi.partA.screen.ppm"
PARTA_SCREEN_PNG="${LOG_DIR}/live-boot-uefi.partA.screen.png"
rm -f "${PARTA_SCREEN_PPM}" "${PARTA_SCREEN_PNG}"

echo "==> booting ${OUT_ISO} (UEFI/OVMF: -M q35 -bios ${OVMF_PATH}, -accel kvm -cpu host, -vga virtio), selecting GRUB entry 0 (skip rd.live.check) after ${GRUB_MENU_SETTLE_SEC}s"
nohup qemu-system-x86_64 \
    -name "cutefish-el-live-boot-uefi-partA" \
    -M q35 -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
    -bios "${OVMF_PATH}" \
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
        echo "==> OK (Part A): the real final ISO rendered a real graphical screen under OVMF/UEFI after GRUB entry 0 + ${BOOT_WAIT_SEC}s (${partA_stats})."
    else
        echo "FATAL (Part A): the real final ISO's screendump does not look like a rendered desktop under OVMF/UEFI after GRUB entry 0 + ${BOOT_WAIT_SEC}s (${partA_stats}; need >= ${SCREEN_MIN_COLOURS} colours and <= 90% near-black)." >&2
        OVERALL_FAIL=1
    fi
fi

# =============================================================================
# PART B: build a throwaway, serial-console-enabled variant of the SAME
# live content (identical recipe to test-live-boot.sh's Part B), boot it
# under OVMF, and inspect the serial log for the FAIL_PATTERN/gdm-
# gnome-shell gates.
# =============================================================================
echo "=============================================================="
echo " PART B: throwaway serial-console variant under OVMF -- serial log evidence"
echo "=============================================================="

VARIANT_TREE="${TMP_DIR}/variant-tree"
VARIANT_ISO="${TMP_DIR}/live-boot-uefi-variant.iso"
mkdir -p "${VARIANT_TREE}/LiveOS" "${VARIANT_TREE}/boot/grub2"

echo "==> Building the throwaway serial-console variant ISO (same squashfs.img as the shipped ISO; only grub.cfg's default index + a console=ttyS0 kernel arg differ)"
podman run --rm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e BASE_ISO_BASENAME="${BASE_ISO_BASENAME}" \
    "${IMAGE}" bash -euc '
        set -euo pipefail
        command -v xorriso >/dev/null 2>&1 || dnf -y -q install xorriso

        cp /iso-work/live-iso-tree/LiveOS/squashfs.img /iso-work/.test-live-boot-uefi-tmp/variant-tree/LiveOS/squashfs.img
        cp /iso-work/live-iso-tree/boot/grub2/grub.cfg /iso-work/.test-live-boot-uefi-tmp/variant-tree/boot/grub2/grub.cfg

        GRUB="/iso-work/.test-live-boot-uefi-tmp/variant-tree/boot/grub2/grub.cfg"
        sed -i -e "s/^set default=\"1\"\$/set default=\"0\"/" "${GRUB}"
        sed -i -E "/rd\.live\.image\$/s/\$/ console=ttyS0,115200n8/" "${GRUB}"
        grep -qx "set default=\"0\"" "${GRUB}" || { echo "FATAL: failed to set grub default to 0" >&2; exit 1; }
        [[ "$(grep -c "console=ttyS0" "${GRUB}")" -eq 1 ]] || { echo "FATAL: expected exactly 1 kernel line with console=ttyS0 appended" >&2; exit 1; }

        rm -f /iso-work/.test-live-boot-uefi-tmp/live-boot-uefi-variant.iso
        # final-review fix, Minor finding 14: the -volid literal below must
        # match NEW_LABEL in build-live-iso.sh -- if you change one, change
        # all of them (also duplicated in test-live-boot.sh). Not derived
        # on purpose: this is a standalone test script by design.
        xorriso -indev "/iso-work/${BASE_ISO_BASENAME}" \
                -outdev /iso-work/.test-live-boot-uefi-tmp/live-boot-uefi-variant.iso \
                -boot_image any replay \
                -map /iso-work/.test-live-boot-uefi-tmp/variant-tree / \
                -volid Rocky-10-3-Cutefish-Edition \
                -compliance no_emul_toc \
                -commit
    ' >&2

[[ -f "${VARIANT_ISO}" ]] || fatal "the throwaway variant ISO was not produced at ${VARIANT_ISO}"
echo "==> variant ISO built: ${VARIANT_ISO} ($(stat -c %s "${VARIANT_ISO}") bytes)"

PARTB_SOCK="${MON_DIR}/partB.mon.sock"
PARTB_LOG="${LOG_DIR}/live-boot-uefi.partB.serial.log"
PARTB_SCREEN_PPM="${LOG_DIR}/live-boot-uefi.partB.screen.ppm"
PARTB_SCREEN_PNG="${LOG_DIR}/live-boot-uefi.partB.screen.png"
rm -f "${PARTB_LOG}" "${PARTB_SCREEN_PPM}" "${PARTB_SCREEN_PNG}"
touch "${PARTB_LOG}"

echo "==> booting the variant ISO (UEFI/OVMF: -M q35 -bios ${OVMF_PATH}, -accel kvm -cpu host, -vga virtio), default entry already set to skip rd.live.check, serial console captured to ${PARTB_LOG}"
nohup qemu-system-x86_64 \
    -name "cutefish-el-live-boot-uefi-partB" \
    -M q35 -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
    -bios "${OVMF_PATH}" \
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

# Same ANSI-stripping need as test-live-boot.sh: systemd colourises
# "[  OK  ]"/unit-name text with escape codes landing INSIDE the strings
# being searched for, so all matching below is against a stripped copy.
STRIPPED_LOG="${TMP_DIR}/partB.stripped.log"
sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' "${PARTB_LOG}" >"${STRIPPED_LOG}" 2>/dev/null || touch "${STRIPPED_LOG}"

echo "---- Part B serial log: last 60 relevant lines (ANSI stripped) ----"
tail -n 60 "${STRIPPED_LOG}" || true
echo "---- end Part B serial log excerpt ----"

# Hard-fail markers: identical FAIL_PATTERN to test-live-boot.sh.
FAIL_PATTERN='Failed to start|dependency failed|Entering emergency mode|You are in emergency mode|Reached target emergency\.target|Reached target rescue\.target|Kernel panic|Failed to allocate manager object|Freezing execution\.'

seen_fail=0 fail_line=""
if grep -qE "${FAIL_PATTERN}" "${STRIPPED_LOG}" 2>/dev/null; then
    seen_fail=1
    fail_line="$(grep -E "${FAIL_PATTERN}" "${STRIPPED_LOG}" | head -n1)"
fi

# Required negative check: no GNOME/gdm unit activation anywhere.
seen_gnome=0 gnome_line=""
if grep -qiE 'gdm\.service|gnome-shell' "${STRIPPED_LOG}" 2>/dev/null; then
    seen_gnome=1
    gnome_line="$(grep -iE 'gdm\.service|gnome-shell' "${STRIPPED_LOG}" | head -n1)"
fi

# Informational only (same as test-live-boot.sh header point 4): not
# reliably present on serial for this live-session boot even on a run
# confirmed via screendump to have reached a fully rendered desktop.
seen_sddm=0 seen_graphical=0
grep -qF 'Started sddm.service' "${STRIPPED_LOG}" 2>/dev/null && seen_sddm=1
grep -qF 'Reached target graphical.target' "${STRIPPED_LOG}" 2>/dev/null && seen_graphical=1
echo "    (informational) 'Started sddm.service' seen=${seen_sddm}, 'Reached target graphical.target' seen=${seen_graphical}"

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
echo "  Part A (real, unmodified final ISO, OVMF/UEFI) : $( [[ "${PARTA_OK}" -eq 1 ]] && echo PASS || echo FAIL ) -- screendump colour heuristic"
echo "  Part B (serial-console variant, OVMF/UEFI)     : $( [[ "${seen_fail}" -eq 0 && "${seen_gnome}" -eq 0 ]] && echo PASS || echo FAIL ) -- no failure marker, no gdm/gnome-shell"
echo "  Part B informational                            : sddm-line-seen=${seen_sddm} graphical-target-seen=${seen_graphical} own-screendump-graphical=${PARTB_SCREEN_OK}"
if [[ "${OVERALL_FAIL}" -eq 0 ]]; then
    echo "  ALL CHECKS PASSED: the real final Live ISO reaches a rendered Cutefish desktop under OVMF/UEFI, and the serial-console variant confirms no failure markers and no GNOME/gdm activation."
else
    echo "  ONE OR MORE CHECKS FAILED -- see FATAL lines above."
fi

exit "${OVERALL_FAIL}"
