#!/usr/bin/env bash
# compute-gnome-removal-set.sh
#
# Task 2 of the Plan 4 Live-ISO work: computes and verifies the set of
# GNOME packages that Task 3 will `dnf remove` from the extracted live
# filesystem before installing Cutefish-EL in its place.
#
# This script does NOT hand-copy the "33 gnome-* + gdm" figure cited in the
# design doc's own earlier investigation. It re-derives the candidate set
# live, against the exact ISO pinned and verified by Task 1
# (download-and-verify-iso.sh), because that number can drift between the
# design doc being written and this script actually running. (It did: this
# exact ISO build has 31 gnome-* packages + gdm, not 33 + gdm -- see the
# step 2/3 output below for the live count.)
#
# Steps (mirrors Plan 3's install.img inspection pattern: userspace
# xorriso -osirrox extraction, no loop-mount/sudo, run inside the
# cutefish-el-rpmbuild:latest container which has internet access for any
# `dnf install` of missing tooling):
#
#   1. Extract /LiveOS/squashfs.img from the pinned base ISO and
#      unsquashfs it into ${CUTEFISH_EL_ISO_WORK}/live-root/. Idempotent:
#      if live-root already looks populated (its rpmdb exists), the
#      extraction is skipped and the existing tree is reused -- Task 3
#      goes on to modify this same tree, so re-running this script later
#      must never silently blow away Task 3's in-progress work.
#   2. Query `rpm --dbpath live-root/usr/lib/sysimage/rpm -qa` for the
#      full installed package list, and build the candidate removal set:
#      every package name matching `^gnome-` or exactly `gdm`.
#   3. Verify no orphaned dependency: for each candidate, run
#      `dnf repoquery --installroot=live-root --installed --whatrequires
#      <pkg>` (the `--installed` flag restricts the answer to packages
#      actually installed on this ISO, not merely available in whatever
#      repos the container can reach -- without it, `dnf repoquery
#      --whatrequires` also returns uninstalled packages from upstream
#      repo metadata, e.g. gnome-shell-extension-dash-to-panel, which are
#      irrelevant to what's actually on this filesystem and would produce
#      false-positive "violations"). If a candidate is required by any
#      INSTALLED package outside the current candidate set, it is
#      REMOVED from the candidate set and the reason is logged (not
#      silently dropped). This repeats to a fixpoint: removing one
#      candidate can orphan another candidate's own justification -- e.g.
#      gnome-desktop3 is only required by gnome-desktop4, gnome-session,
#      and gnome-settings-daemon, all three themselves initially
#      candidates, so gnome-desktop3 looks safe in round 1 -- but
#      gnome-desktop4 and gnome-settings-daemon are themselves evicted in
#      round 1 because `mutter`/`nautilus`/`xdg-desktop-portal-gnome`
#      (none of them GNOME-named or gdm) require them. Since those two
#      packages therefore stay installed, gnome-desktop3 can no longer be
#      removed either (it would orphan them), so round 2 evicts it too.
#      A single non-iterative pass would have missed this and produced a
#      removal list that breaks the kept `mutter`/`gnome-session`.
#   4. Write the converged, sorted candidate set to
#      build/manifests/gnome-removal-set.txt (one name per line, no
#      comments -- Task 3 passes this verbatim to `dnf remove`).
#
# Usage: build/scripts/compute-gnome-removal-set.sh
# Run from anywhere; paths are resolved relative to this script's location
# except for the configurable ISO work directory below.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
MANIFEST_DIR="${BUILD_DIR}/manifests"
mkdir -p "${MANIFEST_DIR}"

# Same CUTEFISH_EL_ISO_WORK env var and default as download-and-verify-iso.sh
# (Task 1) -- large/disposable ISO-work artifacts live outside this
# (Nextcloud-synced) project tree.
ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
BASE_ISO_BASENAME="Rocky-10.3-Workstation-x86_64-20261112.0.iso"
BASE_ISO="${ISO_WORK}/${BASE_ISO_BASENAME}"

if [[ ! -f "${BASE_ISO}" ]]; then
    echo "FATAL: base ISO not found at ${BASE_ISO}." >&2
    echo "       Run build/scripts/download-and-verify-iso.sh (Task 1) first." >&2
    exit 1
fi

IMAGE="cutefish-el-rpmbuild:latest"
OUTPUT="${MANIFEST_DIR}/gnome-removal-set.txt"

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Base ISO: ${BASE_ISO}"
echo "==> Running extraction + candidate computation + verification inside ${IMAGE}"

podman run --rm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e BASE_ISO_BASENAME="${BASE_ISO_BASENAME}" \
    "${IMAGE}" \
    bash -euc '
        set -euo pipefail

        BASE_ISO="/iso-work/${BASE_ISO_BASENAME}"
        LIVE_ROOT="/iso-work/live-root"
        RPMDB="${LIVE_ROOT}/usr/lib/sysimage/rpm"

        echo "==> [1/4] Ensuring xorriso and squashfs-tools are installed"
        command -v xorriso >/dev/null 2>&1 || dnf -y install xorriso
        command -v unsquashfs >/dev/null 2>&1 || dnf -y install squashfs-tools

        echo "==> [2/4] Extracting LiveOS/squashfs.img into ${LIVE_ROOT}"
        if [[ -f "${RPMDB}/rpmdb.sqlite" ]]; then
            echo "    ${LIVE_ROOT} already has a populated rpmdb -- reusing it as-is" \
                 "(Task 3 continues modifying this same tree; re-extracting here" \
                 "would destroy any in-progress work on it)."
        else
            TMP_SQUASHFS="/iso-work/.squashfs.img.tmp"
            rm -f "${TMP_SQUASHFS}"
            xorriso -osirrox on -indev "${BASE_ISO}" -extract /LiveOS/squashfs.img "${TMP_SQUASHFS}"
            unsquashfs -no-xattrs -d "${LIVE_ROOT}" "${TMP_SQUASHFS}"
            rm -f "${TMP_SQUASHFS}"
        fi

        if [[ ! -f "${RPMDB}/rpmdb.sqlite" ]]; then
            echo "FATAL: ${RPMDB}/rpmdb.sqlite still missing after extraction." >&2
            exit 1
        fi

        echo "==> [3/4] Querying installed packages and building the candidate set"
        rpm --dbpath "${RPMDB}" -qa --qf "%{NAME}\n" | sort -u > /iso-work/.gnome-removal.installed-names.txt
        TOTAL_INSTALLED="$(wc -l < /iso-work/.gnome-removal.installed-names.txt)"
        echo "    ${TOTAL_INSTALLED} distinct installed package names"

        : > /iso-work/.gnome-removal.candidates.txt
        grep -E "^gnome-" /iso-work/.gnome-removal.installed-names.txt >> /iso-work/.gnome-removal.candidates.txt || true
        if grep -Fxq "gdm" /iso-work/.gnome-removal.installed-names.txt; then
            echo "gdm" >> /iso-work/.gnome-removal.candidates.txt
        fi
        sort -u -o /iso-work/.gnome-removal.candidates.txt /iso-work/.gnome-removal.candidates.txt

        INITIAL_COUNT="$(wc -l < /iso-work/.gnome-removal.candidates.txt)"
        echo "    initial candidate set (${INITIAL_COUNT} packages: every ^gnome- name + gdm):"
        sed "s/^/      /" /iso-work/.gnome-removal.candidates.txt

        echo "==> [4/4] Verifying via dnf repoquery --whatrequires, to a fixpoint"
        : > /iso-work/.gnome-removal.rejected-log.txt
        round=1
        while true; do
            echo "--- verification round ${round} ---"
            : > /iso-work/.gnome-removal.candidates.next.txt
            cp /iso-work/.gnome-removal.candidates.txt /iso-work/.gnome-removal.candidates.next.txt
            any_rejected=0
            while IFS= read -r pkg; do
                [[ -z "${pkg}" ]] && continue
                reqs="$(dnf repoquery --installroot="${LIVE_ROOT}" --installed --whatrequires "${pkg}" --qf "%{NAME}" 2>/dev/null | sort -u)"
                [[ -z "${reqs}" ]] && continue
                outside="$(comm -23 <(printf "%s\n" "${reqs}") /iso-work/.gnome-removal.candidates.txt)"
                if [[ -n "${outside}" ]]; then
                    reason="required by package(s) outside the candidate set: $(printf "%s" "${outside}" | tr "\n" " ")"
                    echo "    REJECT ${pkg}: ${reason}"
                    echo "${pkg}: ${reason}" >> /iso-work/.gnome-removal.rejected-log.txt
                    grep -Fxv -- "${pkg}" /iso-work/.gnome-removal.candidates.next.txt > /iso-work/.gnome-removal.candidates.next.txt.tmp
                    mv /iso-work/.gnome-removal.candidates.next.txt.tmp /iso-work/.gnome-removal.candidates.next.txt
                    any_rejected=1
                fi
            done < /iso-work/.gnome-removal.candidates.txt
            mv /iso-work/.gnome-removal.candidates.next.txt /iso-work/.gnome-removal.candidates.txt
            sort -u -o /iso-work/.gnome-removal.candidates.txt /iso-work/.gnome-removal.candidates.txt
            if [[ "${any_rejected}" -eq 0 ]]; then
                echo "    round ${round}: no violations -- converged"
                break
            fi
            round=$((round + 1))
        done

        FINAL_COUNT="$(wc -l < /iso-work/.gnome-removal.candidates.txt)"
        echo "==> Final verified removal set (${FINAL_COUNT} of ${INITIAL_COUNT} initial candidates):"
        sed "s/^/      /" /iso-work/.gnome-removal.candidates.txt
        cp /iso-work/.gnome-removal.candidates.txt /iso-work/gnome-removal-set.txt
    '

echo "==> Copying verified manifest to ${OUTPUT}"
cp "${ISO_WORK}/gnome-removal-set.txt" "${OUTPUT}"

if [[ -s "${ISO_WORK}/.gnome-removal.rejected-log.txt" ]]; then
    echo "==> Candidates rejected during verification (see reasons above), kept installed:"
    sed "s/^/      /" "${ISO_WORK}/.gnome-removal.rejected-log.txt"
fi

echo "==> Wrote $(wc -l < "${OUTPUT}") packages to ${OUTPUT}"
