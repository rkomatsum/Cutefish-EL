# build/

Google Chrome (`google-chrome-stable`, vendored by `build/scripts/vendor-google-chrome.sh`) is distributed under Google's own proprietary Chrome EULA, not under this project's otherwise-FOSS licensing.

## Building and verifying the ISO

This is Plan 4's Live-ISO pipeline: Cutefish-EL ships as a remastered Rocky
Linux 10.3 **Workstation Live** ISO (volume label
`Rocky-10-3-Cutefish-Edition`) with GNOME swapped for the Cutefish desktop
inside the live `squashfs.img`. It replaces Plan 3's remastered *Minimal*
ISO + kickstart pipeline, which has been retired and removed from this
tree (it stays reachable in git history, commit `6e36391` and earlier).

### Run order

1. `build/scripts/build-all.sh` builds this project's own RPMs and vendors the EPEL closure and `artcraft-launcher` into `build/repo-staging/`. It also signs the repo and runs the clean-room install gate.
2. `build/scripts/build-live-iso-all.sh` builds the Live ISO end to end. It is a thin orchestrator — no logic of its own beyond sequencing, hard-failing on the first stage that fails:
   1. `vendor-google-chrome.sh` — vendors the pinned `google-chrome-stable` RPM into `build/repo-staging/`.
   2. `vendor-appstream-crb-runtime.sh` — vendors the baseos/appstream/crb runtime closure (pinned replay by default) into `build/repo-staging/`.
   3. `sign-repo.sh` — (re-)signs and indexes `build/repo-staging/`, so the RPMs the two vendor stages above just staged are covered by a valid signature too. This is a second run of the same script `build-all.sh` already runs after its own vendoring steps; see that script's header for why Chrome and the AppStream/CRB closure aren't vendored there and have to be vendored (and the repo re-signed) here instead.
   4. `download-and-verify-iso.sh` — downloads and cryptographically verifies the pinned Rocky Linux 10.3 Workstation Live base ISO.
   5. `compute-gnome-removal-set.sh` — unpacks the live root and computes the verified GNOME/gdm removal set.
   6. `build-live-rootfs.sh` — removes GNOME from the live root and layers in the Cutefish-EL desktop (Cutefish + SDDM + Chrome), using the `livesys-cutefish` session script. This is the step whose `dnf install google-chrome-stable` needs stages 1-3 above to have already run.
   7. `build-live-iso.sh` — repacks `LiveOS/squashfs.img`, patches branding, and remasters the final ISO with `xorriso`.

   Output: `${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso`.
3. Optional verification, in this order. Each needs the previous build step's output:
   1. `build/scripts/test-live-boot.sh` boots the final ISO under BIOS (QEMU/KVM) and proves, with real evidence (screendump colour-count heuristic plus a serial-console variant), that it reaches a working graphical Cutefish desktop (SDDM autologin into the `liveuser` account) — not GNOME, and not a stalled/text boot.
   2. `build/scripts/test-live-boot-uefi.sh` repeats the same check under UEFI/OVMF firmware instead of BIOS.
   3. `build/scripts/test-live-install.sh` drives the real `liveinst` ("Instalar en el disco duro") install to completion, produces an installed qcow2 disk, verifies it offline, and boots it a second time to confirm SDDM renders. There is no kickstart path on this Live ISO — Anaconda rejects kickstart automation outright on Live media, so installing is always interactive from the live desktop, with a real user account created during setup.

   None of these three test scripts take arguments.

### Refreshing the AppStream/CRB closure

`build-live-iso-all.sh` replays the pinned lock-file `build/manifests/appstream-crb-vendor.expected.txt` (via `vendor-appstream-crb-runtime.sh`, its second stage — see "Run order" above). If Rocky's mirrors have moved past a pinned build, the replay fails on purpose. In that case, run `build/scripts/vendor-appstream-crb-runtime.sh --refresh`, review the lock-file diff and commit it. `--refresh` is safe to re-run as often as needed. It moves the previous closure out of staging before resolving, deletes RPMs that are no longer needed, and verifies that staging matches the new lock-file. You no longer need to delete previously vendored RPMs by hand.

`vendor-google-chrome.sh` (`build-live-iso-all.sh`'s first stage) only downloads Chrome if the pinned build is not already staged. Google's URL always serves the current stable build. Re-pinning to a new build is a deliberate change to the script.

### Disk space (`CUTEFISH_EL_ISO_WORK`)

Large disposable artifacts go in `CUTEFISH_EL_ISO_WORK`, which defaults to `${XDG_CACHE_HOME:-~/.cache}/cutefish-el/iso-work`. It sits outside this Nextcloud-synced tree on purpose. Approximate sizes, measured against a real build (as of Task 6/7's runs):

| Item | Size |
|---|---|
| Base Rocky 10.3 Workstation Live ISO | ~1.7 GB |
| Unpacked/customized live root (`live-root/`) | ~4.9 GB |
| Remastering tree with the repacked squashfs (`live-iso-tree/`) | ~1.7 GB |
| Output ISO (`out/Cutefish-EL-10.3-Live-x86_64.iso`) | ~1.9 GB (1,947,461,632 bytes measured) |
| Installed test disk from `test-live-install.sh` (`disks/*.qcow2`) | ~5.5 GB, grows further once the real install completes |

Plan for about 20 GB free. `build/repo-staging/` itself is about 0.9 GB inside this tree.

### Accounts and SELinux on installed systems

There is no kickstart path and no default root password: every install goes through the real, interactive `liveinst` installer, and the installing user creates their own account during setup. SELinux ships in permissive mode, both on the live medium and on anything installed from it — the live root is built with rootless `podman`, which cannot set real `security.selinux` file labels, and forcing "enforcing" without those real labels hangs the installed system at boot (verified directly, not assumed). Getting to a real "enforcing" install requires a build-architecture change (a rootful labeling step) that is out of Plan 4's scope; see `Estado.md`'s Plan 4 section for the full root-cause history.

### Host requirements for the verification scripts

- `/dev/kvm` must be usable by the invoking user. The scripts use `-accel kvm -cpu host`, because QEMU's default CPU is too old for Rocky 10.
- `qemu-system-x86_64`, `qemu-img`, `podman` and `python3` must be installed, plus the local `cutefish-el-rpmbuild:latest` image built from `build/Containerfile.rpmbuild`. Every build script also uses this image.
- `test-live-boot-uefi.sh` needs an OVMF firmware package, for example `ovmf` on Debian/Ubuntu or `edk2-ovmf` on Fedora/RHEL.
- `test-live-install.sh` additionally needs `libguestfs-tools-c` (`guestfish`) to inspect the installed disk offline; it installs this itself inside the build container if it is missing, so no host-side action is normally required.
