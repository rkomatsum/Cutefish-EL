#!/usr/bin/env bash
# test-boot-iso.sh
#
# Task 8 of the Plan 3 ISO/kickstart work: boots the final Cutefish-EL ISO
# (Task 7's output) in QEMU, BIOS mode, for all four kickstart variants:
#
#   - automatica          : full unattended install, must complete cleanly.
#   - automatica-chrome   : full unattended install (+ Google Chrome),
#                           must complete cleanly.
#   - interactiva         : smoke test only -- must render a real graphical
#                           screen with no real package/dependency problem.
#   - interactiva-chrome  : same, + Google Chrome in %packages.
#
# Ground truth, confirmed empirically while writing this script (not
# guessed), and treated as hard constraints:
#
#   1. QEMU's default CPU model is too old for Rocky 10's glibc baseline
#      ("CPU does not support x86-64-v2" panic). `-cpu host` is mandatory.
#      It additionally requires an accelerator to be explicitly selected
#      -- QEMU refuses `-cpu host` outright ("requires KVM or HVF") unless
#      `-accel kvm` is also passed. This host has /dev/kvm usable without
#      sudo (confirmed live), so every invocation below passes
#      `-accel kvm -cpu host`.
#
#   2. The kickstarts use `graphical` (not `text`, see generate-kickstarts.sh)
#      since a real-world install showed the installer should be graphical,
#      not text, and nothing in the base ISO required text mode. Anaconda's
#      interactive screens move to their own virtual terminal (gnome-kiosk
#      on VT6) and no longer print their own progress banners to the main
#      tmux tab mirrored on the serial console -- the old "Starting
#      automated install." marker this script used to key on no longer
#      appears in EITHER mode. What still appears on the serial console in
#      both modes, because it comes from the shared tmux "main" tab before
#      the display backend takes over, is Anaconda's own startup banner
#      ("anaconda X.Y.Z... for Rocky Linux ... started."), used below as
#      the "installer actually started" marker. What *does* distinguish a
#      real package/dependency problem is a "Problem N:" or "nothing
#      provides" line, which must never appear for any variant.
#
#   3. A clean, successful UNATTENDED install (automatica/automatica-chrome)
#      ends with "Reached target reboot.target" / "reboot: Restarting
#      system" on the serial console, because both kickstarts end with the
#      `reboot` command. `-no-reboot` is passed to every QEMU invocation so
#      that this guest-triggered reset causes QEMU itself to exit/pause
#      instead of looping back into the CD-ROM (which would re-run the
#      installer forever) -- this also means we do not need to juggle
#      `-boot once=`, a plain `-boot order=d` (always boot the ISO first)
#      is enough, since the only boot that ever happens is the first one.
#
#   4. For the two INTERACTIVA kickstarts (which deliberately omit
#      partitioning/rootpw/user so a human can choose), there is no text
#      hub to parse any more (point 2): the hub and its spokes render on
#      gnome-kiosk's own virtual terminal, which the serial console cannot
#      see. This script's success criterion for the interactiva variants is
#      therefore: (a) no "Problem N:"/"nothing provides" line ever appeared
#      on the serial console, and (b) a QEMU-monitor screendump taken after
#      a generous fixed wait shows a real rendered graphical screen (many
#      distinct colours, not a handful from a blank/text console) -- the
#      same screendump+colour-heuristic technique test-second-boot.sh uses
#      to confirm the installed system's SDDM greeter actually renders.
#      This cannot independently confirm which specific spoke is showing,
#      but a human-facing interactive kickstart has no further automatic
#      progress to assert anyway; the PNG copy saved alongside each log is
#      there for a human to look at directly.
#
#   5. GRUB entry selection + serial console (rewritten in the Plan 3
#      final-review fix wave). The shipped ISO's menu defaults to
#      "Interactiva" (index 2, project-owner decision -- an unattended
#      timeout must never wipe disks) and its four entries pass only
#      `console=tty0` (so a real PC's monitor shows the installer). This
#      script needs, for EACH of the four variants, (a) that variant's entry
#      as the GRUB default, and (b) `console=ttyS0,115200n8` on its kernel
#      line, so Anaconda's output reaches the `-serial file:` log watched
#      below. So ALL FOUR variants -- symmetrically, no special case for
#      whichever entry the shipped ISO happens to default to -- get a
#      throwaway per-variant ISO (build_variant_iso) built with the exact
#      same podman+xorriso recipe build-iso.sh uses (`-indev <base ISO>
#      -outdev <variant iso> -boot_image any replay -map <assembled tree> /
#      ... -compliance no_emul_toc -commit`), plus two extra `-map`s that
#      overlay patched COPIES of boot/grub2/grub.cfg and EFI/BOOT/grub.cfg
#      (a later -map of a single file replaces that path in the image;
#      verified). The shared assembled tree is never modified, so there is
#      nothing to restore if this script is interrupted. Each variant ISO's
#      grub.cfg files are extracted back out and checked before booting.
#      This was chosen over scripting QEMU-monitor keypresses into GRUB
#      because the swapped default plus the existing 60s timeout boots the
#      right entry completely hands-off. Re-deriving from the pristine BASE
#      ISO (as build-iso.sh does) matters: using the already-remastered
#      output ISO as -indev makes xorriso warn about a hidden El-Torito
#      image and exit SORRY(32).
#
#      Installed-system side effect, relied on by test-second-boot.sh:
#      Anaconda carries `console=` arguments over to the installed system's
#      bootloader, so disks/automatica.qcow2 also logs to ttyS0 on its own
#      boots. That comes only from this test harness's per-variant copy;
#      a system installed from the shipped ISO does not get it.
#
# Usage: build/scripts/test-boot-iso.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
BASE_ISO_BASENAME="Rocky-10.3-20261113.0-x86_64-minimal.iso"
BASE_ISO="${ISO_WORK}/${BASE_ISO_BASENAME}"
TREE_DIR="${ISO_WORK}/tree"
OUT_ISO="${ISO_WORK}/out/Cutefish-EL-10.3-x86_64.iso"
DISKS_DIR="${ISO_WORK}/disks"
VARIANTS_DIR="${ISO_WORK}/variants"
LOG_DIR="${ISO_WORK}/qemu-logs"
SMOKE_TMP_DIR="${ISO_WORK}/.smoketest-tmp"
IMAGE="cutefish-el-rpmbuild:latest"

QEMU_RAM_MB=4096
QEMU_SMP=2
INSTALL_TIMEOUT_SEC=2700   # 45 min budget per full unattended install
POLL_INTERVAL_SEC=10

fatal() { echo "FATAL: $*" >&2; exit 1; }
require_bin() { command -v "$1" >/dev/null 2>&1 || fatal "$1 not found on PATH"; }

require_bin qemu-system-x86_64
require_bin qemu-img
require_bin podman

[[ -f "${OUT_ISO}" ]] || fatal "final ISO not found at ${OUT_ISO} -- run build-iso.sh (Task 7) first"
[[ -f "${BASE_ISO}" ]] || fatal "base ISO not found at ${BASE_ISO} -- run download-and-verify-iso.sh first"
[[ -d "${TREE_DIR}" ]] || fatal "assembled tree not found at ${TREE_DIR} -- run build-iso.sh first"
[[ -f "${TREE_DIR}/boot/grub2/grub.cfg" ]] || fatal "${TREE_DIR}/boot/grub2/grub.cfg missing"
[[ -f "${TREE_DIR}/EFI/BOOT/grub.cfg" ]] || fatal "${TREE_DIR}/EFI/BOOT/grub.cfg missing"

mkdir -p "${DISKS_DIR}" "${VARIANTS_DIR}" "${LOG_DIR}" "${SMOKE_TMP_DIR}"

# HMP monitor socket dir for screendumps (interactiva hub check, point 4).
# Kept in a short /tmp path: unix socket paths must be < 108 bytes, which a
# custom CUTEFISH_EL_ISO_WORK could exceed. Same technique as
# test-second-boot.sh.
MON_DIR="$(mktemp -d /tmp/cfel-mon.XXXXXX)"

cleanup_tmp() { rm -rf "${SMOKE_TMP_DIR}" "${MON_DIR}"; }
trap cleanup_tmp EXIT

# Send HMP commands (one per argument) to a monitor socket.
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
    time.sleep(3)
    try:
        s.recv(65536)
    except socket.timeout:
        pass
s.close()
PYEOF
}

# Analyse a PPM screendump for "does this look like a rendered graphical
# screen" (many distinct colours) vs. a blank/text console (a handful).
# Same heuristic and threshold as test-second-boot.sh.
SCREEN_MIN_COLOURS=1000
screendump_looks_graphical() {
    local ppm="$1" stats n_colours black_pct
    [[ -s "${ppm}" ]] || { echo "    no screendump captured at ${ppm}" >&2; return 1; }
    stats="$(python3 -I - "${ppm}" <<'PYEOF'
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
)" || { echo "    screendump analysis failed" >&2; return 1; }
    echo "    screendump: ${ppm} (${stats})"
    n_colours="$(sed -n 's/.*distinct_colours=\([0-9]*\).*/\1/p' <<<"${stats}")"
    black_pct="$(sed -n 's/.*near_black_pct=\([0-9]*\).*/\1/p' <<<"${stats}")"
    [[ -n "${n_colours}" && -n "${black_pct}" ]] || { echo "    could not parse screendump stats" >&2; return 1; }
    (( n_colours >= SCREEN_MIN_COLOURS && black_pct <= 90 ))
}

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Final ISO under test: ${OUT_ISO} (each variant boots a throwaway copy derived from its assembled tree; see header point 5)"

# --- build a throwaway per-variant ISO: GRUB default swapped to menu index
#     $1 (0=Automatica, 1=Automatica+Chrome, 2=Interactiva,
#     3=Interactiva+Chrome) and `console=ttyS0,115200n8` appended to the
#     kernel line of the entry whose kickstart is /ks/$2.cfg, written to $3.
#     See header point 5. ---
build_variant_iso() {
    local idx="$1" ks_name="$2" out_path="$3"
    local work rel_work out_basename rel_out rc f n_serial default_line

    work="$(mktemp -d "${SMOKE_TMP_DIR}/variant-${ks_name}.XXXXXX")"
    rel_work="${work#"${ISO_WORK}/"}"
    cp "${TREE_DIR}/boot/grub2/grub.cfg" "${work}/bios.grub.cfg"
    cp "${TREE_DIR}/EFI/BOOT/grub.cfg" "${work}/efi.grub.cfg"

    for f in "${work}/bios.grub.cfg" "${work}/efi.grub.cfg"; do
        sed -i -e "s/^set default=\"[0-9]*\"\$/set default=\"${idx}\"/" \
               -e "/inst\.ks=.*\/ks\/${ks_name}\.cfg /s/\$/ console=ttyS0,115200n8/" "${f}"
        grep -qx "set default=\"${idx}\"" "${f}" \
            || fatal "failed to set grub default to \"${idx}\" in ${f}"
        n_serial="$(grep -c "/ks/${ks_name}\.cfg .*console=ttyS0,115200n8\$" "${f}" || true)"
        [[ "${n_serial}" -eq 1 ]] \
            || fatal "expected exactly 1 kernel line for /ks/${ks_name}.cfg with console=ttyS0 appended in ${f}, found ${n_serial}"
        [[ "$(grep -c "console=ttyS0" "${f}")" -eq 1 ]] \
            || fatal "${f}: console=ttyS0 appears on more than the one entry under test"
    done

    out_basename="$(basename "${out_path}")"
    rel_out="variants/${out_basename}"
    rm -f "${out_path}"

    set +e
    podman run --rm \
        -v "${ISO_WORK}:/iso-work:Z" \
        -e BASE_ISO_BASENAME="${BASE_ISO_BASENAME}" \
        -e REL_OUT="${rel_out}" \
        -e REL_WORK="${rel_work}" \
        "${IMAGE}" bash -euc '
            command -v xorriso >/dev/null 2>&1 || dnf -y install xorriso
            xorriso -indev "/iso-work/${BASE_ISO_BASENAME}" \
                    -outdev "/iso-work/${REL_OUT}" \
                    -boot_image any replay \
                    -map /iso-work/tree / \
                    -map "/iso-work/${REL_WORK}/bios.grub.cfg" /boot/grub2/grub.cfg \
                    -map "/iso-work/${REL_WORK}/efi.grub.cfg" /EFI/BOOT/grub.cfg \
                    -compliance no_emul_toc \
                    -commit
            # Read both grub.cfg files back out of the produced image so the
            # host can check the overlay really landed.
            xorriso -osirrox on -indev "/iso-work/${REL_OUT}" \
                    -extract /boot/grub2/grub.cfg "/iso-work/${REL_WORK}/check.bios.grub.cfg" \
                    -extract /EFI/BOOT/grub.cfg "/iso-work/${REL_WORK}/check.efi.grub.cfg"
        ' >&2
    rc=$?
    set -e

    [[ "${rc}" -eq 0 ]] || fatal "xorriso remaster for variant ${ks_name} (GRUB default index ${idx}) failed (exit ${rc})"
    [[ -f "${out_path}" ]] || fatal "expected variant ISO was not produced at ${out_path}"
    cmp -s "${work}/bios.grub.cfg" "${work}/check.bios.grub.cfg" \
        || fatal "variant ISO ${out_path}: boot/grub2/grub.cfg inside the image is not the patched copy"
    cmp -s "${work}/efi.grub.cfg" "${work}/check.efi.grub.cfg" \
        || fatal "variant ISO ${out_path}: EFI/BOOT/grub.cfg inside the image is not the patched copy"
    default_line="$(grep -m1 '^set default=' "${work}/check.bios.grub.cfg")"
    echo "==> built throwaway variant ISO for ${ks_name}: ${out_path}"
    echo "    in-image grub.cfg (BIOS and EFI identical to the patched copies): ${default_line}"
    grep "/ks/${ks_name}\.cfg " "${work}/check.bios.grub.cfg" | sed 's/^[[:space:]]*/    BIOS kernel line: /'
    grep "/ks/${ks_name}\.cfg " "${work}/check.efi.grub.cfg" | sed 's/^[[:space:]]*/    EFI  kernel line: /'
    rm -rf "${work}"
}

# Best-effort terminate a QEMU PID and wait for it to actually exit, so the
# qcow2 file is flushed/closed before we touch it again.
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

# --- Full unattended install: automatica / automatica-chrome ---
run_full_install() {
    local variant="$1" iso_path="$2"
    local disk="${DISKS_DIR}/${variant}.qcow2"
    local log="${LOG_DIR}/${variant}.serial.log"
    local runlog="${LOG_DIR}/${variant}.qemu.run.log"
    local sock="${MON_DIR}/${variant}.mon.sock"
    local qpid elapsed=0
    local seen_install=0 seen_done=0 seen_problem=0 problem_line=""

    rm -f "${disk}" "${log}" "${runlog}"
    qemu-img create -f qcow2 "${disk}" 20G >/dev/null
    touch "${log}"

    # -vga virtio (not -vga none): the graphical kickstart needs a real
    # virtual GPU for gnome-kiosk/mutter to start against, same as any real
    # PC this ISO targets. Confirmed empirically: with -vga none (no
    # display device at all, which no real target hardware lacks), Wayland
    # startup fails and Anaconda stops at an interactive "use RDP or text
    # mode?" prompt -- even for this fully unattended kickstart -- because
    # upstream Anaconda's automated-install check for that prompt only
    # looks at whether text/cmdline mode was requested, not at why the
    # display failed. Monitor socket kept for parity with run_hub_smoke,
    # though no screendump is taken here (the reboot.target marker is
    # sufficient evidence of success for the full-install variants).
    echo "==> [${variant}] booting QEMU (BIOS, -accel kvm -cpu host, -vga virtio) for a full unattended install"
    nohup qemu-system-x86_64 \
        -name "cutefish-el-${variant}" \
        -M pc -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
        -drive file="${disk}",if=virtio,format=qcow2 \
        -cdrom "${iso_path}" \
        -boot order=d \
        -serial file:"${log}" \
        -display none -vga virtio -monitor unix:"${sock}",server,nowait -no-reboot \
        >"${runlog}" 2>&1 &
    qpid=$!
    disown "${qpid}" 2>/dev/null || true

    while (( elapsed < INSTALL_TIMEOUT_SEC )); do
        if grep -qE 'Problem [0-9]+:|nothing provides' "${log}" 2>/dev/null; then
            seen_problem=1
            problem_line="$(grep -E 'Problem [0-9]+:|nothing provides' "${log}")"
            break
        fi
        if [[ "${seen_install}" -eq 0 ]] && grep -qE 'anaconda [0-9].*started\.' "${log}" 2>/dev/null; then
            seen_install=1
            echo "    [${variant}] t=${elapsed}s: saw Anaconda's startup banner"
        fi
        if grep -qE 'Reached target reboot\.target|reboot: Restarting system' "${log}" 2>/dev/null; then
            seen_done=1
            echo "    [${variant}] t=${elapsed}s: saw reboot.target / 'reboot: Restarting system'"
            break
        fi
        if ! kill -0 "${qpid}" 2>/dev/null; then
            echo "    [${variant}] t=${elapsed}s: qemu process exited early"
            break
        fi
        sleep "${POLL_INTERVAL_SEC}"
        elapsed=$(( elapsed + POLL_INTERVAL_SEC ))
    done

    stop_qemu "${qpid}"

    if [[ "${seen_problem}" -eq 1 ]]; then
        echo "FATAL: [${variant}] dependency/package problem detected in the serial console:" >&2
        echo "${problem_line}" >&2
        echo "---- last 80 lines of ${log} ----" >&2
        tail -n 80 "${log}" >&2
        return 1
    fi
    if [[ "${seen_install}" -eq 0 ]]; then
        echo "FATAL: [${variant}] never saw Anaconda's startup banner -- install likely blocked before starting or crashed earlier" >&2
        tail -n 120 "${log}" >&2
        return 1
    fi
    if [[ "${seen_done}" -eq 0 ]]; then
        echo "FATAL: [${variant}] timed out after ${elapsed}s without reaching reboot.target / 'reboot: Restarting system'" >&2
        tail -n 120 "${log}" >&2
        return 1
    fi
    echo "==> [${variant}] SUCCESS: clean unattended install (Anaconda started ... Reached target reboot.target), disk kept at ${disk}"
    return 0
}

# --- Graphical-hub-only smoke test: interactiva / interactiva-chrome ---
# No text hub to parse any more (header point 4) -- wait a fixed, generous
# budget, then confirm via a QEMU-monitor screendump that a real graphical
# screen rendered (the interactive spokes live on gnome-kiosk's own VT,
# invisible to the serial console).
HUB_SCREENDUMP_WAIT_SEC=240

run_hub_smoke() {
    local variant="$1" iso_path="$2"
    local disk="${SMOKE_TMP_DIR}/${variant}.qcow2"
    local log="${LOG_DIR}/${variant}.serial.log"
    local runlog="${LOG_DIR}/${variant}.qemu.run.log"
    local screen_ppm="${LOG_DIR}/${variant}.screen.ppm"
    local screen_png="${LOG_DIR}/${variant}.screen.png"
    local sock="${MON_DIR}/${variant}.mon.sock"
    local qpid elapsed=0
    local seen_problem=0 problem_line=""

    rm -f "${disk}" "${log}" "${runlog}" "${screen_ppm}" "${screen_png}"
    qemu-img create -f qcow2 "${disk}" 20G >/dev/null
    touch "${log}"

    echo "==> [${variant}] booting QEMU (BIOS, -accel kvm -cpu host, -vga virtio) for a graphical-hub smoke test (no further interaction)"
    nohup qemu-system-x86_64 \
        -name "cutefish-el-${variant}" \
        -M pc -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
        -drive file="${disk}",if=virtio,format=qcow2 \
        -cdrom "${iso_path}" \
        -boot order=d \
        -serial file:"${log}" \
        -display none -vga virtio -monitor unix:"${sock}",server,nowait -no-reboot \
        >"${runlog}" 2>&1 &
    qpid=$!
    disown "${qpid}" 2>/dev/null || true

    # Still watch the serial console for a real dependency/package problem
    # (point 2/4): those come from the shared tmux "log"/"shell" tabs,
    # which keep working regardless of display mode. Give up early if QEMU
    # itself exits (crash), otherwise just wait out the fixed budget --
    # there is no text hub prompt to detect any more.
    while (( elapsed < HUB_SCREENDUMP_WAIT_SEC )); do
        if grep -qE 'Problem [0-9]+:|nothing provides' "${log}" 2>/dev/null; then
            seen_problem=1
            problem_line="$(grep -E 'Problem [0-9]+:|nothing provides' "${log}")"
            break
        fi
        if ! kill -0 "${qpid}" 2>/dev/null; then
            echo "    [${variant}] t=${elapsed}s: qemu process exited early"
            break
        fi
        sleep "${POLL_INTERVAL_SEC}"
        elapsed=$(( elapsed + POLL_INTERVAL_SEC ))
    done

    local qemu_alive=0
    kill -0 "${qpid}" 2>/dev/null && qemu_alive=1

    if [[ "${seen_problem}" -eq 0 && "${qemu_alive}" -eq 1 ]]; then
        hmp "${sock}" "screendump ${screen_ppm}" || echo "    WARNING: monitor screendump (ppm) command failed" >&2
        hmp "${sock}" "screendump ${screen_png} -f png" || true
    fi

    # Do not drive the interactive screens any further -- just power off.
    stop_qemu "${qpid}"
    rm -f "${disk}"

    if [[ "${seen_problem}" -eq 1 ]]; then
        echo "FATAL: [${variant}] dependency/package problem detected before/at the hub:" >&2
        echo "${problem_line}" >&2
        tail -n 120 "${log}" >&2
        return 1
    fi
    if [[ "${qemu_alive}" -eq 0 ]]; then
        echo "FATAL: [${variant}] qemu exited before the ${HUB_SCREENDUMP_WAIT_SEC}s screendump wait completed -- likely a crash" >&2
        tail -n 120 "${log}" >&2
        return 1
    fi

    echo "---- [${variant}] screendump analysis ----"
    if ! screendump_looks_graphical "${screen_ppm}"; then
        echo "FATAL: [${variant}] screendump after ${HUB_SCREENDUMP_WAIT_SEC}s does not look like a rendered graphical screen -- see ${screen_png}" >&2
        return 1
    fi

    echo "==> [${variant}] SUCCESS: no Problem/nothing-provides line ever seen, and a real graphical screen rendered after ${HUB_SCREENDUMP_WAIT_SEC}s -- see ${screen_png}."
    return 0
}

declare -a RESULTS=()
OVERALL_FAIL=0

# All four variants get the same treatment (header point 5): a throwaway
# per-variant ISO with that variant's entry as the GRUB default and the
# serial console on its kernel line. Order is the GRUB menu order.
#   name                 GRUB index   test kind
VARIANTS=(
    "automatica          0            full"
    "automatica-chrome   1            full"
    "interactiva         2            hub"
    "interactiva-chrome  3            hub"
)
n=0
for spec in "${VARIANTS[@]}"; do
    read -r v_name v_idx v_kind <<<"${spec}"
    n=$((n+1))
    echo "=============================================================="
    if [[ "${v_kind}" == "full" ]]; then
        echo " ${n}/4: ${v_name} (full unattended install, GRUB index ${v_idx})"
    else
        echo " ${n}/4: ${v_name} (hub-only smoke test, GRUB index ${v_idx})"
    fi
    echo "=============================================================="
    v_iso="${VARIANTS_DIR}/${v_name}.iso"
    build_variant_iso "${v_idx}" "${v_name}" "${v_iso}"
    if [[ "${v_kind}" == "full" ]]; then
        if run_full_install "${v_name}" "${v_iso}"; then v_ok=1; else v_ok=0; fi
    else
        if run_hub_smoke "${v_name}" "${v_iso}"; then v_ok=1; else v_ok=0; fi
    fi
    if [[ "${v_ok}" -eq 1 ]]; then
        RESULTS+=("${v_name}: PASS")
    else
        RESULTS+=("${v_name}: FAIL")
        OVERALL_FAIL=1
    fi
    rm -f "${v_iso}"
done

echo "=============================================================="
echo " Step 3: Chrome toggle spot-check on the two installed disks"
echo "=============================================================="
if [[ "${OVERALL_FAIL}" -eq 0 ]]; then
    # Offline filesystem inspection via libguestfs (guestfish), run inside the
    # same podman image used for xorriso, with /dev/kvm passed through so its
    # appliance can use KVM instead of falling back to slow TCG.
    #
    # Two libguestfs quirks discovered empirically while writing this check,
    # neither obvious from --help, both confirmed against these exact disks:
    #   - By default libguestfs tries to launch its appliance via libvirt,
    #     which fails inside this throwaway container (no libvirtd running):
    #     "Failed to connect socket to '/var/run/libvirt/virtqemud-sock'".
    #     LIBGUESTFS_BACKEND=direct makes it invoke qemu directly instead.
    #   - guestfish's "command"/"command-lines" (run a program from the
    #     guest) and "is-file" calls gave unreliable/wrong results in this
    #     setup (e.g. "is-file /usr/bin/google-chrome-stable" reported
    #     "false" on a disk independently confirmed, via "ls /usr/bin", to
    #     actually contain that file). A plain "ls /usr/bin" + host-side
    #     grep, run after "-i" (inspect+mount), proved reliable and is used
    #     here instead -- it only reads a directory listing, no chroot'd
    #     execution or boolean-returning call involved.
    #
    # Two more things hardened after code review, both guarding against a
    # SILENT false "OK" if the FIRST guestfish call (disk A, the "must NOT
    # contain Chrome" direction) fails/errors:
    #   - The container script runs under "set -euo pipefail", so a failing
    #     guestfish call (or a failing command substitution assigning its
    #     output) aborts the container script immediately with a nonzero
    #     exit, which the host-side "rc" check below already treats as
    #     FATAL -- it can no longer silently fall through to the second
    #     guestfish call and have the final "rc" reflect only that second
    #     call's (unrelated) success.
    #   - Each disk's "ls /usr/bin" output is sanity-checked, inside the
    #     container, to contain "bash" (a binary that must always exist in
    #     any real Linux /usr/bin) before being trusted at all. An empty or
    #     garbage listing -- e.g. from a transient mount/inspect failure --
    #     would otherwise contain no "google-chrome" substring either, and
    #     would previously have been (wrongly) reported as "Chrome absent,
    #     as expected" for disk A.
    CHROME_CHECK_OUT="$(mktemp "${SMOKE_TMP_DIR}/chrome-check.XXXXXX")"
    set +e
    podman run --rm --device /dev/kvm \
        -v "${ISO_WORK}:/iso-work:Z" \
        -e LIBGUESTFS_BACKEND=direct \
        "${IMAGE}" bash -euo pipefail -c '
            command -v guestfish >/dev/null 2>&1 || dnf -y -q install libguestfs-tools-c

            LISTING_A="$(guestfish --ro -a /iso-work/disks/automatica.qcow2 -i <<EOF
ls /usr/bin
EOF
)"
            echo "RC_A=$?"
            echo "=== disk A (plain): /usr/bin listing ==="
            printf "%s\n" "${LISTING_A}"
            printf "%s\n" "${LISTING_A}" | grep -qx "bash" || {
                echo "SANITY-FAIL: disk A (automatica.qcow2) /usr/bin listing does not contain the always-present \"bash\" binary -- treating this as an unreliable/empty listing, NOT as real evidence Chrome is absent." >&2
                exit 1
            }

            LISTING_B="$(guestfish --ro -a /iso-work/disks/automatica-chrome.qcow2 -i <<EOF
ls /usr/bin
EOF
)"
            echo "RC_B=$?"
            echo "=== disk B (plus-chrome): /usr/bin listing ==="
            printf "%s\n" "${LISTING_B}"
            printf "%s\n" "${LISTING_B}" | grep -qx "bash" || {
                echo "SANITY-FAIL: disk B (automatica-chrome.qcow2) /usr/bin listing does not contain the always-present \"bash\" binary -- treating this as an unreliable/empty listing." >&2
                exit 1
            }
        ' >"${CHROME_CHECK_OUT}" 2>&1
    rc=$?
    set -e
    cat "${CHROME_CHECK_OUT}"

    if [[ "${rc}" -ne 0 ]]; then
        echo "FATAL: Chrome spot-check podman/guestfish invocation itself failed (exit ${rc}) -- see output above (either a real guestfish error or a SANITY-FAIL on an implausible /usr/bin listing; either way the disk(s) cannot be trusted)" >&2
        OVERALL_FAIL=1
    else
        # Split the captured output back into its two halves on the second
        # banner line, so each disk's chrome-presence check only looks at
        # its own /usr/bin listing. The boundary line itself is excluded
        # from both halves. (Note: this banner line's own text still
        # contains the substring "chrome" -- e.g. "plus-chrome" -- it just
        # never contains "google-chrome", which is the only substring the
        # checks below actually grep for, so it cannot self-match them.)
        automatica_section="$(sed -n '1,/^=== disk B (plus-chrome)/{/^=== disk B (plus-chrome)/!p}' "${CHROME_CHECK_OUT}")"
        chrome_section="$(sed -n '/^=== disk B (plus-chrome)/,$p' "${CHROME_CHECK_OUT}" | tail -n +2)"

        # Defense in depth: re-assert the same "plausible listing" sanity
        # check here at the orchestrating layer too, not just inside the
        # container, in case the two were ever split to disagree.
        if ! printf '%s\n' "${automatica_section}" | grep -qx 'bash'; then
            echo "FATAL: automatica.qcow2's captured /usr/bin section (host-side) does not contain \"bash\" -- refusing to trust this as real evidence of Chrome's absence." >&2
            OVERALL_FAIL=1
        elif ! printf '%s\n' "${chrome_section}" | grep -qx 'bash'; then
            echo "FATAL: automatica-chrome.qcow2's captured /usr/bin section (host-side) does not contain \"bash\" -- refusing to trust this listing." >&2
            OVERALL_FAIL=1
        else
            if printf '%s\n' "${automatica_section}" | grep -qi 'google-chrome'; then
                echo "FATAL: automatica.qcow2's /usr/bin unexpectedly contains a google-chrome* entry -- the plain kickstart installed Chrome, which it must not." >&2
                OVERALL_FAIL=1
            else
                echo "==> OK: automatica.qcow2 does NOT have google-chrome-stable installed, as expected."
            fi

            if printf '%s\n' "${chrome_section}" | grep -qi 'google-chrome-stable'; then
                echo "==> OK: automatica-chrome.qcow2 DOES have google-chrome-stable installed, as expected."
            else
                echo "FATAL: automatica-chrome.qcow2's /usr/bin is missing google-chrome-stable -- the Chrome kickstart variant did not actually install Chrome." >&2
                OVERALL_FAIL=1
            fi
        fi
    fi
    rm -f "${CHROME_CHECK_OUT}"
else
    echo "==> skipped: one or more install variants failed above, so the installed disks cannot be trusted for this check."
fi

echo "=============================================================="
echo " SUMMARY"
echo "=============================================================="
for r in "${RESULTS[@]}"; do
    echo "  ${r}"
done

exit "${OVERALL_FAIL}"
