#!/usr/bin/env bash
# test-second-boot.sh
#
# Task 10 of the Plan 3 ISO/kickstart work: the LAST open verification item.
# Task 8 produced and retained a real, kickstart/Anaconda-installed disk at
# disks/automatica.qcow2 -- a genuine Rocky-10.3-based install done through
# the actual install path (GRUB -> Anaconda -> kickstart %packages/%post),
# not Plan 2's container-based `dnf install` sanity check. This script boots
# THAT disk DIRECTLY, with no install media attached at all -- this is the
# system's SECOND boot, i.e. its first normal boot as an installed OS -- and
# verifies three things with real, pasted evidence:
#
#   1. The boot reaches SDDM's graphical greeter, not a text-mode login or
#      an emergency/rescue shell. Two independent signals are required:
#        a. systemd: sddm.service started AND graphical.target reached (serial
#           console) -- proves the kickstart's %post enable/set-default.
#        b. a greeter actually RENDERED: the guest gets a real virtual GPU
#           (`-vga virtio`, i.e. a virtio_gpu DRM device -- the
#           sddm-wayland-generic greeter runs on weston, which cannot start
#           without DRM; the earlier `-vga none` could never show one), and
#           at the end of the wait a QEMU-monitor screendump of the guest's
#           screen is taken, kept as evidence
#           (qemu-logs/second-boot.screen.png/.ppm), and asserted to be a
#           real graphical frame (thousands of distinct colours, not a
#           near-monochrome text console or a blank/black screen).
#      Why not the systemd journal (as first suggested by the final review):
#      the installed system's journal is VOLATILE (no /var/log/journal -- the
#      RHEL/Rocky default, checked offline on this exact disk), so nothing
#      from the boot survives for an offline read, and enabling persistent
#      journaling would mean changing the shipped kickstarts just for a test.
#      The screendump is a stronger signal anyway: it shows the greeter
#      itself, not a log line claiming it started.
#   2. `rpm -q cups cups-filters ghostscript hplip mactahoe-gtk-theme
#      mactahoe-icon-theme` all resolve on the installed disk.
#   3. /etc/os-release shows the Task 6 branding, NAME="Cutefish-EL".
#
# Ground truth, confirmed empirically against this exact disk while writing
# this script (not guessed), and treated as hard constraints:
#
#   1. Same as Task 8/9: `-cpu host` requires `-accel kvm` passed explicitly
#      (QEMU refuses `-cpu host` outright otherwise -- "requires KVM or
#      HVF"). This host has /dev/kvm usable without sudo, confirmed live.
#
#   2. This is a NORMAL systemd boot, not an Anaconda install -- there is no
#      "Starting automated install." or "Reached target reboot.target" to
#      watch for here (those are Task 8/9's install-specific markers and do
#      not apply). The actual, confirmed-by-direct-observation markers for
#      "reached a graphical SDDM login" on this disk's serial console are:
#        "Started sddm.service - Simple Desktop Display Manager."
#        "Reached target graphical.target - Graphical Interface."
#      Both lines were seen, in that order, in a real probe boot of this
#      disk. Checking BOTH (not just graphical.target alone) matters:
#      graphical.target can in principle be reached by a different
#      display-manager unit on a different system, so pairing it with the
#      sddm.service "Started" line specifically confirms SDDM is the
#      greeter that came up, not merely that *some* graphical target was
#      satisfied. A text-mode-only boot would instead stop at
#      multi-user.target without ever reaching graphical.target; an
#      emergency/rescue boot prints "Failed to start", "dependency
#      failed", or "You are in emergency mode" and never reaches either
#      target. All of these negative patterns are watched for too and
#      fail the run immediately if seen.
#      Note: systemd also starts serial-getty@ttyS0.service on this console
#      (RHEL/Rocky default, independent of the graphical target), so a
#      "login:" prompt appearing on the serial log AFTER the graphical
#      lines above is expected and not a sign anything went to text mode --
#      it is the serial console's own getty, running alongside SDDM on the
#      framebuffer console, not instead of it.
#
#   3. For checking package presence and /etc/os-release, driving an
#      interactive shell past SDDM over serial console is not a reasonable
#      option (SDDM does not expose a console login by design, and racing
#      a kernel-cmdline shell override before the greeter takes over is
#      fiddly and risks modifying the one remaining proof disk from Task 8).
#      Per the task brief, this script instead mounts the qcow2 filesystem
#      OFFLINE via guestfish/libguestfs -- while the disk is completely
#      powered off -- exactly like Task 8's Step 3 Chrome spot-check in
#      test-boot-iso.sh (same podman image, same
#      LIBGUESTFS_BACKEND=direct-to-avoid-libvirt-socket workaround, same
#      --device /dev/kvm passthrough so the libguestfs appliance itself
#      runs on KVM, not slow TCG).
#
#      Task 8's Chrome spot-check found guestfish's "is-file"/"command"
#      calls unreliable and switched to plain "ls /usr/bin" + host-side
#      grep. For this script's needs (an exact `rpm -q` resolution check,
#      which is what the task brief literally asks for, and the exact
#      content of /etc/os-release), a different guestfish quirk was found
#      and worked around instead: guestfish's "sh" command, when the
#      command it runs exits non-zero, raises a bare
#      "libguestfs: error: sh:" with NO captured output at all -- so if any
#      of the six `rpm -q` queries had failed, we would have gotten zero
#      detail about *which* package was missing. Confirmed by deliberately
#      querying a bogus package name: a plain `sh "rpm -q ..."` masked the
#      "package ... is not installed" line entirely. The fix, also
#      confirmed working: make the LAST command in the compound shell
#      string an `echo`, e.g.
#        sh "rpm -q pkg1 pkg2 ... 2>&1; echo RPMQ_EXIT=\$?"
#      so the "sh" call itself always exits 0 (guestfish never raises),
#      while rpm's real stdout/stderr AND its real exit code both survive
#      intact for this script to parse. This was verified empirically
#      against this exact disk for both the "all six resolve" case and a
#      deliberately-broken "one missing package" case before being used
#      for real below.
#
#   4. Running order matters for disk safety: the guestfish (offline,
#      disk powered off) checks run FIRST, against the completely
#      untouched disk, and the boot-and-watch step (which legitimately
#      writes boot-time state to the disk -- that IS what "second boot"
#      means) runs SECOND. Nothing after this script depends on the disk,
#      but there is no reason to risk the project's one remaining
#      kickstart-installed proof artifact, so this script never re-installs
#      or otherwise mutates it on purpose, and a non-destructive
#      `qemu-img check` confirms the disk is still structurally sound after
#      the boot-and-watch step completes.
#
# Usage: build/scripts/test-second-boot.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
DISKS_DIR="${ISO_WORK}/disks"
DISK="${DISKS_DIR}/automatica.qcow2"
LOG_DIR="${ISO_WORK}/qemu-logs"
TMP_DIR="${ISO_WORK}/.second-boot-tmp"
IMAGE="cutefish-el-rpmbuild:latest"

QEMU_RAM_MB=4096
QEMU_SMP=2
BOOT_TIMEOUT_SEC=90    # fixed wait budget before force-flushing the serial log
                       # and checking it (observed real completion: ~20s; see
                       # the flush-timing note at Step B below for why this is
                       # a fixed wait rather than a live-detection poll loop)
POLL_INTERVAL_SEC=5

REQUIRED_PACKAGES=(cups cups-filters ghostscript hplip mactahoe-gtk-theme mactahoe-icon-theme)

fatal() { echo "FATAL: $*" >&2; exit 1; }
require_bin() { command -v "$1" >/dev/null 2>&1 || fatal "$1 not found on PATH"; }

require_bin qemu-system-x86_64
require_bin qemu-img
require_bin podman
require_bin python3

[[ -f "${DISK}" ]] || fatal "installed disk not found at ${DISK} -- run build-and-test the install (Task 8) first"

mkdir -p "${LOG_DIR}" "${TMP_DIR}"
cleanup_tmp() { rm -rf "${TMP_DIR}"; }
trap cleanup_tmp EXIT

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Disk under test (installed system, second boot): ${DISK}"

OVERALL_FAIL=0

# ---------------------------------------------------------------------------
# Step A: offline inspection via guestfish, disk fully powered off.
#   A1. rpm -q for the six required packages.
#   A2. /etc/os-release content, checked for the Task 6 branding.
# ---------------------------------------------------------------------------
echo "=============================================================="
echo " Step A: offline guestfish inspection (disk powered off)"
echo "=============================================================="

RPM_QUERY="${REQUIRED_PACKAGES[*]}"
INSPECT_OUT="$(mktemp "${TMP_DIR}/guestfish-inspect.XXXXXX")"

set +e
podman run --rm --device /dev/kvm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e LIBGUESTFS_BACKEND=direct \
    "${IMAGE}" bash -euo pipefail -c '
        command -v guestfish >/dev/null 2>&1 || dnf -y -q install libguestfs-tools-c

        echo "=== /etc/os-release ==="
        guestfish --ro -a /iso-work/disks/automatica.qcow2 -i cat /etc/os-release

        echo "=== rpm -q '"${RPM_QUERY}"' ==="
        guestfish --ro -a /iso-work/disks/automatica.qcow2 -i \
            sh "rpm -q '"${RPM_QUERY}"' 2>&1; echo RPMQ_EXIT=\$?"
    ' >"${INSPECT_OUT}" 2>&1
rc=$?
set -e
echo "---- guestfish inspection output ----"
cat "${INSPECT_OUT}"
echo "---- end guestfish inspection output ----"

if [[ "${rc}" -ne 0 ]]; then
    echo "FATAL: guestfish offline inspection itself failed (podman/guestfish exit ${rc}) -- see output above" >&2
    OVERALL_FAIL=1
else
    # --- A2: os-release branding check ---
    if grep -qF 'NAME="Cutefish-EL"' "${INSPECT_OUT}"; then
        echo "==> OK: /etc/os-release shows NAME=\"Cutefish-EL\" (Task 6 branding present)."
    else
        echo "FATAL: /etc/os-release does not contain NAME=\"Cutefish-EL\" -- branding missing or disk unreadable." >&2
        OVERALL_FAIL=1
    fi

    # --- A1: rpm -q package resolution check ---
    rpmq_exit_line="$(grep -oE 'RPMQ_EXIT=[0-9]+' "${INSPECT_OUT}" | tail -n1 || true)"
    if [[ -z "${rpmq_exit_line}" ]]; then
        echo "FATAL: never saw an RPMQ_EXIT= marker in the guestfish output -- rpm -q check could not be evaluated." >&2
        OVERALL_FAIL=1
    elif [[ "${rpmq_exit_line}" != "RPMQ_EXIT=0" ]]; then
        echo "FATAL: rpm -q exited non-zero (${rpmq_exit_line}) -- at least one of [${REQUIRED_PACKAGES[*]}] did not resolve. See 'package ... is not installed' lines above." >&2
        OVERALL_FAIL=1
    else
        missing=0
        for pkg in "${REQUIRED_PACKAGES[@]}"; do
            # Require a version-looking suffix starting with a digit right
            # after the hyphen, so "cups" doesn't false-match a
            # "cups-filters-..." NEVRA line (both are in the same list).
            if ! grep -qE "^${pkg//./\\.}-[0-9]" "${INSPECT_OUT}"; then
                echo "FATAL: no NEVRA line for required package '${pkg}' found in rpm -q output, despite RPMQ_EXIT=0." >&2
                missing=1
            fi
        done
        if [[ "${missing}" -eq 0 ]]; then
            echo "==> OK: all required packages resolve (${REQUIRED_PACKAGES[*]})."
        else
            OVERALL_FAIL=1
        fi
    fi
fi
rm -f "${INSPECT_OUT}"

# ---------------------------------------------------------------------------
# Step B: boot the disk for real (no install media attached) and watch the
# serial console reach SDDM's graphical target.
# ---------------------------------------------------------------------------
echo "=============================================================="
echo " Step B: second boot -- watch for SDDM / graphical.target"
echo "=============================================================="

BOOT_LOG="${LOG_DIR}/second-boot.serial.log"
RUN_LOG="${LOG_DIR}/second-boot.qemu.run.log"
rm -f "${BOOT_LOG}" "${RUN_LOG}"
touch "${BOOT_LOG}"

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

SCREEN_PPM="${LOG_DIR}/second-boot.screen.ppm"
SCREEN_PNG="${LOG_DIR}/second-boot.screen.png"
rm -f "${SCREEN_PPM}" "${SCREEN_PNG}"
# HMP monitor on a unix socket, used only to take the screendump. Kept in a
# short /tmp path: unix socket paths must be < 108 bytes, which a custom
# CUTEFISH_EL_ISO_WORK could exceed.
MON_DIR="$(mktemp -d /tmp/cfel-mon.XXXXXX)"
MON_SOCK="${MON_DIR}/mon.sock"
trap 'cleanup_tmp; rm -rf "${MON_DIR}"' EXIT

# Send HMP commands (one per argument) to the monitor socket.
hmp() {
    python3 -I - "${MON_SOCK}" "$@" <<'PYEOF'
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
    time.sleep(3)
    try:
        s.recv(65536)
    except socket.timeout:
        pass
s.close()
PYEOF
}

echo "==> booting ${DISK} directly (no -cdrom, -accel kvm -cpu host, -vga virtio so a real DRM device exists for the greeter), serial console captured to ${BOOT_LOG}"
nohup qemu-system-x86_64 \
    -name "cutefish-el-second-boot" \
    -M pc -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
    -drive file="${DISK}",if=virtio,format=qcow2 \
    -boot order=c \
    -serial file:"${BOOT_LOG}" \
    -display none -vga virtio -monitor unix:"${MON_SOCK}",server,nowait -no-reboot \
    >"${RUN_LOG}" 2>&1 &
qpid=$!
disown "${qpid}" 2>/dev/null || true

# Empirically discovered gotcha, confirmed on this exact disk while writing
# this script: QEMU's `-serial file:X` chardev backend does NOT reliably
# flush guest output to X incrementally while the guest is still running --
# a live poll loop grep'ing X every few seconds saw ZERO of the success
# markers below for the full length of a 300s wait on a boot that, per the
# backing qcow2's own mtime, actually finished in well under 30 real
# seconds; the complete, correct content (through the login prompt) only
# showed up in X once the qemu process was killed and its chardev closed,
# which forces the flush. (Task 8/9's much longer unattended-install watch
# in test-boot-iso.sh never hit this because a 45-minute install vastly
# outlasts whatever the internal flush interval is; a ~20s plain boot does
# not.) The robust fix used here: do NOT try to detect success live. Just
# wait a fixed, generously-sized real-time budget (BOOT_TIMEOUT_SEC, ~7x
# the ~20s observed completion time) for the guest to reach a steady state,
# force-kill qemu (which flushes the log in full), and only THEN grep the
# now-complete log for both the success markers and any failure markers.
elapsed=0
while (( elapsed < BOOT_TIMEOUT_SEC )); do
    if ! kill -0 "${qpid}" 2>/dev/null; then
        echo "    t=${elapsed}s: qemu process exited on its own before the wait budget ran out"
        break
    fi
    sleep "${POLL_INTERVAL_SEC}"
    elapsed=$(( elapsed + POLL_INTERVAL_SEC ))
done
echo "==> waited ${elapsed}s; taking a screendump of the guest's screen via the QEMU monitor"
if kill -0 "${qpid}" 2>/dev/null; then
    hmp "screendump ${SCREEN_PPM}" || echo "    WARNING: monitor screendump (ppm) command failed" >&2
    # PNG copy purely for humans viewing the evidence; best-effort.
    hmp "screendump ${SCREEN_PNG} -f png" || true
fi
echo "==> stopping qemu now to force the serial log to flush fully, then inspecting it"

stop_qemu "${qpid}"

# Second empirically discovered gotcha: QEMU's serial console output is
# colorized by systemd (TERM-aware "[  OK  ]" lines), and the ANSI escape
# codes land IN BETWEEN the words of the exact strings we care about, e.g.
# the raw byte sequence is "Started \x1b[0;1;39msddm.service\x1b[0m - ..."
# -- so a plain `grep -F 'Started sddm.service'` against the raw log can
# never match, even once the content is fully flushed. All pattern
# matching below is therefore done against an ANSI-stripped copy of the
# log, not the raw file; the raw file is kept as-is for the final tail
# dump so the pasted evidence shows exactly what the serial console sent.
STRIPPED_LOG="${TMP_DIR}/second-boot.stripped.log"
sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' "${BOOT_LOG}" >"${STRIPPED_LOG}"

echo "---- relevant serial console lines (ANSI escapes stripped), from the fully-flushed log ----"
grep -E 'Started sddm\.service|Reached target multi-user\.target|Reached target graphical\.target|serial-getty|login:' "${STRIPPED_LOG}" || true
echo "---- end relevant serial console lines ----"

FAIL_PATTERN='Failed to start|dependency failed|Entering emergency mode|You are in emergency mode|Reached target emergency\.target|Reached target rescue\.target|Kernel panic'
seen_fail=0 fail_line="" seen_sddm=0 seen_graphical=0

if grep -qE "${FAIL_PATTERN}" "${STRIPPED_LOG}" 2>/dev/null; then
    seen_fail=1
    fail_line="$(grep -E "${FAIL_PATTERN}" "${STRIPPED_LOG}" | head -n1)"
fi
grep -qF 'Started sddm.service' "${STRIPPED_LOG}" 2>/dev/null && seen_sddm=1
grep -qF 'Reached target graphical.target' "${STRIPPED_LOG}" 2>/dev/null && seen_graphical=1

if [[ "${seen_fail}" -eq 1 ]]; then
    echo "FATAL: boot hit a failure/emergency-mode marker:" >&2
    echo "${fail_line}" >&2
    echo "---- last 120 lines of ${BOOT_LOG} ----" >&2
    tail -n 120 "${BOOT_LOG}" >&2
    OVERALL_FAIL=1
elif [[ "${seen_sddm}" -eq 0 || "${seen_graphical}" -eq 0 ]]; then
    echo "FATAL: the fully-flushed serial log never shows both 'Started sddm.service' and 'Reached target graphical.target' (sddm seen=${seen_sddm}, graphical seen=${seen_graphical}) -- boot did not reach a graphical SDDM login." >&2
    tail -n 120 "${BOOT_LOG}" >&2
    OVERALL_FAIL=1
else
    echo "==> OK: second boot reached SDDM's graphical target cleanly (sddm.service started, graphical.target reached, no emergency/rescue/failure markers)."
fi

# --- greeter actually rendered? (screendump analysis, see header point 1b) ---
# A text console (fbcon/getty) or a blank screen has a handful of distinct
# colours; the SDDM greeter (wallpaper gradient + anti-aliased text) has
# thousands. The thresholds are deliberately far apart from both.
SCREEN_MIN_COLOURS=1000
if [[ ! -s "${SCREEN_PPM}" ]]; then
    echo "FATAL: no screendump was captured at ${SCREEN_PPM} -- cannot confirm a greeter rendered." >&2
    OVERALL_FAIL=1
else
    screen_stats="$(python3 -I - "${SCREEN_PPM}" <<'PYEOF'
import re, sys
data = open(sys.argv[1], "rb").read()
# Binary PPM (P6): magic, width, height, maxval, ONE whitespace byte, then
# raw RGB. QEMU writes no comments.
m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+(\d+)\s", data)
assert m, "not a P6 ppm"
w, h = int(m.group(1)), int(m.group(2))
pix = data[m.end(): m.end() + w * h * 3]
colours = set(pix[i:i + 3] for i in range(0, len(pix), 3))
dark = sum(1 for i in range(0, len(pix), 3) if pix[i] < 16 and pix[i + 1] < 16 and pix[i + 2] < 16)
print(f"width={w} height={h} distinct_colours={len(colours)} near_black_pct={100 * dark // (w * h)}")
PYEOF
)" || screen_stats="ANALYSIS-FAILED"
    echo "    screendump: ${SCREEN_PPM} (${screen_stats}); human-viewable copy: ${SCREEN_PNG}"
    n_colours="$(sed -n 's/.*distinct_colours=\([0-9]*\).*/\1/p' <<<"${screen_stats}")"
    black_pct="$(sed -n 's/.*near_black_pct=\([0-9]*\).*/\1/p' <<<"${screen_stats}")"
    if [[ -z "${n_colours}" || -z "${black_pct}" ]]; then
        echo "FATAL: could not analyse the screendump (${screen_stats})." >&2
        OVERALL_FAIL=1
    elif (( n_colours < SCREEN_MIN_COLOURS || black_pct > 90 )); then
        echo "FATAL: the screendump does not look like a rendered greeter (${n_colours} distinct colours, ${black_pct}% near-black; need >= ${SCREEN_MIN_COLOURS} colours and <= 90% near-black) -- most likely a text console or blank screen." >&2
        OVERALL_FAIL=1
    else
        echo "==> OK: a graphical greeter was rendered on the guest's virtual GPU (${n_colours} distinct colours, ${black_pct}% near-black) -- see ${SCREEN_PNG}."
    fi
fi

# ---------------------------------------------------------------------------
# Step C: confirm the disk is still structurally sound (non-destructive).
# ---------------------------------------------------------------------------
echo "=============================================================="
echo " Step C: post-boot disk integrity check (non-destructive)"
echo "=============================================================="
if qemu-img check "${DISK}" >"${TMP_DIR}/qemu-img-check.out" 2>&1; then
    echo "==> OK: qemu-img check reports no errors on ${DISK} after the second boot."
    tail -n 5 "${TMP_DIR}/qemu-img-check.out"
else
    echo "FATAL: qemu-img check reported problems with ${DISK} after the second boot:" >&2
    cat "${TMP_DIR}/qemu-img-check.out" >&2
    OVERALL_FAIL=1
fi

echo "=============================================================="
echo " SUMMARY"
echo "=============================================================="
if [[ "${OVERALL_FAIL}" -eq 0 ]]; then
    echo "  ALL CHECKS PASSED: packages resolve, os-release is branded, second boot reaches SDDM/graphical.target, a greeter is rendered on screen, disk intact."
else
    echo "  ONE OR MORE CHECKS FAILED -- see FATAL lines above."
fi

exit "${OVERALL_FAIL}"
