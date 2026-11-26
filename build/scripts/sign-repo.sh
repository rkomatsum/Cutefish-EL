#!/usr/bin/env bash
# sign-repo.sh
#
# Task 14 (final task of the Cutefish-EL RPM packaging plan): turns the
# staged, built-but-unsigned RPMs under build/repo-staging/{x86_64,noarch}/
# into a real signed, indexed dnf repository.
#
# Everything runs inside a container from cutefish-el-rpmbuild:latest (has
# gnupg2; rpm-sign is installed on the fly below since the build image
# never needed it before now), with build/ bind-mounted at /work (the same
# convention build-rpm.sh and vendor-epel-runtime.sh use) and the GPG home
# directory bind-mounted SEPARATELY at /gpg-home.
#
# GPG home directory / private key location (final-review fix, finding I1):
#   build/ lives inside this project's Nextcloud-synced tree. Earlier
#   versions of this script defaulted GNUPGHOME to build/gpg/private/,
#   which put the unencrypted (%no-protection) private signing key inside
#   an actively-synced cloud folder. The GPG home is now configurable via
#   the CUTEFISH_EL_GPG_HOME env var, and defaults to a path OUTSIDE any
#   Nextcloud sync root:
#     ${XDG_DATA_HOME:-$HOME/.local/share}/cutefish-el/gpg
#   The key that had been generated under the old build/gpg/private/
#   location was rotated (deleted and regenerated at the new default
#   location) as part of this fix -- see the project's fix-wave report for
#   the date/reason. build/gpg/private/ remains git-ignored as a historical
#   safeguard, but is no longer used by this script.
#
# Steps:
#   1. Generate a GPG key for "Cutefish-EL Release <noreply@localhost>"
#      under CUTEFISH_EL_GPG_HOME (used as GNUPGHOME) if one doesn't
#      already exist there. This directory must NEVER be committed or
#      placed under a synced cloud folder. This step is idempotent:
#      re-running it reuses the existing key instead of generating a new
#      one.
#   2. Export the public key to build/gpg/cutefish-el-release.asc (this
#      IS committed -- Plan 2/3 and any clean-room installer need it to
#      `rpm --import` before `dnf install` with gpgcheck=1).
#   3. `rpm --resign` every RPM under build/repo-staging/{x86_64,noarch}/.
#      --resign (delete any existing signature, then add ours) rather than
#      --addsign is required here: the 71 vendored EPEL-only runtime RPMs
#      (Task 13) already carry Fedora/EPEL's own package signature, and
#      plain `rpm --addsign` refuses to stack a second signature on top of
#      an existing one ("already contains a legacy signature"). Since the
#      clean-room install test only ever imports THIS project's public
#      key, every RPM -- including the vendored ones -- must end up
#      signed with it, replacing whatever signature it shipped with.
#      SRPMS/ is intentionally left untouched -- the task scope is the
#      binary RPMs dnf actually installs.
#   4. `createrepo_c build/repo-staging/` to produce repodata/, excluding
#      SRPMS/ and *-debuginfo-*/*-debugsource-* at index time (Plan 3
#      final-review fix: the ISO drops those files, so the signed index
#      must not describe them), then assert the index lists exactly the
#      staged binary, non-debug RPMs.
#   5. Detached-sign repodata/repomd.xml with `gpg --detach-sign --armor`,
#      producing repodata/repomd.xml.asc. Note that `gpgcheck=1` alone only
#      verifies individual *package* signatures at install time -- it does
#      NOT verify repo metadata (repodata/repomd.xml and everything it
#      references: primary.xml, filelists.xml, etc.). Trusting the metadata
#      itself requires the separate `repo_gpgcheck=1` option in the .repo
#      file (see build/cutefish-el.repo), which is what makes dnf check this
#      detached signature before trusting repomd.xml at all.
#
# Usage: build/scripts/sign-repo.sh
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
GPG_DIR="${BUILD_DIR}/gpg"
REPO_STAGING="${BUILD_DIR}/repo-staging"

# GPG home directory: configurable, defaults OUTSIDE this (Nextcloud-synced)
# project tree. See the "GPG home directory / private key location" note
# above (finding I1).
GPG_HOME_HOST="${CUTEFISH_EL_GPG_HOME:-${XDG_DATA_HOME:-${HOME}/.local/share}/cutefish-el/gpg}"

mkdir -p "${GPG_HOME_HOST}"
chmod 700 "${GPG_HOME_HOST}"

IMAGE="cutefish-el-rpmbuild:latest"
KEY_NAME="Cutefish-EL Release"
KEY_UID="Cutefish-EL Release <noreply@localhost>"

echo "==> Signing and indexing the Cutefish-EL repo at ${REPO_STAGING}"
echo "==> Using GPG home: ${GPG_HOME_HOST}"

podman run --rm \
    -v "${BUILD_DIR}:/work:Z" \
    -v "${GPG_HOME_HOST}:/gpg-home:Z" \
    -e GNUPGHOME=/gpg-home \
    -e KEY_NAME="${KEY_NAME}" \
    -e KEY_UID="${KEY_UID}" \
    "${IMAGE}" \
    bash -euc '
        set -euo pipefail

        echo "==> Ensuring rpm-sign is installed (provides /usr/bin/rpmsign used by rpm --resign)" >&2
        if ! command -v rpmsign >/dev/null 2>&1; then
            dnf -y install rpm-sign
        fi

        echo "==> Checking for an existing release key under GNUPGHOME=${GNUPGHOME}" >&2
        if gpg --batch --list-secret-keys "${KEY_UID}" >/dev/null 2>&1; then
            echo "    Found existing key for ${KEY_UID}; reusing it." >&2
        else
            echo "    No existing key found; generating a new RSA-4096 key." >&2
            cat > /tmp/gpg-gen.batch <<EOF
%no-protection
Key-Type: RSA
Key-Length: 4096
Name-Real: ${KEY_NAME}
Name-Email: noreply@localhost
Expire-Date: 0
%commit
EOF
            gpg --batch --gen-key /tmp/gpg-gen.batch
            rm -f /tmp/gpg-gen.batch
        fi

        echo "==> Exporting public key to /work/gpg/cutefish-el-release.asc" >&2
        gpg --batch --export --armor "${KEY_UID}" > /work/gpg/cutefish-el-release.asc

        echo "==> Importing the public key into rpm'"'"'s own keyring (so rpm -K / dnf can verify signatures)" >&2
        rpm --import /work/gpg/cutefish-el-release.asc

        echo "==> Configuring ~/.rpmmacros for signing" >&2
        cat > ~/.rpmmacros <<EOF
%_gpg_name ${KEY_NAME}
%_gpg_path ${GNUPGHOME}
%_signature gpg
EOF

        echo "==> Signing every RPM under /work/repo-staging/{x86_64,noarch}/" >&2
        shopt -s nullglob
        rpms=(/work/repo-staging/x86_64/*.rpm /work/repo-staging/noarch/*.rpm)
        if [[ ${#rpms[@]} -eq 0 ]]; then
            echo "FATAL: no RPMs found under /work/repo-staging/{x86_64,noarch}/" >&2
            exit 1
        fi
        echo "    ${#rpms[@]} RPM(s) to sign" >&2
        rpm --resign "${rpms[@]}"

        echo "==> Verifying every signed RPM reports a real signature (not NOKEY/none)" >&2
        unsigned=()
        for f in "${rpms[@]}"; do
            out="$(rpm -K "${f}")"
            if ! grep -q "signatures OK\|pgp.*OK" <<<"${out}"; then
                echo "    BAD: ${f}: ${out}" >&2
                unsigned+=( "${f}" )
            fi
        done
        if [[ ${#unsigned[@]} -gt 0 ]]; then
            echo "FATAL: ${#unsigned[@]} RPM(s) failed signature verification after signing" >&2
            exit 1
        fi
        echo "    OK: all ${#rpms[@]} RPM(s) carry a verifiable signature" >&2

        echo "==> Clearing any stale repodata/ left by build-rpm.sh'"'"'s scratch local-repo indexing (build/repo-staging/x86_64/repodata, created unsigned as a side effect of resolving BuildRequires during earlier task builds), so no leftover scratch index can ever survive into the signed repo" >&2
        rm -rf /work/repo-staging/x86_64/repodata /work/repo-staging/noarch/repodata

        # SRPMS/ and *-debuginfo-*/*-debugsource-* are excluded at INDEX time
        # (final-review fix): build-iso.sh physically drops exactly those
        # files from the ISO-embedded copy of this repo, so indexing them
        # here would ship a signed repomd.xml describing packages absent
        # from the medium. Nothing installs them (no kickstart %packages or
        # clean-room test selects them), so the canonical index simply
        # never lists them. "SRPMS/*" and "*.src.rpm" are both given on
        # purpose (belt-and-braces; both verified to match with this
        # createrepo_c). The files themselves stay on disk.
        echo "==> Running createrepo_c on /work/repo-staging (excluding SRPMS and debuginfo/debugsource)" >&2
        createrepo_c -x "SRPMS/*" -x "*.src.rpm" -x "*-debuginfo-*" -x "*-debugsource-*" /work/repo-staging

        echo "==> Verifying the index lists every binary RPM and no SRPM/debuginfo/debugsource" >&2
        primary="$(ls /work/repo-staging/repodata/*-primary.xml.* | head -1)"
        case "${primary}" in
            *.zst) primary_cat=(zstd -dc) ;;
            *.gz)  primary_cat=(zcat) ;;
            *.xz)  primary_cat=(xzcat) ;;
            *.bz2) primary_cat=(bzcat) ;;
            *) echo "FATAL: unrecognised primary.xml compression: ${primary}" >&2; exit 1 ;;
        esac
        "${primary_cat[@]}" "${primary}" | grep -oE "<location href=\"[^\"]+\"" | sed -e "s/^<location href=\"//" -e "s/\"\$//" | sort > /tmp/indexed.txt
        if grep -E "(^SRPMS/|\.src\.rpm\$|-debuginfo-|-debugsource-)" /tmp/indexed.txt; then
            echo "FATAL: the lines above are SRPM/debuginfo/debugsource packages that were indexed despite the excludes" >&2
            exit 1
        fi
        for f in "${rpms[@]}"; do
            rel="${f#/work/repo-staging/}"
            case "${rel}" in *-debuginfo-*|*-debugsource-*) continue ;; esac
            echo "${rel}"
        done | sort > /tmp/expected-indexed.txt
        if ! diff -u /tmp/expected-indexed.txt /tmp/indexed.txt >&2; then
            echo "FATAL: indexed package set differs from the staged binary (non-debug) RPM set (diff above)" >&2
            exit 1
        fi
        echo "    OK: $(wc -l < /tmp/indexed.txt) binary RPM(s) indexed, 0 SRPM/debuginfo/debugsource entries" >&2

        echo "==> Detached-signing repodata/repomd.xml" >&2
        rm -f /work/repo-staging/repodata/repomd.xml.asc
        gpg --batch --detach-sign --armor /work/repo-staging/repodata/repomd.xml

        if [[ ! -f /work/repo-staging/repodata/repomd.xml.asc ]]; then
            echo "FATAL: repodata/repomd.xml.asc was not produced" >&2
            exit 1
        fi
        echo "    OK: repodata/repomd.xml.asc present" >&2
    '

echo "==> Done. Public key: ${GPG_DIR}/cutefish-el-release.asc"
echo "==> Private key kept under: ${GPG_HOME_HOST} (outside the project tree, never committed)"
