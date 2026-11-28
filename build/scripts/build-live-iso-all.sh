#!/usr/bin/env bash
# build-live-iso-all.sh
#
# Thin orchestrator for the Plan 4 Live-ISO pipeline, in the same run_stage
# style as build/scripts/build-iso-all.sh (Plan 3's orchestrator).
# Produces ${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso.
#
# Stage order:
#   1. download-and-verify-iso.sh     -- download and cryptographically verify
#                                        the base Rocky Linux 10.3 Workstation
#                                        Live ISO (Task 1).
#   2. compute-gnome-removal-set.sh   -- unpack live-root and compute the
#                                        verified GNOME/gdm removal set
#                                        (Task 2).
#   3. build-live-rootfs.sh           -- strip GNOME from live-root and layer
#                                        in the Cutefish-EL desktop (Tasks 3-4).
#   4. build-live-iso.sh              -- repack squashfs.img, patch branding,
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

run_stage "download and verify the base Rocky 10.3 Workstation Live ISO" "${SCRIPT_DIR}/download-and-verify-iso.sh"
run_stage "compute the GNOME removal set"                               "${SCRIPT_DIR}/compute-gnome-removal-set.sh"
run_stage "build the live rootfs (strip GNOME, layer in Cutefish-EL)"   "${SCRIPT_DIR}/build-live-rootfs.sh"
run_stage "repack squashfs and remaster the Cutefish-EL Live ISO"      "${SCRIPT_DIR}/build-live-iso.sh"

echo "==> build-live-iso-all.sh: full Live ISO pipeline completed successfully."
