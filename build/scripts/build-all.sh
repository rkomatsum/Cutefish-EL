#!/usr/bin/env bash
# build-all.sh
#
# Orchestrates the full Cutefish-EL RPM packaging pipeline end to end, in
# the same dependency order the plan's individual tasks built things in:
#
#   1. The 9 Cutefish component specs, in BuildRequires dependency order:
#      toolkit -> framework -> {core, compositor, filemanager, settings,
#      xdg-desktop-portal-cutefish} -> {icons, wallpapers}
#      (core/compositor/filemanager/settings/portal all only depend on
#      toolkit-devel and framework-devel, never on each other, so they can
#      be built in any relative order among themselves; icons/wallpapers
#      are independent noarch data packages built last in this group.)
#   2. The 2 MacTahoe theme specs: mactahoe-gtk-theme -> mactahoe-icon-theme
#      (no dependency between them; this is just the order Tasks 11/12 used).
#   3. vendor-epel-runtime.sh -- vendors the EPEL-only runtime closure
#      (this is also where `sddm` itself gets vendored -- it's one of the
#      seeds the BFS starts from, see that script).
#   4. Build cutefish-el-defaults.spec (Plan 2). Placed after step 3, not
#      before: this package's `Requires: sddm` is a runtime dependency, not
#      a BuildRequires, so rpmbuild itself never checks it and nothing
#      stops this spec from building earlier -- but building it here keeps
#      the pipeline's reading order matching the real install-time
#      dependency ("the sddm this package wants to see enabled already
#      exists in the repo by the time this is built"), and it has no
#      BuildRequires of its own, so there is no correctness reason to put
#      it anywhere else. (Correction, final-review re-review: this spec
#      has no BuildRequires at all, and build-rpm.sh's scratch-repo
#      indexing only scans repo-staging/x86_64/ anyway, so a noarch
#      package like mactahoe-icon-theme would never be seen there even
#      if it mattered -- the stage order above is harmless, it just isn't
#      load-bearing the way the original comment claimed.)
#   5. vendor-artcraft-launcher.sh -- vendors the pinned artcraft-launcher
#      binary RPM release (Plan 2), alongside vendor-epel-runtime.sh since
#      both are vendoring steps with no dependency on each other or on any
#      spec build above.
#   6. sign-repo.sh -- signs every RPM, indexes repodata/, detached-signs
#      repomd.xml.
#   7. test-cleanroom-install.sh -- the real end-to-end gate.
#
# Each build-rpm.sh invocation is run from a fresh container, but all of
# them share the same build/repo-staging/ directory on the host, which is
# how later specs resolve earlier ones' -devel packages as BuildRequires
# (see build-rpm.sh's own "scratch local-repo indexing" step).
#
# IMPORTANT -- this script expects build/repo-staging/ to be CLEAN (empty,
# or absent) before it starts. It does not delete anything there itself:
# a stale RPM left over from a previous, different run could otherwise get
# silently indexed and signed alongside this run's fresh output. If you are
# re-running the full pipeline from scratch, remove build/repo-staging/
# first:
#     rm -rf build/repo-staging
# sign-repo.sh (this pipeline's step 4) separately guarantees it never
# createrepo_c's a stale, unsigned repodata/ directory left behind by
# build-rpm.sh's own scratch indexing -- see its "Clearing any stale
# repodata/" step -- but that is a narrower guarantee than "no stale RPMs",
# which is this script's responsibility to avoid by starting clean.
#
# Fails fast (set -e) on the first failing step, printing which stage
# failed.
#
# Usage: build/scripts/build-all.sh
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_STAGING="${BUILD_DIR}/repo-staging"

CUTEFISH_SPECS=(
    cutefish-toolkit.spec
    cutefish-framework.spec
    cutefish-core.spec
    cutefish-compositor.spec
    cutefish-filemanager.spec
    cutefish-settings.spec
    xdg-desktop-portal-cutefish.spec
    cutefish-icons.spec
    cutefish-wallpapers.spec
)

MACTAHOE_SPECS=(
    mactahoe-gtk-theme.spec
    mactahoe-icon-theme.spec
)

# Plan 2 addition (final-review fix, finding I1): this spec was committed
# in Task 15 of Plan 2 but never added here, so a clean run from an empty
# repo-staging/ would reach test-cleanroom-install.sh without this RPM (or
# artcraft-launcher's, see the vendor-artcraft-launcher.sh stage below)
# ever having been built, and fail there with "No match for argument:
# cutefish-el-defaults". See the stage-order comment above for why this is
# built after vendor-epel-runtime.sh rather than before.
CUTEFISH_EL_DEFAULTS_SPEC="cutefish-el-defaults.spec"

if [[ -d "${REPO_STAGING}" ]] && find "${REPO_STAGING}" -mindepth 1 -maxdepth 4 \( -iname '*.rpm' \) -print -quit | grep -q .; then
    echo "WARNING: ${REPO_STAGING} already contains RPMs. This script does not clear it" >&2
    echo "         automatically (to avoid silently deleting work). If you want a truly" >&2
    echo "         clean full-pipeline run, remove it first: rm -rf ${REPO_STAGING}" >&2
fi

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

for spec in "${CUTEFISH_SPECS[@]}"; do
    run_stage "build ${spec}" "${SCRIPT_DIR}/build-rpm.sh" "${spec}"
done

for spec in "${MACTAHOE_SPECS[@]}"; do
    run_stage "build ${spec}" "${SCRIPT_DIR}/build-rpm.sh" "${spec}"
done

run_stage "vendor EPEL-only runtime closure" "${SCRIPT_DIR}/vendor-epel-runtime.sh"

run_stage "build ${CUTEFISH_EL_DEFAULTS_SPEC}" "${SCRIPT_DIR}/build-rpm.sh" "${CUTEFISH_EL_DEFAULTS_SPEC}"

run_stage "vendor artcraft-launcher" "${SCRIPT_DIR}/vendor-artcraft-launcher.sh"

run_stage "sign and index the repo" "${SCRIPT_DIR}/sign-repo.sh"

run_stage "clean-room install gate" "${SCRIPT_DIR}/test-cleanroom-install.sh"

echo "==> build-all.sh: full pipeline completed successfully."
