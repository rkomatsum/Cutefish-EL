#!/usr/bin/env bash
# vendor-appstream-crb-runtime.sh
#
# minimal.iso's own embedded "Minimal" repo ships only a tiny ~26-package
# set -- just enough to satisfy `@core`. The real Cutefish/Qt6/mesa/
# wayland/pipewire/printing/Chrome stack needs real Rocky Linux 10
# baseos/appstream/crb packages that are NOT on that medium at all. This
# script vendors (downloads and stages into this project's own repo)
# exactly the baseos/appstream/crb packages the full 20-name seed set
# needs beyond what is already staged in build/repo-staging/ (this
# project's own built RPMs, the EPEL closure from vendor-epel-runtime.sh,
# artcraft-launcher, and google-chrome-stable from vendor-google-chrome.sh).
#
# The 20 seeds are: the 19 names in build/manifests/cutefish-el-packages.txt
# (Task 1's manifest), plus the literal name "google-chrome-stable" (Task
# 2's vendored RPM, which must already be staged for that name to resolve
# locally).
#
# TWO METHODS WERE TRIED IN A REAL THROWAWAY SPIKE AND BOTH SILENTLY
# UNDER-COUNTED THE REAL GAP:
#   1. `dnf install --downloadonly` run inside an already-populated build
#      container: the container's own base rootfs already satisfies
#      several needed runtime libs (fontconfig, libjpeg-turbo, cairo,
#      poppler, etc.), so the resolver never adds them to the download.
#      This surfaced downstream as real Anaconda install failures
#      ("nothing provides libpoppler.so.134...").
#   2. `dnf download --resolve` against that same populated container:
#      same root cause, same silent under-count.
#
# The ONLY method that gave the real, complete closure in the spike was
# resolving against a genuinely EMPTY installroot:
#   dnf --installroot=<empty dir> --releasever=10 install -y \
#       --downloadonly --downloaddir=<dir> <20 seed names>
# This is deliberate and is NOT to be substituted for a repoquery BFS or
# any variant run against the populated image -- see task-3-brief.md.
#
# TWO MODES:
#
#   --refresh   Recompute the closure from scratch (see algorithm below).
#               Writes build/manifests/appstream-crb-vendor.expected.txt
#               (a frozen lock-file of NEVRAs) and stages the kept RPMs.
#               This is the only mode that talks to upstream mirrors to
#               figure out WHAT is needed; it is a deliberate, reviewed
#               action (several hundred MB, can take a while), not
#               something later re-runs do implicitly.
#
#   (default)   Pinned replay: read the lock-file written by --refresh and
#               re-download exactly those NEVRAs, hard-failing immediately
#               if any single pinned NEVRA is no longer available from
#               baseos/appstream/crb (Rocky's mirrors moved on -- the fix
#               is a deliberate `--refresh`, never a silent substitution
#               of a newer version).
#
# --refresh algorithm:
#   1. Build the "local-origin name set": every package name already
#      physically staged in build/repo-staging/{x86_64,noarch}/ (this
#      project's own builds + EPEL closure + artcraft-launcher + Chrome).
#   2. Seeds = the 19 names in cutefish-el-packages.txt + google-chrome-stable.
#   3. Enable baseos/appstream/crb (already on by default in the image)
#      plus one throwaway local repo pointing at file:///work/repo-staging
#      (gpgcheck=0 -- scratch resolution only, Task 4 does the real signed
#      repo check) so the 20 seed names actually resolve. epel and extras
#      are explicitly DISABLED for the step-4 transaction (--disablerepo)
#      -- this script computes the AppStream/CRB gap specifically, and
#      vendor-epel-runtime.sh already computes the EPEL-only gap as its
#      own separate closure; leaving epel/extras enabled here would let
#      the resolver silently satisfy some dependency from epel instead of
#      appstream/crb, blending the two closures with no record of which
#      repo actually provided which RPM (the same provenance ambiguity
#      vendor-epel-runtime.sh already avoids by dropping --resolve).
#   4. Resolve against a genuinely empty installroot (see method above).
#   5. For every RPM the transaction downloaded: if its name is in the
#      local-origin set, discard it (already staged, would just
#      duplicate bytes); otherwise it is a genuine new baseos/appstream/
#      crb package -- keep it.
#   6. Write the kept files' NEVRAs, sorted, to the lock-file (overwrite).
#   7. Move every kept file into build/repo-staging/{x86_64,noarch}/
#      sorted by arch.
#   8. Print the total/discarded/kept counts to stdout.
#
# Usage:
#   build/scripts/vendor-appstream-crb-runtime.sh            # pinned replay
#   build/scripts/vendor-appstream-crb-runtime.sh --refresh  # recompute
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_STAGING="${BUILD_DIR}/repo-staging"
MANIFEST_DIR="${BUILD_DIR}/manifests"
mkdir -p "${REPO_STAGING}/x86_64" "${REPO_STAGING}/noarch" "${MANIFEST_DIR}"

IMAGE="cutefish-el-rpmbuild:latest"
EXPECTED_FILE="${MANIFEST_DIR}/appstream-crb-vendor.expected.txt"
DNF_STDERR_LOG="${MANIFEST_DIR}/appstream-crb-vendor.dnf-stderr.log"
PACKAGES_MANIFEST="${MANIFEST_DIR}/cutefish-el-packages.txt"

: > "${DNF_STDERR_LOG}"

MODE="default"
if [[ "${1:-}" == "--refresh" ]]; then
    MODE="refresh"
elif [[ -n "${1:-}" ]]; then
    echo "FATAL: unknown argument '${1}'. Usage: $(basename "$0") [--refresh]" >&2
    exit 1
fi

if [[ "${MODE}" == "default" ]]; then
    # ---------------------------------------------------------------
    # Default mode: pinned replay against the frozen lock-file.
    # ---------------------------------------------------------------
    if [[ ! -s "${EXPECTED_FILE}" ]]; then
        echo "FATAL: ${EXPECTED_FILE} does not exist (or is empty)." >&2
        echo "       Run '$(basename "$0") --refresh' first to compute the AppStream/CRB closure and freeze it as a lock-file." >&2
        exit 1
    fi

    echo "==> Pinned replay: re-downloading $(grep -c . "${EXPECTED_FILE}") NEVRA(s) from ${EXPECTED_FILE}"

    podman run --rm \
        -v "${BUILD_DIR}:/work:Z" \
        "${IMAGE}" \
        bash -euc '
            set -euo pipefail
            shopt -s nullglob

            DNF_STDERR_LOG="/work/manifests/appstream-crb-vendor.dnf-stderr.log"

            # Same convention as vendor-epel-runtime.sh: every load-bearing
            # dnf stderr is captured to a durable log and scanned for known
            # failure signatures, never silently discarded or allowed to
            # shrink a result without comment.
            check_dnf_stderr() {
                local errfile="$1" ctx="$2"
                if [[ -s "${errfile}" ]]; then
                    {
                        echo "----- dnf stderr: ${ctx} -----"
                        cat "${errfile}"
                    } >> "${DNF_STDERR_LOG}"
                fi
                if grep -qiE "error:|unable to resolve|no matches found|failed to synchronize|cannot find|no such file" "${errfile}"; then
                    echo "FATAL: dnf reported a failure (${ctx}); full stderr below and in ${DNF_STDERR_LOG}" >&2
                    cat "${errfile}" >&2
                    exit 1
                fi
            }

            mapfile -t nevras < <(grep -v "^[[:space:]]*\$" /work/manifests/appstream-crb-vendor.expected.txt)
            echo "==> Replaying ${#nevras[@]} pinned NEVRA(s)" >&2

            DL_DIR="$(mktemp -d)"
            n=0
            for nevra in "${nevras[@]}"; do
                n=$((n+1))
                echo "    [${n}/${#nevras[@]}] dnf download ${nevra}" >&2
                dl_rc=0
                dnf download --destdir="${DL_DIR}" "${nevra}" >/tmp/dl.out 2>/tmp/dl.err || dl_rc=$?
                check_dnf_stderr /tmp/dl.err "pinned download of ${nevra}"
                if [[ ${dl_rc} -ne 0 ]]; then
                    echo "FATAL: dnf download exited ${dl_rc} for pinned NEVRA '"'"'${nevra}'"'"'." >&2
                    echo "       It is no longer available from baseos/appstream/crb (Rockys mirrors moved past this pinned build), or another dnf error occurred." >&2
                    echo "       This is the intended, visible signal that a deliberate --refresh is needed -- never silently substitute a newer version." >&2
                    cat /tmp/dl.err >&2
                    exit 1
                fi
            done

            echo "==> Verifying every pinned NEVRA produced a downloaded RPM" >&2
            missing=()
            for nevra in "${nevras[@]}"; do
                [[ -e "${DL_DIR}/${nevra}.rpm" ]] || missing+=( "${nevra}" )
            done
            if [[ ${#missing[@]} -gt 0 ]]; then
                echo "FATAL: ${#missing[@]} pinned NEVRA(s) produced no RPM file on disk under ${DL_DIR}:" >&2
                printf "    %s\n" "${missing[@]}" >&2
                exit 1
            fi
            echo "    OK: all ${#nevras[@]} pinned NEVRAs downloaded" >&2

            echo "==> Sorting this runs downloaded RPMs by arch into /work/repo-staging" >&2
            moved=0
            for f in "${DL_DIR}"/*.rpm; do
                [[ -e "${f}" ]] || continue
                arch="$(rpm -qp --qf "%{arch}" "${f}")"
                if [[ "${arch}" == "noarch" ]]; then
                    mv -v "${f}" "/work/repo-staging/noarch/$(basename "${f}")" >&2
                else
                    mv -v "${f}" "/work/repo-staging/x86_64/$(basename "${f}")" >&2
                fi
                moved=$((moved+1))
            done
            echo "    (${moved} RPM(s) staged)" >&2
            echo "REPLAY_OK: ${#nevras[@]} pinned NEVRAs replayed, ${moved} RPM(s) staged, no drift"
        '
else
    # ---------------------------------------------------------------
    # --refresh mode: recompute the closure from scratch.
    # ---------------------------------------------------------------
    echo "==> --refresh: recomputing the AppStream/CRB closure from scratch (this talks to upstream mirrors and can take a while)"

    podman run --rm \
        -v "${BUILD_DIR}:/work:Z" \
        "${IMAGE}" \
        bash -euc '
            set -euo pipefail
            shopt -s nullglob

            DNF_STDERR_LOG="/work/manifests/appstream-crb-vendor.dnf-stderr.log"

            check_dnf_stderr() {
                local errfile="$1" ctx="$2"
                if [[ -s "${errfile}" ]]; then
                    {
                        echo "----- dnf stderr: ${ctx} -----"
                        cat "${errfile}"
                    } >> "${DNF_STDERR_LOG}"
                fi
                if grep -qiE "error:|unable to resolve|no matches found|failed to synchronize|cannot find|no such file" "${errfile}"; then
                    echo "FATAL: dnf reported a failure (${ctx}); full stderr below and in ${DNF_STDERR_LOG}" >&2
                    cat "${errfile}" >&2
                    exit 1
                fi
            }

            echo "==> Step 1/8: building the local-origin name set from already-staged RPMs" >&2
            staged_rpms=( /work/repo-staging/x86_64/*.rpm /work/repo-staging/noarch/*.rpm )
            if [[ ${#staged_rpms[@]} -eq 0 ]]; then
                echo "FATAL: no RPMs found under /work/repo-staging/{x86_64,noarch} -- expected this projects own builds plus the EPEL and Chrome vendor runs to already be staged there before computing the AppStream/CRB closure." >&2
                exit 1
            fi
            rpm -qp --qf "%{name}\n" "${staged_rpms[@]}" 2>/tmp/local-origin.stderr | sort -u > /tmp/local-origin-names.txt
            check_dnf_stderr /tmp/local-origin.stderr "rpm -qp local-origin name set"
            n_local="$(wc -l < /tmp/local-origin-names.txt)"
            echo "    (${n_local} locally-staged package name(s), from ${#staged_rpms[@]} RPM file(s))" >&2

            echo "==> Step 2/8: seeds = the 19-name manifest + google-chrome-stable" >&2
            mapfile -t seed_names < <(grep -v "^[[:space:]]*\$" /work/manifests/cutefish-el-packages.txt)
            seed_names+=( "google-chrome-stable" )
            echo "    (${#seed_names[@]} seed name(s): ${seed_names[*]})" >&2

            echo "==> Step 3/8: enabling the throwaway local-staging repo and refreshing its scratch repodata" >&2
            # baseos/appstream/crb are already enabled by default in this
            # image. The local-staging repo below is added so the 20 seed
            # names that are NOT on baseos/appstream/crb (this projects own
            # cutefish-* packages, artcraft-launcher, the already-staged
            # EPEL closure, google-chrome-stable) can still resolve during
            # the empty-installroot transaction below.
            # gpgcheck=0 here is deliberate: this is scratch resolution
            # only, not the final signed-repo check (that is Task 4s job).
            #
            # epel and extras are deliberately DISABLED for the step-4
            # transaction below (see --disablerepo there): this script
            # computes the AppStream/CRB gap specifically, and
            # vendor-epel-runtime.sh already computes and vendors the
            # EPEL-only gap as its own, separate closure (deliberately
            # WITHOUT --resolve, for the same reason -- see that scripts
            # own header). Leaving epel/extras enabled here would let the
            # resolver silently satisfy some dependency from epel instead
            # of from appstream/crb, blending the two closures under the
            # name "AppStream/CRB vendor" with no record of which repo
            # actually provided which RPM.
            cat > /etc/yum.repos.d/local-staging.repo <<EOF
[local-staging]
name=Cutefish-EL local staging (scratch, unsigned -- Task 4 redoes this properly)
baseurl=file:///work/repo-staging
enabled=1
gpgcheck=0
EOF
            # The repodata already sitting under /work/repo-staging/repodata
            # (if any) may predate RPMs staged by a previous vendor run
            # (e.g. google-chrome-stable), so it is regenerated here before
            # use -- otherwise seed names that only just landed in staging
            # would silently fail to resolve from the local repo.
            createrepo_c --update /work/repo-staging >/tmp/createrepo.out 2>/tmp/createrepo.stderr
            check_dnf_stderr /tmp/createrepo.stderr "createrepo_c --update scratch repodata"
            dnf clean metadata >/tmp/dnfclean.out 2>/tmp/dnfclean.stderr
            check_dnf_stderr /tmp/dnfclean.stderr "dnf clean metadata"

            echo "==> Step 4/8: resolving the 20-seed closure against a genuinely EMPTY installroot" >&2
            EMPTY_ROOT="$(mktemp -d)"
            DL_DIR="$(mktemp -d)"
            # Belt-and-suspenders: assert the installroot really starts
            # empty -- a non-empty dir here (stale leftover rpmdb state)
            # would silently reproduce exactly the under-count failure
            # mode this script exists to avoid (see header).
            if [[ -n "$(ls -A "${EMPTY_ROOT}")" ]]; then
                echo "FATAL: installroot ${EMPTY_ROOT} is not empty -- refusing to resolve against it (this would silently under-count the closure, exactly the failure mode this script exists to avoid)." >&2
                exit 1
            fi

            dnf --installroot="${EMPTY_ROOT}" --releasever=10 \
                --disablerepo=epel --disablerepo=extras \
                install -y --downloadonly \
                --downloaddir="${DL_DIR}" "${seed_names[@]}" >/tmp/install.out 2>/tmp/install.stderr
            check_dnf_stderr /tmp/install.stderr "empty-installroot --downloadonly transaction"
            cat /tmp/install.out >&2

            downloaded_rpms=( "${DL_DIR}"/*.rpm )
            total_downloaded=${#downloaded_rpms[@]}
            if [[ ${total_downloaded} -eq 0 ]]; then
                echo "FATAL: the --downloadonly transaction produced zero RPMs -- something is wrong (empty seed list? all repos disabled?)." >&2
                exit 1
            fi
            echo "    (${total_downloaded} RPM(s) landed in the download transaction)" >&2

            echo "==> Step 5/8: discarding already-ours packages, keeping genuine new baseos/appstream/crb ones" >&2
            kept=()
            discarded=0
            for f in "${downloaded_rpms[@]}"; do
                pkgname="$(rpm -qp --qf "%{name}" "${f}")"
                if grep -qxF "${pkgname}" /tmp/local-origin-names.txt; then
                    discarded=$((discarded+1))
                    rm -f "${f}"
                else
                    kept+=( "${f}" )
                fi
            done
            echo "    (${discarded} discarded as already-ours, ${#kept[@]} kept as new)" >&2

            if [[ ${#kept[@]} -eq 0 ]]; then
                echo "FATAL: zero packages kept as new -- that would mean the already-staged repo alone already covers the entire 20-seed closure, which contradicts this tasks premise. Refusing to overwrite the lock-file with an empty result." >&2
                exit 1
            fi

            echo "==> Step 6/8: writing kept NEVRAs to the lock-file" >&2
            for f in "${kept[@]}"; do
                rpm -qp --qf "%{name}-%{version}-%{release}.%{arch}\n" "${f}"
            done | sort -u > /tmp/appstream-crb-vendor.expected.txt.new
            n_kept_lines="$(wc -l < /tmp/appstream-crb-vendor.expected.txt.new)"
            mv /tmp/appstream-crb-vendor.expected.txt.new /work/manifests/appstream-crb-vendor.expected.txt

            echo "==> Step 7/8: moving kept RPMs into /work/repo-staging/{x86_64,noarch}" >&2
            for f in "${kept[@]}"; do
                [[ -e "${f}" ]] || continue
                arch="$(rpm -qp --qf "%{arch}" "${f}")"
                if [[ "${arch}" == "noarch" ]]; then
                    mv -v "${f}" "/work/repo-staging/noarch/$(basename "${f}")" >&2
                else
                    mv -v "${f}" "/work/repo-staging/x86_64/$(basename "${f}")" >&2
                fi
            done

            echo "==> Step 8/8: final counts" >&2
            echo "REFRESH_COUNTS: total_downloaded=${total_downloaded} discarded_already_ours=${discarded} kept_new=${#kept[@]} lockfile_lines=${n_kept_lines}"
        '
fi

echo "==> Done."
echo "==> Expected (lock-file): ${EXPECTED_FILE}"
echo "==> Staged RPMs under ${REPO_STAGING}/{x86_64,noarch}"
