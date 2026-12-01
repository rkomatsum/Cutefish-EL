#!/usr/bin/env bash
# build-live-iso.sh
#
# Task 5 of the Plan 4 Live-ISO work: repacks live-root (Tasks 3-4) into a
# new squashfs.img, patches boot/grub2/grub.cfg's branding, and remasters
# the whole Rocky 10.3 Workstation Live ISO (Task 1) into the final
# Cutefish-EL Live ISO with xorriso.
#
# This is the highest blast-radius task in Plan 4 -- a mistake here can
# silently break boot, exactly as it did once already in Plan 3 (now
# superseded, but its lesson is not): that plan's build-iso.sh
# (git show 0a465a1:build/scripts/build-iso.sh) remastered a DIFFERENT ISO
# (Rocky 10.3 Minimal) with the same `xorriso -boot_image any replay
# -map ...` technique and initially shipped a version that looked fine in
# every test except one: booting a raw USB stick under UEFI silently fell
# through to the wrong GRUB menu. Root cause there: `-boot_image any
# replay` recreates the appended GPT ESP partition as a RAW BYTE COPY of
# an interval of the BASE ISO -- completely independent of whatever files
# get edited inside the ISO9660 tree via `-map`. Plan 3's base ISO carried
# a FULL, branding-bearing copy of its menu grub.cfg inside that appended
# partition's embedded FAT image (images/efiboot.img), so editing only the
# ISO9660-level grub.cfg left the USB-boot copy stale.
#
# THIS ISO WAS INVESTIGATED FOR THE SAME TRAP BEFORE WRITING THIS SCRIPT,
# not assumed one way or the other (see "Step 0" below, which re-runs that
# investigation as a live, hard-failing gate on every build rather than a
# one-off claim):
#
#   - Boot record IS the same El Torito/MBR-protective/grub2-mbr/GPT style
#     as Plan 3's Minimal ISO (confirmed: `xorriso -report_system_area
#     plain` on the base ISO). GPT partition 2 ("Appended2", EFI System
#     Partition type GUID 28732ac1-1ff8-d211-ba4b-00a0c93ec93b) IS present,
#     and its raw bytes ARE byte-identical to the "hidden El-Torito image
#     for EFI" that `-report_el_torito` reports for the same ISO -- i.e.
#     this ISO DOES have an appended-GPT-ESP-is-an-independent-raw-copy
#     situation, same as Plan 3.
#   - BUT: unlike Plan 3's images/efiboot.img, that appended ESP/hidden EFI
#     image on THIS ISO is a tiny FAT16 "BOOT" volume containing only
#     EFI/BOOT/{grub.cfg,BOOTX64.EFI,grubx64.efi,mmx64.efi} -- and its
#     grub.cfg is BYTE-IDENTICAL to the ISO9660 tree's own
#     /EFI/BOOT/grub.cfg (and to /EFI/rocky/grub.cfg too). All three are
#     the same 111-byte, branding-free stub:
#         search --file --set=root /boot/0x07d642ac
#         set prefix=($root)/boot/grub2
#         configfile ($root)/boot/grub2/grub.cfg
#     It locates the real medium by searching ALL reachable disks/
#     partitions for a uniquely-named marker file (/boot/0x07d642ac), NOT
#     by CDLABEL/volume-label (unlike Plan 3's base ISO, which searched by
#     `-l 'Rocky-10-3-x86_64-dvd'`) -- so changing the volume ID does not
#     break this search. It then `configfile`s into ($root)/boot/grub2/
#     grub.cfg, which it re-reads from whichever filesystem it just found
#     at BOOT TIME, dynamically -- not a frozen copy. That target file
#     (boot/grub2/grub.cfg, the one this script DOES edit) lives only in
#     the ISO9660 tree; it is NOT separately embedded in the FAT image.
#   - Conclusion: this base ISO's appended ESP/hidden EFI image carries NO
#     branding/CDLABEL content of its own, and the one file that IS
#     branded (boot/grub2/grub.cfg) is read fresh off the real medium at
#     boot time regardless of which boot path (BIOS El Torito, UEFI El
#     Torito optical, or UEFI-from-raw-USB-GPT-ESP) got GRUB running in
#     the first place. So, unlike Plan 3, NO mtools/`mcopy -o` re-patch of
#     an embedded copy is needed here, and `-boot_image any replay`'s
#     default behaviour (raw-copying the unchanged appended-partition
#     interval from the base ISO) is exactly correct as-is.
#
# A SECOND, smaller wrinkle was found empirically while writing Step 4's
# verification (also re-checked live on every run, not hand-waved away):
# /boot/x86_64/loader/eltorito.img (the El Torito BIOS boot image itself,
# options "boot-info-table grub2-boot-info") is NOT byte-identical between
# base and output ISO even though this script never touches it. `cmp -l`
# + `od` show exactly 3 small regions differ, all of them GRUB2's own
# documented self-location metadata (grub2_boot_info patching): the
# file's own embedded LBA field (bytes 12-15), the El Torito
# boot-info-table checksum (bytes 20-23, the 32-bit sum of all the
# 32-bit LE words of the file from byte 64 onward), and a GRUB-specific
# secondary self-location pointer at byte 2548 whose documented meaning
# is `(this file's own El Torito LBA * 4) + 5` (final-review correction:
# the checksum's actual real cause is THIS byte-2548 field changing, not
# the LBA field at bytes 12-15 -- that LBA field sits BEFORE byte 64, so
# it is outside the checksum's own byte-64-onward summation range and
# cannot be what makes the checksum differ; see the correctly-detailed
# explanation and independent verification of all 3 fields below in Step
# 4, around the ELTORITO_PATH checks). This
# is `-boot_image any replay` correctly re-patching the boot image's
# self-description to match its new position in the relaid-out ISO --
# required for GRUB's own embedded bootstrap to find its continuation
# code, not corruption. Step 4 verifies this file by recomputing the
# checksum and the `lba*4+5` self-pointer formula independently for
# BOTH the base and the output copy (an absolute correctness assertion,
# not just "the two differ from each other as expected" -- this would
# also catch a base ISO whose own field was already wrong) instead of a
# blanket byte-for-byte comparison, and still hard-fails on any OTHER
# byte differing.
#
# Step 4 also checks BOTH places this project's own earlier investigation
# (and Plan 3's build-iso.sh, for its own base ISO) found a copy of the
# appended-ESP's embedded FAT image: the El Torito boot catalog's UEFI
# entry AND the appended GPT partition. Both are asserted, independently,
# to still carry the same content as the base ISO's own copies.
#
# Step 0 below re-derives and hard-fails on every one of those findings
# against the actual base ISO at build time (GPT ESP type GUID, embedded
# grub.cfg byte-identity with the tree copy, absence of CDLABEL/branding
# text in the embedded copy) -- precisely so that if some future base ISO
# respin ever changes this, the build stops with a clear message pointing
# back at this comment, instead of shipping a silently-broken USB image.
#
# Tooling note (same reasoning as Plan 3's build-iso.sh): xorriso,
# squashfs-tools, mtools and dosfstools are not installed on this host, so
# every step below runs inside a `podman run` of the
# cutefish-el-rpmbuild:latest image, installing them via dnf on the fly.
#
# Usage: build/scripts/build-live-iso.sh
# Run from anywhere; paths are resolved relative to this script's location
# except for the configurable ISO work directory below.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Same CUTEFISH_EL_ISO_WORK env var and default as Task 1-4's scripts.
ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"

IMAGE="cutefish-el-rpmbuild:latest"

# Must match download-and-verify-iso.sh's (Task 1) pinned basename --
# also duplicated (final-review fix, Minor finding 14) in
# compute-gnome-removal-set.sh, test-live-boot.sh, and
# test-live-boot-uefi.sh. If you change this, change all of those too.
BASE_ISO_BASENAME="Rocky-10.3-Workstation-x86_64-20261112.0.iso"
BASE_ISO="${ISO_WORK}/${BASE_ISO_BASENAME}"

LIVE_ROOT="${ISO_WORK}/live-root"

# A small, fresh overlay tree -- NOT a full ISO extraction -- holding only
# the two paths this script actually changes: the repacked squashfs.img
# and the branding-patched boot/grub2/grub.cfg. Everything else in the
# output ISO comes from `-boot_image any replay` + the base ISO itself.
# Rebuilt from scratch on every run for determinism.
WORK_TREE_DIR="${ISO_WORK}/live-iso-tree"

OUT_DIR="${ISO_WORK}/out"
# This is the canonical definition. final-review fix, Minor finding 14:
# the same literal filename is duplicated (not derived) in
# test-live-boot.sh, test-live-boot-uefi.sh, and test-live-install.sh --
# if you change this, change all of those too.
OUT_ISO_BASENAME="Cutefish-EL-10.3-Live-x86_64.iso"
OUT_ISO="${OUT_DIR}/${OUT_ISO_BASENAME}"

OLD_LABEL="Rocky-10-3-Workstation"
# This is the canonical definition. final-review fix, Minor finding 14:
# the same literal volume label is duplicated (not derived) in
# test-live-boot.sh and test-live-boot-uefi.sh (each passes it directly
# to their own scratch `xorriso -volid`/mkisofs-style check) -- if you
# change this, change those too.
NEW_LABEL="Rocky-10-3-Cutefish-Edition"
OLD_TITLE_SUBSTR="Rocky-Workstation-Live"
NEW_TITLE_SUBSTR="Cutefish-EL-Live"

ESP_TYPE_GUID="28732ac11ff8d211ba4b00a0c93ec93b"

# --- Preconditions ---

if [[ ! -f "${BASE_ISO}" ]]; then
    echo "FATAL: base ISO not found at ${BASE_ISO} -- run download-and-verify-iso.sh (Task 1) first" >&2
    exit 1
fi
if [[ ! -f "${LIVE_ROOT}/usr/lib/sysimage/rpm/rpmdb.sqlite" ]]; then
    echo "FATAL: ${LIVE_ROOT} does not look like a prepared live rootfs (no rpmdb) -- run Tasks 2-4 first" >&2
    exit 1
fi

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Base ISO: ${BASE_ISO}"
echo "==> live-root: ${LIVE_ROOT}"

mkdir -p "${OUT_DIR}"
rm -rf "${WORK_TREE_DIR}"
mkdir -p "${WORK_TREE_DIR}/LiveOS" "${WORK_TREE_DIR}/boot/grub2"

echo "==> Running squashfs repack + grub.cfg patch + xorriso remaster inside ${IMAGE}"

podman run --rm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e BASE_ISO_BASENAME="${BASE_ISO_BASENAME}" \
    -e OUT_ISO_BASENAME="${OUT_ISO_BASENAME}" \
    -e OLD_LABEL="${OLD_LABEL}" \
    -e NEW_LABEL="${NEW_LABEL}" \
    -e OLD_TITLE_SUBSTR="${OLD_TITLE_SUBSTR}" \
    -e NEW_TITLE_SUBSTR="${NEW_TITLE_SUBSTR}" \
    -e ESP_TYPE_GUID="${ESP_TYPE_GUID}" \
    "${IMAGE}" \
    bash -euc '
        set -euo pipefail

        echo "==> Ensuring xorriso, squashfs-tools, mtools and dosfstools are installed" >&2
        if ! command -v xorriso >/dev/null 2>&1 || ! command -v mksquashfs >/dev/null 2>&1 || ! command -v mcopy >/dev/null 2>&1; then
            dnf -y install xorriso squashfs-tools mtools dosfstools >/dev/null
        fi
        if ! command -v mcopy >/dev/null 2>&1; then
            echo "FATAL: mcopy (mtools) is still not available after the install attempt -- cannot inspect the appended ESP/embedded FAT image" >&2
            exit 1
        fi

        BASE="/iso-work/${BASE_ISO_BASENAME}"
        LIVE_ROOT="/iso-work/live-root"
        TREE="/iso-work/live-iso-tree"
        OUT="/iso-work/out/${OUT_ISO_BASENAME}"
        TMP="$(mktemp -d)"

        # --- Step 0: investigate (and hard-gate) the appended-GPT-ESP trap ---
        echo "==> [Step 0/5] Investigating whether the appended GPT ESP carries an independent, divergent copy of anything boot-relevant" >&2

        SYSAREA="$(xorriso -indev "${BASE}" -report_system_area plain 2>/dev/null)"
        BOOT_RECORD_LINE="$(xorriso -indev "${BASE}" -report_system_area plain 2>&1 | grep -i "Boot record" | head -1)"
        echo "    ${BOOT_RECORD_LINE}" >&2
        for substr in "El Torito" "protective-msdos-label" "grub2-mbr" "GPT"; do
            case "${BOOT_RECORD_LINE}" in
                *"${substr}"*) ;;
                *)
                    echo "FATAL: base ISO boot record is missing expected substring \"${substr}\" -- this ISO'"'"'s boot architecture is not what this script was investigated and written against." >&2
                    exit 1
                    ;;
            esac
        done

        ESP_START="$(awk "\$1==\"GPT\" && \$2==\"start\" && \$6==\"2\" {print \$7}" <<<"${SYSAREA}")"
        ESP_SIZE="$(awk "\$1==\"GPT\" && \$2==\"start\" && \$6==\"2\" {print \$8}" <<<"${SYSAREA}")"
        ESP_TYPE="$(awk "\$1==\"GPT\" && \$2==\"type\" && \$5==\"2\" {print \$6}" <<<"${SYSAREA}")"
        if [[ -z "${ESP_START}" || -z "${ESP_SIZE}" ]]; then
            echo "FATAL: could not locate GPT partition 2 (the appended ESP) in ${BASE} via -report_system_area plain" >&2
            exit 1
        fi
        if [[ "${ESP_TYPE}" != "${ESP_TYPE_GUID}" ]]; then
            echo "FATAL: GPT partition 2 of ${BASE} is not an EFI System Partition (type GUID ${ESP_TYPE}, expected ${ESP_TYPE_GUID})" >&2
            exit 1
        fi
        echo "    base ISO GPT partition 2 (Appended2): start=${ESP_START} size=${ESP_SIZE} (512-byte sectors), type=${ESP_TYPE} (ESP) -- appended GPT ESP confirmed present" >&2

        dd if="${BASE}" of="${TMP}/esp.img" bs=512 skip="${ESP_START}" count="${ESP_SIZE}" status=none
        BASE_ESP_SHA="$(sha256sum "${TMP}/esp.img" | cut -d" " -f1)"

        # The appended GPT ESP is only ONE of the two places this exact
        # embedded FAT image is used (the other being the hidden El Torito
        # UEFI boot catalog entry -- Plan 3 build-iso.sh checked BOTH for
        # its own base ISO). Confirm they really are the same content in
        # THIS base ISO before trusting either of them, field-parsed (not
        # literal-column-matched) so this does not silently break if
        # xorriso ever changes its report column widths.
        BASE_ELTORITO_REPORT="$(xorriso -indev "${BASE}" -report_el_torito plain 2>/dev/null)"
        BASE_UEFI_ELTORITO_LDSIZ="$(awk "\$4==\"img\" && \$6==\"2\" && \$7==\"UEFI\" {print \$12}" <<<"${BASE_ELTORITO_REPORT}")"
        BASE_UEFI_ELTORITO_LBA="$(awk "\$4==\"img\" && \$6==\"2\" && \$7==\"UEFI\" {print \$13}" <<<"${BASE_ELTORITO_REPORT}")"
        if [[ -z "${BASE_UEFI_ELTORITO_LBA}" || -z "${BASE_UEFI_ELTORITO_LDSIZ}" ]]; then
            echo "FATAL: could not locate the El Torito UEFI boot image entry in ${BASE} via -report_el_torito plain" >&2
            exit 1
        fi
        dd if="${BASE}" of="${TMP}/base-uefi-eltorito.img" bs=512 skip="$(( BASE_UEFI_ELTORITO_LBA * 4 ))" count="${BASE_UEFI_ELTORITO_LDSIZ}" status=none
        BASE_UEFI_ELTORITO_SHA="$(sha256sum "${TMP}/base-uefi-eltorito.img" | cut -d" " -f1)"
        if [[ "${BASE_UEFI_ELTORITO_SHA}" != "${BASE_ESP_SHA}" ]]; then
            echo "FATAL: base ISO'"'"'s El Torito UEFI boot image (sha256 ${BASE_UEFI_ELTORITO_SHA}) is not the same content as its appended GPT ESP (sha256 ${BASE_ESP_SHA}) -- the two supposed copies of the embedded FAT image have already diverged in the base ISO itself" >&2
            exit 1
        fi
        echo "    OK: base ISO'"'"'s El Torito UEFI boot image and appended GPT ESP are the same content (sha256 ${BASE_ESP_SHA})" >&2

        export MTOOLS_SKIP_CHECK=1
        if ! mcopy -n -i "${TMP}/esp.img" ::/EFI/BOOT/grub.cfg "${TMP}/esp-efiboot-grub.cfg" 2>/dev/null; then
            echo "FATAL: the appended ESP does not contain EFI/BOOT/grub.cfg -- the investigation this script'"'"'s header comment documents no longer holds for this base ISO. Investigate before trusting this build (the Plan 3 mtools -append_partition re-derivation fix is likely required now)." >&2
            exit 1
        fi
        xorriso -osirrox on -indev "${BASE}" -extract /EFI/BOOT/grub.cfg "${TMP}/tree-efiboot-grub.cfg" >/dev/null 2>&1

        if ! cmp -s "${TMP}/esp-efiboot-grub.cfg" "${TMP}/tree-efiboot-grub.cfg"; then
            echo "FATAL: the appended ESP'"'"'s embedded EFI/BOOT/grub.cfg differs from the ISO9660 tree'"'"'s own EFI/BOOT/grub.cfg -- this base ISO DOES carry an independent, divergent embedded copy. Refusing to proceed: the Plan 3 mtools -append_partition re-derivation fix (see git show 0a465a1:build/scripts/build-iso.sh) is required here but NOT implemented by this script." >&2
            exit 1
        fi
        if grep -qE "CDLABEL|${OLD_TITLE_SUBSTR}" "${TMP}/esp-efiboot-grub.cfg"; then
            echo "FATAL: the appended ESP'"'"'s embedded EFI/BOOT/grub.cfg contains CDLABEL/branding text that this script'"'"'s edit of boot/grub2/grub.cfg would never reach. Refusing to proceed: the Plan 3 mtools fix is required here but NOT implemented." >&2
            exit 1
        fi
        echo "    OK: appended ESP'"'"'s embedded EFI/BOOT/grub.cfg is byte-identical to the ISO9660 tree copy and carries no CDLABEL/branding text -- it is a generic '"'"'search --file ... configfile'"'"' stub that re-reads boot/grub2/grub.cfg off the real medium at boot time. No independent embedded copy to patch; the Plan 3 mtools fix does not apply to this ISO." >&2

        # final-review fix, Minor finding 15: footgun guard for running
        # this script standalone (not via the orchestrator) against a
        # live-root that build-live-rootfs.sh never actually ran against
        # -- i.e. an unmodified, still-GNOME tree. Repacking THAT into
        # squashfs.img would remaster a GNOME ISO under the Cutefish-EL
        # label with no error anywhere in this script. Assert both
        # markers build-live-rootfs.sh sets (livesys_session="cutefish"
        # and gdm genuinely absent) before ever repacking.
        echo "==> Guard: confirming ${LIVE_ROOT} was actually processed by build-live-rootfs.sh before remastering it" >&2
        if ! grep -qxF "livesys_session=\"cutefish\"" "${LIVE_ROOT}/etc/sysconfig/livesys" 2>/dev/null; then
            echo "FATAL: ${LIVE_ROOT}/etc/sysconfig/livesys does not read livesys_session=\"cutefish\" -- this does not look like a tree build-live-rootfs.sh actually processed. Refusing to remaster what may still be an unmodified GNOME live-root under the Cutefish-EL label. Run build-live-rootfs.sh (Tasks 3-4) first." >&2
            exit 1
        fi
        GDM_GUARD_CHECK="$(rpm --root="${LIVE_ROOT}" -q gdm 2>&1 || true)"
        if [[ "${GDM_GUARD_CHECK}" != *"is not installed"* ]]; then
            echo "FATAL: gdm is still reported installed in ${LIVE_ROOT}: ${GDM_GUARD_CHECK} -- refusing to remaster what may still be an unmodified GNOME live-root under the Cutefish-EL label." >&2
            exit 1
        fi
        echo "    OK: livesys_session=\"cutefish\" is set and gdm is absent -- ${LIVE_ROOT} was processed by build-live-rootfs.sh" >&2

        # --- Step 1: repack the squashfs, matching the original'"'"'s own header ---
        echo "==> [Step 1/5] Reading the original LiveOS/squashfs.img'"'"'s own compression header" >&2
        xorriso -osirrox on -indev "${BASE}" -extract /LiveOS/squashfs.img "${TMP}/orig-squashfs.img" >/dev/null 2>&1
        SB_INFO="$(unsquashfs -s "${TMP}/orig-squashfs.img")"
        echo "${SB_INFO}" >&2
        ORIG_COMP="$(awk "/^Compression / {print \$2; exit}" <<<"${SB_INFO}")"
        ORIG_BLOCKSIZE="$(awk "/^Block size/ {print \$3; exit}" <<<"${SB_INFO}")"
        ORIG_DICT="$(awk "/Dictionary size/ {print \$3; exit}" <<<"${SB_INFO}")"
        ORIG_FILTERS="$(awk -F": " "/Filters selected/ {print \$2; exit}" <<<"${SB_INFO}")"
        if [[ -z "${ORIG_COMP}" || -z "${ORIG_BLOCKSIZE}" ]]; then
            echo "FATAL: could not parse Compression/Block size out of unsquashfs -s on the original squashfs.img" >&2
            exit 1
        fi
        echo "    original: compression=${ORIG_COMP} block_size=${ORIG_BLOCKSIZE} dict_size=${ORIG_DICT:-<none>} filters=${ORIG_FILTERS:-<none>}" >&2

        MKSQUASHFS_ARGS=(-comp "${ORIG_COMP}" -b "${ORIG_BLOCKSIZE}" -noappend)
        if [[ -n "${ORIG_DICT}" ]]; then
            MKSQUASHFS_ARGS+=(-Xdict-size "${ORIG_DICT}")
        fi
        if [[ -n "${ORIG_FILTERS}" ]]; then
            MKSQUASHFS_ARGS+=(-Xbcj "${ORIG_FILTERS}")
        fi

        NEW_SQUASHFS="${TREE}/LiveOS/squashfs.img"
        rm -f "${NEW_SQUASHFS}"
        echo "==> Repacking ${LIVE_ROOT} -> ${NEW_SQUASHFS} (mksquashfs ${MKSQUASHFS_ARGS[*]})" >&2
        mksquashfs "${LIVE_ROOT}" "${NEW_SQUASHFS}" "${MKSQUASHFS_ARGS[@]}"

        echo "==> Verifying the new squashfs.img'"'"'s header matches the original" >&2
        NEW_SB_INFO="$(unsquashfs -s "${NEW_SQUASHFS}")"
        NEW_COMP="$(awk "/^Compression / {print \$2; exit}" <<<"${NEW_SB_INFO}")"
        NEW_BLOCKSIZE="$(awk "/^Block size/ {print \$3; exit}" <<<"${NEW_SB_INFO}")"
        NEW_DICT="$(awk "/Dictionary size/ {print \$3; exit}" <<<"${NEW_SB_INFO}")"
        NEW_FILTERS="$(awk -F": " "/Filters selected/ {print \$2; exit}" <<<"${NEW_SB_INFO}")"
        if [[ "${NEW_COMP}" != "${ORIG_COMP}" || "${NEW_BLOCKSIZE}" != "${ORIG_BLOCKSIZE}" ]]; then
            echo "FATAL: new squashfs.img (compression=${NEW_COMP} block_size=${NEW_BLOCKSIZE}) does not match the original (compression=${ORIG_COMP} block_size=${ORIG_BLOCKSIZE})" >&2
            exit 1
        fi
        if [[ "${NEW_DICT}" != "${ORIG_DICT}" || "${NEW_FILTERS}" != "${ORIG_FILTERS}" ]]; then
            echo "FATAL: new squashfs.img (dict_size=${NEW_DICT:-<none>} filters=${NEW_FILTERS:-<none>}) does not match the original (dict_size=${ORIG_DICT:-<none>} filters=${ORIG_FILTERS:-<none>})" >&2
            exit 1
        fi
        echo "    OK: new squashfs.img matches the original'"'"'s compression=${NEW_COMP}, block_size=${NEW_BLOCKSIZE}, dict_size=${NEW_DICT:-<none>}, filters=${NEW_FILTERS:-<none>}" >&2
        ls -lh "${NEW_SQUASHFS}" >&2

        # --- Step 2: patch boot/grub2/grub.cfg'"'"'s branding ---
        echo "==> [Step 2/5] Patching boot/grub2/grub.cfg'"'"'s branding (CDLABEL + menu titles)" >&2
        PATCHED_GRUB="${TREE}/boot/grub2/grub.cfg"
        xorriso -osirrox on -indev "${BASE}" -extract /boot/grub2/grub.cfg "${PATCHED_GRUB}" >/dev/null 2>&1

        CLASS_SUBSTR="--class fedora --class gnu-linux --class gnu --class os"
        CLASS_COUNT_BEFORE="$(grep -oF -- "${CLASS_SUBSTR}" "${PATCHED_GRUB}" | wc -l)"

        sed -i "s/CDLABEL=${OLD_LABEL}/CDLABEL=${NEW_LABEL}/g" "${PATCHED_GRUB}"
        sed -i "s/${OLD_TITLE_SUBSTR}/${NEW_TITLE_SUBSTR}/g" "${PATCHED_GRUB}"

        # Task 8 investigation (coordinator-directed, round 1), deliberately
        # NOT applied as a fix here -- see the Task 8 report for the full
        # writeup. Root cause of why Task 7'"'"'s
        # 90-cutefish-el-selinux-enforcing.conf conf.d file does not take
        # effect on a real liveinst install, confirmed by reading this live
        # image'"'"'s own shipped pyanaconda source
        # (core/configuration/anaconda.py, AnacondaConfiguration
        # .set_from_opts): every anaconda invocation unconditionally runs
        # `self.security._set_option("selinux", opts.selinux)` AFTER conf.d
        # has already been applied, and opts.selinux defaults to
        # SELINUX_DEFAULT (-1, "not set") unless inst.selinux=/inst.noselinux
        # was passed on the kernel command line -- so the conf.d value gets
        # silently overwritten back to -1 before
        # pyanaconda.startup_utils.initialize_security() ever reads it, on
        # every real liveinst install (graphical or text, with or without a
        # kickstart). Confirmed directly against a real installed disk'"'"'s
        # own /run/anaconda/anaconda.conf runtime dump before any fix
        # ("[Security] selinux = -1" at runtime, despite the conf.d file on
        # disk correctly reading "selinux = 1").
        #
        # The fix this finding implies -- `sed`-appending inst.selinux=1 to
        # every menu entry'"'"'s kernel command line, which is NOT kickstart
        # automation and does not skip or pre-answer any interactive step,
        # just a plain Anaconda boot parameter in the same category as
        # inst.text/rd.live.check already on this line -- was implemented,
        # built, and tested end to end. It DOES make /etc/selinux/config
        # correctly read "enforcing" on the installed system. But doing so
        # uncovers a SEPARATE, more severe, pre-existing defect that Task 7'"'"'s
        # re-review had already flagged as a real risk and this task'"'"'s own
        # verification now confirms directly: Anaconda'"'"'s SetContextsTask
        # restorecon pass does not cover /usr/bin, /usr/sbin, /usr/libexec,
        # or /usr/share, and this live-root'"'"'s rootless-podman build never
        # set real file labels there either (the same structural limitation
        # Task 7 already identified and correctly declined to fix). Confirmed
        # directly, offline, on a real installed disk: `getxattr /usr/bin/bash
        # security.selinux` returns "system_u:object_r:unlabeled_t:s0". With
        # SELinux actually enforcing (inst.selinux=1 applied), the installed
        # system'"'"'s second boot hangs forever on the Plymouth splash
        # (byte-identical screendump for 3+ real minutes); with selinux=0 on
        # the exact same disk, it boots cleanly all the way to SDDM'"'"'s
        # graphical greeter. Shipping inst.selinux=1 as-is would therefore
        # trade "insecure but working" for "secure but completely unable to
        # boot to a desktop" for every real end user -- a regression, not a
        # fix. Real file labels can only be set from the same (initial) user
        # namespace the kernel'"'"'s SELinux subsystem resolves against, which
        # rootless podman structurally cannot satisfy (same finding Task 7
        # made and correctly declined to act on) -- fixing this for real
        # needs a build-architecture change (at minimum, running the
        # file-labeling step, e.g. `setfiles -r` against live-root, with
        # genuine root outside any user-namespaced container), which is
        # out of scope for Task 8. inst.selinux=1 is therefore intentionally
        # left OUT of the shipped grub.cfg until that gap is closed; adding
        # it back is a one-line change (see git history for this comment'"'"'s
        # surrounding diff) once real file labels can be set at build time.

        CDLABEL_NEW_COUNT="$(grep -oF "CDLABEL=${NEW_LABEL}" "${PATCHED_GRUB}" | wc -l)"
        if [[ "${CDLABEL_NEW_COUNT}" -ne 3 ]]; then
            echo "FATAL: ${PATCHED_GRUB} has ${CDLABEL_NEW_COUNT} occurrence(s) of CDLABEL=${NEW_LABEL} after patching, expected exactly 3 (one per menu entry)" >&2
            exit 1
        fi
        if grep -qF "CDLABEL=${OLD_LABEL}" "${PATCHED_GRUB}"; then
            echo "FATAL: ${PATCHED_GRUB} still contains CDLABEL=${OLD_LABEL} after patching" >&2
            exit 1
        fi
        if grep -qF "${OLD_TITLE_SUBSTR}" "${PATCHED_GRUB}"; then
            echo "FATAL: ${PATCHED_GRUB} still contains the old menu title substring \"${OLD_TITLE_SUBSTR}\" after patching" >&2
            exit 1
        fi
        TITLE_NEW_COUNT="$(grep -oF "${NEW_TITLE_SUBSTR}" "${PATCHED_GRUB}" | wc -l)"
        if [[ "${TITLE_NEW_COUNT}" -ne 3 ]]; then
            echo "FATAL: ${PATCHED_GRUB} has ${TITLE_NEW_COUNT} occurrence(s) of the new menu title substring \"${NEW_TITLE_SUBSTR}\" after patching, expected exactly 3" >&2
            exit 1
        fi
        CLASS_COUNT_AFTER="$(grep -oF -- "${CLASS_SUBSTR}" "${PATCHED_GRUB}" | wc -l)"
        if [[ "${CLASS_COUNT_AFTER}" -ne "${CLASS_COUNT_BEFORE}" ]]; then
            echo "FATAL: the cosmetic GRUB theming hint \"${CLASS_SUBSTR}\" count changed (${CLASS_COUNT_BEFORE} -> ${CLASS_COUNT_AFTER}) -- it must stay untouched" >&2
            exit 1
        fi
        echo "    OK: exactly 3x CDLABEL=${NEW_LABEL}, exactly 3x \"${NEW_TITLE_SUBSTR}\", 0x leftover old label/title, \"${CLASS_SUBSTR}\" untouched (${CLASS_COUNT_AFTER}x)" >&2
        echo "--- patched boot/grub2/grub.cfg ---" >&2
        cat "${PATCHED_GRUB}" >&2
        echo "------------------------------------" >&2

        # --- Step 3: remaster with xorriso ---
        echo "==> [Step 3/5] Remastering with xorriso (-boot_image any replay BEFORE -map, exactly as Plan 3'"'"'s recipe)" >&2
        rm -f "${OUT}"
        xorriso -indev "${BASE}" -outdev "${OUT}" -boot_image any replay -map "${TREE}" / -volid "${NEW_LABEL}" -compliance no_emul_toc -commit

        # --- Step 4: verify boot-critical files untouched, volume ID correct ---
        echo "==> [Step 4/5] Verifying /boot and /EFI (except the one edited grub.cfg) are byte-identical to the base ISO" >&2
        mkdir -p "${TMP}/verify/base" "${TMP}/verify/out"
        xorriso -osirrox on -indev "${BASE}" -extract /boot "${TMP}/verify/base/boot" >/dev/null 2>&1
        xorriso -osirrox on -indev "${BASE}" -extract /EFI "${TMP}/verify/base/EFI" >/dev/null 2>&1
        xorriso -osirrox on -indev "${OUT}" -extract /boot "${TMP}/verify/out/boot" >/dev/null 2>&1
        xorriso -osirrox on -indev "${OUT}" -extract /EFI "${TMP}/verify/out/EFI" >/dev/null 2>&1
        rm -f "${TMP}/verify/base/boot/grub2/grub.cfg" "${TMP}/verify/out/boot/grub2/grub.cfg"

        # /boot/x86_64/loader/eltorito.img (the BIOS El Torito boot image,
        # El Torito options "boot-info-table grub2-boot-info") is a SECOND,
        # legitimate exception to byte-identity -- discovered empirically
        # while writing this script, not assumed. Whenever `-boot_image any
        # replay` lays the ISO out again, this file gets its own new LBA
        # patched into itself (that is what "boot-info-table" and
        # "grub2-boot-info" mean: the BIOS boot image carries a
        # self-description of where it was loaded from, which must stay
        # correct for the embedded GRUB bootstrap to find its own
        # continuation code). `cmp -l` + `od` show only 3 small regions
        # ever differ between base and output, all 3 being GRUB2 own
        # documented self-location fields, each verified below as an
        # ABSOLUTE correctness assertion against EACH file independently
        # (not merely "the two differ from each other as expected" --
        # that would miss a base ISO whose own field was already wrong):
        #   - bytes[12:16) (0-based) -- the file own LBA (El Torito
        #     "boot info table" field 2). Must equal the real LBA
        #     xorriso own `-report_el_torito plain` reports for this
        #     exact file, independently in the base AND the output ISO.
        #   - bytes[20:24) -- the El Torito boot-info-table checksum:
        #     the 32-bit sum of all 32-bit little-endian words of the
        #     file from byte 64 onward. Recomputed and asserted equal to
        #     the stored value, independently in each file (this is
        #     exactly what the manual investigation behind this comment
        #     confirmed by hand; the script now does it itself).
        #   - bytes[2548:2552) -- a GRUB-specific secondary self-location
        #     pointer (beyond the generic El Torito boot-info-table;
        #     this is what the "grub2-boot-info" option additionally
        #     patches), whose documented meaning is
        #     `(this file own El Torito LBA * 4) + 5`. Asserted against
        #     that formula, independently in each file.
        # Every other byte of the file, including the El Torito PVD-LBA
        # field (bytes[8:12), always 16) and the file-length field
        # (bytes[16:20)), is required to be identical below -- a
        # difference anywhere else is treated as real corruption.
        ELTORITO_PATH="/boot/x86_64/loader/eltorito.img"
        BASE_ELTORITO="${TMP}/base-eltorito.img"
        OUT_ELTORITO="${TMP}/out-eltorito.img"
        xorriso -osirrox on -indev "${BASE}" -extract "${ELTORITO_PATH}" "${BASE_ELTORITO}" >/dev/null 2>&1
        xorriso -osirrox on -indev "${OUT}" -extract "${ELTORITO_PATH}" "${OUT_ELTORITO}" >/dev/null 2>&1

        if [[ "$(stat -c %s "${BASE_ELTORITO}")" != "$(stat -c %s "${OUT_ELTORITO}")" ]]; then
            echo "FATAL: ${ELTORITO_PATH} changed size between base and output ISO" >&2
            exit 1
        fi

        BASE_ELTORITO_LBA="$(awk "\$4==\"img\" && \$6==\"1\" && \$7==\"BIOS\" {print \$13}" <<<"$(xorriso -indev "${BASE}" -report_el_torito plain 2>/dev/null)")"
        OUT_ELTORITO_LBA="$(awk "\$4==\"img\" && \$6==\"1\" && \$7==\"BIOS\" {print \$13}" <<<"$(xorriso -indev "${OUT}" -report_el_torito plain 2>/dev/null)")"
        if [[ -z "${BASE_ELTORITO_LBA}" || -z "${OUT_ELTORITO_LBA}" ]]; then
            echo "FATAL: could not read the El Torito BIOS boot image LBA from base or output ISO" >&2
            exit 1
        fi

        BASE_FIELD_LBA="$(od -An -tu4 -j 12 -N 4 "${BASE_ELTORITO}" | tr -d " ")"
        OUT_FIELD_LBA="$(od -An -tu4 -j 12 -N 4 "${OUT_ELTORITO}" | tr -d " ")"
        if [[ "${BASE_FIELD_LBA}" -ne "${BASE_ELTORITO_LBA}" || "${OUT_FIELD_LBA}" -ne "${OUT_ELTORITO_LBA}" ]]; then
            echo "FATAL: ${ELTORITO_PATH}'"'"'s embedded boot-info-table LBA field does not match the real El Torito LBA (base: field=${BASE_FIELD_LBA} real=${BASE_ELTORITO_LBA}; out: field=${OUT_FIELD_LBA} real=${OUT_ELTORITO_LBA})" >&2
            exit 1
        fi

        # Recompute the boot-info-table checksum (32-bit sum of all
        # 32-bit LE words from byte 64 onward) and assert it independently
        # against both files own stored checksum field.
        cat > "${TMP}/bootinfo_checksum.py" <<"PYEOF"
import struct, sys
path = sys.argv[1]
data = open(path, "rb").read()
payload = data[64:]
pad = (-len(payload)) % 4
if pad:
    payload = payload + b"\0" * pad
total = 0
for i in range(0, len(payload), 4):
    total = (total + struct.unpack_from("<I", payload, i)[0]) & 0xFFFFFFFF
print(total)
PYEOF
        BASE_COMPUTED_CKSUM="$(python3 "${TMP}/bootinfo_checksum.py" "${BASE_ELTORITO}")"
        OUT_COMPUTED_CKSUM="$(python3 "${TMP}/bootinfo_checksum.py" "${OUT_ELTORITO}")"
        BASE_FIELD_CKSUM="$(od -An -tu4 -j 20 -N 4 "${BASE_ELTORITO}" | tr -d " ")"
        OUT_FIELD_CKSUM="$(od -An -tu4 -j 20 -N 4 "${OUT_ELTORITO}" | tr -d " ")"
        if [[ "${BASE_COMPUTED_CKSUM}" -ne "${BASE_FIELD_CKSUM}" ]]; then
            echo "FATAL: base ISO'"'"'s ${ELTORITO_PATH} boot-info-table checksum field (${BASE_FIELD_CKSUM}) does not match the recomputed checksum over its own content (${BASE_COMPUTED_CKSUM})" >&2
            exit 1
        fi
        if [[ "${OUT_COMPUTED_CKSUM}" -ne "${OUT_FIELD_CKSUM}" ]]; then
            echo "FATAL: output ISO'"'"'s ${ELTORITO_PATH} boot-info-table checksum field (${OUT_FIELD_CKSUM}) does not match the recomputed checksum over its own content (${OUT_COMPUTED_CKSUM})" >&2
            exit 1
        fi

        # GRUB2 secondary self-location pointer: documented meaning is
        # (this file own El Torito LBA * 4) + 5. Assert the formula
        # directly against each file own real LBA, independently.
        BASE_SELFPTR="$(od -An -tu4 -j 2548 -N 4 "${BASE_ELTORITO}" | tr -d " ")"
        OUT_SELFPTR="$(od -An -tu4 -j 2548 -N 4 "${OUT_ELTORITO}" | tr -d " ")"
        EXPECTED_BASE_SELFPTR="$(( BASE_ELTORITO_LBA * 4 + 5 ))"
        EXPECTED_OUT_SELFPTR="$(( OUT_ELTORITO_LBA * 4 + 5 ))"
        if [[ "${BASE_SELFPTR}" -ne "${EXPECTED_BASE_SELFPTR}" ]]; then
            echo "FATAL: base ISO'"'"'s ${ELTORITO_PATH} GRUB self-location pointer (${BASE_SELFPTR}) does not equal lba*4+5 (${EXPECTED_BASE_SELFPTR}) for its own LBA ${BASE_ELTORITO_LBA}" >&2
            exit 1
        fi
        if [[ "${OUT_SELFPTR}" -ne "${EXPECTED_OUT_SELFPTR}" ]]; then
            echo "FATAL: output ISO'"'"'s ${ELTORITO_PATH} GRUB self-location pointer (${OUT_SELFPTR}) does not equal lba*4+5 (${EXPECTED_OUT_SELFPTR}) for its own LBA ${OUT_ELTORITO_LBA}" >&2
            exit 1
        fi

        set +e
        CMP_OUTPUT="$(cmp -l "${BASE_ELTORITO}" "${OUT_ELTORITO}" 2>&1)"
        CMP_STATUS=$?
        set -e
        if [[ "${CMP_STATUS}" -gt 1 ]]; then
            echo "FATAL: cmp -l exited with status ${CMP_STATUS} (an I/O error, not a simple content difference) comparing ${ELTORITO_PATH}: ${CMP_OUTPUT}" >&2
            exit 1
        fi
        BAD_BYTE=0
        while read -r POS1 _ _; do
            [[ -z "${POS1}" ]] && continue
            POS0=$(( POS1 - 1 ))
            if   (( POS0 >= 12 && POS0 < 16 )); then :
            elif (( POS0 >= 20 && POS0 < 24 )); then :
            elif (( POS0 >= 2548 && POS0 < 2552 )); then :
            else
                echo "FATAL: ${ELTORITO_PATH} differs at byte offset ${POS0} (0-based) between base and output ISO -- outside the 3 known/explained self-location fields, this is unexplained and treated as corruption" >&2
                BAD_BYTE=1
            fi
        done <<<"${CMP_OUTPUT}"
        if [[ "${BAD_BYTE}" -ne 0 ]]; then
            exit 1
        fi
        echo "    OK: ${ELTORITO_PATH} LBA field, boot-info-table checksum, and GRUB self-pointer (lba*4+5) are all independently self-consistent in both base (LBA ${BASE_ELTORITO_LBA}) and output (LBA ${OUT_ELTORITO_LBA}); every other byte unchanged" >&2
        rm -f "${TMP}/verify/base/boot/x86_64/loader/eltorito.img" "${TMP}/verify/out/boot/x86_64/loader/eltorito.img"

        DIFF_OUTPUT="$(diff -rq "${TMP}/verify/base/boot" "${TMP}/verify/out/boot"; diff -rq "${TMP}/verify/base/EFI" "${TMP}/verify/out/EFI")" || true
        if [[ -n "${DIFF_OUTPUT}" ]]; then
            echo "FATAL: /boot or /EFI differ between base and output ISO outside the one edited grub.cfg and the one explained eltorito.img self-location patch:" >&2
            echo "${DIFF_OUTPUT}" >&2
            exit 1
        fi
        echo "    OK: every file under /boot and /EFI (except boot/grub2/grub.cfg) is byte-identical to the base ISO" >&2

        OUT_SYSAREA="$(xorriso -indev "${OUT}" -report_system_area plain 2>/dev/null)"
        OUT_BOOT_RECORD_LINE="$(xorriso -indev "${OUT}" -report_system_area plain 2>&1 | grep -i "Boot record" | head -1)"
        echo "    ${OUT_BOOT_RECORD_LINE}" >&2
        for substr in "El Torito" "protective-msdos-label" "grub2-mbr" "GPT"; do
            case "${OUT_BOOT_RECORD_LINE}" in
                *"${substr}"*) ;;
                *)
                    echo "FATAL: output ISO boot record is missing expected substring \"${substr}\" -- the boot catalog may have been corrupted by remastering" >&2
                    exit 1
                    ;;
            esac
        done

        OUT_ESP_START="$(awk "\$1==\"GPT\" && \$2==\"start\" && \$6==\"2\" {print \$7}" <<<"${OUT_SYSAREA}")"
        OUT_ESP_SIZE="$(awk "\$1==\"GPT\" && \$2==\"start\" && \$6==\"2\" {print \$8}" <<<"${OUT_SYSAREA}")"
        OUT_ESP_TYPE="$(awk "\$1==\"GPT\" && \$2==\"type\" && \$5==\"2\" {print \$6}" <<<"${OUT_SYSAREA}")"
        if [[ -z "${OUT_ESP_START}" || -z "${OUT_ESP_SIZE}" || "${OUT_ESP_TYPE}" != "${ESP_TYPE_GUID}" ]]; then
            echo "FATAL: output ISO'"'"'s GPT partition 2 (appended ESP) is missing or not an ESP (start=${OUT_ESP_START:-<none>} size=${OUT_ESP_SIZE:-<none>} type=${OUT_ESP_TYPE:-<none>})" >&2
            exit 1
        fi
        dd if="${OUT}" of="${TMP}/out-esp.img" bs=512 skip="${OUT_ESP_START}" count="${OUT_ESP_SIZE}" status=none
        OUT_ESP_SHA="$(sha256sum "${TMP}/out-esp.img" | cut -d" " -f1)"
        if [[ "${OUT_ESP_SHA}" != "${BASE_ESP_SHA}" ]]; then
            echo "FATAL: output ISO'"'"'s appended GPT ESP (sha256 ${OUT_ESP_SHA}) does not match the base ISO'"'"'s appended GPT ESP (sha256 ${BASE_ESP_SHA}) -- it should be an unmodified raw copy" >&2
            exit 1
        fi
        echo "    OK: output ISO'"'"'s appended GPT ESP is an unmodified raw copy of the base ISO'"'"'s own appended ESP (sha256 ${OUT_ESP_SHA})" >&2

        # Also check the OTHER place this embedded FAT image lives: the
        # El Torito boot catalog own UEFI entry (Plan 3 build-iso.sh
        # checked both copies for its own base ISO; mirrored here).
        OUT_ELTORITO_REPORT="$(xorriso -indev "${OUT}" -report_el_torito plain 2>/dev/null)"
        OUT_UEFI_ELTORITO_LDSIZ="$(awk "\$4==\"img\" && \$6==\"2\" && \$7==\"UEFI\" {print \$12}" <<<"${OUT_ELTORITO_REPORT}")"
        OUT_UEFI_ELTORITO_LBA="$(awk "\$4==\"img\" && \$6==\"2\" && \$7==\"UEFI\" {print \$13}" <<<"${OUT_ELTORITO_REPORT}")"
        if [[ -z "${OUT_UEFI_ELTORITO_LBA}" || -z "${OUT_UEFI_ELTORITO_LDSIZ}" ]]; then
            echo "FATAL: could not locate the El Torito UEFI boot image entry in ${OUT} via -report_el_torito plain" >&2
            exit 1
        fi
        dd if="${OUT}" of="${TMP}/out-uefi-eltorito.img" bs=512 skip="$(( OUT_UEFI_ELTORITO_LBA * 4 ))" count="${OUT_UEFI_ELTORITO_LDSIZ}" status=none
        OUT_UEFI_ELTORITO_SHA="$(sha256sum "${TMP}/out-uefi-eltorito.img" | cut -d" " -f1)"
        if [[ "${OUT_UEFI_ELTORITO_SHA}" != "${BASE_ESP_SHA}" ]]; then
            echo "FATAL: output ISO'"'"'s El Torito UEFI boot image (sha256 ${OUT_UEFI_ELTORITO_SHA}) does not match the base ISO'"'"'s appended ESP/El Torito UEFI content (sha256 ${BASE_ESP_SHA})" >&2
            exit 1
        fi
        echo "    OK: output ISO'"'"'s El Torito UEFI boot image also matches (sha256 ${OUT_UEFI_ELTORITO_SHA}) -- both UEFI boot copies (catalog entry AND appended GPT ESP) carry the correct, unmodified content" >&2

        VOLUME_ID_LINE="$(xorriso -indev "${OUT}" -pvd_info 2>&1 | grep -i "^Volume [Ii]d" | head -1)"
        if [[ -z "${VOLUME_ID_LINE}" ]]; then
            echo "FATAL: no Volume id line found in xorriso -pvd_info output for ${OUT}" >&2
            exit 1
        fi
        ACTUAL_VOLID="$(awk -F": " "{print \$2}" <<<"${VOLUME_ID_LINE}" | tr -d "\047" | sed "s/[[:space:]]*\$//")"
        if [[ "${ACTUAL_VOLID}" != "${NEW_LABEL}" ]]; then
            echo "FATAL: output ISO volume id is not the required value." >&2
            echo "    expected: ${NEW_LABEL}" >&2
            echo "    actual:   ${ACTUAL_VOLID}" >&2
            exit 1
        fi
        echo "    OK: output ISO volume id is exactly \"${ACTUAL_VOLID}\"" >&2

        rm -rf "${TMP}"

        echo "==> [Step 5/5] Done. Output ISO: ${OUT}" >&2
        ls -lh "${OUT}" >&2
    '

echo "==> Done. Output ISO: ${OUT_ISO}"
ls -lh "${OUT_ISO}"
