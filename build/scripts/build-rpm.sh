#!/usr/bin/env bash
# build-rpm.sh <spec-path-relative-to-build/specs>
#
# Builds one .spec file inside a throwaway container started from
# cutefish-el-rpmbuild:latest, resolving that spec's real BuildRequires first
# (not just the Containerfile's baked-in package cache), then copies the
# resulting RPM(s)/SRPM(s) into build/repo-staging/.
#
# Usage: build/scripts/build-rpm.sh <name>.spec
# Run from anywhere; paths are resolved relative to this script's location.
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <spec-path-relative-to-build/specs>" >&2
    exit 1
fi

SPEC_ARG="$1"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

SPEC_HOST_PATH="${BUILD_DIR}/specs/${SPEC_ARG}"
if [[ ! -f "${SPEC_HOST_PATH}" ]]; then
    echo "error: spec not found: ${SPEC_HOST_PATH}" >&2
    exit 1
fi

SPEC_NAME="$(basename "${SPEC_ARG}")"
SPEC_IN_CONTAINER="/work/specs/${SPEC_NAME}"

SOURCES_CACHE="${BUILD_DIR}/sources-cache"
REPO_STAGING="${BUILD_DIR}/repo-staging"
mkdir -p "${SOURCES_CACHE}" "${REPO_STAGING}"

IMAGE="cutefish-el-rpmbuild:latest"

# Stage Source0 into build/sources-cache/ if it isn't already cached there.
# Queried from INSIDE the image (not the host): the host doesn't have rpm
# tooling, and rpmspec's %{SOURCE} tag only yields the basename, not the
# full URL, so this parses the macro-expanded spec text itself.
SOURCE0_URL="$(podman run --rm -v "${BUILD_DIR}:/work:Z" "${IMAGE}" \
    rpmspec -P "${SPEC_IN_CONTAINER}" 2>/dev/null \
    | awk '/^Source0:/{sub(/^Source0:[ \t]*/, ""); print; exit}' || true)"

if [[ -n "${SOURCE0_URL}" ]]; then
    SOURCE0_NAME="$(basename "${SOURCE0_URL}")"
    SOURCE0_CACHE_PATH="${SOURCES_CACHE}/${SOURCE0_NAME}"
    if [[ ! -f "${SOURCE0_CACHE_PATH}" ]]; then
        case "${SOURCE0_URL}" in
            http://*|https://*|ftp://*)
                echo "==> Downloading Source0: ${SOURCE0_URL}"
                curl -fL --retry 3 -o "${SOURCE0_CACHE_PATH}.part" "${SOURCE0_URL}"
                mv "${SOURCE0_CACHE_PATH}.part" "${SOURCE0_CACHE_PATH}"
                ;;
            *)
                # Not a fetchable URL (e.g. a bare filename for a locally
                # produced tarball) — it is expected to already be staged.
                echo "==> Source0 '${SOURCE0_URL}' is not a URL; expecting it already staged at ${SOURCE0_CACHE_PATH}"
                ;;
        esac
    else
        echo "==> Source0 already cached: ${SOURCE0_CACHE_PATH}"
    fi
else
    echo "==> Spec declares no Source0 (or it could not be determined); nothing to stage."
fi

echo "==> Building ${SPEC_NAME} in a container from ${IMAGE}"

# Everything from rpmdev-setuptree through the final copy runs inside one
# `podman run`, because the container's $HOME/rpmbuild tree lives in its
# ephemeral filesystem (not under the /work bind mount) and would be lost
# the instant a separate `podman run --rm` exited.
podman run --rm \
    -v "${BUILD_DIR}:/work:Z" \
    -e SPEC_IN_CONTAINER="${SPEC_IN_CONTAINER}" \
    "${IMAGE}" \
    bash -euc '
        set -euo pipefail
        spec="${SPEC_IN_CONTAINER}"

        rpmdev-setuptree
        mkdir -p "${HOME}/rpmbuild"/{SOURCES,SPECS,RPMS,SRPMS,BUILD}

        # Index any already-built RPMs under build/repo-staging/x86_64 as a
        # throwaway local dnf repo, so that a spec whose BuildRequires names
        # an earlier-tasks package (e.g. cutefish-toolkit-devel, built from
        # this same repo and not published anywhere else) can be resolved by
        # name below, exactly like any Rocky/EPEL/CRB package. Discovered
        # necessary while building cutefish-framework.spec (Task 3), the
        # first spec in this plan whose BuildRequires crosses into another
        # of our own components rather than only Rocky/EPEL/CRB. createrepo_c
        # is already baked into the image (Containerfile.rpmbuild) for
        # exactly this purpose.
        if compgen -G "/work/repo-staging/x86_64/*.rpm" > /dev/null; then
            echo "==> Indexing /work/repo-staging/x86_64 as a scratch dnf repo"
            createrepo_c --quiet /work/repo-staging/x86_64
            cat > /etc/yum.repos.d/repo-staging.repo <<REPOEOF
[repo-staging]
name=Cutefish-EL local build staging (scratch, this build only)
baseurl=file:///work/repo-staging/x86_64
enabled=1
gpgcheck=0
REPOEOF
            dnf -y makecache --disablerepo="*" --enablerepo=repo-staging
        fi

        echo "==> Resolving real BuildRequires for ${spec}"
        buildreqs="$(rpmspec -q --buildrequires "${spec}" | awk "{print \$1}")"
        if [[ -n "${buildreqs}" ]]; then
            dnf -y install ${buildreqs}
        else
            echo "==> Spec declares no BuildRequires."
        fi

        echo "==> Running rpmbuild -ba ${spec}"
        rpmbuild -ba \
            --define "_topdir ${HOME}/rpmbuild" \
            --define "_sourcedir /work/sources-cache" \
            "${spec}"

        echo "==> Copying built RPMs/SRPMs to /work/repo-staging"
        mkdir -p /work/repo-staging
        if [[ -d "${HOME}/rpmbuild/RPMS" ]]; then
            cp -av "${HOME}/rpmbuild/RPMS/." /work/repo-staging/
        fi
        if [[ -d "${HOME}/rpmbuild/SRPMS" ]]; then
            mkdir -p /work/repo-staging/SRPMS
            cp -av "${HOME}/rpmbuild/SRPMS/." /work/repo-staging/SRPMS/
        fi
    '

echo "==> Done. Staged RPMs under ${REPO_STAGING}"
