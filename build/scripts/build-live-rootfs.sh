#!/usr/bin/env bash
# build-live-rootfs.sh
#
# Task 3 of the Plan 4 Live-ISO work: swaps the live rootfs extracted by
# Task 2 (compute-gnome-removal-set.sh) from GNOME to Cutefish-EL.
# Task 4 extends it: writes the Cutefish live-session boot script
# (livesys-cutefish) and retargets /etc/sysconfig/livesys at it.
#
# Consumes (all pre-existing, read-only to this script):
#   - build/manifests/gnome-removal-set.txt    (Task 2's verified removal set)
#   - build/manifests/cutefish-el-packages.txt (Plans 1-3, unchanged)
#   - build/cutefish-el.repo + build/gpg/cutefish-el-release.asc +
#     build/repo-staging/ -- the already-signed, already-indexed CutefishEL
#     repo (sign-repo.sh) which already contains this project's own RPMs,
#     the vendored AppStream/CRB closure (vendor-appstream-crb-runtime.sh),
#     the vendored EPEL-only closure (vendor-epel-runtime.sh), and the
#     vendored google-chrome-stable RPM (vendor-google-chrome.sh).
#   - live-root/usr/libexec/livesys/sessions.d/livesys-gnome -- the stock
#     GNOME live-session script, read as the reference livesys-cutefish is
#     adapted from (NOT copied verbatim; see the Task 4 step below for what
#     is kept and what is dropped).
#
# Produces: ${CUTEFISH_EL_ISO_WORK}/live-root/ -- GNOME/gdm removed,
# Cutefish-EL + SDDM + Chrome installed, SDDM enabled, branding applied,
# live-session autologin/installer-launcher scripting wired up via
# livesys-cutefish. Left in place (NOT repacked) for Task 5 to repack into
# a new squashfs.img.
#
# Repo-pointing approach (deliberately NOT re-invented -- copied from the
# already-proven pattern in test-cleanroom-install.sh / sign-repo.sh):
#   - `dnf --installroot=<root>` reads repo config from <root>/etc/
#     yum.repos.d/, not from the build container's own config (verified
#     empirically before writing this script). live-root already ships
#     Rocky's own baseos/appstream/extras repos (enabled by default) plus
#     crb (disabled by default); build/cutefish-el.repo is additionally
#     copied in, exactly mirroring test-cleanroom-install.sh's own
#     combination of "Rocky's real repos, still enabled" + "our signed repo,
#     added on top" -- NOT a disable-everything-but-ours transaction.
#   - The project's public GPG key is imported into live-root's own rpmdb
#     (`rpm --root=<root> --import`) before the install, same as
#     test-cleanroom-install.sh's `rpm --import` step.
#   - cutefish-el.repo's baseurl is file:///work/repo-staging, an absolute
#     path inside the build container -- it resolves correctly regardless
#     of --installroot because dnf repo URLs are not installroot-relative.
#   - The build-time repo file is removed from live-root again once the
#     install is done: its baseurl (file:///work/repo-staging) only exists
#     inside this build container, and would be a dead repo reference if
#     shipped on the live image.
#
# Usage: build/scripts/build-live-rootfs.sh
# Run from anywhere; paths are resolved relative to this script's location
# except for the configurable ISO work directory below.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
MANIFEST_DIR="${BUILD_DIR}/manifests"

# Same CUTEFISH_EL_ISO_WORK env var and default as Task 1/2's scripts.
ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"

IMAGE="cutefish-el-rpmbuild:latest"

GNOME_REMOVAL_SET="${MANIFEST_DIR}/gnome-removal-set.txt"
PACKAGES_MANIFEST="${MANIFEST_DIR}/cutefish-el-packages.txt"

if [[ ! -s "${GNOME_REMOVAL_SET}" ]]; then
    echo "FATAL: ${GNOME_REMOVAL_SET} not found (or empty)." >&2
    echo "       Run build/scripts/compute-gnome-removal-set.sh (Task 2) first." >&2
    exit 1
fi
if [[ ! -s "${PACKAGES_MANIFEST}" ]]; then
    echo "FATAL: ${PACKAGES_MANIFEST} not found (or empty)." >&2
    exit 1
fi
if [[ ! -f "${BUILD_DIR}/gpg/cutefish-el-release.asc" ]]; then
    echo "FATAL: ${BUILD_DIR}/gpg/cutefish-el-release.asc not found -- run build/scripts/sign-repo.sh first." >&2
    exit 1
fi
if [[ ! -f "${ISO_WORK}/live-root/usr/lib/sysimage/rpm/rpmdb.sqlite" ]]; then
    echo "FATAL: ${ISO_WORK}/live-root does not look like an extracted live rootfs (no rpmdb)." >&2
    echo "       Run build/scripts/compute-gnome-removal-set.sh (Task 2) first." >&2
    exit 1
fi

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Build directory (mounted at /work in the container): ${BUILD_DIR}"
echo "==> Swapping live-root from GNOME to Cutefish-EL inside ${IMAGE}"

podman run --rm \
    -v "${BUILD_DIR}:/work:Z" \
    -v "${ISO_WORK}:/iso-work:Z" \
    "${IMAGE}" \
    bash -euc '
        set -euo pipefail

        LIVE_ROOT=/iso-work/live-root

        echo "==> [Step 1/6] Removing the GNOME package set"
        mapfile -t removal_pkgs < <(grep -v "^[[:space:]]*$" /work/manifests/gnome-removal-set.txt)
        echo "    (${#removal_pkgs[@]} package(s) to remove)"
        dnf --installroot="${LIVE_ROOT}" remove -y "${removal_pkgs[@]}"

        echo "==> Verifying every removed package genuinely reports not installed"
        still_present=()
        for pkg in "${removal_pkgs[@]}"; do
            out="$(rpm --root="${LIVE_ROOT}" -q "${pkg}" 2>&1 || true)"
            if [[ "${out}" != *"is not installed"* ]]; then
                echo "    STILL PRESENT: ${pkg}: ${out}" >&2
                still_present+=( "${pkg}" )
            fi
        done
        if [[ ${#still_present[@]} -gt 0 ]]; then
            echo "FATAL: ${#still_present[@]} package(s) from the removal set are still present after dnf remove:" >&2
            printf "    %s\n" "${still_present[@]}" >&2
            exit 1
        fi
        echo "    OK: all ${#removal_pkgs[@]} removed package(s) report not installed"

        echo "==> [Step 2/6] Installing the Cutefish-EL set (cutefish-el-packages.txt + google-chrome-stable)"
        mapfile -t cutefish_pkgs < <(grep -v "^[[:space:]]*$" /work/manifests/cutefish-el-packages.txt)
        cutefish_pkgs+=( "google-chrome-stable" )
        echo "    (${#cutefish_pkgs[@]} package(s): ${cutefish_pkgs[*]})"

        echo "==> Importing the project public key into live-roots own rpmdb"
        rpm --root="${LIVE_ROOT}" --import /work/gpg/cutefish-el-release.asc

        # Pre-import the Google Linux signing key (the key the google-chrome-stable
        # postinstall would otherwise try to import). Its scriptlet attempts
        # this import mid-dnf-transaction, which fails on the rpmdb lock and
        # leaves the key missing (the key is already imported here, so
        # nothing is actually lost). NOTE (final-review fix, Minor finding
        # 9): pre-importing the key does NOT make the scriptlet own
        # NEED_KEYS detection see "already imported" and skip its nested
        # import -- that detection is itself broken and the nested import
        # always runs regardless, harmlessly failing on the rpmdb lock (see
        # the "note:" comment a few lines below this install, which already
        # documents this correctly). Importing here only guarantees the key
        # genuinely ends up present in live-root own rpmdb -- it does not
        # suppress the scriptlet own redundant attempt.
        # The key is the one embedded in the SHA-256-pinned Chrome RPM
        # (build/gpg/google-linux-signing-key.asc, fingerprint
        # EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796).
        # Added during Task 6 end-to-end testing, not in the Task 3 isolated review:
        # any fresh install of google-chrome-stable into this rpmdb triggers the nested import.
        echo "==> Importing the Google Linux signing key into live-root own rpmdb"
        rpm --root="${LIVE_ROOT}" --import /work/gpg/google-linux-signing-key.asc

        # final-review fix, Minor finding 17: this used to unconditionally
        # enable crb here, leaving it enabled on the shipped live/installed
        # image (stock Rocky ships crb disabled). Checked for real against
        # this exact build own dnf transaction history
        # (live-root/var/lib/dnf/history.sqlite, trans_item joined with
        # repo): the GNOME-removal transaction and the Cutefish-EL install
        # transaction below pull packages only from the "@System",
        # "appstream", and "cutefish-el" repoids -- zero items resolve from
        # "crb". Every package this transaction needs that would otherwise
        # have come from crb is already vendored into build/repo-staging/
        # (the "cutefish-el" repoid above) by vendor-appstream-crb-runtime.sh,
        # so live-root itself never needs its own crb enabled at install
        # time. crb is therefore intentionally left at Rocky own stock
        # default (disabled) on live-root -- not enabled here at all.
        echo "==> Leaving crb at its stock-default disabled state (verified unneeded for this transaction -- see comment above)"

        echo "==> Dropping in the CutefishEL repo pointing at the signed, vendored repo-staging"
        cp /work/cutefish-el.repo "${LIVE_ROOT}/etc/yum.repos.d/cutefish-el.repo"

        dnf --installroot="${LIVE_ROOT}" install -y "${cutefish_pkgs[@]}"
        # Expected on every clean build, not a regression: the google-chrome-stable scriptlet
        # prints "cannot create transaction lock" / "key 1 import failed" (its own redundant key
        # import, which fails on the rpmdb lock). The Google key is already imported above.
        echo "    (note: a transient rpm lock and key 1 import failed line from google-chrome-stable is expected; see comment above)"

        echo "==> Removing the build-time CutefishEL repo file (its baseurl only exists inside this build container)"
        rm -f "${LIVE_ROOT}/etc/yum.repos.d/cutefish-el.repo"

        echo "==> Verifying every package in the Cutefish-EL set is now installed"
        missing=()
        for pkg in "${cutefish_pkgs[@]}"; do
            if ! rpm --root="${LIVE_ROOT}" -q "${pkg}" >/dev/null 2>&1; then
                missing+=( "${pkg}" )
            fi
        done
        if [[ ${#missing[@]} -gt 0 ]]; then
            echo "FATAL: ${#missing[@]} package(s) from the Cutefish-EL set are missing after dnf install:" >&2
            printf "    %s\n" "${missing[@]}" >&2
            exit 1
        fi
        echo "    OK: all ${#cutefish_pkgs[@]} package(s) installed"

        # The google-chrome-stable RPM'"'"'s own %post scriptlet drops an
        # ENABLED /etc/yum.repos.d/google-chrome.repo pointing at Googles
        # real internet infrastructure. This is the one non-vendored,
        # non-signed-by-this-project repo config that would otherwise
        # survive into an entirely self-contained, offline image -- it
        # never breaks this tasks own functional requirements (the OS still
        # installs/boots fully offline; the repo is only ever consulted on
        # a future `dnf update`), but it is a real deviation from the
        # project'"'"'s "100% offline, fully vendored/signed" posture, so it is
        # disabled here, mirroring the cleanup already done for the
        # build-time cutefish-el.repo above.
        GOOGLE_CHROME_REPO="${LIVE_ROOT}/etc/yum.repos.d/google-chrome.repo"
        if [[ -f "${GOOGLE_CHROME_REPO}" ]]; then
            echo "==> Disabling the google-chrome.repo dropped in by google-chrome-stables own scriptlet"
            sed -i "s/^enabled=1/enabled=0/" "${GOOGLE_CHROME_REPO}"
            if ! grep -qxF "enabled=0" "${GOOGLE_CHROME_REPO}"; then
                echo "FATAL: ${GOOGLE_CHROME_REPO} does not read enabled=0 after the sed substitution:" >&2
                cat "${GOOGLE_CHROME_REPO}" >&2
                exit 1
            fi
            echo "    OK: google-chrome.repo now reads enabled=0"
        fi

        echo "==> [Step 3/6] Enabling SDDM, confirming GDM is gone"
        systemctl --root="${LIVE_ROOT}" enable sddm.service

        # Plain readlink (not -f): the symlink itself is an absolute path
        # ("/usr/lib/systemd/system/sddm.service", relative to live-root as
        # the eventual real root, NOT to this build containers own "/").
        # readlink -f would instead chase that absolute target against the
        # build containers own filesystem and silently report whatever (or
        # nothing) lives at /usr/lib/systemd/system/sddm.service there --
        # exactly the wrong thing to assert on.
        DM_LINK="${LIVE_ROOT}/etc/systemd/system/display-manager.service"
        DM_TARGET="$(readlink "${DM_LINK}")"
        EXPECTED_TARGET="/usr/lib/systemd/system/sddm.service"
        if [[ "${DM_TARGET}" != "${EXPECTED_TARGET}" ]]; then
            echo "FATAL: ${DM_LINK} does not point at sddm.service (got: ${DM_TARGET})" >&2
            exit 1
        fi
        echo "    OK: display-manager.service -> ${DM_TARGET}"

        # Defensive confirmation, NOT a fix for a bug found in live-root
        # itself (final-review correction, Minor finding 11): enabling
        # sddm.service alone does not make a system boot graphically --
        # that only wires up the display-manager, which is one dependency
        # OF graphical.target, not the default target itself, so this call
        # (mirroring Plan 3 old kickstart %post, which always paired
        # `systemctl enable sddm.service` with `systemctl set-default
        # graphical.target`) is kept here as belt-and-braces. But Task 8
        # round 2 (see commit 59a7bda and that task report) root-caused
        # the real "installed system boots to multi-user.target" bug to
        # Anaconda own `startup_utils.initialize_default_systemd_target()`
        # forcing multi-user.target in `--text` mode with no kickstart --
        # NOT to a missing `set-default` here. live-root own
        # default.target already resolved to graphical.target before this
        # call was ever added (confirmed directly, same investigation), so
        # this `set-default` is a no-op on every real build: it exists only
        # to make that already-correct state explicit and to keep failing
        # loudly (via the check right below) if it is ever NOT the case.
        # The actual Anaconda-side bug is compensated for only at the
        # test-script level (test-live-install.sh Step 1.5), since it is
        # specific to that script own required use of `--text` and does
        # not affect a real human using the product intended graphical
        # `liveinst` path. `systemctl --root=... set-default` only needs
        # the target unit file to exist under that root (no running
        # systemd instance required), the same as `enable` above, so this
        # remains safe to run at live-root build time.
        systemctl --root="${LIVE_ROOT}" set-default graphical.target

        DEFAULT_TARGET_LINK="${LIVE_ROOT}/etc/systemd/system/default.target"
        DEFAULT_TARGET_VALUE="$(readlink "${DEFAULT_TARGET_LINK}")"
        EXPECTED_DEFAULT_TARGET="/usr/lib/systemd/system/graphical.target"
        if [[ "${DEFAULT_TARGET_VALUE}" != "${EXPECTED_DEFAULT_TARGET}" ]]; then
            echo "FATAL: ${DEFAULT_TARGET_LINK} does not point at graphical.target (got: ${DEFAULT_TARGET_VALUE})" >&2
            exit 1
        fi
        echo "    OK: default.target -> ${DEFAULT_TARGET_VALUE}"

        GDM_CHECK="$(rpm --root="${LIVE_ROOT}" -q gdm 2>&1 || true)"
        if [[ "${GDM_CHECK}" != *"is not installed"* ]]; then
            echo "FATAL: gdm is still reported installed in live-root: ${GDM_CHECK}" >&2
            exit 1
        fi
        echo "    OK: gdm reports not installed"

        echo "==> [Step 4/6] Applying branding to /etc/os-release"
        sed -i "s/^NAME=.*/NAME=\"Cutefish-EL\"/" "${LIVE_ROOT}/etc/os-release"
        sed -i "s/^PRETTY_NAME=.*/PRETTY_NAME=\"Cutefish-EL 10.3\"/" "${LIVE_ROOT}/etc/os-release"

        if ! grep -qxF "NAME=\"Cutefish-EL\"" "${LIVE_ROOT}/etc/os-release"; then
            echo "FATAL: NAME= substitution did not take effect in ${LIVE_ROOT}/etc/os-release" >&2
            exit 1
        fi
        if ! grep -qxF "PRETTY_NAME=\"Cutefish-EL 10.3\"" "${LIVE_ROOT}/etc/os-release"; then
            echo "FATAL: PRETTY_NAME= substitution did not take effect in ${LIVE_ROOT}/etc/os-release" >&2
            exit 1
        fi
        echo "    OK: branding applied"
        echo "--- live-root etc/os-release ---"
        cat "${LIVE_ROOT}/etc/os-release"
        echo "--------------------------------"

        echo "==> [Step 5/6] Selecting the cutefish live session (etc/sysconfig/livesys)"
        cat > "${LIVE_ROOT}/etc/sysconfig/livesys" << FOE
# Session type for desktop environment livesys setup
livesys_session="cutefish"
FOE

        if ! grep -qxF "livesys_session=\"cutefish\"" "${LIVE_ROOT}/etc/sysconfig/livesys"; then
            echo "FATAL: etc/sysconfig/livesys does not read livesys_session=\"cutefish\" after the rewrite" >&2
            exit 1
        fi
        echo "    OK: etc/sysconfig/livesys now selects cutefish"

        echo "==> [Step 6/6] Writing the livesys-cutefish live-session script"
        SESSIONS_DIR="${LIVE_ROOT}/usr/libexec/livesys/sessions.d"
        cat > "${SESSIONS_DIR}/livesys-cutefish" << FOE
#!/usr/bin/sh
#
# live-cutefish: cutefish-specific setup for livesys
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Adapted from livesys-gnome. Kept: autologin (retargeted from gdm to
# sddm/cutefish-wayland), making the "Install to Hard Drive" launcher
# visible, and the polkit rule that lets liveuser run it without
# re-authenticating. Dropped (GNOME-Shell-specific, no Cutefish
# equivalent needed): the gnome-initial-setup/anaconda spoke-suppression
# block, the GNOME Shell favorite-apps schema override plus the
# liveinst-to-anaconda.desktop rename it required, and the Fedora/GNOME
# welcome-screen block. Anaconda interactive user-account creation is
# intentionally left enabled (not suppressed).

# Auto-login the live user into the Cutefish Wayland session
mkdir -p /etc/sddm.conf.d
cat > /etc/sddm.conf.d/zz-cutefish-autologin.conf << AUTOLOGIN
[Autologin]
User=liveuser
Session=cutefish-wayland.desktop
AUTOLOGIN

# Make the installer show up. Artcraft Launcher -- the only
# Cutefish-specific app with any enumeration logic of its own -- was
# inspected directly (its packaged .desktop entry and docs): it is a
# normal /usr/share/applications/*.desktop app with no separate
# manifest, so a plain NoDisplay flip is enough; the GNOME-Shell-dash
# rename-to-anaconda.desktop/favorite-apps trick has no Cutefish
# equivalent to adapt.
if [ -f /usr/share/applications/liveinst.desktop ]; then
  sed -i -e "s/NoDisplay=true/NoDisplay=false/" /usr/share/applications/liveinst.desktop
  # Warn rather than exit on a failed substitution: this script is
  # sourced into livesys-main'"'"'s single first-boot run (". sessions.d/
  # livesys-cutefish"), not executed as its own subprocess, so calling
  # exit here would abort the rest of first-boot setup -- hostname,
  # liveuser permissions, and the /.liveimg-configured marker -- instead
  # of just this one cosmetic step.
  if ! grep -qxF "NoDisplay=false" /usr/share/applications/liveinst.desktop; then
    echo "livesys-cutefish: WARNING: NoDisplay=false substitution did not take effect in liveinst.desktop (installer launcher may stay hidden)" >&2
  fi
fi

# Do not require authentication for starting the installer
cat > /usr/share/polkit-1/rules.d/20-livesys-cutefish.rules << POLKIT
polkit.addRule(function(action, subject) {
    if (!subject.local)
        return undefined;
    if (subject.user !== "liveuser")
        return undefined;
    if (action.id.indexOf("org.fedoraproject.pkexec.liveinst") !== 0)
        return undefined;
    return "yes";
});
POLKIT
FOE
        chmod 0755 "${SESSIONS_DIR}/livesys-cutefish"

        if [[ ! -x "${SESSIONS_DIR}/livesys-cutefish" ]]; then
            echo "FATAL: ${SESSIONS_DIR}/livesys-cutefish was not written or is not executable" >&2
            exit 1
        fi
        bash -n "${SESSIONS_DIR}/livesys-cutefish"
        echo "    OK: livesys-cutefish written and syntactically valid"

        # final-review fix, Important finding 6: nothing previously
        # asserted that the "Session=cutefish-wayland.desktop" value baked
        # into the autologin conf.d above actually matches a real
        # wayland-sessions .desktop file in live-root -- it happens to
        # today, but nothing would catch it silently breaking (e.g. a
        # future cutefish-compositor/cutefish-core packaging change
        # renaming or dropping that file). Same "assert both values that
        # must match actually match" discipline this project already uses
        # elsewhere (e.g. the CDLABEL checks in build-live-iso.sh).
        SESSION_DESKTOP_FILE="${LIVE_ROOT}/usr/share/wayland-sessions/cutefish-wayland.desktop"
        if [[ ! -f "${SESSION_DESKTOP_FILE}" ]]; then
            echo "FATAL: ${SESSION_DESKTOP_FILE} does not exist, but livesys-cutefish SDDM autologin conf.d hardcodes Session=cutefish-wayland.desktop -- autologin would silently fail to start a session on boot." >&2
            exit 1
        fi
        echo "    OK: ${SESSION_DESKTOP_FILE} exists, matching the autologin conf.d Session=cutefish-wayland.desktop"

        # Added during Task 7 end-to-end boot testing, not in the Task 3
        # isolated review: every dnf/rpm install above runs inside this
        # ROOTLESS podman container, which has no CAP_MAC_ADMIN, so none of
        # it could ever set a real security.selinux file context on
        # anything written into live-root (removed GNOME files aside, every
        # package installed or rewritten by Steps 1-6 above is affected).
        # live-root still ships SELINUX=enforcing (Rockys own default,
        # untouched by this script), so a real boot of the shipped ISO
        # tries to enforce a policy against files this build could never
        # actually label. Confirmed empirically (Task 7): this is fatal,
        # not cosmetic -- systemd (PID 1) fails to fix the SELinux security
        # context of every single /dev node, then "Failed to allocate
        # manager object: Permission denied" / "Freezing execution." a few
        # seconds into the real root, before SDDM or Cutefish ever start.
        # Also confirmed (Task 7): the stock, unmodified Rocky Live ISO
        # boots cleanly with SELinux enforcing on the same host/QEMU flags,
        # so this is specific to this builds inability to label files, not
        # a host/kernel/KVM incompatibility.
        #
        # FIRST FIX TRIED, CONFIRMED INSUFFICIENT (kept here as the record,
        # not as what this script does): dropping a /.autorelabel marker --
        # the standard mechanism selinux-autorelabel.service looks for on
        # every SELinux-enabled systemd boot, and what Anaconda itself
        # relies on for a fresh kickstart/interactive install -- does NOT
        # fix this on a LIVE image, confirmed by rebuilding with exactly
        # that marker and re-booting: the IDENTICAL crash still happens, at
        # the same point, because manager_new() (where PID 1 builds its own
        # internal state) fails and the kernel freezes BEFORE systemd ever
        # runs its generators -- and the autorelabel generator, which is
        # what would redirect default.target to selinux-autorelabel.target,
        # is itself one of those generators. The marker is never even
        # consulted. Even if it were: selinux-autorelabel ends by calling
        # `systemctl reboot`, which on a real live medium (squashfs lower +
        # tmpfs upper overlay) would discard every relabeled file the
        # instant the tmpfs is gone, and the squashfs still carries
        # /.autorelabel forever, since the lower layer is never written --
        # so even a successful relabel there could only ever reboot into
        # relabeling again, forever. That mechanism is for installed,
        # persistent disks (where the relabeled state survives the
        # reboot), not for a live images own boot.
        #
        # REAL FIX, verified by rebuilding with it and confirming a clean
        # boot all the way to a fully rendered, autologin-d Cutefish
        # desktop (screendump: 86076 distinct colours, 0% near-black; see
        # the Task 7 report): set SELINUX=permissive in live-roots own
        # /etc/selinux/config. Permissive still loads the policy and logs
        # denials (closer to "SELinux is on" than fully disabling it would
        # be), but does not block anything, so the mislabelled-by-this-
        # rootless-build files this image inevitably ships can no longer
        # freeze PID 1. This only changes what the LIVE medium itself
        # boots with; it says nothing about the separately-built installed
        # system (Task 8s concern -- see the Task 7 report for why that
        # is expected to differ).
        echo "==> [Task 7 fix] Setting SELINUX=permissive in live-root (this rootless-podman build cannot set real SELinux file contexts; see comment above)"
        sed -i "s/^SELINUX=enforcing\$/SELINUX=permissive/" "${LIVE_ROOT}/etc/selinux/config"
        if ! grep -qxF "SELINUX=permissive" "${LIVE_ROOT}/etc/selinux/config"; then
            echo "FATAL: ${LIVE_ROOT}/etc/selinux/config does not read SELINUX=permissive after the rewrite" >&2
            cat "${LIVE_ROOT}/etc/selinux/config" >&2
            exit 1
        fi
        echo "    OK: ${LIVE_ROOT}/etc/selinux/config now reads SELINUX=permissive"

        # Added after a reviewer caught, with a direct citation of this
        # projects own design doc (Diseno-Plan4-Live-ISO.md), that the
        # SELINUX=permissive change above is not scoped to the live
        # session the way the comment above implies: Anaconadas own
        # InstallFromImageTask (pyanaconda/modules/payloads/payload/
        # live_image/installation.py, read directly out of this exact
        # live-root) copies the live image onto every installed system
        # with `rsync -pogAXtlHrDx` -- the "X" preserves xattrs, and nei-
        # ther that rsync nor its fixed exclude list touch
        # /etc/selinux/config -- so every Cutefish-EL system installed
        # via liveinst from this ISO would silently ship permissive
        # instead of Rockys normal enforcing, with nothing downstream
        # checking for it. That is a real security-posture regression on
        # the INSTALLED system, not just a live-session detail.
        #
        # Investigated (also read directly out of this live-root, not
        # assumed) whether labelling live-root correctly at build time
        # (Direction A: give the rootless-podman build real
        # CAP_MAC_ADMIN) is feasible instead of this workaround: setting
        # security.selinux xattrs requires the operation to happen in the
        # SAME (initial) user namespace libselinux/the kernel use to
        # resolve the running policy, not a namespaced one -- rootless
        # podmans whole model (an unprivileged user mapped to UID 0 only
        # inside its own user namespace) cannot satisfy that regardless of
        # which capabilities are added to the container, so there is no
        # cheap flag to flip here; the real fix would mean dropping
        # rootless podman for this one step (genuinely privileged podman,
        # or an equivalent real-root build step), which is a materially
        # different build architecture change, not a Task 7 fix. Deferred,
        # not attempted here.
        #
        # Direction B instead, and the one implemented: Anaconda already
        # has a standard, generic (not kickstart-dependent) way to force
        # the INSTALLED systems SELinux mode regardless of what the
        # install source ships, read directly out of
        # pyanaconda/modules/security/security.py,
        # pyanaconda/modules/security/installation.py and
        # pyanaconda/core/configuration/security.py in this live-root:
        #   - SecurityService.install_with_tasks() ALWAYS schedules
        #     ConfigureSELinuxTask(sysroot=..., selinux_mode=self.selinux)
        #     for every install, regardless of payload type (DNF or live
        #     image) -- the live-image install path is not special-cased
        #     out of it.
        #   - self.selinux defaults to SELinuxMode.DEFAULT (do nothing,
        #     leave whatever /etc/selinux/config the payload shipped), and
        #     is overridden either by a kickstart "selinux" command
        #     (pyanaconda/startup_utils.py sets it from a kickstart, which
        #     Plan 4 deliberately has none of) OR, independently of any
        #     kickstart, from this products own anaconda.conf
        #     [Security] selinux = <-1|0|1> value
        #     (pyanaconda/startup_utils.py, line ~638: "if
        #     conf.security.selinux != SELINUX_DEFAULT:
        #     security_proxy.SELinux = conf.security.selinux" -- read
        #     before any kickstart is even parsed).
        #   - When not DEFAULT, ConfigureSELinuxTask.run() explicitly
        #     rewrites the TARGET systems etc/selinux/config SELINUX= line
        #     to match -- overriding whatever got rsynced onto the target,
        #     unconditionally.
        #   - Separately (and already unconditional, no fix needed):
        #     pyanaconda/modules/boss/installation.py SetContextsTask
        #     already runs restorecon on every install (any payload type)
        #     against /boot, /dev, /etc, /lib64, /root, /usr/lib,
        #     /usr/lib64, and most of /var -- its own docstring says this
        #     exists precisely because "%post scripts... or Anaconda code
        #     ... dont do labelling correctly". /usr/lib/systemd/systemd
        #     (the real PID 1 binary on a modern systemd system) and
        #     /etc are both covered, which is what this project needs
        #     fixed for PID 1 itself to come up cleanly under enforcing.
        # Fix attempted: ship an Anaconda conf.d drop-in (a plain static
        # file in live-root, same "bake it into the squashfs" pattern as
        # every other live-session customisation here) setting
        # [Security] selinux = 1 (pykickstart.constants.SELINUX_ENFORCING).
        # This does not touch the live session own SELinux posture
        # (still permissive, as set above -- the live squashfs/tmpfs-
        # overlay session still cannot relabel itself the way a real
        # install can, see the /.autorelabel discussion above).
        #
        # CORRECTION (final-review fix, Important finding 3 -- this file
        # is CURRENTLY INERT on installs via this project liveinst
        # path, not a working fix): Task 8 round 2 (see commit 59a7bda and
        # that task report) proved this conf.d override has NO EFFECT on
        # a real `anaconda --liveinst --text` install. AnacondaConfiguration
        # .set_from_opts() (pyanaconda/core/configuration/anaconda_conf.py,
        # read directly out of this live-root) unconditionally resets
        # security.selinux back to -1 (SELINUX_DEFAULT) after every conf.d
        # file -- this one included -- has already been applied, UNLESS
        # `inst.selinux=`/`inst.noselinux` is present on the kernel command
        # line. This project install path never sets that kernel
        # argument (by design -- see the Task 8 report for why shipping it
        # today would also expose the separate, still-open file-labeling
        # gap and hang real installs second boot under genuine
        # enforcement), so on every install done through this project
        # actual `liveinst` path, this file is read, parsed, and then
        # silently overridden -- it changes nothing about the real
        # installed system SELinux mode (which stays permissive, set
        # through Anaconda own live-image rsync of live-root
        # /etc/selinux/config, not through this file).
        #
        # It is kept in the tree anyway, deliberately: it is the parked
        # half of a future fix once the underlying file-labeling gap is
        # closed by a real (rootful) build step -- at that point, a kernel
        # cmdline change alone would make this file start taking effect
        # with no other change needed here. Do not delete it, and do not
        # read its presence as evidence that installed systems come back
        # enforcing today -- they do not (see Estado.md Plan 4 section).
        echo "==> [Task 7 fix, round 2 -- CURRENTLY INERT on this project liveinst path, see comment above] Dropping an Anaconda conf.d override that would force the INSTALLED system back to SELinux enforcing if inst.selinux= were ever set on the kernel cmdline (it is not, today)"
        mkdir -p "${LIVE_ROOT}/etc/anaconda/conf.d"
        cat > "${LIVE_ROOT}/etc/anaconda/conf.d/90-cutefish-el-selinux-enforcing.conf" << EOF
# Cutefish-EL: WOULD force the INSTALLED system back to SELinux enforcing,
# regardless of what the live image itself ships in /etc/selinux/config --
# but see build/scripts/build-live-rootfs.sh comment above this file
# own generation step: this conf.d override is CURRENTLY INERT on installs
# done through this project own liveinst path.
# AnacondaConfiguration.set_from_opts() unconditionally resets
# security.selinux back to -1 after this file is applied, unless
# inst.selinux=/inst.noselinux is set on the kernel command line, which
# this project install path never does (see that comment, and the Task 8
# report, for the file-labeling gap that is why not). Parked here for when
# a future rootful build step closes that gap -- not a working fix today.
[Security]
selinux = 1
EOF
        if ! grep -qxF "selinux = 1" "${LIVE_ROOT}/etc/anaconda/conf.d/90-cutefish-el-selinux-enforcing.conf"; then
            echo "FATAL: 90-cutefish-el-selinux-enforcing.conf does not read selinux = 1 after being written" >&2
            exit 1
        fi
        echo "    OK: ${LIVE_ROOT}/etc/anaconda/conf.d/90-cutefish-el-selinux-enforcing.conf written (NOTE: this override is currently INERT on installs via this project liveinst path -- see the comment above)"
    '

echo "==> Done. live-root is now Cutefish-EL at ${ISO_WORK}/live-root"
