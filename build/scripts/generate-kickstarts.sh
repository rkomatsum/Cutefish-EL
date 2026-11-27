#!/usr/bin/env bash
# generate-kickstarts.sh
#
# Task 6 of the Plan 3 ISO/kickstart work: generates the four Anaconda
# kickstart files from the single package manifest Task 1 created
# (build/manifests/cutefish-el-packages.txt), varying only the two
# documented axes:
#
#   - unattended ("automatica") vs. interactive ("interactiva")
#   - with vs. without Google Chrome in %packages ("-chrome" suffix)
#
# All four files share one template (header + %packages + %post) so the
# four outputs can never drift from each other except along those two
# axes. Task 7's build-iso.sh copies these onto the ISO under /ks/ and
# references them from the GRUB menu entries it writes.
#
# Usage: build/scripts/generate-kickstarts.sh
# Run from anywhere; paths are resolved relative to this script's location
# except for the configurable ISO work directory below.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="${SCRIPT_DIR}/../manifests/cutefish-el-packages.txt"

# ISO work directory -- same CUTEFISH_EL_ISO_WORK env var and default as
# download-and-verify-iso.sh (Task 5), kept outside this (Nextcloud-synced)
# project tree since the generated kickstarts are a build output, not
# source:
#   ${XDG_CACHE_HOME:-$HOME/.cache}/cutefish-el/iso-work
ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
KS_DIR="${ISO_WORK}/ks"
mkdir -p "${KS_DIR}"

if [[ ! -f "${MANIFEST}" ]]; then
    echo "FATAL: package manifest not found: ${MANIFEST}" >&2
    exit 1
fi

echo "==> Kickstart output directory: ${KS_DIR}"
echo "==> Reading package manifest: ${MANIFEST}"

# Common header: graphical install, security defaults, and the embedded
# repo pointing at the CutefishEL repo baked onto the ISO (Global
# Constraints). Identical in all four kickstarts.
#
# `graphical` here (not `text`): the installer runtime on the vendored
# Rocky 10.3 Minimal ISO already ships everything the GTK Anaconda UI needs
# (gnome-kiosk/mutter as the Wayland compositor, libgtk-3, the
# pyanaconda.ui.gui modules -- confirmed by extracting images/install.img
# and inspecting it directly) and the installation system's type defaults
# to BOOT_ISO (enabling the compositor) for a normal ISO/kickstart boot, so
# no larger base ISO or bigger image is needed for this. An earlier version
# of this header used `text`, carried over unreviewed from the project's
# compile-ability spike (which only needed a fast, scriptable VM install,
# not a human-facing one); real-world testing of the shipped installer
# showed that choice should have been revisited before release.
HEADER="$(cat <<'EOF'
#version=RHEL10
graphical
repo --name=cutefish-el --baseurl=file:///run/install/repo/CutefishEL --cost=100
selinux --enforcing
firewall --enabled
EOF
)"

# Automatica-only block: unattended language/keyboard/timezone/root
# password/partitioning/network/reboot, inserted immediately after the
# header -- present ONLY in automatica.cfg / automatica-chrome.cfg, exactly
# as validated in the spike's ks-test.cfg. interactiva.cfg /
# interactiva-chrome.cfg omit all nine of these lines entirely, leaving
# language, disk, user and network to Anaconda's normal interactive
# screens (software selection and security settings are already
# pre-resolved by %packages / selinux / firewall above).
AUTOMATICA_BLOCK="$(cat <<'EOF'
lang en_US.UTF-8
keyboard us
timezone America/New_York --utc
rootpw --plaintext cutefish
zerombr
clearpart --all --initlabel
autopart
network --bootproto=dhcp --activate
reboot
EOF
)"

# %post: enable graphical boot and brand /etc/os-release (Global
# Constraints). Identical in all four kickstarts.
POST="$(cat <<'EOF'
%post
systemctl enable sddm.service
systemctl set-default graphical.target
sed -i 's/^NAME=.*/NAME="Cutefish-EL"/' /etc/os-release
sed -i 's/^PRETTY_NAME=.*/PRETTY_NAME="Cutefish-EL 10.3"/' /etc/os-release
%end
EOF
)"

# generate OUT_FILE AUTOMATICA[yes|no] CHROME[yes|no]
generate() {
    local out_file="$1" automatica="$2" chrome="$3"

    {
        printf '%s\n' "${HEADER}"
        if [[ "${automatica}" == "yes" ]]; then
            printf '%s\n' "${AUTOMATICA_BLOCK}"
        fi
        printf '\n'
        printf '%s\n' '%packages'
        printf '%s\n' '@core'
        # `$a\` appends a newline only if the manifest's last line lacks
        # one, so the google-chrome-stable line below can never be glued
        # onto the last package name (deferred Task 6 minor).
        sed -e '$a\' "${MANIFEST}"
        if [[ "${chrome}" == "yes" ]]; then
            printf '%s\n' 'google-chrome-stable'
        fi
        printf '%s\n' '%end'
        printf '\n'
        printf '%s\n' "${POST}"
    } > "${out_file}"

    echo "==> wrote ${out_file}"
}

generate "${KS_DIR}/automatica.cfg"         yes no
generate "${KS_DIR}/automatica-chrome.cfg"  yes yes
generate "${KS_DIR}/interactiva.cfg"        no  no
generate "${KS_DIR}/interactiva-chrome.cfg" no  yes

echo "==> Generated 4 kickstart files under ${KS_DIR}"
