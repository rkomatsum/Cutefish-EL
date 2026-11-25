#!/usr/bin/env bash
# test-cleanroom-install.sh
#
# Committed, reusable version of the ad-hoc end-to-end clean-room install
# test that Task 14 ran by hand (and that the final-review fix wave, finding
# I4, re-ran after every content/signing change made in that wave). Proves
# the signed, indexed Cutefish-EL repo under build/repo-staging/ can satisfy
# a real `dnf install` of the full top-level package set, with GPG
# verification genuinely on, on a system that has never heard of EPEL.
#
# What "clean-room" means here, concretely:
#   - A FRESH container from the plain, pinned docker.io/library/rockylinux:10.3
#     image -- NOT cutefish-el-rpmbuild:latest, which bakes in epel-release
#     for its own BuildRequires needs and would make this test meaningless.
#   - Only baseos/appstream/crb are enabled (crb needs an explicit
#     `dnf config-manager --set-enabled crb`; baseos/appstream/extras are on
#     by default in the base image). epel-release is never installed.
#   - build/gpg/cutefish-el-release.asc is `rpm --import`-ed, and
#     build/cutefish-el.repo is dropped into /etc/yum.repos.d/ verbatim
#     (its gpgcheck=1 and repo_gpgcheck=1 are NOT overridden).
#   - The install command carries NO --nogpgcheck. This is the one test in
#     the whole pipeline where package and repo-metadata signatures are
#     actually checked against the real repo contents, the way a real user's
#     dnf would.
#
# The 19 top-level packages below are the full Plan 1 + Plan 2 top-level set
# (9 Cutefish component packages + 2 MacTahoe theme packages + sddm +
# cutefish-el-defaults + artcraft-launcher + firefox + the 4 printing
# packages). This intentionally does NOT also list the vendored EPEL-only
# runtime closure (vendor-epel-runtime.sh), which dnf must resolve on its
# own from the same repo for the install to succeed at all.
#
# (Stale-comment fix, final-review finding I1: this used to say "11
# top-level packages", from when it only covered Task 14's Plan 1 set,
# before Plan 2 added sddm/cutefish-el-defaults/artcraft-launcher/firefox/
# printing to the array below without updating this comment.)
#
# Exit 0 only if the install genuinely succeeds under gpgcheck=1/
# repo_gpgcheck=1 with no EPEL repo ever configured. Exit non-zero with a
# clear message on any failure (missing image, failed pull, failed install,
# or an EPEL repo somehow present).
#
# Usage: build/scripts/test-cleanroom-install.sh
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

CLEANROOM_IMAGE="docker.io/library/rockylinux:10.3"
CONTAINER_NAME="cutefish-el-cleanroom-$$-${RANDOM}"

PACKAGES=(
    cutefish-toolkit
    cutefish-framework
    cutefish-core
    cutefish-compositor
    cutefish-filemanager
    cutefish-settings
    xdg-desktop-portal-cutefish
    cutefish-icons
    cutefish-wallpapers
    mactahoe-gtk-theme
    mactahoe-icon-theme
    sddm
    cutefish-el-defaults
    artcraft-launcher
    firefox
    cups
    cups-filters
    ghostscript
    hplip
)

cleanup() {
    podman rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "==> Pulling clean-room base image: ${CLEANROOM_IMAGE}"
if ! podman pull "${CLEANROOM_IMAGE}"; then
    echo "FATAL: could not pull ${CLEANROOM_IMAGE}" >&2
    exit 1
fi

echo "==> Starting fresh clean-room container ${CONTAINER_NAME}"
podman run -d --name "${CONTAINER_NAME}" -v "${BUILD_DIR}:/work:ro,Z" \
    "${CLEANROOM_IMAGE}" sleep infinity >/dev/null

run() { podman exec "${CONTAINER_NAME}" bash -euc "$1"; }

echo "==> Enabling crb (baseos/appstream/extras are already enabled by default)"
run 'dnf -y install dnf-plugins-core'
run 'dnf config-manager --set-enabled crb'

echo "==> Verifying no EPEL repo exists before the install (sanity check)"
if run 'ls /etc/yum.repos.d/ 2>/dev/null | grep -qi epel'; then
    echo "FATAL: an epel*.repo file is already present -- this is not a real clean-room" >&2
    exit 1
fi
if run 'rpm -qa 2>/dev/null | grep -qi "^epel-release"'; then
    echo "FATAL: epel-release is already installed -- this is not a real clean-room" >&2
    exit 1
fi

echo "==> Importing the project's public key"
if [[ ! -f "${BUILD_DIR}/gpg/cutefish-el-release.asc" ]]; then
    echo "FATAL: ${BUILD_DIR}/gpg/cutefish-el-release.asc not found -- run sign-repo.sh first" >&2
    exit 1
fi
run 'rpm --import /work/gpg/cutefish-el-release.asc'

echo "==> Installing build/cutefish-el.repo"
run 'cp /work/cutefish-el.repo /etc/yum.repos.d/cutefish-el.repo'

echo "==> Repo list before the install (confirms no EPEL repo configured at all)"
run 'dnf repolist'

echo "=== THE REAL GATE: dnf install -y (NO --nogpgcheck) ==="
if ! run "dnf install -y ${PACKAGES[*]}"; then
    echo "FATAL: dnf install -y failed for the top-level package set under gpgcheck=1/repo_gpgcheck=1" >&2
    exit 1
fi

echo "==> Verifying no EPEL repo was pulled in as a side effect of the install"
if run 'ls /etc/yum.repos.d/ 2>/dev/null | grep -qi epel'; then
    echo "FATAL: an epel*.repo file appeared after the install -- the vendored EPEL-only closure (Task 13) did not actually cover everything needed" >&2
    exit 1
fi

echo "==> OK: all ${#PACKAGES[@]} top-level packages installed clean-room, gpgcheck=1, repo_gpgcheck=1, no EPEL."
exit 0
