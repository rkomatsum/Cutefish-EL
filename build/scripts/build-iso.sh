#!/usr/bin/env bash
# build-iso.sh
#
# Task 7 of the Plan 3 ISO/kickstart work: assembles and remasters the
# final, installable Cutefish-EL ISO from:
#   - the verified base Rocky Linux 10.3 minimal ISO (Task 5,
#     download-and-verify-iso.sh),
#   - the signed, indexed Cutefish-EL repo (Task 4, sign-repo.sh),
#   - the public signing key (build/gpg/cutefish-el-release.asc),
#   - the four generated kickstarts (Task 6, generate-kickstarts.sh).
#
# This is the highest blast-radius task in the plan: a mistake here can
# silently break boot. Two ground-truth facts, confirmed by a throwaway
# spike before this plan was written, are treated as hard constraints and
# never second-guessed:
#   1. The base ISO's boot architecture is pure GRUB2 (no isolinux). Both
#      boot/grub2/grub.cfg (BIOS) and EFI/BOOT/grub.cfg (UEFI) locate the
#      install medium via `search ... -l 'Rocky-10-3-x86_64-dvd'` and
#      `inst.stage2=hd:LABEL=Rocky-10-3-x86_64-dvd` -- the volume label
#      must NEVER change, or boot breaks ("no such device" in GRUB, then a
#      dracut-initqueue timeout).
#   2. The xorriso remaster recipe's argument order is load-bearing:
#      `-boot_image any replay` MUST come before `-map` (verified against
#      this exact host: reversed order fails with "Cannot enable El Torito
#      boot image ... not a data file in the ISO filesystem").
#
# Tooling note: xorriso is NOT installed on this host (Debian 13, no
# passwordless sudo available to `apt-get install` it -- the same
# constraint that made the spike abandon `sudo mount -o loop` for
# extraction). Exactly like sign-repo.sh installs rpm-sign on the fly
# inside its container, every xorriso-using step below runs inside a
# `podman run` of the cutefish-el-rpmbuild:latest image, installing
# xorriso via dnf on the fly if it is not already present.
#
# One deliberate addition beyond the brief's literal text, flagged here
# for visibility: the base ISO's grub.cfg has `set default="1"` (0-based
# menu index) at the top of BOTH files. Inserting four new menuentry
# blocks ahead of Rocky's own entries, as instructed, shifts every
# existing entry's index by 4 without changing that line -- so left alone,
# the 60s GRUB timeout would silently default into what used to be
# Rocky's "Test this media & install..." entry (now at index 5), not any
# entry this script added. That is a silent default-boot regression, not
# a "do not touch existing entries" violation (the line edited is outside
# every menuentry block, and no entry's content changes), so this script
# also rewrites `set default="1"` to `set default="2"` in both files, so
# the default is Interactiva (index 2) rather than an unintended, shifted
# Rocky entry.
#
# Why Interactiva (index 2) and NOT Automática (index 0) -- a project-owner
# decision from the final whole-branch review: the Automática kickstarts
# run `zerombr` + `clearpart --all --initlabel` + `autopart` with no
# confirmation, so making them the timeout default would mean that anyone
# who boots this medium and walks away for 60 seconds gets EVERY disk in
# the machine silently wiped. Interactiva stops at Anaconda's hub and asks
# for the destination disk, so an unattended timeout is harmless. The four
# entries keep their fixed order (0 = Automática, 1 = Automática + Google
# Chrome, 2 = Interactiva, 3 = Interactiva + Google Chrome, then Rocky's own
# entries); only the index the countdown falls into changes.
#
# Kernel command line of the four entries (final-review fixes):
#   - `inst.ks=hd:LABEL=<volid>:/ks/<name>.cfg`, not `inst.ks=cdrom:...`.
#     dracut's `cdrom:` handler waits for an optical drive, which never
#     appears when this hybrid ISO is dd'd to a USB stick; locating the
#     kickstart by filesystem label (exactly like `inst.stage2=hd:LABEL=`
#     already does) works for DVD and USB alike.
#   - only `console=tty0` (the screen). The original spike also passed
#     `console=ttyS0,115200n8`, which -- being LAST -- made the serial port
#     the primary console and hid Anaconda's prompts/progress on a real PC's
#     monitor. The QEMU test scripts (test-boot-iso.sh, test-boot-uefi.sh)
#     add `console=ttyS0,115200n8` back only in their own throwaway
#     per-variant ISO copies, so the shipped ISO stays clean.
#
# Usage: build/scripts/build-iso.sh
# Run from anywhere; paths are resolved relative to this script's location
# except for the configurable ISO work directory below.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_STAGING="${BUILD_DIR}/repo-staging"
GPG_PUBKEY="${BUILD_DIR}/gpg/cutefish-el-release.asc"

# ISO work directory: same CUTEFISH_EL_ISO_WORK env var and default as
# download-and-verify-iso.sh (Task 5) and generate-kickstarts.sh (Task 6),
# kept outside this (Nextcloud-synced) project tree -- see those scripts'
# header comments.
ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"

# Must match the basename download-and-verify-iso.sh downloads (Global
# Constraints: Rocky 10.3, build 20261113.0). Re-verify this still matches
# reality before relying on it -- see that script's own header comment.
BASE_ISO_BASENAME="Rocky-10.3-20261113.0-x86_64-minimal.iso"
BASE_ISO="${ISO_WORK}/${BASE_ISO_BASENAME}"

KS_DIR="${ISO_WORK}/ks"
TREE_DIR="${ISO_WORK}/tree"
OUT_DIR="${ISO_WORK}/out"
OUT_ISO_BASENAME="Cutefish-EL-10.3-x86_64.iso"
OUT_ISO="${OUT_DIR}/${OUT_ISO_BASENAME}"

EXPECTED_VOLID="Rocky-10-3-x86_64-dvd"
IMAGE="cutefish-el-rpmbuild:latest"

KS_FILES=(automatica.cfg automatica-chrome.cfg interactiva.cfg interactiva-chrome.cfg)

# --- Preconditions ---

if [[ ! -f "${BASE_ISO}" ]]; then
    echo "FATAL: base ISO not found at ${BASE_ISO} -- run download-and-verify-iso.sh first" >&2
    exit 1
fi
if [[ ! -f "${GPG_PUBKEY}" ]]; then
    echo "FATAL: public key not found at ${GPG_PUBKEY} -- run sign-repo.sh first" >&2
    exit 1
fi
if [[ ! -d "${REPO_STAGING}/repodata" ]]; then
    echo "FATAL: signed repo not found at ${REPO_STAGING}/repodata -- run sign-repo.sh first" >&2
    exit 1
fi
for f in "${KS_FILES[@]}"; do
    if [[ ! -f "${KS_DIR}/${f}" ]]; then
        echo "FATAL: kickstart ${KS_DIR}/${f} not found -- run generate-kickstarts.sh first" >&2
        exit 1
    fi
done

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Base ISO: ${BASE_ISO}"

mkdir -p "${OUT_DIR}"
rm -rf "${TREE_DIR}"
mkdir -p "${TREE_DIR}"

# --- Build the four new GRUB menuentry blocks (host side, plain text) ---
#
# Shape verified against the spike's own working grub.cfg, and the exact
# directive names (linux/initrd vs. linuxefi/initrdefi) verified by reading
# this project's own real, extracted base ISO's existing entries before
# this script was written: boot/grub2/grub.cfg's existing entries use
# linux/initrd, EFI/BOOT/grub.cfg's existing entries use
# linuxefi/initrdefi. Both files otherwise share identical structure, and
# both already locate the medium via LABEL=Rocky-10-3-x86_64-dvd -- the
# volume label this script must never change.
GRUB_TMP_DIR="$(mktemp -d "${ISO_WORK}/.grub-entries.XXXXXX")"
cleanup() {
    rm -rf "${GRUB_TMP_DIR}"
}
trap cleanup EXIT

TAB=$'\t'

write_entries() {
    local out="$1" linux_cmd="$2" initrd_cmd="$3"
    cat > "${out}" <<EOF
menuentry 'Instalar Cutefish-EL 10.3 (Automática)' --class fedora --class gnu-linux --class gnu --class os {
${TAB}${linux_cmd} /images/pxeboot/vmlinuz inst.stage2=hd:LABEL=${EXPECTED_VOLID} inst.ks=hd:LABEL=${EXPECTED_VOLID}:/ks/automatica.cfg console=tty0
${TAB}${initrd_cmd} /images/pxeboot/initrd.img
}
menuentry 'Instalar Cutefish-EL 10.3 (Automática + Google Chrome)' --class fedora --class gnu-linux --class gnu --class os {
${TAB}${linux_cmd} /images/pxeboot/vmlinuz inst.stage2=hd:LABEL=${EXPECTED_VOLID} inst.ks=hd:LABEL=${EXPECTED_VOLID}:/ks/automatica-chrome.cfg console=tty0
${TAB}${initrd_cmd} /images/pxeboot/initrd.img
}
menuentry 'Instalar Cutefish-EL 10.3 (Interactiva)' --class fedora --class gnu-linux --class gnu --class os {
${TAB}${linux_cmd} /images/pxeboot/vmlinuz inst.stage2=hd:LABEL=${EXPECTED_VOLID} inst.ks=hd:LABEL=${EXPECTED_VOLID}:/ks/interactiva.cfg console=tty0
${TAB}${initrd_cmd} /images/pxeboot/initrd.img
}
menuentry 'Instalar Cutefish-EL 10.3 (Interactiva + Google Chrome)' --class fedora --class gnu-linux --class gnu --class os {
${TAB}${linux_cmd} /images/pxeboot/vmlinuz inst.stage2=hd:LABEL=${EXPECTED_VOLID} inst.ks=hd:LABEL=${EXPECTED_VOLID}:/ks/interactiva-chrome.cfg console=tty0
${TAB}${initrd_cmd} /images/pxeboot/initrd.img
}
EOF
}

write_entries "${GRUB_TMP_DIR}/bios.txt" linux initrd
write_entries "${GRUB_TMP_DIR}/efi.txt" linuxefi initrdefi

GRUB_TMP_BASENAME="$(basename "${GRUB_TMP_DIR}")"

echo "==> Running xorriso pipeline inside ${IMAGE} (bind-mounting build/ at /work, ${ISO_WORK} at /iso-work)"

podman run --rm \
    -v "${BUILD_DIR}:/work:Z" \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e BASE_ISO_BASENAME="${BASE_ISO_BASENAME}" \
    -e OUT_ISO_BASENAME="${OUT_ISO_BASENAME}" \
    -e EXPECTED_VOLID="${EXPECTED_VOLID}" \
    -e GRUB_TMP_BASENAME="${GRUB_TMP_BASENAME}" \
    "${IMAGE}" \
    bash -euc '
        set -euo pipefail

        echo "==> Ensuring xorriso is installed" >&2
        if ! command -v xorriso >/dev/null 2>&1; then
            dnf -y install xorriso
        fi

        BASE_ISO="/iso-work/${BASE_ISO_BASENAME}"
        TREE="/iso-work/tree"
        KS="/iso-work/ks"
        OUT="/iso-work/out/${OUT_ISO_BASENAME}"
        GRUB_TMP="/iso-work/${GRUB_TMP_BASENAME}"

        echo "==> [1/6] Extracting base ISO (userspace, no loop-mount/sudo) to ${TREE}" >&2
        xorriso -osirrox on -indev "${BASE_ISO}" -extract / "${TREE}"

        echo "==> [2/6] Copying the signed repo into ${TREE}/CutefishEL/, trimming SRPMS/ and debuginfo/debugsource RPMs" >&2
        mkdir -p "${TREE}/CutefishEL"
        cp -a /work/repo-staging/. "${TREE}/CutefishEL/"
        rm -rf "${TREE}/CutefishEL/SRPMS"
        find "${TREE}/CutefishEL" -type f \( -iname "*-debuginfo-*.rpm" -o -iname "*-debugsource-*.rpm" \) -delete

        echo "==> [3/6] Copying public key to ${TREE}/RPM-GPG-KEY-cutefish-el" >&2
        cp /work/gpg/cutefish-el-release.asc "${TREE}/RPM-GPG-KEY-cutefish-el"

        echo "==> [4/6] Copying the four kickstarts into ${TREE}/ks/" >&2
        mkdir -p "${TREE}/ks"
        cp "${KS}/automatica.cfg" "${KS}/automatica-chrome.cfg" "${KS}/interactiva.cfg" "${KS}/interactiva-chrome.cfg" "${TREE}/ks/"

        echo "==> [5/6] Editing both grub.cfg files (adding 4 branded entries ahead of existing ones, fixing the shifted default index, leaving the volume label and every existing entry untouched)" >&2
        for pair in "boot/grub2/grub.cfg:${GRUB_TMP}/bios.txt" "EFI/BOOT/grub.cfg:${GRUB_TMP}/efi.txt"; do
            cfg_rel="${pair%%:*}"
            entries_file="${pair##*:}"
            cfg="${TREE}/${cfg_rel}"
            if ! grep -q "LABEL=${EXPECTED_VOLID}" "${cfg}"; then
                echo "FATAL: ${cfg} does not reference LABEL=${EXPECTED_VOLID} before editing -- refusing to proceed" >&2
                exit 1
            fi
            sed -i "/^### BEGIN \/etc\/grub.d\/10_linux ###\$/r ${entries_file}" "${cfg}"
            sed -i "s/^set default=\"1\"\$/set default=\"2\"/" "${cfg}"
            # Hard-fail assertions on the edited file (see header comment):
            # default is Interactiva (index 2), every branded entry finds its
            # kickstart by LABEL (USB-safe), and none forces a serial console.
            if ! grep -qx "set default=\"2\"" "${cfg}"; then
                echo "FATAL: ${cfg} does not end up with set default=\"2\" (Interactiva) -- the base grub.cfg default line was not the expected set default=\"1\"" >&2
                exit 1
            fi
            if [[ "$(grep -c "inst.ks=hd:LABEL=${EXPECTED_VOLID}:/ks/" "${cfg}")" -ne 4 ]]; then
                echo "FATAL: ${cfg} does not contain exactly 4 inst.ks=hd:LABEL=${EXPECTED_VOLID}:/ks/ entries" >&2
                exit 1
            fi
            if grep -q "inst.ks=cdrom:" "${cfg}" || grep "inst.ks=" "${cfg}" | grep -q "ttyS0"; then
                echo "FATAL: ${cfg} still has an inst.ks=cdrom: entry or a branded entry forcing console=ttyS0" >&2
                exit 1
            fi
            # menuentry order sanity: index 2 must be the plain Interactiva entry.
            third_entry="$(grep "^menuentry " "${cfg}" | sed -n 3p)"
            case "${third_entry}" in
                *"(Interactiva)"*) ;;
                *) echo "FATAL: ${cfg}: menu entry at index 2 is not Interactiva: ${third_entry}" >&2; exit 1 ;;
            esac
        done

        echo "==> [6/6] Remastering with xorriso (exact recipe/order: -boot_image any replay BEFORE -map)" >&2
        mkdir -p "$(dirname "${OUT}")"
        rm -f "${OUT}"
        xorriso -indev "${BASE_ISO}" -outdev "${OUT}" -boot_image any replay -map "${TREE}" / -compliance no_emul_toc -commit

        echo "==> Verifying the OUTPUT ISO: boot record" >&2
        BOOT_RECORD_LINE="$(xorriso -indev "${OUT}" -report_system_area plain 2>&1 | grep -i "Boot record" | head -1)"
        echo "    ${BOOT_RECORD_LINE}" >&2
        if [[ -z "${BOOT_RECORD_LINE}" ]]; then
            echo "FATAL: no Boot record line found in xorriso -report_system_area plain output for ${OUT} -- the El Torito boot catalog may not have survived remastering" >&2
            exit 1
        fi
        for substr in "El Torito" "protective-msdos-label" "grub2-mbr" "GPT"; do
            case "${BOOT_RECORD_LINE}" in
                *"${substr}"*) ;;
                *)
                    echo "FATAL: output ISO boot record is missing expected substring \"${substr}\" -- the boot catalog may have been corrupted by remastering." >&2
                    echo "    expected to contain: El Torito, protective-msdos-label, grub2-mbr, GPT (all four)" >&2
                    echo "    actual line:          ${BOOT_RECORD_LINE}" >&2
                    exit 1
                    ;;
            esac
        done
        echo "    OK: boot record contains El Torito / protective-msdos-label / grub2-mbr / GPT, as expected" >&2

        echo "==> Verifying the OUTPUT ISO: volume id" >&2
        VOLUME_ID_LINE="$(xorriso -indev "${OUT}" -pvd_info 2>&1 | grep -i "^Volume [Ii]d" | head -1)"
        if [[ -z "${VOLUME_ID_LINE}" ]]; then
            echo "FATAL: no Volume id line found in xorriso -pvd_info output for ${OUT}" >&2
            exit 1
        fi
        ACTUAL_VOLID="$(awk -F": " "{print \$2}" <<<"${VOLUME_ID_LINE}" | tr -d "\047" | sed "s/[[:space:]]*\$//")"
        if [[ "${ACTUAL_VOLID}" != "${EXPECTED_VOLID}" ]]; then
            echo "FATAL: output ISO volume id does not match the required value -- remastering must never change the volume label (the kernel line and grub.cfg both locate the medium via this exact LABEL)." >&2
            echo "    expected: ${EXPECTED_VOLID}" >&2
            echo "    actual:   ${ACTUAL_VOLID}" >&2
            echo "    raw line: ${VOLUME_ID_LINE}" >&2
            exit 1
        fi
        echo "    OK: volume id is exactly \"${ACTUAL_VOLID}\" (expected \"${EXPECTED_VOLID}\")" >&2
    '

echo "==> Verifying none of the four boot-critical images/ files were touched (re-hashing against .treeinfo's own pinned [checksums])"

TREEINFO="${TREE_DIR}/.treeinfo"
if [[ ! -f "${TREEINFO}" ]]; then
    echo "FATAL: ${TREEINFO} not found after extraction" >&2
    exit 1
fi

BOOT_CRITICAL_FILES=(
    images/eltorito.img
    images/install.img
    images/pxeboot/initrd.img
    images/pxeboot/vmlinuz
)

MISMATCH=0
for rel in "${BOOT_CRITICAL_FILES[@]}"; do
    pinned="$(grep -F "${rel} = sha256:" "${TREEINFO}" | awk -F'sha256:' '{print $2}' | tr -d '[:space:]')"
    if [[ -z "${pinned}" ]]; then
        echo "FATAL: no pinned sha256 for ${rel} found in ${TREEINFO}" >&2
        exit 1
    fi
    actual="$(sha256sum "${TREE_DIR}/${rel}" | awk '{print $1}')"
    if [[ "${actual}" == "${pinned}" ]]; then
        echo "    OK: ${rel}"
        echo "        pinned: ${pinned}"
        echo "        actual: ${actual}"
    else
        echo "    MISMATCH: ${rel}"
        echo "        pinned: ${pinned}"
        echo "        actual: ${actual}"
        MISMATCH=1
    fi
done

if [[ "${MISMATCH}" -ne 0 ]]; then
    echo "FATAL: one or more boot-critical images/ files were modified -- something touched a file it should not have. Stop and investigate before trusting this ISO." >&2
    exit 1
fi

echo "==> All four boot-critical files match .treeinfo's pinned checksums -- images/ was not touched."
echo "==> Done. Output ISO: ${OUT_ISO}"
ls -lh "${OUT_ISO}"
