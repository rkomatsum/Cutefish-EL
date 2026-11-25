#!/usr/bin/env bash
# verify-rpm-install.sh <rpm-path>... <manifest-path>
#
# Starts a FRESH container from cutefish-el-rpmbuild:latest (no state carried
# over from any previous build or verification run), installs the given
# RPM(s) into it with --nogpgcheck (scratch-only: this script never checks
# signatures — Task 14 is the one real signed-install test), then confirms
# that every path listed in <manifest-path> (one /usr/... path per line,
# matching build/manifests/*.txt) is actually owned by one of the installed
# RPMs, via `rpm -ql`.
#
# Exit 0 and "OK: N/N paths present" if every manifest line is present.
# Exit 1 and the first missing path otherwise.
set -euo pipefail

if [[ $# -lt 2 ]]; then
    echo "Usage: $0 <rpm-path>... <manifest-path>" >&2
    exit 1
fi

MANIFEST_PATH="${!#}"
RPM_PATHS=("${@:1:$#-1}")

if [[ ! -f "${MANIFEST_PATH}" ]]; then
    echo "error: manifest not found: ${MANIFEST_PATH}" >&2
    exit 1
fi

for rpm_path in "${RPM_PATHS[@]}"; do
    if [[ ! -f "${rpm_path}" ]]; then
        echo "error: RPM not found: ${rpm_path}" >&2
        exit 1
    fi
done

IMAGE="cutefish-el-rpmbuild:latest"
CONTAINER_NAME="cutefish-el-verify-$$-${RANDOM}"

# Scratch dir, copied (via `podman cp`, not a bind mount) into a brand-new
# container started fresh from the image for this run only: nothing besides
# these RPM files and the image itself reaches the container, so no state
# from a previous build/verify run can leak in.
SCRATCH_DIR="$(mktemp -d)"
cleanup() {
    podman rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true
    rm -rf "${SCRATCH_DIR}"
}
trap cleanup EXIT

cp -a "${RPM_PATHS[@]}" "${SCRATCH_DIR}/"

echo "==> Starting fresh container ${CONTAINER_NAME} from ${IMAGE}"
podman run -d --name "${CONTAINER_NAME}" "${IMAGE}" sleep infinity >/dev/null

podman cp "${SCRATCH_DIR}" "${CONTAINER_NAME}:/verify-rpms"

echo "==> Installing RPM(s) under test (scratch-only, --nogpgcheck)"
podman exec "${CONTAINER_NAME}" bash -c 'dnf install -y --nogpgcheck /verify-rpms/*.rpm'

echo "==> Collecting package names from the RPM(s) under test"
PKG_NAMES=()
for rpm_path in "${RPM_PATHS[@]}"; do
    pkg_name="$(podman exec "${CONTAINER_NAME}" rpm -qp --queryformat '%{NAME}' "/verify-rpms/$(basename "${rpm_path}")")"
    PKG_NAMES+=("${pkg_name}")
done

echo "==> Collecting paths owned by: ${PKG_NAMES[*]}"
OWNED_PATHS_FILE="${SCRATCH_DIR}/.owned-paths"
: > "${OWNED_PATHS_FILE}"
for pkg_name in "${PKG_NAMES[@]}"; do
    podman exec "${CONTAINER_NAME}" rpm -ql "${pkg_name}" >> "${OWNED_PATHS_FILE}"
done

echo "==> Verifying manifest: ${MANIFEST_PATH}"
total=0
checked=0
while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ -z "${line}" ]] && continue
    total=$((total + 1))
    if ! grep -qxF "${line}" "${OWNED_PATHS_FILE}"; then
        echo "MISSING: ${line}" >&2
        exit 1
    fi
    checked=$((checked + 1))
done < "${MANIFEST_PATH}"

# An empty (or all-blank) manifest would otherwise fall through to "OK: 0/0
# paths present" and exit 0 -- a silent, vacuous pass that proves nothing
# was actually verified. Treat it as a hard failure instead.
if [[ "${total}" -eq 0 ]]; then
    echo "FATAL: manifest ${MANIFEST_PATH} has zero non-empty lines -- nothing was verified. An empty manifest is almost certainly a mistake (e.g. the wrong file, or one that was never populated); fix the manifest rather than let this report a vacuous OK." >&2
    exit 1
fi

echo "OK: ${checked}/${total} paths present"
exit 0
