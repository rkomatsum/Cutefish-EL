# Plan 3 — Remaster de ISO y Kickstart — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the signed Cutefish-EL repo (built and clean-room-verified in Plans 1-2) into a real, bootable, installable ISO for x86_64: a remaster of Rocky Linux 10.3's `minimal.iso` that embeds the project's own repo (including a newly vendored AppStream/CRB runtime closure and an optional Google Chrome package), offers both an unattended and an interactive install path from the boot menu, and installs a system that boots straight to a graphical SDDM login by default.

**Architecture:** Five additions layered onto the existing signed repo and build pipeline, each reusing a pattern already proven in Plans 1-2: (1) a single machine-readable package manifest as the one source of truth for the top-level package set, replacing three independently-maintained lists; (2) `vendor-google-chrome.sh`, vendoring Google's pinned Chrome RPM the same way `vendor-artcraft-launcher.sh` vendors a third-party binary; (3) `vendor-appstream-crb-runtime.sh`, vendoring the AppStream/CRB runtime closure `minimal.iso` itself lacks, computed against a genuinely empty installroot (the only method that was verified in the spike to give the real, complete closure) and frozen into a committed lock-file; (4) `generate-kickstarts.sh`, producing four kickstart files (automática / automática+Chrome / interactiva / interactiva+Chrome) from the one package manifest; (5) `build-iso.sh`, which extracts `minimal.iso`, drops in the trimmed repo and the four kickstarts, edits both `grub.cfg` files to add four boot-menu entries (preserving the exact volume label the existing boot chain depends on), and remasters with `xorriso -boot_image any replay`. Verification is layered: an automated QEMU install for the two unattended variants, a boot-to-hub smoke test for the two interactive variants, a UEFI/OVMF boot check, and a second-boot check of the installed disk itself (not just a container `dnf install`).

**Tech Stack:** `xorriso`, QEMU/KVM (+ OVMF for UEFI), Podman (Rocky Linux 10.3 containers, reusing `cutefish-el-rpmbuild:latest`), `dnf`/`createrepo_c`/GnuPG (all already in use from Plans 1-2), Anaconda kickstart.

**Spec:** `/home/ricardo/Nextcloud/00-IA/Cutefish-EL/Diseno-Plan3-ISO-Kickstart.md` (design doc this plan implements, including its spike findings and the Google Chrome addition). Plans 1-2's artifacts this plan builds on: `build/cutefish-el.repo`, `build/gpg/cutefish-el-release.asc`, `build/repo-staging/`, `build/scripts/{sign-repo.sh,vendor-epel-runtime.sh,vendor-artcraft-launcher.sh,test-cleanroom-install.sh}`, `build/manifests/final-package-list.txt`.

## Scope Check

This plan covers one coherent subsystem: turning the already-built, already-signed repo into a bootable, installable ISO. It does not touch RPM building (Plan 1) or the repo's package contents beyond the two additions the design doc calls for (AppStream/CRB closure, Google Chrome). Each task produces an independently checkable artifact: a script whose real output is pasted as evidence, or a concrete file (manifest, kickstart, ISO).

## Global Constraints

- Base ISO, pinned exactly (re-verify before remastering, never assume the name is still current): `Rocky-10.3-20261113.0-x86_64-minimal.iso`, SHA-256 `878a3f92281d3eb91ca9d1a195794d47b5bce4e02a85f351c606709e98481cc4`, signed `CHECKSUM` verified against GPG key `RPM-GPG-KEY-Rocky-10` (fingerprint `FC22 6859 C086 0BF0 DDB9 5B08 5B10 6C73 6FED FC85`, UID "Release Engineering (Rocky Linux 10)") — **not** the generic `RPM-GPG-KEY-rockyofficial`.
- Every large, disposable artifact this plan's scripts produce (the downloaded base ISO, the extracted/remastered tree, the final ISO, QEMU disk images) goes **outside** the Nextcloud-synced project tree, exactly like `sign-repo.sh` already relocates the GPG private key. New env var `CUTEFISH_EL_ISO_WORK`, default `${XDG_CACHE_HOME:-$HOME/.cache}/cutefish-el/iso-work`. Every script below reads this var the same way `sign-repo.sh` reads `CUTEFISH_EL_GPG_HOME`.
- The ISO's volume label is `Rocky-10-3-x86_64-dvd` and **must never be changed**. Both `boot/grub2/grub.cfg` and `EFI/BOOT/grub.cfg` locate the install image via `search -l 'Rocky-10-3-x86_64-dvd'` and `inst.stage2=hd:LABEL=Rocky-10-3-x86_64-dvd`; changing the label without updating both breaks boot (reproduced in the spike: GRUB "no such device", then a dracut-initqueue timeout). Branding (below) is cosmetic text only and never touches the volid.
- Remaster recipe, exact order (reproduced and reconfirmed in the spike; reversed order fails): `xorriso -indev <minimal.iso> -outdev <out.iso> -boot_image any replay -map <tree> / -compliance no_emul_toc -commit`.
- Kickstarts reference the embedded repo as `repo --name=cutefish-el --baseurl=file:///run/install/repo/CutefishEL --cost=100`, and are placed on the ISO under `/ks/<name>.cfg`, referenced from GRUB as `inst.ks=cdrom:/ks/<name>.cfg` (both forms confirmed working in the spike's `ks-test.cfg` at ISO root — `/ks/` is this plan's own choice of subdirectory now that there are four files instead of one).
- AppStream/CRB closure computation method (the only one verified correct in the spike — two other methods under-counted real gaps): `dnf --installroot=<genuinely empty dir> --releasever=10 install -y --downloadonly --downloaddir=<dir> <names>`. Never compute this against an already-populated container (`cutefish-el-rpmbuild:latest`'s own rootfs already satisfies several of the needed runtime libs, which silently drops them from the result).
- The AppStream/CRB closure is a **frozen, committed lock-file** (`build/manifests/appstream-crb-vendor.expected.txt`, one NEVRA per line), not recomputed on every build. `vendor-appstream-crb-runtime.sh` defaults to replaying the exact pinned NEVRAs from that file; only an explicit `--refresh` flag re-runs the empty-installroot resolution and overwrites the lock-file. This mirrors `vendor-artcraft-launcher.sh`'s exact-pin philosophy, applied to a whole closure instead of one file.
- Single combined repo: the AppStream/CRB closure and Google Chrome are vendored into the same `build/repo-staging/` that already holds the Plans 1-2 content, re-indexed once by `sign-repo.sh`. The kickstart never declares more than one `repo` stanza.
- `comps.xml` (the base ISO's own `comps-Minimal.x86_64.xml`) is never touched or replaced by any task — confirmed unnecessary in the spike (`%packages` with `@core` plus explicit package names is sufficient), and it is also how Google Chrome's boot-menu-toggle mechanism was chosen over a comps-based checkbox (see below).
- Pipeline position: the new vendoring steps (Chrome, then AppStream/CRB) run **after** all Plan 1/2 build/vendor stages and **before** `sign-repo.sh` is re-run — they need to resolve against the already-built Cutefish/MacTahoe/EPEL/artcraft-launcher packages, exactly as already staged.
- Google Chrome, pinned exactly (this plan's own vendoring target, verified by downloading and inspecting the real RPM — not the URL the user originally suggested, which 404s because it uses the `.deb` naming convention): `https://dl.google.com/linux/direct/google-chrome-stable_current_x86_64.rpm`, SHA-256 `d1e2336969eb47d2a72ddb503bee1bb866ef6a7ea6fc8a955bc1e9792c97a4d8`, NVRA `google-chrome-stable-158.0.8127.88-1.x86_64`. License is Google's own EULA (`License: Multiple, see https://chrome.google.com/`), not FOSS like the rest of the repo — vendored anyway per the user's explicit decision; the plan's only obligation is to not hide that fact (note it where the repo's other licensing info lives, if any exists; otherwise a one-line `README` note under `build/` is enough). Extra runtime deps beyond what the AppStream/CRB closure already needs for the Cutefish stack, confirmed via `rpm -qp --requires` on the real downloaded file: `wget`, `xdg-utils`, `liberation-fonts`, `ca-certificates` (all baseos/appstream, resolved by the same closure script, not vendored separately).
- Google Chrome is **never** in the base package manifest or installed by default — it is only ever added via one of the two `*-chrome` kickstart variants, selected at the boot menu. No `comps.xml` group/checkbox is used for this (text-mode Anaconda, the only flow actually verified end to end, does not support interactive package-group selection reliably) — this was an explicit decision, not a default.
- Single source-of-truth package manifest: `build/manifests/cutefish-el-packages.txt`, one package name per line, no comments, no blank lines — exactly the 19 names `test-cleanroom-install.sh` already installs (`cutefish-toolkit cutefish-framework cutefish-core cutefish-compositor cutefish-filemanager cutefish-settings xdg-desktop-portal-cutefish cutefish-icons cutefish-wallpapers mactahoe-gtk-theme mactahoe-icon-theme sddm cutefish-el-defaults artcraft-launcher firefox cups cups-filters ghostscript hplip`). `test-cleanroom-install.sh`, `vendor-appstream-crb-runtime.sh`, and `generate-kickstarts.sh` all read this one file; none hand-maintains its own copy.
- Every kickstart variant (all four) sets `selinux --enforcing` and `firewall --enabled` unconditionally — not left to whatever the rest of the install leaves interactive or not.
- Every kickstart variant enables graphical boot by default via `%post`: `systemctl enable sddm.service` and `systemctl set-default graphical.target`. Installing the `sddm` package alone does not do this (confirmed: Anaconda leaves a fresh install on `multi-user.target` unless told otherwise).
- Branding (left open by the design doc; this plan's own call, flagged here for visibility): GRUB menu entries read `Instalar Cutefish-EL 10.3 (Automática)`, `Instalar Cutefish-EL 10.3 (Automática + Google Chrome)`, `Instalar Cutefish-EL 10.3 (Interactiva)`, `Instalar Cutefish-EL 10.3 (Interactiva + Google Chrome)`. Every kickstart's `%post` overwrites `/etc/os-release`'s `NAME=` and `PRETTY_NAME=` lines to `NAME="Cutefish-EL"` / `PRETTY_NAME="Cutefish-EL 10.3"`. The output ISO file is named `Cutefish-EL-10.3-x86_64.iso`.
- Unattended-variant credentials (left open by the design doc; this plan's own call, flagged here for visibility — **not** reviewed as a security-hardening decision): the two "automática" kickstarts set `rootpw --plaintext cutefish`, exactly the value already proven through a full real install in the spike. This project is a personal/offline-use respin, not software meant to be handed to untrusted third parties — if that assumption is wrong, this line is the one to revisit before shipping. The two "interactiva" kickstarts leave user/root setup to Anaconda's normal interactive screens, unchanged.
- All four kickstarts use `text` mode (the only flow actually verified end to end in the spike, including its "hub pauses only on a real `[!]`" behavior) — never `graphical` or `cmdline`.
- Size budget: base ISO 1.59 GB + current signed repo (~2.3 GB observed in the spike's end-to-end test, AppStream/CRB closure included) + Google Chrome (149 MB) + its few extra deps (a few MB) ≈ 2.5 GB, still comfortably inside the 4.7 GB single-layer DVD limit.
- All container-based work uses `cutefish-el-rpmbuild:latest` (already has Podman access to `baseos`/`appstream`/`crb`/`epel`); all QEMU boot tests use `-cpu host` (the default `qemu64` model fails Rocky 10's glibc x86-64-v2 baseline — reproduced in the spike as a kernel panic).

## Review Focus

1. **The AppStream/CRB closure script's name-filtering logic (telling "already ours" apart from "genuinely from baseos/appstream/crb") is new, untested code, not something the spike already ran as-is** — the spike's own closure computation never had to separate "redundant with what we already vendored" from "new," because it was a one-shot throwaway run. A bug here either silently duplicates RPMs already in the repo (harmless but wasteful) or, worse, silently drops a real dependency because its name happened to collide with something already staged. The task owning this script must show, with real pasted output, the exact count of packages kept vs. discarded and why.
2. **The interactive kickstart variants are never driven to a completed install by any task's automated test** (by design — Anaconda would otherwise block on input no test here provides) — only "reaches the hub with no `[!]`" is checked. A regression that only breaks something *after* that point (e.g., a `%post` typo) would ship undetected. The task report must say plainly that this is the known limit of that check, not imply full coverage.
3. **Two of the four kickstarts differ from the other two only by one extra line in `%packages` (Google Chrome)** — a generator bug that silently applies the Chrome line (or omits it) in the wrong file would ship a mismatched ISO where the boot menu's label lies about what it installs. The kickstart-generation task must diff all four generated files against each other and show, with real output, that the *only* difference between a base variant and its `+Chrome` sibling is that one line.
4. **Re-signing the repo after this plan's new vendoring steps (Task 4) must be re-verified, not assumed**, exactly the way a stale-repodata bug was found and fixed by hand during this plan's own design spike — a repeat of that bug here (new RPMs staged after the last `createrepo_c` run) would surface downstream as an "incorrect checksum" failure inside Anaconda, far from its real cause.
5. **The base ISO's own `.treeinfo` checksums for `eltorito.img`/`install.img`/`initrd.img`/`vmlinuz` stay valid only as long as this plan's scripts never touch those files** — a task that edits anything under `images/` (which none should) would silently invalidate `.treeinfo` without any task noticing until a real boot failure far downstream.

---

## Task 1: Manifiesto único de paquetes y refactor de `test-cleanroom-install.sh`

**Files:**
- Create: `build/manifests/cutefish-el-packages.txt`
- Modify: `build/scripts/test-cleanroom-install.sh` (its `PACKAGES=(...)` array)

**Interfaces:**
- Consumes: nothing (this is the root source of truth).
- Produces: `build/manifests/cutefish-el-packages.txt`, read by this task's own `test-cleanroom-install.sh` change, by Task 3's `vendor-appstream-crb-runtime.sh`, and by Task 6's `generate-kickstarts.sh`.

- [ ] **Step 1: Write `build/manifests/cutefish-el-packages.txt`**

One package name per line, no comments, no blank lines, exactly these 19 names in this order:
```
cutefish-toolkit
cutefish-framework
cutefish-core
cutefish-compositor
cutefish-filemanager
cutefish-settings
xdg-desktop-portal-cutefish
cutefish-icons
cutefish-wallpapers
mactahoe-gtk-theme
mactahoe-icon-theme
sddm
cutefish-el-defaults
artcraft-launcher
firefox
cups
cups-filters
ghostscript
hplip
```

- [ ] **Step 2: Refactor `test-cleanroom-install.sh` to read from it**

Replace the hardcoded `PACKAGES=( ... )` array with:
```bash
mapfile -t PACKAGES < "${BUILD_DIR}/manifests/cutefish-el-packages.txt"
```
Do not change anything else in the script.

- [ ] **Step 3: Verify nothing regressed**

Run: `bash build/scripts/test-cleanroom-install.sh`
Expected: identical outcome to before this change — exits 0, all 19 packages plus their resolved dependencies install clean-room with `gpgcheck=1`/`repo_gpgcheck=1`, no EPEL. Paste the real output's final line count/summary.

- [ ] **Step 4: Commit**

```bash
git add build/manifests/cutefish-el-packages.txt build/scripts/test-cleanroom-install.sh
git commit -m "build: single source-of-truth package manifest for Plan 3"
```

---

## Task 2: Vendorizar Google Chrome

**Files:**
- Create: `build/scripts/vendor-google-chrome.sh`

**Interfaces:**
- Consumes: nothing from other tasks (independent third-party binary, same shape as `vendor-artcraft-launcher.sh`).
- Produces: `google-chrome-stable-158.0.8127.88-1.x86_64.rpm` staged into `build/repo-staging/x86_64/`, re-signed once Task 4 re-runs `sign-repo.sh`. Consumed by Task 3 (as a seed name so its own dependency closure is computed) and by Task 6 (the two `*-chrome` kickstarts).

- [ ] **Step 1: Write `build/scripts/vendor-google-chrome.sh`**

Same defensive shape as `vendor-artcraft-launcher.sh` (real exit-code checks, hard-fail on any mismatch, no swallowed stderr):
- Download `https://dl.google.com/linux/direct/google-chrome-stable_current_x86_64.rpm` to a temp path under `build/repo-staging/x86_64/`.
- Verify its SHA-256 against the pinned value `d1e2336969eb47d2a72ddb503bee1bb866ef6a7ea6fc8a955bc1e9792c97a4d8` exactly — hard-fail (remove the downloaded file, non-zero exit, print both hashes) on any mismatch. Note in a comment that this URL always serves Google's current "stable" build, so a mismatch here is *expected* whenever Google ships a new release — the fix is a deliberate, explicit re-pin (update the hash and NVRA constants in this script), never a silent fallback to "whatever downloaded."
- Once verified, query the real NVRA via the same `podman run ... rpm -qp --qf '%{name}-%{version}-%{release}.%{arch}'` pattern `vendor-artcraft-launcher.sh` already uses (image `cutefish-el-rpmbuild:latest`), and rename the file to `<NVRA>.rpm`.
- No companion signature file exists for this download (unlike `artcraft-launcher`'s `.asc`) — skip that step entirely.

- [ ] **Step 2: Run it**

Run: `bash build/scripts/vendor-google-chrome.sh`
Expected: exits 0, `build/repo-staging/x86_64/google-chrome-stable-158.0.8127.88-1.x86_64.rpm` exists, checksum verified against the pinned value.

- [ ] **Step 3: Commit**

```bash
git add build/scripts/vendor-google-chrome.sh
git commit -m "build: vendor Google Chrome (pinned build) into the Cutefish-EL repo"
```

---

## Task 3: Vendorizar el cierre de AppStream/CRB (+ Chrome)

**Files:**
- Create: `build/scripts/vendor-appstream-crb-runtime.sh`
- Create: `build/manifests/appstream-crb-vendor.expected.txt` (generated, committed)
- Modify: `.gitignore` (add the new dnf-stderr log, same pattern as the EPEL one)

**Interfaces:**
- Consumes: `build/manifests/cutefish-el-packages.txt` (Task 1) as the base seed list, plus the literal name `google-chrome-stable` appended as a 20th seed (Task 2's vendored RPM must already be staged, so this name resolves locally).
- Produces: every baseos/appstream/crb package the full 20-seed set needs beyond what `minimal.iso`'s own embedded "Minimal" repo and the already-staged repo provide, downloaded into `build/repo-staging/{x86_64,noarch}/`, with the exact NEVRA list committed to `build/manifests/appstream-crb-vendor.expected.txt`.

- [ ] **Step 1: Write `build/scripts/vendor-appstream-crb-runtime.sh` with two modes**

Structure, mirroring `vendor-epel-runtime.sh`'s defensive style (real stderr capture to a log file under `build/manifests/`, hard-fail on any dnf failure signature, never silently accept a shorter-than-expected result):

**Default mode (no flags) — pinned replay:**
Read `build/manifests/appstream-crb-vendor.expected.txt` (if missing, print a clear message telling the caller to run with `--refresh` first, and exit non-zero). For each NEVRA line, run `dnf download --destdir=<tmp> <name>-<version>-<release>.<arch>` inside the `cutefish-el-rpmbuild:latest` container, hard-failing immediately if any single NEVRA is no longer available from baseos/appstream/crb (this is the intended, visible signal that Rocky's mirrors moved past a pinned build, and a deliberate `--refresh` is needed — never silently substitute a newer version). Move every downloaded file into `build/repo-staging/{x86_64,noarch}/` sorted by arch (same move-by-arch snippet as `vendor-epel-runtime.sh`).

**`--refresh` mode — recompute from scratch:**
1. Build the "local-origin name set": `rpm -qp --qf '%{name}\n' build/repo-staging/x86_64/*.rpm build/repo-staging/noarch/*.rpm 2>/dev/null | sort -u` (run inside the container, build/ mounted at /work as usual) — this is every package name already physically staged (Plans 1-2's own built RPMs, the EPEL closure, artcraft-launcher, and Task 2's just-vendored Chrome).
2. Seeds = the 19 lines of `cutefish-el-packages.txt` plus `google-chrome-stable` (20 names).
3. Enable `baseos`/`appstream`/`crb` (already on by default in the image) plus one throwaway local repo pointing `baseurl=file:///work/repo-staging` with `gpgcheck=0` (scratch resolution only — this is not the final signed repo check, that's Task 4) so the 20 seed names actually resolve.
4. Create a genuinely empty directory and run: `dnf --installroot=<that empty dir> --releasever=10 install -y --downloadonly --downloaddir=<another empty dir> <20 seed names>`. This is the one method the spike verified gives the real, complete closure — never substitute `dnf install --downloadonly` or `dnf download --resolve` run against the already-populated container image itself (both were tried in the spike and silently under-counted real gaps).
5. For every RPM landed in the download dir, get its name (`rpm -qp --qf '%{name}'`). If that name is in the local-origin set from step 1, discard the file (redundant — already staged from our own repo, keeping it would just duplicate bytes). Otherwise it is a genuine new baseos/appstream/crb package: keep it.
6. Write the kept files' NEVRAs (`rpm -qp --qf '%{name}-%{version}-%{release}.%{arch}\n'`), sorted, to `build/manifests/appstream-crb-vendor.expected.txt`, overwriting any previous content.
7. Move every kept file into `build/repo-staging/{x86_64,noarch}/` sorted by arch.
8. Print, to stdout, the total counts: how many RPMs were downloaded by the transaction, how many were discarded as already-ours, how many were kept as new (directly addresses Review Focus item 1).

- [ ] **Step 2: Run the refresh once, for real**

Run: `bash build/scripts/vendor-appstream-crb-runtime.sh --refresh`
Expected: exits 0. Paste the real kept/discarded/total counts from Step 1.8. Compare the kept count loosely against the spike's own finding (552 packages, ~540 MB, when the seed list was very similar) — a wildly different number (e.g. an order of magnitude off) is worth a second look before moving on, not a hard failure condition.

- [ ] **Step 3: Verify the default (pinned-replay) mode works against the lock-file it just wrote**

Run: `bash build/scripts/vendor-appstream-crb-runtime.sh` (no flags)
Expected: exits 0, re-downloads the exact same NEVRAs, no drift. This proves the two modes are consistent with each other, not just that `--refresh` alone works.

- [ ] **Step 4: Add the new dnf-stderr log to `.gitignore`**

Add a line next to the existing EPEL one:
```
# Log de stderr de dnf de vendor-appstream-crb-runtime.sh -- se regenera en cada corrida
build/manifests/appstream-crb-vendor.dnf-stderr.log
```

- [ ] **Step 5: Commit**

```bash
git add build/scripts/vendor-appstream-crb-runtime.sh build/manifests/appstream-crb-vendor.expected.txt .gitignore
git commit -m "build: vendor the AppStream/CRB runtime closure minimal.iso lacks, frozen as a lock-file"
```

---

## Task 4: Re-firmar e indexar el repo ampliado

**Files:**
- Modify: none (reuses `build/scripts/sign-repo.sh` as-is)

**Interfaces:**
- Consumes: `sign-repo.sh` (Plan 1), the now-larger `build/repo-staging/` from Tasks 2-3.
- Produces: a fully re-signed, re-indexed repo covering Plans 1-2's content plus Google Chrome and the AppStream/CRB closure.

- [ ] **Step 1: Re-run the existing signing script**

Run: `bash build/scripts/sign-repo.sh`
Expected: exits 0. Confirm with real pasted output of `rpm -K` (the script already runs this check internally) that the Chrome RPM and at least a sample of the newly vendored AppStream/CRB RPMs show a real signature, not `(none)`. Directly addresses Review Focus item 4 — this re-verifies against the real files on disk, not by assuming the earlier design-spike fix still applies.

- [ ] **Step 2: Commit**

```bash
git status
```
If `build/repo-staging/` shows as tracked changes (it should not — it's gitignored) or `build/gpg/cutefish-el-release.asc` changed, investigate before committing anything; otherwise there is nothing to commit for this task and that is expected (say so in the task report).

---

## Task 5: Descargar y verificar la ISO base de Rocky Linux 10.3

**Files:**
- Create: `build/scripts/download-and-verify-iso.sh`

**Interfaces:**
- Consumes: nothing from other tasks.
- Produces: a verified `Rocky-10.3-20261113.0-x86_64-minimal.iso` under `${CUTEFISH_EL_ISO_WORK}/`, consumed by Task 7's `build-iso.sh`.

- [ ] **Step 1: Write `build/scripts/download-and-verify-iso.sh`**

Resolve `CUTEFISH_EL_ISO_WORK` the same way `sign-repo.sh` resolves `CUTEFISH_EL_GPG_HOME` (env var, default `${XDG_CACHE_HOME:-$HOME/.cache}/cutefish-el/iso-work`), `mkdir -p` it. Download, into that directory:
- `https://download.rockylinux.org/pub/rocky/10.3/isos/x86_64/Rocky-10.3-20261113.0-x86_64-minimal.iso`
- the matching `CHECKSUM` and `CHECKSUM.asc` from the same directory
Verify, hard-failing on any mismatch with a clear message:
1. The downloaded ISO's SHA-256 equals both the pinned Global Constraint value (`878a3f92281d3eb91ca9d1a195794d47b5bce4e02a85f351c606709e98481cc4`) **and** the value in the freshly downloaded `CHECKSUM` (catches both "Rocky changed the file" and "this plan's own pin went stale").
2. `CHECKSUM.asc`'s GPG signature verifies against `RPM-GPG-KEY-Rocky-10` (fingerprint `FC22 6859 C086 0BF0 DDB9 5B08 5B10 6C73 6FED FC85`) — download that exact key fresh from `https://download.rockylinux.org/pub/rocky/RPM-GPG-KEY-Rocky-10` rather than assuming a previously-cached copy, and verify its own fingerprint matches before trusting it for anything.

- [ ] **Step 2: Run it**

Run: `bash build/scripts/download-and-verify-iso.sh`
Expected: exits 0, both checks pass, paste the real verified checksum and the real `gpg --verify` output showing the matching fingerprint.

- [ ] **Step 3: Commit**

```bash
git add build/scripts/download-and-verify-iso.sh
git commit -m "build: download and verify the pinned Rocky 10.3 minimal.iso base"
```

---

## Task 6: Generar los cuatro kickstarts

**Files:**
- Create: `build/scripts/generate-kickstarts.sh`

**Interfaces:**
- Consumes: `build/manifests/cutefish-el-packages.txt` (Task 1).
- Produces: four files under `${CUTEFISH_EL_ISO_WORK}/ks/`: `automatica.cfg`, `automatica-chrome.cfg`, `interactiva.cfg`, `interactiva-chrome.cfg` — consumed by Task 7's `build-iso.sh` (copied onto the ISO at `/ks/`) and referenced from the GRUB menu entries it writes.

- [ ] **Step 1: Write `build/scripts/generate-kickstarts.sh`**

Reads `build/manifests/cutefish-el-packages.txt` into `%packages`. Writes the four files from one shared template, varying only the two documented axes (unattended vs. interactive, with vs. without Chrome):

Common to all four (`text` mode, security defaults, repo, and the graphical/branding `%post` — Global Constraints):
```
#version=RHEL10
text
repo --name=cutefish-el --baseurl=file:///run/install/repo/CutefishEL --cost=100
selinux --enforcing
firewall --enabled

%packages
@core
<...19 lines from the manifest, verbatim...>
<google-chrome-stable line here ONLY in the two *-chrome files>
%end

%post
systemctl enable sddm.service
systemctl set-default graphical.target
sed -i 's/^NAME=.*/NAME="Cutefish-EL"/' /etc/os-release
sed -i 's/^PRETTY_NAME=.*/PRETTY_NAME="Cutefish-EL 10.3"/' /etc/os-release
%end
```

Only in `automatica.cfg` / `automatica-chrome.cfg` (inserted before the `%packages` block, exactly as validated in the spike's `ks-test.cfg`):
```
lang en_US.UTF-8
keyboard us
timezone America/New_York --utc
rootpw --plaintext cutefish
zerombr
clearpart --all --initlabel
autopart
network --bootproto=dhcp --activate
reboot
```
`interactiva.cfg` / `interactiva-chrome.cfg` omit all nine of those lines — Anaconda prompts for language, disk, user, and network normally, with software selection and security settings already pre-resolved.

- [ ] **Step 2: Run it**

Run: `bash build/scripts/generate-kickstarts.sh`
Expected: exits 0, all four files exist under `${CUTEFISH_EL_ISO_WORK}/ks/`.

- [ ] **Step 3: Diff the four files pairwise to prove the generator did exactly what it should**

Directly addresses Review Focus item 3. Paste real output of:
```bash
diff "${CUTEFISH_EL_ISO_WORK}/ks/automatica.cfg" "${CUTEFISH_EL_ISO_WORK}/ks/automatica-chrome.cfg"
diff "${CUTEFISH_EL_ISO_WORK}/ks/interactiva.cfg" "${CUTEFISH_EL_ISO_WORK}/ks/interactiva-chrome.cfg"
```
Expected: each diff shows exactly one added line (`google-chrome-stable`) inside the `%packages` block, nothing else. Also diff `automatica.cfg` against `interactiva.cfg` and confirm the only differences are the nine lines listed in Step 1 (partitioning/lang/network/reboot) — everything else (repo, `%packages`, `%post`, `selinux`, `firewall`) must be byte-identical between the two families.

- [ ] **Step 4: Commit**

```bash
git add build/scripts/generate-kickstarts.sh
git commit -m "build: generate the four Cutefish-EL kickstarts from the single package manifest"
```

---

## Task 7: Ensamblar y remasterizar la ISO

**Files:**
- Create: `build/scripts/build-iso.sh`
- Create: `build/scripts/build-iso-all.sh` (thin orchestrator)

**Interfaces:**
- Consumes: the signed repo (Task 4), the verified base ISO (Task 5), the four kickstarts (Task 6).
- Produces: `${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-x86_64.iso`, consumed by Tasks 8-10's tests.

- [ ] **Step 1: Write `build/scripts/build-iso.sh`**

1. Extract the verified base ISO with `xorriso -osirrox on -indev <iso> -extract / <tree>` (userspace, no loop-mount/sudo needed — the method the spike settled on after `sudo mount -o loop` failed for lack of a password prompt).
2. Copy `build/repo-staging/` into `<tree>/CutefishEL/`, **excluding** `SRPMS/` and any `*-debuginfo-*`/`*-debugsource-*` RPMs (the "queda a quien lo construya" trim the design doc measured at ~175 MB of savings with zero end-user benefit — folded into this task since it is a direct, low-risk step of assembling the embedded repo, not a separate concern).
3. Copy `build/gpg/cutefish-el-release.asc` to `<tree>/RPM-GPG-KEY-cutefish-el` (provenance on the medium, matching the spike's own tree).
4. Copy the four generated kickstarts into `<tree>/ks/`.
5. Edit **both** `<tree>/boot/grub2/grub.cfg` and `<tree>/EFI/BOOT/grub.cfg` identically, adding four new `menuentry` blocks (using the branded titles from Global Constraints) ahead of Rocky's own existing entries, each of the shape:
   ```
   menuentry 'Instalar Cutefish-EL 10.3 (Automática)' --class fedora --class gnu-linux --class gnu --class os {
   	linux /images/pxeboot/vmlinuz inst.stage2=hd:LABEL=Rocky-10-3-x86_64-dvd inst.ks=cdrom:/ks/automatica.cfg console=tty0 console=ttyS0,115200n8
   	initrd /images/pxeboot/initrd.img
   }
   ```
   (`linux`/`initrd` in `boot/grub2/grub.cfg`; `linuxefi`/`initrdefi` in `EFI/BOOT/grub.cfg` — match whichever directive the existing entries in that file already use, do not mix them.) Do **not** touch the volume label or any existing entry.
6. Remaster: `xorriso -indev <base iso> -outdev ${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-x86_64.iso -boot_image any replay -map <tree> / -compliance no_emul_toc -commit` (exact order — Global Constraints).
7. Re-open the output ISO and confirm (paste real output): the boot record still reports `El Torito, MBR protective-msdos-label grub2-mbr cyl-align-off GPT` (same check the spike used to confirm the boot catalog survived), and the volume label is still exactly `Rocky-10-3-x86_64-dvd`.
8. Directly addresses Review Focus item 5: confirm none of this task's own edits touched `images/eltorito.img`, `images/install.img`, `images/pxeboot/initrd.img`, or `images/pxeboot/vmlinuz` (only `boot/grub2/grub.cfg`, `EFI/BOOT/grub.cfg`, and the new `CutefishEL/`/`ks/`/`RPM-GPG-KEY-cutefish-el` additions should differ from the extracted base tree). With real pasted output, `sha256sum` all four files in the extracted tree and compare against the four values in `<tree>/.treeinfo`'s `[checksums]` section — they must still match exactly.

- [ ] **Step 2: Write `build/scripts/build-iso-all.sh`**

A thin orchestrator in the same `run_stage` style as `build-all.sh`, calling in order: `vendor-google-chrome.sh`, `vendor-appstream-crb-runtime.sh` (no flags — pinned replay, not `--refresh`), `sign-repo.sh`, `download-and-verify-iso.sh`, `generate-kickstarts.sh`, `build-iso.sh`.

- [ ] **Step 3: Run the full chain**

Run: `bash build/scripts/build-iso-all.sh`
Expected: exits 0 end to end. Paste the final ISO's real size (`ls -lh`) and confirm it lands under the ~2.5 GB budget from Global Constraints.

- [ ] **Step 4: Commit**

```bash
git add build/scripts/build-iso.sh build/scripts/build-iso-all.sh
git commit -m "build: assemble and remaster the Cutefish-EL installable ISO"
```

---

## Task 8: Prueba de arranque e instalación en QEMU (BIOS)

**Files:**
- Create: `build/scripts/test-boot-iso.sh`

**Interfaces:**
- Consumes: the ISO from Task 7.
- Produces: a verified qcow2 disk per unattended variant under `${CUTEFISH_EL_ISO_WORK}/disks/`, consumed by Task 10's second-boot check; pass/fail evidence for all four kickstart variants.

- [ ] **Step 1: Write `build/scripts/test-boot-iso.sh`**

For **each** of `automatica` and `automatica-chrome` (full automated install, BIOS, `-cpu host`, fresh 20 GB qcow2 disk per variant under `${CUTEFISH_EL_ISO_WORK}/disks/<variant>.qcow2`, booting the ISO with the matching GRUB entry selected via QEMU's `-boot menu=on` + a scripted keypress, or by building a per-variant throwaway ISO copy whose default menu entry is swapped to the target one — either approach is fine, pick the simpler one to automate reliably): run the install to completion, using Monitor-style log-watching (as the spike did) for `Starting automated install.` (confirms no `[!]` blocker reached the hub) and for `Reached target reboot.target`/`reboot: Restarting system` (confirms a clean finish). Hard-fail with the captured log on any `Problem N:`/`nothing provides` line appearing anywhere in the serial console output.

For **each** of `interactiva` and `interactiva-chrome` (smoke test only — Review Focus item 2, this does not complete an install): boot the same way, but only wait for and confirm the text hub screen is reached with **no** item marked `[!]`, then power off the VM. Do not attempt to drive the interactive screens.

- [ ] **Step 2: Run it**

Run: `bash build/scripts/test-boot-iso.sh`
Expected: exits 0. Paste the real log excerpts proving each of the four outcomes above (two full installs, two clean hub arrivals).

- [ ] **Step 3: Spot-check one installed disk for the Chrome toggle actually working**

With real pasted output, inspect `${CUTEFISH_EL_ISO_WORK}/disks/automatica-chrome.qcow2` (boot it once more, or mount its filesystem offline) and confirm `google-chrome-stable` is installed; do the same for `automatica.qcow2` and confirm it is **absent**. This is this task's own direct proof that the kickstart-generation diff from Task 6 actually produces the intended install-time behavior, not just intended file contents.

- [ ] **Step 4: Commit**

```bash
git add build/scripts/test-boot-iso.sh
git commit -m "test: automated QEMU install/boot-to-hub check for all four kickstart variants"
```

---

## Task 9: Verificación de arranque UEFI (OVMF)

**Files:**
- Create: `build/scripts/test-boot-uefi.sh`

**Interfaces:**
- Consumes: the ISO from Task 7.
- Produces: pass/fail evidence that the `EFI/BOOT/grub.cfg` edits from Task 7 work over a real UEFI boot path, not just structurally mirrored from the BIOS path.

- [ ] **Step 1: Write `build/scripts/test-boot-uefi.sh`**

Boot the ISO in QEMU with `-bios /usr/share/OVMF/OVMF_CODE.fd` (or the equivalent package-provided path on the build host — detect it, hard-fail with a clear "install an OVMF package" message if not found rather than silently skipping) instead of BIOS boot, selecting the `automatica` menu entry, through to the same `Starting automated install.` / clean-finish markers Task 8 checks for BIOS. This directly closes the No-objetivo the design doc left open ("queda como tarea explícita de verificación de la implementación").

- [ ] **Step 2: Run it**

Run: `bash build/scripts/test-boot-uefi.sh`
Expected: exits 0, same markers reached as the BIOS test. If OVMF genuinely is not available on the build host, report that plainly as a BLOCKED/environment finding rather than skipping the task silently.

- [ ] **Step 3: Commit**

```bash
git add build/scripts/test-boot-uefi.sh
git commit -m "test: verify UEFI/OVMF boot path for the Cutefish-EL ISO"
```

---

## Task 10: Verificación de segundo arranque del sistema instalado

**Files:**
- Create: `build/scripts/test-second-boot.sh`

**Interfaces:**
- Consumes: the `automatica.qcow2` disk produced by Task 8.
- Produces: final confirmation that a disk installed through the *real* kickstart/Anaconda path (not Plan 2's container-based `dnf install`) actually reaches a graphical SDDM login, with printing/theme files correctly in place — closing the last "queda a quien lo construya" item from the design doc.

- [ ] **Step 1: Write `build/scripts/test-second-boot.sh`**

Boot `${CUTEFISH_EL_ISO_WORK}/disks/automatica.qcow2` directly (no install media attached — this is the second boot, of the installed system itself), `-cpu host`, serial console captured. Confirm, with real pasted log output:
- The boot reaches SDDM's greeter (not a text login or an emergency shell) — addresses the graphical-default decision against the real install path, not just Plan 2's container test.
- `rpm -q cups cups-filters ghostscript hplip mactahoe-gtk-theme mactahoe-icon-theme` all resolve (via a one-shot serial-console command before the greeter takes over the console, or by mounting the qcow2's filesystem offline with `guestfish`/`qemu-nbd` if driving a live shell proves awkward).
- `/etc/os-release` shows the branded `NAME="Cutefish-EL"` from Task 6's `%post`.

- [ ] **Step 2: Run it**

Run: `bash build/scripts/test-second-boot.sh`
Expected: exits 0, all three checks pass with real pasted evidence.

- [ ] **Step 3: Commit**

```bash
git add build/scripts/test-second-boot.sh
git commit -m "test: verify the installed Cutefish-EL system's second boot reaches SDDM"
```
