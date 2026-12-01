#!/usr/bin/env bash
# download-and-verify-iso.sh
#
# Task 1 of the Plan 4 Live-ISO work: downloads and cryptographically
# verifies the base Rocky Linux 10.3 Workstation Live install ISO that later
# tasks remaster into the Cutefish-EL installer. (Originally written for
# Plan 3's "minimal" ISO; repointed at the Workstation Live ISO for Plan 4 --
# the verification logic below is unchanged and base-ISO-agnostic.)
#
# This ISO becomes the base of an installer that will run as root on
# someone's machine, so the verification here is real, not cosmetic. Two
# independent checks both have to pass:
#
#   1. SHA-256 of the downloaded ISO must equal BOTH:
#        - a value pinned in this script (PINNED_ISO_SHA256 below), and
#        - the value in Rocky's own freshly-downloaded CHECKSUM file.
#      Checking both catches two different failure modes: "Rocky changed
#      the file" (pin matches CHECKSUM wouldn't) and "this project's own
#      pin went stale / was tampered with" (CHECKSUM matches pin wouldn't).
#
#   2. That CHECKSUM file's detached GPG signature (CHECKSUM.asc) must
#      verify against Rocky's real release-engineering key for Rocky Linux
#      10 SPECIFICALLY: RPM-GPG-KEY-Rocky-10, fingerprint
#        FC22 6859 C086 0BF0 DDB9 5B08 5B10 6C73 6FED FC85
#      This is deliberately NOT the generic "rockyofficial" key -- that is
#      a different key used for other purposes, and trusting it here would
#      give a false sense of security. The key is downloaded fresh from
#      Rocky's own server on every run (never assumed to be a previously
#      cached copy) into a throwaway GPG keyring, and this script checks
#      the freshly-downloaded key's OWN fingerprint against the pinned
#      value above before it is trusted for anything.
#
# If either check fails, this script hard-fails (non-zero exit, clear
# message, no silent fallback) rather than weakening the check. A failure
# here means something real is wrong -- possibly with the mirror, possibly
# with this script's own pinned values -- and needs investigation, not a
# workaround.
#
# ISO work directory (large, disposable artifacts -- ~1.6GB ISO plus
# checksum/signature files): configurable via CUTEFISH_EL_ISO_WORK, same
# pattern sign-repo.sh uses for CUTEFISH_EL_GPG_HOME (see that script's
# "GPG home directory" comment block). Defaults OUTSIDE this
# (Nextcloud-synced) project tree so a multi-gigabyte ISO is never placed
# under active cloud sync:
#   ${XDG_CACHE_HOME:-$HOME/.cache}/cutefish-el/iso-work
#
# Usage: build/scripts/download-and-verify-iso.sh
# Run from anywhere; paths are resolved relative to this script's location
# except for the configurable ISO work directory above.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
mkdir -p "${ISO_WORK}"

BASE_URL="https://download.rockylinux.org/pub/rocky/10.3/live/x86_64"
# final-review fix, Minor finding 14: this is the pin's canonical
# definition site. The identical literal is duplicated (not derived) in
# build-live-iso.sh, compute-gnome-removal-set.sh, test-live-boot.sh, and
# test-live-boot-uefi.sh -- this is a deliberate, already-settled
# duplication (these are standalone test/build scripts by design), but if
# you re-pin this to a new base ISO build, you must change it in ALL of
# those too.
ISO_BASENAME="Rocky-10.3-Workstation-x86_64-20261112.0.iso"
ISO_URL="${BASE_URL}/${ISO_BASENAME}"
CHECKSUM_URL="${BASE_URL}/CHECKSUM"
CHECKSUM_ASC_URL="${BASE_URL}/CHECKSUM.asc"
KEY_URL="https://download.rockylinux.org/pub/rocky/RPM-GPG-KEY-Rocky-10"

ISO_DEST="${ISO_WORK}/${ISO_BASENAME}"
CHECKSUM_DEST="${ISO_WORK}/CHECKSUM"
CHECKSUM_ASC_DEST="${ISO_WORK}/CHECKSUM.asc"
KEY_DEST="${ISO_WORK}/RPM-GPG-KEY-Rocky-10"

# Pinned Global Constraint value for this exact ISO build (Rocky 10.3
# Workstation Live, 20261112.0). See the header comment above for why this
# is checked against BOTH this pin and the freshly-downloaded CHECKSUM file.
PINNED_ISO_SHA256="6dc830628ebad69db65aa67b3eb3c3e249656186281933bed6936ae7c3b5a589"

# Rocky Linux 10 release-engineering key, NOT the generic "rockyofficial"
# key. See the header comment above.
EXPECTED_KEY_FPR="FC226859C0860BF0DDB95B085B106C736FEDFC85"
KEY_UID="Release Engineering (Rocky Linux 10) <releng@rockylinux.org>"

echo "==> ISO work directory: ${ISO_WORK}"

download() {
    local url="$1" dest="$2"
    echo "==> Downloading $(basename "${dest}")"
    echo "    from: ${url}"
    if ! curl -fL --retry 3 --retry-delay 2 -o "${dest}.partial" "${url}"; then
        echo "FATAL: download failed for ${url}" >&2
        rm -f "${dest}.partial"
        exit 1
    fi
    mv "${dest}.partial" "${dest}"
    echo "    saved to: ${dest}"
}

download "${ISO_URL}" "${ISO_DEST}"
download "${CHECKSUM_URL}" "${CHECKSUM_DEST}"
download "${CHECKSUM_ASC_URL}" "${CHECKSUM_ASC_DEST}"
download "${KEY_URL}" "${KEY_DEST}"

# --- Check 1: SHA-256 of the ISO, against BOTH the pin and the fresh CHECKSUM ---

echo "==> Verifying SHA-256 of ${ISO_BASENAME}"
ACTUAL_ISO_SHA256="$(sha256sum "${ISO_DEST}" | awk '{print $1}')"

if [[ "${ACTUAL_ISO_SHA256}" != "${PINNED_ISO_SHA256}" ]]; then
    echo "FATAL: SHA-256 mismatch for ${ISO_BASENAME} against this script's pinned value -- refusing to proceed." >&2
    echo "    pinned (expected): ${PINNED_ISO_SHA256}" >&2
    echo "    downloaded (actual): ${ACTUAL_ISO_SHA256}" >&2
    echo "    This means either Rocky changed this ISO build, or this" >&2
    echo "    script's own pin is wrong/stale. Do NOT loosen this check --" >&2
    echo "    investigate which value is correct before proceeding." >&2
    exit 1
fi
echo "    OK against pinned value: ${ACTUAL_ISO_SHA256}"

# CHECKSUM lists multiple algorithms per file, e.g.:
#   SHA256 (Rocky-10.3-...-minimal.iso) = <hex>
CHECKSUM_LINE="$(grep -F "SHA256 (${ISO_BASENAME})" "${CHECKSUM_DEST}" || true)"
if [[ -z "${CHECKSUM_LINE}" ]]; then
    echo "FATAL: no SHA256 line for ${ISO_BASENAME} found in downloaded CHECKSUM file (${CHECKSUM_DEST})." >&2
    exit 1
fi
CHECKSUM_FILE_SHA256="$(awk -F'= ' '{print $2}' <<<"${CHECKSUM_LINE}" | tr -d '[:space:]')"

if [[ "${ACTUAL_ISO_SHA256}" != "${CHECKSUM_FILE_SHA256}" ]]; then
    echo "FATAL: SHA-256 mismatch for ${ISO_BASENAME} against the freshly-downloaded CHECKSUM file -- refusing to proceed." >&2
    echo "    CHECKSUM file value (expected): ${CHECKSUM_FILE_SHA256}" >&2
    echo "    downloaded ISO value (actual):  ${ACTUAL_ISO_SHA256}" >&2
    exit 1
fi
echo "    OK against freshly-downloaded CHECKSUM: ${CHECKSUM_FILE_SHA256}"
echo "    Both checks agree -- verified SHA-256: ${ACTUAL_ISO_SHA256}"

# --- Check 2: CHECKSUM.asc signature, against the real Rocky 10 releng key ---

echo "==> Verifying the freshly-downloaded Rocky 10 release-engineering key's own fingerprint"

GPG_VERIFY_HOME="$(mktemp -d "${ISO_WORK}/gpg-verify.XXXXXX")"
chmod 700 "${GPG_VERIFY_HOME}"
cleanup() {
    rm -rf "${GPG_VERIFY_HOME}"
}
trap cleanup EXIT

if ! GNUPGHOME="${GPG_VERIFY_HOME}" gpg --batch --quiet --import "${KEY_DEST}" 2>&1; then
    echo "FATAL: failed to import downloaded key ${KEY_DEST} into throwaway keyring." >&2
    exit 1
fi

ACTUAL_KEY_FPR="$(GNUPGHOME="${GPG_VERIFY_HOME}" gpg --batch --with-colons --fingerprint 2>/dev/null \
    | awk -F: '$1=="fpr" {print $10; exit}')"

if [[ "${ACTUAL_KEY_FPR}" != "${EXPECTED_KEY_FPR}" ]]; then
    echo "FATAL: fingerprint of downloaded RPM-GPG-KEY-Rocky-10 does not match the pinned value -- refusing to trust this key for anything." >&2
    echo "    expected fingerprint: ${EXPECTED_KEY_FPR}" >&2
    echo "    actual fingerprint:   ${ACTUAL_KEY_FPR}" >&2
    echo "    This would mean the key served by download.rockylinux.org has" >&2
    echo "    changed from the pinned Rocky Linux 10 release-engineering key." >&2
    echo "    Do NOT proceed, and do NOT substitute a different key (e.g." >&2
    echo "    the generic 'rockyofficial' key) to make this pass." >&2
    exit 1
fi
echo "    OK: fingerprint matches pinned Rocky Linux 10 release-engineering key (${KEY_UID})"
echo "    ${ACTUAL_KEY_FPR}"

echo "==> Verifying CHECKSUM.asc signature against this key"
if ! GPG_VERIFY_OUTPUT="$(GNUPGHOME="${GPG_VERIFY_HOME}" gpg --batch --verify "${CHECKSUM_ASC_DEST}" "${CHECKSUM_DEST}" 2>&1)"; then
    echo "FATAL: GPG signature verification of CHECKSUM.asc failed -- refusing to proceed." >&2
    echo "${GPG_VERIFY_OUTPUT}" >&2
    exit 1
fi
echo "${GPG_VERIFY_OUTPUT}"

if ! grep -q "${EXPECTED_KEY_FPR: -16}" <<<"${GPG_VERIFY_OUTPUT}"; then
    echo "FATAL: gpg --verify succeeded but did not report the expected key ID -- refusing to proceed." >&2
    echo "    expected key (last 16 hex of fingerprint): ${EXPECTED_KEY_FPR: -16}" >&2
    echo "${GPG_VERIFY_OUTPUT}" >&2
    exit 1
fi
echo "    OK: CHECKSUM.asc signature verified against the pinned Rocky Linux 10 release-engineering key"

echo "==> All checks passed."
echo "    Verified ISO: ${ISO_DEST}"
echo "    SHA-256:      ${ACTUAL_ISO_SHA256}"
echo "    Signed by:    ${KEY_UID} (${ACTUAL_KEY_FPR})"
