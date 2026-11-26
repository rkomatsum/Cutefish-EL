# build/

Google Chrome (`google-chrome-stable`, vendored by `build/scripts/vendor-google-chrome.sh`) is distributed under Google's own proprietary Chrome EULA, not under this project's otherwise-FOSS licensing.

## Building and verifying the ISO

### Run order

1. `build/scripts/build-all.sh` builds this project's own RPMs and vendors the EPEL closure and `artcraft-launcher` into `build/repo-staging/`. It also signs the repo and runs the clean-room install gate.
2. `build/scripts/build-iso-all.sh` vendors Google Chrome and the pinned AppStream/CRB closure, signs and indexes the repo, downloads and verifies the Rocky Linux 10.3 base ISO, generates the four kickstarts, and remasters the ISO into `${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-x86_64.iso`.
3. Optional verification, in this order. Each script needs the previous one's output:
   1. `build/scripts/test-boot-iso.sh` runs all four variants over BIOS. It does two full unattended installs and two Anaconda-hub smoke tests, then checks that only the Chrome install has Chrome. Expect a few hours.
   2. `build/scripts/test-boot-uefi.sh` runs one full unattended install (Automática) under UEFI/OVMF.
   3. `build/scripts/test-second-boot.sh` boots the disk installed in step 1 and checks packages, branding and the SDDM greeter.

### Refreshing the AppStream/CRB closure

`build-iso-all.sh` replays the pinned lock-file `build/manifests/appstream-crb-vendor.expected.txt`. If Rocky's mirrors have moved past a pinned build, the replay fails on purpose. In that case, run `build/scripts/vendor-appstream-crb-runtime.sh --refresh`, review the lock-file diff and commit it. `--refresh` is safe to re-run as often as needed. It moves the previous closure out of staging before resolving, deletes RPMs that are no longer needed, and verifies that staging matches the new lock-file. You no longer need to delete previously vendored RPMs by hand.

`vendor-google-chrome.sh` only downloads Chrome if the pinned build is not already staged. Google's URL always serves the current stable build. Re-pinning to a new build is a deliberate change to the script.

### Disk space (`CUTEFISH_EL_ISO_WORK`)

Large disposable artifacts go in `CUTEFISH_EL_ISO_WORK`, which defaults to `${XDG_CACHE_HOME:-~/.cache}/cutefish-el/iso-work`. It sits outside this Nextcloud-synced tree on purpose. Approximate sizes:

| Item | Size |
|---|---|
| Base Rocky ISO | ~1.6 GB |
| Extracted/assembled tree (`tree/`) | ~2.2 GB |
| Output ISO (`out/`) | ~2.2 GB |
| Each per-variant test ISO (`variants/`, one at a time, deleted after use) | ~2.2 GB |
| Two retained installed test disks (`disks/*.qcow2`) | ~3–3.5 GB each |

Plan for about 15 GB free. `build/repo-staging/` itself is about 0.9 GB inside this tree.

### Default root password (Automática installs)

The two Automática kickstarts set `rootpw --plaintext cutefish`. Root's password is `cutefish`, and no other user account is created. This is a known, deliberately simple default for personal or offline use. It is not hardened for public distribution. Anaconda also stores it in `/root/anaconda-ks.cfg` on every installed system. Change it after installing. The Interactiva entries, which are the boot-menu default, ask for the root password and user instead.

### Host requirements for the verification scripts

- `/dev/kvm` must be usable by the invoking user. The scripts use `-accel kvm -cpu host`, because QEMU's default CPU is too old for Rocky 10.
- `qemu-system-x86_64`, `qemu-img`, `podman` and `python3` must be installed, plus the local `cutefish-el-rpmbuild:latest` image built from `build/Containerfile.rpmbuild`. Every build script also uses this image.
- `test-boot-uefi.sh` needs an OVMF firmware package, for example `ovmf` on Debian/Ubuntu or `edk2-ovmf` on Fedora/RHEL.
