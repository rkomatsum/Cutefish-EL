#!/usr/bin/env bash
# vendor-artcraft-launcher.sh
#
# artcraft-launcher is a pre-built, third-party binary RPM release (MIT OR
# Apache-2.0, redistributable) that this project vendors rather than
# compiles from source -- same pattern as vendor-epel-runtime.sh: download a
# pinned artifact, verify its checksum, stage it for Task 4's repo-signing
# step to re-sign alongside everything else.
#
# Pinned release: v0.20.1
#   https://github.com/storytold/craft-launcher/releases/download/v0.20.1/artcraft-launcher-0.20.1-linux-x86_64.rpm
#   SHA-256: ac2755d7751c425675dc30f570312e2173021469bfab89ab71673eb591bfdea2
#
# The companion detached-signature file (artcraft-launcher-...rpm.asc) is
# also downloaded, for provenance only -- this script does not verify it
# against any public key. It is stashed under build/provenance/ for a
# future task to use if that verification is ever added, and IS committed
# to git. Re-running this script re-downloads it every time, but only
# overwrites the committed copy if the freshly-downloaded bytes actually
# differ (final-review fix, Minor finding) -- otherwise a re-run would
# dirty git status on every invocation even though the pinned release
# asset at a pinned URL never changes.
#
# This script HARD-FAILS (non-zero exit, no silent fallback) if:
#   - either download fails or returns a non-2xx/non-200 result
#   - the downloaded RPM's SHA-256 does not exactly match the pinned value
#
# Usage: build/scripts/vendor-artcraft-launcher.sh
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

IMAGE="cutefish-el-rpmbuild:latest"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_STAGING="${BUILD_DIR}/repo-staging/x86_64"
PROVENANCE_DIR="${BUILD_DIR}/provenance"
MANIFEST_DIR="${BUILD_DIR}/manifests"
mkdir -p "${REPO_STAGING}" "${PROVENANCE_DIR}" "${MANIFEST_DIR}"
NVRA_STDERR_LOG="${MANIFEST_DIR}/artcraft-launcher.nvra-stderr.log"

VERSION="0.20.1"
TAG="v${VERSION}"
BASENAME="artcraft-launcher-${VERSION}-linux-x86_64.rpm"
BASE_URL="https://github.com/storytold/craft-launcher/releases/download/${TAG}"
RPM_URL="${BASE_URL}/${BASENAME}"
SIG_URL="${RPM_URL}.asc"

EXPECTED_SHA256="ac2755d7751c425675dc30f570312e2173021469bfab89ab71673eb591bfdea2"

# The GitHub release asset's filename (artcraft-launcher-0.20.1-linux-
# x86_64.rpm) is not the RPM's own NVRA-based filename. It is downloaded
# under its release-asset name first, checksummed against that, and only
# once verified is it renamed to its canonical NVRA name (queried from the
# RPM header itself, via the same rpmbuild container image the rest of this
# project's build tooling uses) so it sits in repo-staging/ consistently
# with every other staged package.
DOWNLOAD_DEST="${REPO_STAGING}/${BASENAME}"
SIG_DEST="${PROVENANCE_DIR}/${BASENAME}.asc"

echo "==> Downloading ${BASENAME}"
echo "    from: ${RPM_URL}"
if ! curl -fL --retry 3 --retry-delay 2 -o "${DOWNLOAD_DEST}.partial" "${RPM_URL}"; then
    echo "FATAL: download failed for ${RPM_URL}" >&2
    rm -f "${DOWNLOAD_DEST}.partial"
    exit 1
fi
mv "${DOWNLOAD_DEST}.partial" "${DOWNLOAD_DEST}"
echo "    saved to: ${DOWNLOAD_DEST}"

echo "==> Verifying SHA-256 of ${BASENAME}"
ACTUAL_SHA256="$(sha256sum "${DOWNLOAD_DEST}" | awk '{print $1}')"
if [[ "${ACTUAL_SHA256}" != "${EXPECTED_SHA256}" ]]; then
    echo "FATAL: SHA-256 mismatch for ${BASENAME} -- refusing to proceed." >&2
    echo "    expected: ${EXPECTED_SHA256}" >&2
    echo "    actual:   ${ACTUAL_SHA256}" >&2
    echo "    The downloaded file has been removed; the pin was NOT updated." >&2
    rm -f "${DOWNLOAD_DEST}"
    exit 1
fi
echo "    OK: ${ACTUAL_SHA256}"

echo "==> Deriving canonical NVRA filename from the verified RPM header"
if ! NVRA="$(podman run --rm -v "${BUILD_DIR}:/work:Z" "${IMAGE}" \
    rpm -qp --qf '%{name}-%{version}-%{release}.%{arch}' \
    "/work/repo-staging/x86_64/${BASENAME}" 2>"${NVRA_STDERR_LOG}")"; then
    echo "FATAL: podman run failed while querying NVRA from the RPM header; stderr below and in ${NVRA_STDERR_LOG}:" >&2
    cat "${NVRA_STDERR_LOG}" >&2
    exit 1
fi
if [[ -z "${NVRA}" ]]; then
    echo "FATAL: could not read NVRA from downloaded RPM header; rpm -qp output:" >&2
    cat "${NVRA_STDERR_LOG}" >&2
    exit 1
fi
RPM_DEST="${REPO_STAGING}/${NVRA}.rpm"
mv "${DOWNLOAD_DEST}" "${RPM_DEST}"
echo "    renamed to canonical NVRA filename: ${RPM_DEST}"

echo "==> Downloading companion signature file (provenance only, not verified)"
echo "    from: ${SIG_URL}"
if ! curl -fL --retry 3 --retry-delay 2 -o "${SIG_DEST}.partial" "${SIG_URL}"; then
    echo "FATAL: download failed for ${SIG_URL}" >&2
    rm -f "${SIG_DEST}.partial"
    exit 1
fi
# Final-review fix, finding (Minor): ${SIG_DEST} is committed to git, but
# this script used to unconditionally overwrite it on every run, even when
# the freshly-downloaded bytes are identical to the committed copy -- the
# pinned release/asset at a pinned URL does not change, so a real diff
# here would itself be a signal worth seeing, not noise to generate on
# every run. Only replace the committed file if the content actually
# differs; otherwise leave the working tree (and git status) untouched.
if [[ -f "${SIG_DEST}" ]] && cmp -s "${SIG_DEST}.partial" "${SIG_DEST}"; then
    rm -f "${SIG_DEST}.partial"
    echo "    unchanged (matches the already-committed copy): ${SIG_DEST}"
else
    mv "${SIG_DEST}.partial" "${SIG_DEST}"
    echo "    saved to: ${SIG_DEST}"
fi

echo "==> Done."
echo "==> Staged RPM:       ${RPM_DEST}"
echo "==> Provenance (.asc): ${SIG_DEST}"
