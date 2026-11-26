#!/usr/bin/env bash
# build-iso-all.sh
#
# Thin orchestrator for the Plan 3 ISO/kickstart pipeline, in the same
# run_stage style as build/scripts/build-all.sh (Plan 1's orchestrator).
# Produces ${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-x86_64.iso.
#
# Stage order (exact order from task-7-brief.md Step 2):
#   1. vendor-google-chrome.sh          -- vendor Google Chrome into
#                                          build/repo-staging/ (Task 2).
#   2. vendor-appstream-crb-runtime.sh   -- vendor the pinned AppStream/CRB
#                                          runtime closure. Run with NO
#                                          flags here: this replays the
#                                          already-computed, pinned
#                                          manifest (build/manifests/
#                                          appstream-crb-vendor.expected.txt)
#                                          rather than recomputing it with
#                                          --refresh, which is a separate,
#                                          deliberate, one-off operation
#                                          (see that script's own header).
#   3. sign-repo.sh                      -- sign every RPM, index
#                                          repodata/, detached-sign
#                                          repomd.xml (Task 4).
#   4. download-and-verify-iso.sh        -- download and cryptographically
#                                          verify the base Rocky Linux
#                                          10.3 minimal ISO (Task 5).
#   5. generate-kickstarts.sh            -- generate the four Anaconda
#                                          kickstarts (Task 6).
#   6. build-iso.sh                      -- assemble and remaster the
#                                          final Cutefish-EL ISO (Task 7,
#                                          this plan's own build-iso.sh).
#
# This script assumes build/repo-staging/ already contains this project's
# own built RPMs (cutefish-*, mactahoe-*, sddm, cutefish-el-defaults,
# artcraft-launcher, the EPEL closure) from Plan 1/2's build-all.sh -- it
# does not rebuild those; it only adds Chrome and the AppStream/CRB
# closure, signs, and assembles the ISO on top of what is already staged.
#
# Fails fast (set -e) on the first failing stage, printing which one.
#
# Usage: build/scripts/build-iso-all.sh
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

run_stage "vendor Google Chrome"                     "${SCRIPT_DIR}/vendor-google-chrome.sh"
run_stage "vendor AppStream/CRB runtime closure (pinned replay)" "${SCRIPT_DIR}/vendor-appstream-crb-runtime.sh"
run_stage "sign and index the repo"                  "${SCRIPT_DIR}/sign-repo.sh"
run_stage "download and verify the base ISO"         "${SCRIPT_DIR}/download-and-verify-iso.sh"
run_stage "generate the four kickstarts"             "${SCRIPT_DIR}/generate-kickstarts.sh"
run_stage "assemble and remaster the Cutefish-EL ISO" "${SCRIPT_DIR}/build-iso.sh"

echo "==> build-iso-all.sh: full ISO pipeline completed successfully."
