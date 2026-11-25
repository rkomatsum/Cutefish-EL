#!/usr/bin/env bash
# vendor-epel-runtime.sh
#
# This project's own packages pull in seven runtime libraries that exist
# only in EPEL on Rocky Linux 10 (no `-devel` suffix — the actual shared
# libraries, not the headers): ffmpeg-free, highway, abseil-cpp, libheif,
# libjxl, libseat, lzfse-libs (see Estado.md, "Mapeo de dependencias").
# Those seven are not the whole story: several of them (ffmpeg-free above
# all) themselves pull in a further chain of EPEL-only runtime libraries
# (codecs, filters, etc.) that Estado.md never individually enumerated.
# If any of those are missing from the project's own repo, Task 14's
# clean-room install test — BaseOS/AppStream/CRB only, no EPEL enabled at
# all — will fail to resolve them.
#
# This script computes the REAL transitive closure, not just the 7 seed
# names:
#
#   1. Build a name -> reponame map for every package visible across all
#      repos enabled in cutefish-el-rpmbuild:latest (baseos/appstream/crb/
#      extras/epel).
#   2. Breadth-first search outward from the 7 seeds via
#      `dnf repoquery --requires --resolve --qf '%{name}'`, which expands
#      each dependency (including virtual Provides) to real package names.
#   3. At each step, a discovered name is added to the closure, and
#      recursed into, only if EVERY repo that owns that name is `epel` —
#      i.e. it is genuinely unobtainable without EPEL. A name also carried
#      by baseos/appstream/crb needs no vendoring: Task 14's clean-room
#      target already enables those repos, so plain dnf dependency
#      resolution finds it there without EPEL. This is what keeps the
#      closure to "the real gap" instead of also re-vendoring half of
#      BaseOS/AppStream.
#
# The resulting package-name list is written to
# build/manifests/epel-vendor.expected.txt, and every one of those
# packages is downloaded (`dnf download --resolve`) into
# build/repo-staging/{x86_64,noarch}/ (sorted by each RPM's actual arch).
#
# Usage: build/scripts/vendor-epel-runtime.sh
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_STAGING="${BUILD_DIR}/repo-staging"
MANIFEST_DIR="${BUILD_DIR}/manifests"
mkdir -p "${REPO_STAGING}/x86_64" "${REPO_STAGING}/noarch" "${MANIFEST_DIR}"

IMAGE="cutefish-el-rpmbuild:latest"
SEEDS="ffmpeg-free highway abseil-cpp libheif libjxl libseat lzfse-libs"

echo "==> Computing EPEL-only transitive closure for seeds: ${SEEDS}"

podman run --rm \
    -v "${BUILD_DIR}:/work:Z" \
    -e SEEDS="${SEEDS}" \
    "${IMAGE}" \
    bash -euc '
        set -euo pipefail

        echo "==> Building name -> reponame map for all enabled repos" >&2
        dnf repoquery --qf "%{name} %{reponame}" "*" 2>/dev/null | sort -u > /tmp/name-repo-map.txt
        echo "    ($(wc -l < /tmp/name-repo-map.txt) name/repo pairs)" >&2

        # True iff every repo that owns package name $1 is "epel" (i.e. the
        # package is genuinely unobtainable from baseos/appstream/crb/extras).
        is_epel_only() {
            local pkg="$1"
            local repos
            repos="$(awk -v n="${pkg}" "\$1 == n { print \$2 }" /tmp/name-repo-map.txt | sort -u)"
            [[ -z "${repos}" ]] && return 1
            [[ "${repos}" == "epel" ]]
        }

        declare -A in_closure=()
        declare -A visited=()
        queue=()
        for s in ${SEEDS}; do
            in_closure[$s]=1
            queue+=( "$s" )
        done

        while [[ ${#queue[@]} -gt 0 ]]; do
            pkg="${queue[0]}"
            queue=( "${queue[@]:1}" )
            [[ -n "${visited[$pkg]:-}" ]] && continue
            visited[$pkg]=1
            echo "==> Resolving requires of: ${pkg}" >&2
            reqs="$(dnf repoquery --requires --resolve --qf "%{name}" "${pkg}" 2>/dev/null | sort -u)"
            for r in ${reqs}; do
                [[ -n "${in_closure[$r]:-}" ]] && continue
                if is_epel_only "${r}"; then
                    echo "    + ${r} (EPEL-only, via ${pkg})" >&2
                    in_closure[$r]=1
                    queue+=( "${r}" )
                fi
            done
        done

        printf "%s\n" "${!in_closure[@]}" | sort -u > /work/manifests/epel-vendor.expected.txt
        n="$(wc -l < /work/manifests/epel-vendor.expected.txt)"
        echo "==> Final EPEL-only closure: ${n} packages" >&2
        cat /work/manifests/epel-vendor.expected.txt >&2

        echo "==> Downloading resolved RPMs into /work/repo-staging" >&2
        mkdir -p /work/repo-staging/x86_64 /work/repo-staging/noarch
        mapfile -t closure_names < /work/manifests/epel-vendor.expected.txt
        dnf download --resolve --destdir=/work/repo-staging "${closure_names[@]}"

        echo "==> Sorting downloaded RPMs by arch" >&2
        for f in /work/repo-staging/*.rpm; do
            [[ -e "${f}" ]] || continue
            arch="$(rpm -qp --qf "%{arch}" "${f}")"
            if [[ "${arch}" == "noarch" ]]; then
                mv -v "${f}" /work/repo-staging/noarch/
            else
                mv -v "${f}" /work/repo-staging/x86_64/
            fi
        done
    '

echo "==> Done."
echo "==> Resolved package list: ${MANIFEST_DIR}/epel-vendor.expected.txt"
echo "==> Staged RPMs under ${REPO_STAGING}/{x86_64,noarch}"
