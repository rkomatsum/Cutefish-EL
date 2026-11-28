# Plan 4: ISO Live basada en Rocky 10 Workstation — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace Plan 3's Minimal-ISO kickstart pipeline with a single
Cutefish-EL Live ISO derived from Rocky 10.3 Workstation: boot straight
into a working Cutefish desktop (not GNOME), with "Instalar en el disco
duro" (liveinst) as the only install path, creating a real user account
through Anaconda's normal interactive flow.

**Architecture:** Extract the Workstation ISO's `LiveOS/squashfs.img`,
swap GNOME/GDM for the already-built, signed Cutefish-EL package set +
SDDM + Google Chrome via `dnf --installroot` in a throwaway chroot,
adapt the live-session boot script (`livesys-gnome` → `livesys-cutefish`)
so the live desktop autologs into Cutefish instead of GNOME, repack the
squashfs, and remaster the ISO with `xorriso` (rebranded volume
label/text, same hard-fail checksum discipline Plan 3 established).

**Tech Stack:** bash, podman (`cutefish-el-rpmbuild:latest` container,
already built in Plan 1), dnf/rpm, squashfs-tools (`unsquashfs`/
`mksquashfs`), xorriso, qemu-system-x86_64 (BIOS + OVMF/UEFI testing).

**Spec:** `Diseno-Plan4-Live-ISO.md` (this plan's design doc — read it
first; it has the full rationale and the investigation that grounds
every value below).

## Global Constraints

- Base ISO, pinned exactly (never `-latest.iso`):
  `Rocky-10.3-Workstation-x86_64-20261112.0.iso`, SHA-256
  `6dc830628ebad69db65aa67b3eb3c3e249656186281933bed6936ae7c3b5a589`,
  size `1724100608` bytes. Download URL base:
  `https://download.rockylinux.org/pub/rocky/10.3/live/x86_64/`.
  Rocky-10 GPG key fingerprint (same key as Plan 3):
  `FC22 6859 C086 0BF0 DDB9 5B08 5B10 6C73 6FED FC85`.
- `${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-$HOME/.cache}/cutefish-el/iso-work}`
  is where every large/disposable artifact lives (base ISO, extracted
  squashfs tree, repacked squashfs, output ISO, qcow2 test disks) — same
  convention Plan 3 used, kept outside the Nextcloud-synced project tree.
- Package set to install: exactly
  `build/manifests/cutefish-el-packages.txt` (unchanged from Plans 1-3)
  plus `google-chrome-stable` — all resolved from the already-signed
  CutefishEL repo + the already-vendored AppStream/CRB/EPEL runtime
  closure, no new RPM building or vendoring in this plan.
- GNOME removal set: computed and written down in
  `build/manifests/gnome-removal-set.txt` by Task 2 — never hand-typed
  into a later task. Every entry must be confirmed (via
  `dnf repoquery --installroot --whatrequires`) to have no remaining
  requirer outside the removal set itself before it's added to that
  file.
- SDDM is the only display manager, live and installed — `gdm` is
  removed with the rest of the GNOME set, never kept. `sddm` comes from
  the existing CutefishEL package manifest (already lists `sddm`).
- Live-session autologin is configured through SDDM's own mechanism
  (`/etc/sddm.conf.d/`), targeting the Wayland session shipped by
  `cutefish-core`: `/usr/share/wayland-sessions/cutefish-wayland.desktop`.
- Branding (same strings as Plan 3's kickstart `%post`, now applied by
  directly editing `/etc/os-release` inside the chroot instead of a
  kickstart post-script):
  `NAME="Cutefish-EL"`, `PRETTY_NAME="Cutefish-EL 10.3"`.
- ISO volume label (decided, must appear in exactly two places and they
  must match): the ISO9660 volume ID set by `xorriso -volid`, AND the
  `root=live:CDLABEL=...` kernel argument on all three entries of
  `boot/grub2/grub.cfg` — both set to `Rocky-10-3-Cutefish-Edition`.
  `/EFI/BOOT/grub.cfg` and `/EFI/rocky/grub.cfg` are untouched 111-byte
  stubs that `configfile` into `boot/grub2/grub.cfg` — there is no
  second copy to keep in sync (unlike Plan 3's Minimal ISO).
- `images/`-equivalent boot-critical files (kernel, initrd, bootloader
  binaries under `/boot`, `/EFI`) are never touched except the one
  `grub.cfg` edit above — verified by re-hashing everything else
  untouched before/after, same hard-fail discipline as
  `build-iso.sh` in Plan 3.
- No kickstart-driven unattended install path ships to the end user —
  confirmed, user-decided (see design doc, Objetivos). A kickstart MAY
  be used internally, purely as test-harness automation to drive
  `liveinst` non-interactively in QEMU (passed as an extra boot
  parameter the test script adds itself, never baked into the shipped
  ISO's own GRUB menu).
- Plan 3's Minimal-ISO-specific scripts
  (`generate-kickstarts.sh`, `build-iso.sh`, `build-iso-all.sh`,
  `test-boot-iso.sh`, `test-boot-uefi.sh`, `test-second-boot.sh`) are
  deleted from the working tree in the last task — they stay in git
  history, not in `build/scripts/`.

## Review Focus

- A GNOME package surviving the swap under a different name (e.g. a
  `-libs`/`-common` split package not matching the `gnome-*`/`gdm`
  prefix search) — Task 2's `whatrequires` pass is grep-pattern-based
  first, so a reviewer should spot-check the final installed package
  list for any lingering `gnome`/`gdm`/`gtk3`-only-for-gnome-shell
  leftovers, not just trust the removal-set file blindly.
- The live desktop silently falling back to a text console or black
  screen because SDDM's autologin session name doesn't exactly match
  the installed `.desktop` file's basename — this class of "two values
  must match" bug has bitten this project twice already (Plan 3's GRUB
  default index, UEFI ESP partition).
- `liveinst` launching into a crash or a blank window because something
  it depends on (a GNOME-only library, `gnome-initial-setup` itself)
  got removed along with GNOME — Task 2's dependency check should catch
  this, but Task 7's boot test is what actually proves it.
- The rebuilt `squashfs.img` growing enough to no longer fit the
  original `boot/grub2/grub.cfg`'s or `.treeinfo`-equivalent assumptions
  about image size/placement — verify the final ISO actually boots,
  don't just assume a bigger squashfs "just works."
- Google Chrome silently missing from the live session's app grid but
  present after install (or vice versa) — confirm presence in both the
  live squashfs and the post-install disk, not just one.

---

### Task 1: Pin and verify the Rocky 10.3 Workstation base ISO

**Files:**
- Modify: `build/scripts/download-and-verify-iso.sh` (repoint it at the
  Workstation Live ISO; it already has the dual-SHA-256 + GPG-fingerprint
  verification logic from Plan 3, only the pinned constants change)
- Test: run the script itself (it's the verification)

**Interfaces:**
- Consumes: nothing new — same `CUTEFISH_EL_ISO_WORK` convention
- Produces: `${CUTEFISH_EL_ISO_WORK}/Rocky-10.3-Workstation-x86_64-20261112.0.iso`,
  verified present and correct, for Task 3 to read

- [ ] **Step 1: Update the pinned constants**

  Change `ISO_BASENAME`, the URL base path (`.../10.3/live/x86_64/`
  instead of `.../10.3/isos/x86_64/`), and the pinned SHA-256/size to
  the Global Constraints values above. Keep the rest of the script
  (dual checksum check: pinned + fresh `CHECKSUM`; GPG verification
  against a freshly-downloaded `RPM-GPG-KEY-Rocky-10` gated on the
  fingerprint) unchanged — it's base-ISO-agnostic already.

- [ ] **Step 2: Run it against the file already in `${CUTEFISH_EL_ISO_WORK}`**

  Run: `bash build/scripts/download-and-verify-iso.sh`
  Expected: the file `Rocky-10-Workstation-x86_64-latest.iso` already
  present there has the exact pinned SHA-256
  (`6dc830628ebad69db65aa67b3eb3c3e249656186281933bed6936ae7c3b5a589`,
  confirmed in this session already) — script should detect it, verify
  it, and (if the script's existing logic keys off basename) either
  accept it directly or you rename/re-fetch under the new pinned
  basename so later tasks have one unambiguous path to read. Either
  way, end state: `${CUTEFISH_EL_ISO_WORK}/Rocky-10.3-Workstation-x86_64-20261112.0.iso`
  exists and is verified.

- [ ] **Step 3: Commit**

  ```bash
  git add build/scripts/download-and-verify-iso.sh
  git commit -m "build: pin and verify Rocky 10.3 Workstation Live ISO for Plan 4"
  ```

---

### Task 2: Compute and verify the GNOME→Cutefish package removal set

**Files:**
- Create: `build/scripts/compute-gnome-removal-set.sh`
- Create (output of running it): `build/manifests/gnome-removal-set.txt`

**Interfaces:**
- Consumes: the verified base ISO from Task 1
- Produces: `build/manifests/gnome-removal-set.txt` (one package name
  per line, no comments — same format as `cutefish-el-packages.txt`),
  which Task 3 passes to `dnf remove` verbatim

- [ ] **Step 1: Extract `LiveOS/squashfs.img` and list installed packages**

  Using the `cutefish-el-rpmbuild:latest` container (same pattern as
  Plan 3's `install.img` inspection): `xorriso -osirrox` extract
  `/LiveOS/squashfs.img`, then `unsquashfs -no-xattrs` it into
  `${CUTEFISH_EL_ISO_WORK}/live-root/`. Query
  `rpm --dbpath live-root/usr/lib/sysimage/rpm -qa` for the full
  package list (1303 packages, confirmed in this session).

- [ ] **Step 2: Build the candidate removal list**

  Candidate = every package matching `^gnome-` or exactly `gdm` (33
  `gnome-*` packages + `gdm` itself, confirmed in this session — do not
  re-derive from scratch, this is the known starting set from the
  design doc's own investigation, but DO re-run the query live against
  this exact ISO rather than hand-copying the list, in case the exact
  package set has drifted).

- [ ] **Step 3: Verify no orphaned dependency**

  For each candidate package, run
  `dnf repoquery --installroot=live-root --whatrequires <pkg>` and
  confirm every requirer is ALSO in the candidate set (i.e. nothing
  outside the GNOME set depends on it). Anything that fails this check
  (a shared dependency something else also needs) is removed from the
  candidate list and logged with why, not silently dropped.

- [ ] **Step 4: Write `build/manifests/gnome-removal-set.txt`**

  One package name per line, sorted, no comments — the final, verified
  list from Step 3.

- [ ] **Step 5: Commit**

  ```bash
  git add build/scripts/compute-gnome-removal-set.sh build/manifests/gnome-removal-set.txt
  git commit -m "build: compute and verify the GNOME-to-Cutefish package removal set"
  ```

---

### Task 3: Build the customized live root filesystem

**Files:**
- Create: `build/scripts/build-live-rootfs.sh`

**Interfaces:**
- Consumes: `build/manifests/gnome-removal-set.txt` (Task 2),
  `build/manifests/cutefish-el-packages.txt` (Plans 1-3, unchanged),
  the signed CutefishEL repo + vendored AppStream/CRB/EPEL closure +
  Google Chrome RPM (all pre-existing, read-only in this task)
- Produces: `${CUTEFISH_EL_ISO_WORK}/live-root/` — a filesystem tree
  with GNOME/gdm removed and Cutefish+SDDM+Chrome installed, branding
  applied, ready for Task 4 to add live-session scripting to, and for
  Task 5 to repack into a new `squashfs.img`

- [ ] **Step 1: Remove the GNOME set**

  `dnf --installroot=live-root remove -y $(cat build/manifests/gnome-removal-set.txt)`.
  Hard-fail if the command exits nonzero, or if any package from the
  removal set is still present afterward (`rpm -q` each one, expect
  "not installed").

- [ ] **Step 2: Install the Cutefish set**

  `dnf --installroot=live-root install -y` the union of
  `build/manifests/cutefish-el-packages.txt` and
  `google-chrome-stable`, pointed at the CutefishEL repo + vendored
  AppStream/CRB/EPEL closure (same repo URLs/GPG setup
  `vendor-appstream-crb-runtime.sh` and `sign-repo.sh` already produce —
  read their existing repo-pointing logic from `test-cleanroom-install.sh`
  rather than re-inventing it). Hard-fail if any package in the set is
  missing afterward.

- [ ] **Step 3: Enable SDDM, confirm GDM is gone**

  `systemctl --root=live-root enable sddm.service`. Confirm
  `live-root/etc/systemd/system/display-manager.service` symlinks to
  `sddm.service`, and that `rpm -q gdm` against this root reports "not
  installed".

- [ ] **Step 4: Apply branding**

  Edit `live-root/etc/os-release`: `NAME="Cutefish-EL"`,
  `PRETTY_NAME="Cutefish-EL 10.3"` (same two `sed` substitutions Plan
  3's kickstart `%post` used).

- [ ] **Step 5: Commit**

  ```bash
  git add build/scripts/build-live-rootfs.sh
  git commit -m "build: swap the live rootfs from GNOME to Cutefish-EL"
  ```

---

### Task 4: Adapt the live-session boot script (livesys-cutefish)

**Files:**
- Create (inside `live-root`, written by `build-live-rootfs.sh` from
  Task 3 — extend that script rather than adding a second one): the
  file `live-root/usr/libexec/livesys/sessions.d/livesys-cutefish`
- Modify (same mechanism): `live-root/etc/sysconfig/livesys`

**Interfaces:**
- Consumes: `live-root/usr/libexec/livesys/sessions.d/livesys-gnome`
  (read as the reference to adapt from, not copied verbatim)
- Produces: a live session that autologs into Cutefish and shows the
  "Instalar en el disco duro" launcher, for Task 6/7 to boot-test

- [ ] **Step 1: Write `/etc/sysconfig/livesys`**

  Change the single line to `livesys_session="cutefish"`.

- [ ] **Step 2: Write `livesys-cutefish`**

  Start from `livesys-gnome`'s content (already read in full during
  design) and keep only:
  - the autologin setup, retargeted to SDDM: write
    `live-root/etc/sddm.conf.d/zz-cutefish-autologin.conf` with
    `[Autologin]` / `User=liveuser` /
    `Session=cutefish-wayland.desktop` (confirm this matches the
    exact fields SDDM's own config schema expects — check the `sddm`
    package's own example conf if the default `conf.d` format differs).
  - making `liveinst.desktop` visible: the same
    `sed -i -e 's/NoDisplay=true/NoDisplay=false/'` plus the
    `mv ... anaconda.desktop` Fedora/GNOME-Shell-dash compatibility
    step is GNOME-Shell-specific — confirm whether Cutefish's Artcraft
    Launcher discovers `.desktop` files by generic XDG rules (in which
    case the rename is unnecessary, just the `NoDisplay` flip) or needs
    its own equivalent step; decide based on how Artcraft Launcher
    actually enumerates apps (check its own source/config from Plan 2).
  - the polkit rule allowing `liveuser` to launch `liveinst` without
    re-authenticating (copy verbatim, it's desktop-agnostic).

  Drop: the `gnome-initial-setup`/`anaconda` spoke-suppression block,
  the GNOME Shell favorite-apps schema override, the Fedora/GNOME
  welcome-screen block — none of these apply without GNOME, and
  suppressing Anaconda's Network/Password/User spokes is explicitly
  NOT wanted here (Global Constraints: normal interactive user-account
  creation).

- [ ] **Step 3: Verify the script is syntactically valid and wired up**

  `bash -n live-root/usr/libexec/livesys/sessions.d/livesys-cutefish`.
  Confirm `livesys-main`'s existing sourcing logic
  (`. sessions.d/livesys-${livesys_session}`) will find it given the
  Step 1 change — no edit to `livesys-main` itself should be needed.

- [ ] **Step 4: Commit**

  ```bash
  git add build/scripts/build-live-rootfs.sh
  git commit -m "build: add livesys-cutefish live-session autologin/launcher script"
  ```

---

### Task 5: Repack the squashfs and remaster the ISO

**Files:**
- Create: `build/scripts/build-live-iso.sh`

**Interfaces:**
- Consumes: `live-root/` (Tasks 3-4), the verified base ISO (Task 1)
- Produces: `${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso`

- [ ] **Step 1: Repack the squashfs**

  `mksquashfs live-root squashfs.img -comp xz` (match the original's
  compression type — confirmed `xz` — and block size `1048576`, both
  read from the original `squashfs.img`'s own header in this session).
  Hard-fail if `unsquashfs -s` on the new file doesn't report the same
  compression/block size as the original.

- [ ] **Step 2: Patch `boot/grub2/grub.cfg`'s branding**

  Copy `boot/grub2/grub.cfg` out, replace every
  `CDLABEL=Rocky-10-3-Workstation` with
  `CDLABEL=Rocky-10-3-Cutefish-Edition`, and any human-visible menu
  title text that says "Rocky-Workstation-Live" with a Cutefish-EL
  equivalent (keep `--class fedora --class gnu-linux --class gnu --class os`
  untouched — cosmetic GRUB theming hints, not load-bearing). Hard-fail
  if the count of `CDLABEL=Rocky-10-3-Cutefish-Edition` afterward isn't
  exactly 3 (one per menu entry).

- [ ] **Step 3: Remaster with xorriso**

  Same recipe shape as Plan 3's `build-iso.sh`
  (`-indev <base ISO> -outdev <out ISO> -boot_image any replay -map
  <tree with the new squashfs.img and patched grub.cfg> / -volid
  Rocky-10-3-Cutefish-Edition -compliance no_emul_toc -commit`).
  Investigate during implementation whether this media's hybrid
  BIOS+UEFI+GPT boot image (confirmed present, same El-Torito/GPT style
  as the Minimal ISO) has the same "appended GPT ESP is an independent
  raw copy" trap Plan 3 hit — if `images/efiboot.img`-equivalent exists
  here, apply the same `-append_partition` re-derivation fix
  proactively rather than discovering it via a failed USB+UEFI test.

- [ ] **Step 4: Verify boot-critical files untouched, volume ID correct**

  Re-hash every file under `/boot` and `/EFI` except the one edited
  `grub.cfg` against the base ISO and assert byte-identical. Assert the
  output ISO's volume ID is exactly `Rocky-10-3-Cutefish-Edition`.

- [ ] **Step 5: Commit**

  ```bash
  git add build/scripts/build-live-iso.sh
  git commit -m "build: remaster the Cutefish-EL Live ISO with xorriso"
  ```

---

### Task 6: Build orchestrator

**Files:**
- Create: `build/scripts/build-live-iso-all.sh`

**Interfaces:**
- Consumes: Tasks 1, 2, 3/4, 5's scripts
- Produces: one command that runs the whole pipeline end to end

- [ ] **Step 1: Write the orchestrator**

  Thin wrapper calling, in order: `download-and-verify-iso.sh` →
  `compute-gnome-removal-set.sh` → `build-live-rootfs.sh` →
  `build-live-iso.sh`. Same style as Plan 3's `build-iso-all.sh` (no
  new logic, just sequencing with hard-fail on any step's nonzero
  exit).

- [ ] **Step 2: Run it end to end once**

  Run: `bash build/scripts/build-live-iso-all.sh`
  Expected: completes with the final ISO present at
  `${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso`.

- [ ] **Step 3: Commit**

  ```bash
  git add build/scripts/build-live-iso-all.sh
  git commit -m "build: add the Plan 4 end-to-end build orchestrator"
  ```

---

### Task 7: QEMU boot test — live desktop reaches Cutefish

**Files:**
- Create: `build/scripts/test-live-boot.sh`

**Interfaces:**
- Consumes: the final ISO (Task 6)
- Produces: pass/fail evidence (serial log + screendump), no lasting
  state

- [ ] **Step 1: Boot the ISO in QEMU (BIOS)**

  `-M pc -accel kvm -cpu host -vga virtio -monitor unix:...,server,nowait
  -serial file:... -cdrom <iso> -boot order=d` (same proven flags from
  Plan 3's test harnesses — `-vga virtio` is load-bearing here too,
  same reasoning as before: a real display device must exist for the
  compositor, and this is now also true for the already-running live
  desktop, not just an installer-spawned one).

- [ ] **Step 2: Wait a generous fixed budget, then screendump**

  Reuse the colour-count heuristic
  (`SCREEN_MIN_COLOURS=1000`, `near_black_pct <= 90`) from
  `test-second-boot.sh`/the fixed `test-boot-iso.sh` to confirm a real
  graphical screen rendered (not a blank/text console).

- [ ] **Step 3: Confirm no GNOME, confirm SDDM**

  Check the serial log for `Started sddm.service` and absence of any
  `gdm`/`gnome-shell` unit activation. (Exact marker strings: discover
  empirically from a real run rather than guessing — write them into
  the script's own header comment once confirmed, same documentation
  style as Plan 3's test scripts.)

- [ ] **Step 4: Commit**

  ```bash
  git add build/scripts/test-live-boot.sh
  git commit -m "test: verify the Live ISO boots to a graphical Cutefish desktop"
  ```

---

### Task 8: Full liveinst install + second-boot test

**Files:**
- Create: `build/scripts/test-live-install.sh`

**Interfaces:**
- Consumes: the final ISO (Task 6)
- Produces: an installed qcow2 disk + pass/fail evidence

- [ ] **Step 1: Drive `liveinst` to completion non-interactively, for testing only**

  Investigate the least invasive way to automate the normally-GUI
  `liveinst` flow for a repeatable test (candidates: a kickstart passed
  via an extra `inst.ks=` boot argument the test script itself appends
  at QEMU boot time — never baked into the shipped ISO's GRUB menu, see
  Global Constraints — that answers partitioning/user/network so the
  install completes unattended; or a scripted-input/VNC-driven approach
  if kickstart injection turns out not to apply cleanly to `liveinst`'s
  invocation path). Whichever approach, it must create a real user
  account (not skip that spoke), matching what a human would get.

- [ ] **Step 2: Verify the installed disk**

  Offline `guestfish` inspection (same technique as Plan 3): confirm no
  `gnome-*`/`gdm` packages present, `sddm` present and enabled,
  `google-chrome-stable` present, `/etc/os-release` branded correctly,
  the new user account exists, root is disabled by default (Anaconda's
  normal behavior, per Global Constraints).

- [ ] **Step 3: Second boot — reaches SDDM graphical greeter**

  Boot the installed disk directly (no `-cdrom`), same screendump +
  colour-heuristic technique as Plan 3's `test-second-boot.sh`, confirm
  a real graphical SDDM greeter renders.

- [ ] **Step 4: Commit**

  ```bash
  git add build/scripts/test-live-install.sh
  git commit -m "test: verify liveinst install and second boot to SDDM"
  ```

---

### Task 9: UEFI boot test

**Files:**
- Create: `build/scripts/test-live-boot-uefi.sh`

**Interfaces:**
- Consumes: the final ISO (Task 6), OVMF firmware
- Produces: pass/fail evidence

- [ ] **Step 1: Boot the ISO under OVMF**

  Same OVMF-detection and QEMU-flags pattern as Plan 3's
  `test-boot-uefi.sh` (`-M q35 -bios <OVMF_PATH> -vga virtio`), booting
  the live desktop (not an install) this time.

- [ ] **Step 2: Confirm the live desktop renders (reuse Task 7's heuristic)**

- [ ] **Step 3: Commit**

  ```bash
  git add build/scripts/test-live-boot-uefi.sh
  git commit -m "test: verify the Live ISO boots to Cutefish under UEFI/OVMF"
  ```

---

### Task 10: Retire Plan 3's pipeline, update docs

**Files:**
- Delete: `build/scripts/generate-kickstarts.sh`, `build/scripts/build-iso.sh`,
  `build/scripts/build-iso-all.sh`, `build/scripts/test-boot-iso.sh`,
  `build/scripts/test-boot-uefi.sh`, `build/scripts/test-second-boot.sh`
- Modify: `build/README.md`, `Estado.md`, `Estado.html`

**Interfaces:**
- Consumes: nothing (documentation/cleanup task, last in the plan)
- Produces: a working tree where only the Plan 4 pipeline exists

- [ ] **Step 1: Delete the retired scripts**

  `git rm` the six files listed above — they stay reachable in git
  history (commit `6e36391` and earlier), never regenerated going
  forward.

- [ ] **Step 2: Rewrite `build/README.md`**

  Replace the Plan 3 build/test instructions with the Plan 4 ones:
  `build-live-iso-all.sh` to build, `test-live-boot.sh` /
  `test-live-boot-uefi.sh` / `test-live-install.sh` to verify. Keep the
  existing disk-space-budget and KVM/OVMF/podman-requirements sections,
  updated for the new (likely larger) Live ISO size once Task 6
  actually measures it.

- [ ] **Step 3: Update `Estado.md` / `Estado.html`**

  Add a "Plan 4" section (same style as the existing Plan 1/2/3
  sections) summarizing what changed and why, superseding the Plan 3
  section's "pipeline actual" framing. Do not delete the Plan 3
  history — it stays as a record of what was tried and why it was
  replaced.

- [ ] **Step 4: Commit**

  ```bash
  git add -A
  git commit -m "build: retire the Plan 3 Minimal-ISO pipeline in favor of Plan 4's Live ISO"
  ```
