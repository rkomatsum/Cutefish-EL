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
# build/manifests/epel-vendor.expected.txt, and every one of those exact
# package names is downloaded (`dnf download`, deliberately WITHOUT
# --resolve -- see the final-review fix, finding I5, inline below) into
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
SEEDS="ffmpeg-free highway abseil-cpp libheif libjxl libseat lzfse-libs sddm"

# Names that the BFS below would otherwise discover as genuine EPEL-only
# transitive dependents, but that are deliberately excluded from the
# vendored closure. Each entry here is a package that is only reachable as
# an alternative provider of some virtual capability that a different,
# already-included package also provides -- i.e. dropping it costs nothing
# (the capability is still satisfied) while skipping it avoids pulling in
# dead weight.
#
#   - sddm-wayland-plasma: alternative provider of `sddm-greeter-displayserver`
#     alongside sddm-wayland-generic (already in the closure via `sddm`).
#     sddm-wayland-plasma alone drags in the ~50-package KDE Plasma stack
#     (kwin, kscreenlocker, breeze-icon-theme, plasma-activities, etc.).
#     Cutefish-EL ships its own compositor (cutefish-compositor) and never
#     uses kwin, so that whole chain is zero-benefit weight this project's
#     minimal-install goal does not want. sddm-wayland-generic is kept.
#
# Add further exclusions below, one name per line in this list -- no other
# part of the script needs to change.
EXCLUDE_NAMES="sddm-wayland-plasma"

echo "==> Computing EPEL-only transitive closure for seeds: ${SEEDS}"
echo "==> Excluding from closure: ${EXCLUDE_NAMES}"

podman run --rm \
    -v "${BUILD_DIR}:/work:Z" \
    -e SEEDS="${SEEDS}" \
    -e EXCLUDE_NAMES="${EXCLUDE_NAMES}" \
    "${IMAGE}" \
    bash -euc '
        set -euo pipefail

        DNF_STDERR_LOG="/work/manifests/epel-vendor.dnf-stderr.log"
        : > "${DNF_STDERR_LOG}"

        # dnf repoquery can exit 0 while still printing warnings for
        # requires/packages it could not fully resolve. That would not trip
        # `set -e` -- it would just silently shrink the result it printed on
        # stdout. Every stderr from a load-bearing repoquery call is
        # captured (never discarded to /dev/null), appended to a durable log
        # under build/manifests/, and scanned for known failure signatures.
        # Any hit is a hard script failure, not a silently shorter list.
        check_dnf_stderr() {
            local errfile="$1" ctx="$2"
            if [[ -s "${errfile}" ]]; then
                {
                    echo "----- dnf stderr: ${ctx} -----"
                    cat "${errfile}"
                } >> "${DNF_STDERR_LOG}"
            fi
            if grep -qiE "error:|unable to resolve|no matches found|failed to synchronize|cannot find|no such file" "${errfile}"; then
                echo "FATAL: dnf repoquery reported a failure (${ctx}); full stderr below and in ${DNF_STDERR_LOG}" >&2
                cat "${errfile}" >&2
                exit 1
            fi
        }

        echo "==> Building name -> reponame map for all enabled repos" >&2
        dnf repoquery --qf "%{name} %{reponame}" "*" >/tmp/name-repo-map.raw 2>/tmp/universe-map.stderr
        check_dnf_stderr /tmp/universe-map.stderr "universe name->repo map"
        sort -u /tmp/name-repo-map.raw > /tmp/name-repo-map.txt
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

        # True iff name $1 is on the deliberate exclude list (see
        # EXCLUDE_NAMES in the outer script). Checked at the exact point a
        # new name is considered for enqueueing, before it is ever added to
        # in_closure or the BFS queue -- so neither the excluded name itself
        # nor anything only reachable through its own transitive requires
        # ever enters the closure.
        is_excluded() {
            local pkg="$1" x
            for x in ${EXCLUDE_NAMES}; do
                [[ "${pkg}" == "${x}" ]] && return 0
            done
            return 1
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
            dnf repoquery --requires --resolve --qf "%{name}" "${pkg}" >/tmp/reqs.raw 2>/tmp/reqs.stderr
            check_dnf_stderr /tmp/reqs.stderr "requires of ${pkg}"
            reqs="$(sort -u /tmp/reqs.raw)"
            for r in ${reqs}; do
                [[ -n "${in_closure[$r]:-}" ]] && continue
                if is_excluded "${r}"; then
                    echo "    - ${r} (EPEL-only, but excluded; skipped before enqueueing)" >&2
                    continue
                fi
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

        # (Final-review fix, finding I5): no --resolve here. --resolve made
        # `dnf download` also fetch every one of these package own
        # dependencies that is not already present in the build image --
        # including real AppStream packages (qt6-qtbase, freerdp-libs,
        # libxkbfile, glx-utils, the xcb-util-* family, and more), which do
        # not need vendoring at all: the clean-room target already enables
        # baseos/appstream/crb, so plain `dnf install` resolves those there
        # at install time, exactly like every other non-EPEL dependency in
        # this repo. Downloading only the exact closure names keeps this
        # script output to "the real EPEL-only gap" instead of also
        # re-shipping, and re-signing with this project own key, roughly 20
        # packages Rocky own AppStream already provides -- which previously
        # created ambiguity about which repo "wins" at install time.
        echo "==> Downloading EPEL-only closure RPMs (exact names, no --resolve) into /work/repo-staging" >&2
        mkdir -p /work/repo-staging/x86_64 /work/repo-staging/noarch
        mapfile -t closure_names < /work/manifests/epel-vendor.expected.txt

        dnf download --destdir=/work/repo-staging "${closure_names[@]}"

        echo "==> Sorting this run'"'"'s downloaded RPMs by arch" >&2
        this_run_files=()
        for f in /work/repo-staging/*.rpm; do
            [[ -e "${f}" ]] || continue
            arch="$(rpm -qp --qf "%{arch}" "${f}")"
            if [[ "${arch}" == "noarch" ]]; then
                dest="/work/repo-staging/noarch/$(basename "${f}")"
                mv -v "${f}" "${dest}"
            else
                dest="/work/repo-staging/x86_64/$(basename "${f}")"
                mv -v "${f}" "${dest}"
            fi
            this_run_files+=( "${dest}" )
        done
        echo "    ($(printf "%s\n" "${this_run_files[@]:-}" | grep -c . || true) RPM(s) downloaded by this run)" >&2

        # `dnf download` is trusted to abort via `set -e` on a hard
        # failure, but it can still finish with exit 0 while quietly skipping
        # a name it could not actually produce an RPM for. Enforce, inside
        # the script itself rather than as an after-the-fact manual check,
        # that every single resolved closure name has a downloaded RPM on
        # disk under x86_64/ or noarch/.
        echo "==> Verifying every resolved package name produced a downloaded RPM" >&2
        downloaded_names="$(for f in /work/repo-staging/x86_64/*.rpm /work/repo-staging/noarch/*.rpm; do
            [[ -e "${f}" ]] || continue
            rpm -qp --qf "%{name}\n" "${f}"
        done | sort -u)"
        missing=()
        for name in "${closure_names[@]}"; do
            if ! grep -qxF "${name}" <<<"${downloaded_names}"; then
                missing+=( "${name}" )
            fi
        done
        if [[ ${#missing[@]} -gt 0 ]]; then
            echo "FATAL: ${#missing[@]} resolved package name(s) have no downloaded RPM under /work/repo-staging/{x86_64,noarch}/:" >&2
            printf "    %s\n" "${missing[@]}" >&2
            exit 1
        fi
        echo "    OK: all ${#closure_names[@]} resolved names have a downloaded RPM on disk" >&2

        # (Final-review fix, finding I5) The inverse check: the one above
        # only proves nothing *expected* is missing, not that nothing
        # *unexpected* also landed in staging from this run. Without
        # --resolve this should be moot by construction (dnf download of
        # an exact name list downloads exactly those names), but assert it
        # rather than assume it, and separately double-check that no
        # EXCLUDE_NAMES entry (e.g. sddm-wayland-plasma) is among this
        # run'"'"'s downloaded files either.
        echo "==> Verifying no UNEXPECTED RPM was staged by this run" >&2
        unexpected=()
        excluded_but_staged=()
        for f in "${this_run_files[@]:-}"; do
            [[ -e "${f}" ]] || continue
            fname="$(rpm -qp --qf "%{name}" "${f}")"
            if ! grep -qxF "${fname}" <<<"$(printf "%s\n" "${closure_names[@]}")"; then
                unexpected+=( "${fname} (${f})" )
            fi
            for x in ${EXCLUDE_NAMES}; do
                [[ "${fname}" == "${x}" ]] && excluded_but_staged+=( "${fname} (${f})" )
            done
        done
        if [[ ${#unexpected[@]} -gt 0 ]]; then
            echo "FATAL: ${#unexpected[@]} RPM(s) staged by this run are not in epel-vendor.expected.txt:" >&2
            printf "    %s\n" "${unexpected[@]}" >&2
            exit 1
        fi
        if [[ ${#excluded_but_staged[@]} -gt 0 ]]; then
            echo "FATAL: ${#excluded_but_staged[@]} RPM(s) on EXCLUDE_NAMES were staged by this run anyway:" >&2
            printf "    %s\n" "${excluded_but_staged[@]}" >&2
            exit 1
        fi
        echo "    OK: every RPM staged by this run (${#this_run_files[@]} total) is accounted for in the closure, and no EXCLUDE_NAMES entry was staged" >&2
    '

echo "==> Done."
echo "==> Resolved package list: ${MANIFEST_DIR}/epel-vendor.expected.txt"
echo "==> Staged RPMs under ${REPO_STAGING}/{x86_64,noarch}"
