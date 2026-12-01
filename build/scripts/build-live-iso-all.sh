#!/usr/bin/env bash
# build-live-iso-all.sh
#
# Thin orchestrator for the Plan 4 Live-ISO pipeline, in the same run_stage
# style as build/scripts/build-iso-all.sh (Plan 3's orchestrator, now
# retired).
# Produces ${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso.
#
# Stage order:
#   0. Remove any stale ${CUTEFISH_EL_ISO_WORK}/live-root (clean-room start;
#      see the comment above the first run_stage call).
#   1. vendor-google-chrome.sh        -- vendor the pinned google-chrome-stable
#      vendor-appstream-crb-runtime.sh   RPM and the baseos/appstream/crb
#      sign-repo.sh                      closure build-live-rootfs.sh's `dnf
#                                        install` needs, then (re-)sign and
#                                        index build/repo-staging/ so both
#                                        newly-staged sets are covered by a
#                                        valid signature (final-review fix,
#                                        Critical finding: the retired Plan 3
#                                        orchestrator build-iso-all.sh used to
#                                        run these three stages, but they were
#                                        never carried over here when Plan 4
#                                        replaced it, so a fresh clone's
#                                        build/repo-staging/ had nothing for
#                                        google-chrome-stable to resolve
#                                        against and build-live-rootfs.sh's
#                                        `dnf install google-chrome-stable`
#                                        failed outright). build-all.sh's own
#                                        pipeline (the RPM-building half of
#                                        the project) never vendors Chrome or
#                                        the AppStream/CRB closure either --
#                                        see its header -- so this is the
#                                        first point in the full pipeline
#                                        where they belong. All three scripts
#                                        are safe to run again even if an
#                                        earlier build-all.sh run already
#                                        signed the repo: vendor-google-
#                                        chrome.sh skips re-downloading an
#                                        already-pinned/already-staged build,
#                                        vendor-appstream-crb-runtime.sh's
#                                        default (pinned-replay) mode is a
#                                        deterministic re-download of its
#                                        lock-file, and sign-repo.sh reuses
#                                        the existing release key and
#                                        `--resign`s (not `--addsign`s) every
#                                        staged RPM, so re-running it after
#                                        new RPMs have been staged is exactly
#                                        the intended use, not a hazard.
#   2. download-and-verify-iso.sh     -- download and cryptographically verify
#                                        the base Rocky Linux 10.3 Workstation
#                                        Live ISO (Task 1).
#   3. compute-gnome-removal-set.sh   -- unpack live-root and compute the
#                                        verified GNOME/gdm removal set
#                                        (Task 2).
#   4. build-live-rootfs.sh           -- strip GNOME from live-root and layer
#                                        in the Cutefish-EL desktop (Tasks 3-4).
#   5. build-live-iso.sh              -- repack squashfs.img, patch branding,
#                                        and remaster the final Live ISO
#                                        (Task 5).
#
# No logic of its own beyond sequencing. Fails fast (set -e and a hard exit
# on any stage's nonzero status) on the first failing stage, printing which
# one.
#
# Usage: build/scripts/build-live-iso-all.sh
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

run_stage() {
    local description="$1"
    shift
    echo "============================================================"
    echo "==> STAGE: ${description}"
    echo "============================================================"
    if ! "$@"; then
        echo "FATAL: stage failed: ${description}" >&2
        exit 1
    fi
}

# Start from a pristine live-root every time this is the top-level entry
# point. compute-gnome-removal-set.sh deliberately reuses an existing
# live-root (so re-running that one stage mid-pipeline does not discard
# later stages' work), but if a previous complete run left a stripped
# live-root behind, it would recompute the removal set against the wrong
# baseline and corrupt build/manifests/gnome-removal-set.txt. Remove it here
# so the whole pipeline always starts clean.
ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
LIVE_ROOT="${ISO_WORK}/live-root"
if [[ -e "${LIVE_ROOT}" ]]; then
    echo "==> Removing stale live-root for a clean run: ${LIVE_ROOT}"
    # live-root holds subordinate-UID files written by rootless podman
    # (see compute-gnome-removal-set.sh), which the host user cannot delete
    # directly, so remove it from inside the same build image.
    podman run --rm -v "${ISO_WORK}:/iso-work:Z" cutefish-el-rpmbuild:latest \
        bash -c 'chmod -R u+w /iso-work/live-root 2>/dev/null || true; rm -rf /iso-work/live-root'
    if [[ -e "${LIVE_ROOT}" ]]; then
        echo "FATAL: could not remove stale live-root: ${LIVE_ROOT}" >&2
        exit 1
    fi
fi

run_stage "vendor google-chrome-stable into repo-staging"               "${SCRIPT_DIR}/vendor-google-chrome.sh"
run_stage "vendor the AppStream/CRB runtime closure into repo-staging" "${SCRIPT_DIR}/vendor-appstream-crb-runtime.sh"
run_stage "sign and index the repo (covers the newly-staged RPMs above)" "${SCRIPT_DIR}/sign-repo.sh"

run_stage "download and verify the base Rocky 10.3 Workstation Live ISO" "${SCRIPT_DIR}/download-and-verify-iso.sh"
run_stage "compute the GNOME removal set"                               "${SCRIPT_DIR}/compute-gnome-removal-set.sh"
run_stage "build the live rootfs (strip GNOME, layer in Cutefish-EL)"   "${SCRIPT_DIR}/build-live-rootfs.sh"
run_stage "repack squashfs and remaster the Cutefish-EL Live ISO"      "${SCRIPT_DIR}/build-live-iso.sh"

echo "==> build-live-iso-all.sh: full Live ISO pipeline completed successfully."
