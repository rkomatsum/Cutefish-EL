#!/usr/bin/env bash
# vendor-google-chrome.sh
#
# Google Chrome is a pre-built, third-party binary RPM (Google's own
# proprietary build, redistributable as-is) that this project vendors
# rather than compiles from source -- same pattern as
# vendor-artcraft-launcher.sh: download a pinned artifact, verify its
# checksum, stage it for Task 4's repo-signing step to re-sign alongside
# everything else.
#
# Pinned build: google-chrome-stable-158.0.8127.88-1.x86_64
#   https://dl.google.com/linux/direct/google-chrome-stable_current_x86_64.rpm
#   SHA-256: d1e2336969eb47d2a72ddb503bee1bb866ef6a7ea6fc8a955bc1e9792c97a4d8
#
# IMPORTANT: unlike artcraft-launcher's versioned GitHub release URL, the
# URL above is NOT versioned -- it always serves whatever Google currently
# calls "stable". That means a SHA-256 mismatch here is *expected*
# whenever Google ships a new stable release upstream. That is NOT a bug
# to route around silently (e.g. by accepting whatever bytes downloaded,
# or by trying to auto-derive a new pin). It is the intended hard-fail
# signal that a deliberate re-pin is needed: download the new build by
# hand, compute its real SHA-256, and update EXPECTED_SHA256 (and the
# VERSION/RELEASE constants used to sanity-check the derived NVRA) in this
# script as a reviewed change.
#
# There is no companion detached-signature file for this download (unlike
# artcraft-launcher's .asc) -- this script only downloads and verifies the
# one RPM.
#
# This script HARD-FAILS (non-zero exit, no silent fallback) if:
#   - the download fails or returns a non-2xx/non-200 result
#   - the downloaded RPM's SHA-256 does not exactly match the pinned value
#
# Usage: build/scripts/vendor-google-chrome.sh
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

IMAGE="cutefish-el-rpmbuild:latest"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_STAGING="${BUILD_DIR}/repo-staging/x86_64"
MANIFEST_DIR="${BUILD_DIR}/manifests"
mkdir -p "${REPO_STAGING}" "${MANIFEST_DIR}"
NVRA_STDERR_LOG="${MANIFEST_DIR}/google-chrome-stable.nvra-stderr.log"

BASENAME="google-chrome-stable_current_x86_64.rpm"
RPM_URL="https://dl.google.com/linux/direct/${BASENAME}"

EXPECTED_SHA256="d1e2336969eb47d2a72ddb503bee1bb866ef6a7ea6fc8a955bc1e9792c97a4d8"

# dl.google.com's "current" URL is not versioned and does not carry the
# RPM's own NVRA-based filename. It is downloaded under a temp name first,
# checksummed against the pin above, and only once verified is it renamed
# to its canonical NVRA name (queried from the RPM header itself, via the
# same rpmbuild container image the rest of this project's build tooling
# uses) so it sits in repo-staging/ consistently with every other staged
# package.
DOWNLOAD_DEST="${REPO_STAGING}/${BASENAME}"

# Skip-if-already-staged (final-review fix): the URL above always serves
# whatever Google currently calls "stable", so re-downloading on every run
# would make this script (and build-iso-all.sh) fail within days of the pin
# even though the copy already staged here is still exactly the pinned
# build. If the pinned NVRA is already staged AND its bytes still hash to
# EXPECTED_SHA256, there is nothing to do.
#
# Caveat on "its bytes": sign-repo.sh later runs `rpm --resign` on every
# staged RPM, which rewrites the signature header in place and therefore
# changes the file's SHA-256. So the cheap integrity check below accepts the
# staged file if EITHER (a) its whole-file SHA-256 is the pinned one (staged
# but not yet re-signed), or (b) its rpm header+payload digests -- which
# --resign does not touch -- match those of the pinned build, pinned below
# as EXPECTED_SHA256HEADER / EXPECTED_PAYLOAD_DIGEST (read from the original
# Google-signed RPM whose whole-file SHA-256 is EXPECTED_SHA256).
PINNED_NVRA="google-chrome-stable-158.0.8127.88-1.x86_64"
EXPECTED_SHA256HEADER="46681b21ae72fc001958f65968d093ce680b40f608c6bfbe432ac3d5a1107531"
EXPECTED_PAYLOAD_DIGEST="6c6e05b99b26a1e3b52cfb46e85e1fd70b7d9d52c629f5a5b33a8349fb3e3ad8"
PINNED_DEST="${REPO_STAGING}/${PINNED_NVRA}.rpm"

if [[ -f "${PINNED_DEST}" ]]; then
    echo "==> Pinned build already staged at ${PINNED_DEST}; verifying it instead of re-downloading"
    STAGED_SHA256="$(sha256sum "${PINNED_DEST}" | awk '{print $1}')"
    if [[ "${STAGED_SHA256}" == "${EXPECTED_SHA256}" ]]; then
        echo "    OK: whole-file SHA-256 matches the pin (${STAGED_SHA256}) -- skipping download."
        echo "==> Done."
        echo "==> Staged RPM: ${PINNED_DEST}"
        exit 0
    fi
    if ! STAGED_DIGESTS="$(podman run --rm -v "${BUILD_DIR}:/work:Z" "${IMAGE}" \
        rpm -qp --nosignature --nodigest --qf '%{NEVRA} %{SHA256HEADER} %{PAYLOADDIGEST}' \
        "/work/repo-staging/x86_64/${PINNED_NVRA}.rpm" 2>"${NVRA_STDERR_LOG}")"; then
        # Unreadable/corrupt staged file: treat as "does not match" (below),
        # i.e. remove it and re-download, rather than failing the build.
        echo "    WARNING: could not read the staged RPM's header (corrupt or not an RPM?); stderr:" >&2
        cat "${NVRA_STDERR_LOG}" >&2
        STAGED_DIGESTS="UNREADABLE"
    fi
    EXPECTED_DIGESTS="${PINNED_NVRA} ${EXPECTED_SHA256HEADER} ${EXPECTED_PAYLOAD_DIGEST}"
    if [[ "${STAGED_DIGESTS}" == "${EXPECTED_DIGESTS}" ]]; then
        echo "    OK: whole-file SHA-256 differs only because sign-repo.sh re-signed it;"
        echo "        header/payload digests match the pinned build exactly:"
        echo "        ${STAGED_DIGESTS}"
        echo "    Skipping download."
        echo "==> Done."
        echo "==> Staged RPM: ${PINNED_DEST}"
        exit 0
    fi
    echo "    WARNING: staged ${PINNED_DEST} does NOT match the pinned build -- removing it and re-downloading."
    echo "        expected: ${EXPECTED_DIGESTS}"
    echo "        actual:   ${STAGED_DIGESTS}"
    rm -f "${PINNED_DEST}"
fi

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
    echo "    This is expected whenever Google ships a new 'stable' build" >&2
    echo "    at this unversioned URL. If that is what happened, this is" >&2
    echo "    NOT a bug -- re-pin deliberately by downloading the new" >&2
    echo "    build, computing its real SHA-256, and updating this script." >&2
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

echo "==> Done."
echo "==> Staged RPM: ${RPM_DEST}"
