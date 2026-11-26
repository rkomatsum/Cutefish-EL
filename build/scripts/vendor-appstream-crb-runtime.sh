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
#   0. Move the PREVIOUS AppStream/CRB closure out of staging (to
#      build/.appstream-crb-refresh-prev/): every staged RPM whose NEVRA is
#      in the current lock-file, plus any other staged RPM sharing a name
#      with one of those. Without this, a second --refresh would see the
#      whole previous closure sitting in staging, count it as "already
#      ours" in step 1, and silently write a truncated lock-file (or hit
#      the zero-kept FATAL) -- a fresh clone replaying that lock-file would
#      then vendor only a fraction of the real closure. With it, --refresh
#      is safe to re-run any number of times with no manual cleanup. If
#      any later step fails, the previous closure is moved back and the
#      lock-file is left untouched.
#   1. Build the "local-origin name set": every package name still
#      physically staged in build/repo-staging/{x86_64,noarch}/ -- after
#      step 0 that is only genuinely foreign packages (this project's own
#      builds + EPEL closure + artcraft-launcher + Chrome).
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
#   6. Compute the kept files' NEVRAs, sorted (the new lock-file contents).
#   7. Move every kept file into build/repo-staging/{x86_64,noarch}/
#      sorted by arch.
#   8. Inverse check ("remove what is no longer needed"): staging must now
#      hold EXACTLY the foreign RPMs + the new lock-file's RPMs, and no
#      NEVRA that was in the old lock-file but not the new one may still be
#      staged (the old closure was moved aside in step 0 and is deleted,
#      not moved back). Only then is the lock-file overwritten and the
#      step-0 quarantine directory deleted.
#   9. Print the total/discarded/kept/dropped/added counts to stdout.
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

            LOCK="/work/manifests/appstream-crb-vendor.expected.txt"
            PREV_DIR="/work/.appstream-crb-refresh-prev"
            : > /tmp/moved-in.txt
            refresh_succeeded=0

            # On ANY failure after Step 0 has moved the previous closure out
            # of staging: take back out whatever this run moved in, and put
            # the previous closure back, so a failed --refresh leaves
            # staging exactly matching the (untouched) previous lock-file.
            restore_previous() {
                [[ "${refresh_succeeded}" -eq 1 ]] && return 0
                [[ -d "${PREV_DIR}" ]] || return 0
                echo "==> --refresh failed: restoring the previous AppStream/CRB closure into staging" >&2
                while IFS= read -r f; do
                    [[ -n "${f}" ]] && rm -f "${f}"
                done < /tmp/moved-in.txt
                for d in x86_64 noarch; do
                    for f in "${PREV_DIR}/${d}"/*.rpm; do
                        mv -f "${f}" "/work/repo-staging/${d}/"
                    done
                done
                rm -rf "${PREV_DIR}"
            }
            trap restore_previous EXIT

            # Step 0 (final-review fix for the self-truncation bug): before
            # building the local-origin name set, move every RPM that a
            # PREVIOUS --refresh/replay vendored out of staging. Otherwise a
            # second --refresh sees the whole previous AppStream/CRB closure
            # sitting in staging, counts it as "already ours" (step 1), and
            # discards it from the new result -- writing a lock-file that
            # covers only a small delta (or hitting the zero-kept FATAL),
            # while the stale RPMs keep the local build looking fine. Moved
            # out = (a) every staged file whose NEVRA is in the current
            # lock-file, plus (b) every other staged file sharing a NAME
            # with one of those (an older vendored version left behind by an
            # earlier lock). What remains in staging is then only genuinely
            # foreign packages (this projects own builds, EPEL closure,
            # artcraft-launcher, Chrome), exactly like a first-ever run.
            echo "==> Step 0/9: moving the previous AppStream/CRB closure (per the current lock-file) out of staging" >&2
            rm -rf "${PREV_DIR}"
            mkdir -p "${PREV_DIR}/x86_64" "${PREV_DIR}/noarch"
            if [[ -s "${LOCK}" ]]; then
                grep -v "^[[:space:]]*\$" "${LOCK}" | sort -u > /tmp/old-lock.txt
            else
                : > /tmp/old-lock.txt
            fi
            all_staged=( /work/repo-staging/x86_64/*.rpm /work/repo-staging/noarch/*.rpm )
            : > /tmp/staged-name-file.txt
            if [[ ${#all_staged[@]} -gt 0 ]]; then
                rpm -qp --qf "%{name}\n" "${all_staged[@]}" 2>/tmp/staged-names.stderr > /tmp/staged-names-only.txt
                check_dnf_stderr /tmp/staged-names.stderr "rpm -qp staged name map"
                paste -d " " /tmp/staged-names-only.txt <(printf "%s\n" "${all_staged[@]}") > /tmp/staged-name-file.txt
            fi
            : > /tmp/old-lock-names.txt
            while read -r name path; do
                base="$(basename "${path}" .rpm)"
                if grep -qxF "${base}" /tmp/old-lock.txt; then echo "${name}"; fi
            done < /tmp/staged-name-file.txt | sort -u > /tmp/old-lock-names.txt
            moved_prev=0
            while read -r name path; do
                if grep -qxF "${name}" /tmp/old-lock-names.txt; then
                    d="$(basename "$(dirname "${path}")")"
                    mv "${path}" "${PREV_DIR}/${d}/"
                    moved_prev=$((moved_prev+1))
                fi
            done < /tmp/staged-name-file.txt
            echo "    (previous lock-file: $(wc -l < /tmp/old-lock.txt) NEVRA(s); moved ${moved_prev} previously-vendored RPM file(s) aside to ${PREV_DIR})" >&2

            echo "==> Step 1/9: building the local-origin name set from the remaining (genuinely foreign) staged RPMs" >&2
            staged_rpms=( /work/repo-staging/x86_64/*.rpm /work/repo-staging/noarch/*.rpm )
            if [[ ${#staged_rpms[@]} -eq 0 ]]; then
                echo "FATAL: no RPMs found under /work/repo-staging/{x86_64,noarch} -- expected this projects own builds plus the EPEL and Chrome vendor runs to already be staged there before computing the AppStream/CRB closure." >&2
                exit 1
            fi
            rpm -qp --qf "%{name}\n" "${staged_rpms[@]}" 2>/tmp/local-origin.stderr | sort -u > /tmp/local-origin-names.txt
            check_dnf_stderr /tmp/local-origin.stderr "rpm -qp local-origin name set"
            for f in "${staged_rpms[@]}"; do basename "${f}" .rpm; done | sort -u > /tmp/foreign-nevras.txt
            n_local="$(wc -l < /tmp/local-origin-names.txt)"
            echo "    (${n_local} locally-staged package name(s), from ${#staged_rpms[@]} RPM file(s))" >&2

            echo "==> Step 2/9: seeds = the 19-name manifest + google-chrome-stable" >&2
            mapfile -t seed_names < <(grep -v "^[[:space:]]*\$" /work/manifests/cutefish-el-packages.txt)
            seed_names+=( "google-chrome-stable" )
            echo "    (${#seed_names[@]} seed name(s): ${seed_names[*]})" >&2

            echo "==> Step 3/9: enabling the throwaway local-staging repo and refreshing its scratch repodata" >&2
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

            echo "==> Step 4/9: resolving the 20-seed closure against a genuinely EMPTY installroot" >&2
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

            echo "==> Step 5/9: discarding already-ours packages, keeping genuine new baseos/appstream/crb ones" >&2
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

            echo "==> Step 6/9: computing the new lock-file contents (written only after Step 8 passes)" >&2
            for f in "${kept[@]}"; do
                rpm -qp --qf "%{name}-%{version}-%{release}.%{arch}\n" "${f}"
            done | sort -u > /tmp/appstream-crb-vendor.expected.txt.new
            n_kept_lines="$(wc -l < /tmp/appstream-crb-vendor.expected.txt.new)"

            echo "==> Step 7/9: moving kept RPMs into /work/repo-staging/{x86_64,noarch}" >&2
            for f in "${kept[@]}"; do
                [[ -e "${f}" ]] || continue
                arch="$(rpm -qp --qf "%{arch}" "${f}")"
                if [[ "${arch}" == "noarch" ]]; then
                    dest="/work/repo-staging/noarch/$(basename "${f}")"
                else
                    dest="/work/repo-staging/x86_64/$(basename "${f}")"
                fi
                echo "${dest}" >> /tmp/moved-in.txt
                mv -v "${f}" "${dest}" >&2
            done

            # Step 8: the inverse ("remove what is no longer needed")
            # check, folded in from Task 3s deferred minor. The previous
            # closure was moved aside in Step 0 and is NOT moved back, so
            # anything that was in the old lock-file but is not in the new
            # one is already gone from staging; this step proves it, and
            # proves staging now holds EXACTLY foreign + new-lock RPMs --
            # no stale leftovers, nothing missing.
            echo "==> Step 8/9: verifying staging == foreign RPMs + new lock-file, with no stale previously-vendored RPM left behind" >&2
            for f in /work/repo-staging/x86_64/*.rpm /work/repo-staging/noarch/*.rpm; do
                basename "${f}" .rpm
            done | sort > /tmp/staged-now.txt
            sort -u /tmp/foreign-nevras.txt /tmp/appstream-crb-vendor.expected.txt.new > /tmp/staged-expected.txt
            if ! diff -u /tmp/staged-expected.txt /tmp/staged-now.txt >&2; then
                echo "FATAL: staged RPM set does not equal foreign RPMs + new lock-file (diff above: - expected, + actually staged)." >&2
                exit 1
            fi
            comm -23 /tmp/old-lock.txt /tmp/appstream-crb-vendor.expected.txt.new > /tmp/dropped.txt
            comm -13 /tmp/old-lock.txt /tmp/appstream-crb-vendor.expected.txt.new > /tmp/added.txt
            while IFS= read -r nevra; do
                for d in x86_64 noarch; do
                    if [[ -e "/work/repo-staging/${d}/${nevra}.rpm" ]]; then
                        echo "FATAL: ${nevra} was in the previous lock-file, is NOT in the new one, but is still staged at /work/repo-staging/${d}/" >&2
                        exit 1
                    fi
                done
            done < /tmp/dropped.txt
            echo "    OK: $(wc -l < /tmp/staged-now.txt) staged = $(wc -l < /tmp/foreign-nevras.txt) foreign + ${n_kept_lines} locked; vs. previous lock: $(wc -l < /tmp/dropped.txt) dropped (removed from staging), $(wc -l < /tmp/added.txt) added" >&2
            if [[ -s /tmp/dropped.txt ]]; then sed "s/^/      - /" /tmp/dropped.txt >&2; fi
            if [[ -s /tmp/added.txt ]]; then sed "s/^/      + /" /tmp/added.txt >&2; fi

            mv /tmp/appstream-crb-vendor.expected.txt.new /work/manifests/appstream-crb-vendor.expected.txt
            refresh_succeeded=1
            rm -rf "${PREV_DIR}"

            echo "==> Step 9/9: final counts" >&2
            echo "REFRESH_COUNTS: total_downloaded=${total_downloaded} discarded_already_ours=${discarded} kept_new=${#kept[@]} lockfile_lines=${n_kept_lines} previous_lockfile_lines=$(wc -l < /tmp/old-lock.txt) dropped=$(wc -l < /tmp/dropped.txt) added=$(wc -l < /tmp/added.txt)"
        '
fi

echo "==> Done."
echo "==> Expected (lock-file): ${EXPECTED_FILE}"
echo "==> Staged RPMs under ${REPO_STAGING}/{x86_64,noarch}"
