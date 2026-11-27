#!/usr/bin/env bash
# test-boot-uefi.sh
#
# Task 9 of the Plan 3 ISO/kickstart work: boots the final Cutefish-EL ISO
# (Task 7's output) in QEMU under UEFI firmware (OVMF), using the GRUB entry
# at index 0, "Automática" -- a full unattended install -- through to the
# same success markers Task 8 already established for the BIOS path.
#
# This closes the explicit gap the design doc flagged: the spike that led
# to this plan only ever booted the ISO over BIOS. UEFI was expected to
# work, because the same `xorriso -boot_image any replay` call that
# produces the BIOS boot catalog also reproduces the EFI one atomically,
# and `EFI/BOOT/grub.cfg` got the exact same entries/edits as
# `boot/grub2/grub.cfg` in Task 7 -- but that was never empirically
# confirmed until this script runs. Scope is deliberately narrower than
# Task 8:
#
#   - Only the "Automática" variant (GRUB index 0) is tested: it is the only
#     variant with a full end-to-end install to verify, so it proves the
#     whole UEFI path, and it is the same variant Task 8 proves over BIOS.
#     Since the Plan 3 final-review fix wave the SHIPPED ISO defaults to
#     "Interactiva" (index 2 -- an unattended timeout must never wipe
#     disks) and its entries no longer force `console=ttyS0`, so this
#     script -- exactly like test-boot-iso.sh -- boots a throwaway
#     per-variant copy (build_variant_iso, same podman+xorriso recipe,
#     shared assembled tree never modified) whose EFI/BOOT/grub.cfg
#     defaults to index 0 and appends `console=ttyS0,115200n8` to the
#     Automática kernel line so the serial log can be watched. Everything
#     else in that copy -- EFI boot image, kernel, initrd, kickstarts, repo
#     -- is the same assembled tree the shipped ISO is built from. It does
#     NOT just assert the shipped default and boot whatever that is: that
#     would silently turn this into "Interactiva over UEFI", which proves
#     much less (no install).
#   - The Chrome presence/absence check is NOT redone -- Task 8 already
#     proved that once, over BIOS. This script only needs to prove the
#     boot PATH itself (UEFI firmware -> GRUB -> kernel -> Anaconda ->
#     kickstart) works, not re-prove every variant's package content.
#
# Ground truth carried over verbatim from Task 8 (test-boot-iso.sh), still
# true here:
#
#   1. QEMU's default CPU model is too old for Rocky 10's glibc baseline.
#      `-cpu host` is mandatory, and it requires an accelerator to be
#      explicitly selected -- QEMU refuses `-cpu host` alone ("requires
#      KVM or HVF") unless `-accel kvm` is also passed. This host has
#      /dev/kvm usable without sudo (confirmed live via getfacl: an ACL
#      entry grants the invoking user rw access), so `-accel kvm -cpu
#      host` is used below exactly as in Task 8.
#
#   2. A real kickstart-driven install prints "Starting automated
#      install." once Anaconda starts applying the kickstart, and a clean
#      successful unattended install ends with "Reached target
#      reboot.target" / "reboot: Restarting system" (the automatica
#      kickstart ends with the `reboot` command). `-no-reboot` is passed
#      so that guest-triggered reset causes QEMU to exit/pause instead of
#      looping back into the CD-ROM.
#
#   3. A "Problem N:" or "nothing provides" line anywhere in the serial
#      console indicates a real package/dependency problem and must never
#      appear; its presence overrides any later success marker.
#
# New for THIS task -- UEFI firmware detection:
#
#   QEMU needs `-bios <path-to-OVMF-combined-firmware>` to boot via UEFI
#   instead of legacy BIOS. This host (Debian 13, `ovmf` package) ships
#   the combined (CODE+VARS in one file, no split pflash pair needed)
#   image at /usr/share/ovmf/OVMF.fd, also symlinked at
#   /usr/share/qemu/OVMF.fd. The split 4M CODE/VARS pair
#   (/usr/share/OVMF/OVMF_CODE_4M.fd + OVMF_VARS_4M.fd) also exists on this
#   host but requires two separate -drive if=pflash,... stanzas (with a
#   writable copy of the VARS file) instead of a single -bios flag; the
#   combined single-file image is deliberately preferred here because it
#   needs no extra copy-on-write VARS file and matches the brief's
#   `-bios <path>` recipe exactly. Other distros commonly install this
#   same kind of combined image at /usr/share/OVMF/OVMF_CODE.fd or
#   /usr/share/edk2/ovmf/OVMF_CODE.fd -- this script searches a short list
#   of real-world paths and hard-fails with an actionable message if none
#   exist, rather than silently falling back to BIOS.
#
# Usage: build/scripts/test-boot-uefi.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
BASE_ISO_BASENAME="Rocky-10.3-20261113.0-x86_64-minimal.iso"
BASE_ISO="${ISO_WORK}/${BASE_ISO_BASENAME}"
OUT_ISO="${ISO_WORK}/out/Cutefish-EL-10.3-x86_64.iso"
TREE_DIR="${ISO_WORK}/tree"
LOG_DIR="${ISO_WORK}/qemu-logs"
VARIANTS_DIR="${ISO_WORK}/variants"
UEFI_TMP_DIR="${ISO_WORK}/.uefitest-tmp"
# build_variant_iso (copied verbatim from test-boot-iso.sh) keeps its
# scratch files under this name.
SMOKE_TMP_DIR="${UEFI_TMP_DIR}"
IMAGE="cutefish-el-rpmbuild:latest"

QEMU_RAM_MB=4096
QEMU_SMP=2
INSTALL_TIMEOUT_SEC=2700   # 45 min budget, same as Task 8's full-install variants
POLL_INTERVAL_SEC=10

fatal() { echo "FATAL: $*" >&2; exit 1; }
require_bin() { command -v "$1" >/dev/null 2>&1 || fatal "$1 not found on PATH"; }

require_bin qemu-system-x86_64
require_bin qemu-img
require_bin podman

[[ -f "${OUT_ISO}" ]] || fatal "final ISO not found at ${OUT_ISO} -- run build-iso.sh (Task 7) first"
[[ -f "${BASE_ISO}" ]] || fatal "base ISO not found at ${BASE_ISO} -- run download-and-verify-iso.sh first"
[[ -f "${TREE_DIR}/EFI/BOOT/grub.cfg" ]] || fatal "${TREE_DIR}/EFI/BOOT/grub.cfg missing -- run build-iso.sh (Task 7) first"
[[ -f "${TREE_DIR}/boot/grub2/grub.cfg" ]] || fatal "${TREE_DIR}/boot/grub2/grub.cfg missing -- run build-iso.sh (Task 7) first"

# --- Detect a usable OVMF combined firmware image. ---
# Candidate paths are real-world package locations for the *combined*
# (single-file, CODE+VARS) OVMF image that works directly with `-bios`,
# across common distros. Order matters only for readability; the first
# existing, readable, non-empty file wins.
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

mkdir -p "${LOG_DIR}" "${UEFI_TMP_DIR}" "${VARIANTS_DIR}"
cleanup_tmp() { rm -rf "${UEFI_TMP_DIR}"; }
trap cleanup_tmp EXIT

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Final ISO under test: ${OUT_ISO}"

# Confirm index 0 of the EFI menu really is the Automática entry (the
# fixed entry order build-iso.sh writes), so this script fails loudly
# instead of quietly testing the wrong entry if that order ever regresses.
first_entry="$(grep '^menuentry ' "${TREE_DIR}/EFI/BOOT/grub.cfg" | head -n1)"
case "${first_entry}" in
    *"(Automática)"*) echo "==> EFI menu index 0 is: ${first_entry}" ;;
    *) fatal "${TREE_DIR}/EFI/BOOT/grub.cfg menu index 0 is not the Automática entry: ${first_entry}" ;;
esac

# --- build a throwaway per-variant ISO (verbatim copy of test-boot-iso.sh's
#     function; see that script's header point 5). ---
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

UEFI_ISO="${VARIANTS_DIR}/uefi-automatica.iso"
build_variant_iso 0 automatica "${UEFI_ISO}"

# Best-effort terminate a QEMU PID and wait for it to actually exit.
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

# --- Full unattended install over UEFI: automatica only ---
run_uefi_full_install() {
    local variant="uefi-automatica"
    local disk="${UEFI_TMP_DIR}/${variant}.qcow2"
    local log="${LOG_DIR}/${variant}.serial.log"
    local runlog="${LOG_DIR}/${variant}.qemu.run.log"
    local qpid elapsed=0
    local seen_install=0 seen_done=0 seen_problem=0 problem_line=""

    rm -f "${disk}" "${runlog}"
    qemu-img create -f qcow2 "${disk}" 20G >/dev/null
    : > "${log}"

    echo "==> [${variant}] booting QEMU (UEFI/OVMF, -accel kvm -cpu host, -vga virtio) for a full unattended install"
    echo "    ISO: ${UEFI_ISO} (Automática-default + serial-console copy of ${OUT_ISO}'s assembled tree)"
    echo "    OVMF: ${OVMF_PATH}"
    # -vga virtio (not -vga none): same reasoning as test-boot-iso.sh. The
    # graphical kickstart (generate-kickstarts.sh) needs a real virtual GPU
    # for gnome-kiosk/mutter to start against; with no display device at
    # all Anaconda stops at an interactive RDP-vs-text prompt even for this
    # fully unattended kickstart, which no real UEFI target hardware lacks.
    nohup qemu-system-x86_64 \
        -name "cutefish-el-${variant}" \
        -M q35 -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
        -bios "${OVMF_PATH}" \
        -drive file="${disk}",if=virtio,format=qcow2 \
        -cdrom "${UEFI_ISO}" \
        -boot order=d \
        -serial file:"${log}" \
        -display none -vga virtio -monitor none -no-reboot \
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
    rm -f "${disk}" "${UEFI_ISO}"

    if [[ "${seen_problem}" -eq 1 ]]; then
        echo "FATAL: [${variant}] dependency/package problem detected in the serial console:" >&2
        echo "${problem_line}" >&2
        echo "---- last 80 lines of ${log} ----" >&2
        tail -n 80 "${log}" >&2
        return 1
    fi
    if [[ "${seen_install}" -eq 0 ]]; then
        echo "FATAL: [${variant}] never saw Anaconda's startup banner -- UEFI boot likely never reached GRUB/Anaconda, or a real defect in EFI/BOOT/grub.cfg" >&2
        tail -n 120 "${log}" >&2
        return 1
    fi
    if [[ "${seen_done}" -eq 0 ]]; then
        echo "FATAL: [${variant}] timed out after ${elapsed}s without reaching reboot.target / 'reboot: Restarting system'" >&2
        tail -n 120 "${log}" >&2
        return 1
    fi
    echo "==> [${variant}] SUCCESS: clean unattended install over UEFI/OVMF (Anaconda started ... Reached target reboot.target)"
    return 0
}

echo "=============================================================="
echo " UEFI/OVMF boot verification: automatica (full unattended install, GRUB index 0)"
echo "=============================================================="
if run_uefi_full_install; then
    echo "=============================================================="
    echo " SUMMARY"
    echo "=============================================================="
    echo "  uefi-automatica: PASS"
    exit 0
else
    echo "=============================================================="
    echo " SUMMARY"
    echo "=============================================================="
    echo "  uefi-automatica: FAIL"
    exit 1
fi
