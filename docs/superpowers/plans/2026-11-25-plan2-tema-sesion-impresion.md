# Plan 2 — Tema por defecto, sesión SDDM, impresión, i18n y apps adicionales — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Extend the Cutefish-EL repo (already built, signed, and clean-room-verified in Plan 1) so that installing its packages produces a system that actually boots to a themed, usable desktop session — not just binaries on disk — plus add Firefox (package-list note) and a real vendored third-party app (ArtCraft Launcher).

**Architecture:** Three additions to the existing signed repo, each using a pattern already proven in Plan 1: (1) extend the EPEL vendor closure with `sddm` by adding it as an 8th seed to the existing `vendor-epel-runtime.sh` and re-running it; (2) a new small `cutefish-el-defaults` RPM (noarch, no `%build`) that ships `/etc/skel/.config/cutefish/services.conf` with the Tahoe-matching defaults and a `%post` that enables `sddm.service`/`graphical.target`; (3) vendor the real, pinned `artcraft-launcher` v0.20.1 release RPM the same way the EPEL closure was vendored (download, verify checksum, re-sign with our own key, add to repo) since it is a pre-built third-party binary, not something built from source. The existing `sign-repo.sh`/`test-cleanroom-install.sh` from Plan 1 are reused, not rewritten.

**Tech Stack:** RPM/`rpmbuild`, Podman (Rocky Linux 10.3 containers), the existing `build/scripts/*.sh` from Plan 1, `createrepo_c`, GnuPG.

**Spec:** `/home/ricardo/Nextcloud/00-IA/Cutefish-EL/Diseno-Plan2-Tema-Sesion-Impresion.md` (design doc this plan implements). Plan 1's artifacts this plan builds on: `/home/ricardo/Nextcloud/00-IA/Cutefish-EL/docs/superpowers/plans/2026-11-25-empaquetado-rpm-cutefish-el.md`, `build/cutefish-el.repo`, `build/scripts/{build-rpm.sh,verify-rpm-install.sh,vendor-epel-runtime.sh,sign-repo.sh,test-cleanroom-install.sh,build-all.sh}`.

## Scope Check

This plan covers one coherent subsystem: "make the signed repo's contents into a bootable, themed desktop" (SDDM + defaults + printing/i18n verification + two app additions). It does not touch ISO/kickstart work (Plan 3) or re-touch any of Plan 1's 9 Cutefish component specs or 2 MacTahoe specs. Each task below produces an independently testable artifact: an extended repo a clean-room container can `dnf install` from.

## Global Constraints

- Base OS for every build and verification container: Rocky Linux 10.3, x86_64 only — same as Plan 1.
- All operations happen inside Rocky Linux 10.3 containers via Podman, using the existing `cutefish-el-rpmbuild:latest` image (built in Plan 1, `FROM rockylinux:10.3`) — never natively on the Debian 13 host.
- Cutefish's appearance settings live in `~/.config/cutefish/services.conf` (INI format, `cutefish::base::Settings` class, `[Appearance]` group) — there is no system-wide override layer; `/etc/skel/.config/cutefish/services.conf` is the only mechanism for new-user defaults on this OS.
- Confirmed real keys in that file (from `thememanager.cpp`): `Appearance/IconTheme` (upstream default `"Cutefish"`), `Appearance/CursorTheme` (upstream default `"default"`), `Appearance/AccentColor` (integer, upstream default `0`), `SystemFontName` (upstream default `"Inter"`), `SystemFixedFontName` (upstream default `"Noto Mono"`).
- `Appearance/AccentColor` index-to-color mapping (confirmed in `cutefish-compositor/src/decoration/window_visual_style.cpp`): `0`=Blue `(51,133,255)`, `1`=Red, `2`=Green, `3`=Purple, `4`=Pink, `5`=Orange, `6`=Grey. Index `0` (Blue) is already the upstream default and is close enough to macOS/Tahoe's own default system blue accent — **no override needed, leave `AccentColor` unset in the defaults file.**
- Confirmed in the real code: `ThemeManager::updateGtk3Config()` runs unconditionally at the end of the `ThemeManager` constructor (comment: "GTK on Wayland takes these from gsettings, not settings.ini; sync them at login") — it fires on every `cutefish-services` startup, i.e. every session start. No first-login script is needed for GTK sync to pick up defaults placed in `/etc/skel`.
- `sddm` package: version `sddm-0.21.0-9.el10_1`, repo `epel` only (not AppStream/BaseOS/CRB). Confirmed Wayland-capable via real package contents: `/etc/sddm/wayland-session`, `/usr/bin/sddm-greeter-qt6`, `/usr/libexec/sddm-helper-start-wayland` (Qt6-based).
- The `sddm` RPM ships no systemd preset file — confirmed `systemctl enable sddm.service` and `systemctl set-default graphical.target` both work via pure symlink manipulation even with no live systemd PID 1 connection (verified directly: creates `/etc/systemd/system/display-manager.service -> .../sddm.service` and `/etc/systemd/system/default.target -> .../graphical.target`), so both are safe to run from an RPM `%post` scriptlet during a chroot-style install.
- Icon theme default: `MacTahoe-light` — confirmed real via Plan 1's Task 12 manifest: `/usr/share/icons/MacTahoe-light/index.theme` exists as its own directory with its own `index.theme`, not an invented name.
- `CursorTheme`: leave unset (upstream default `"default"`) — MacTahoe does not ship a separately-named cursor theme (cursor assets live embedded inside `MacTahoe-light/cursors*`, not under their own theme name); naming one correctly is out of scope for this plan.
- Font gap (controller's call from the design doc): the upstream default `SystemFontName=Inter` has no package in Rocky 10.3/EPEL/CRB. Set `SystemFontName=Noto Sans` instead (package `google-noto-sans-fonts`, confirmed available in AppStream) rather than packaging Inter ourselves.
- Printing packages `cups`, `cups-filters`, `ghostscript`, `hplip` are all in AppStream — no EPEL vendoring needed for any of them.
- No printer-configuration GUI exists in Cutefish and none is built here — CUPS's own web admin (`http://localhost:631`) plus CLI tools (`lpadmin`, `lpoptions`, HPLIP's own `hp-setup`/`hp-probe`) are the only configuration path, consistent with the project's minimal-footprint goal (no browser is in the package set).
- Firefox: already in AppStream (`firefox-153.7.0-1.el10_3`) — no packaging work, just a line in the final package-list manifest this plan produces for Plan 3 to consume.
- `artcraft-launcher`: pinned to release `v0.20.1`, commit `bbc4d524f32c7d126308950b1309403044a40ffa`, published 2026-11-25. Exact asset: `artcraft-launcher-0.20.1-linux-x86_64.rpm`, URL `https://github.com/storytold/craft-launcher/releases/download/v0.20.1/artcraft-launcher-0.20.1-linux-x86_64.rpm`, SHA-256 `ac2755d7751c425675dc30f570312e2173021469bfab89ab71673eb591bfdea2` (independently verified against this exact file, and matches GitHub's own API-reported digest). License `MIT OR Apache-2.0` — redistributable; only the "ArtCraft" name/logo are trademarked and must stay unmodified (we are not modifying them). Confirmed via the real package: `Requires: glibc >= 2.35` (Rocky 10.3 ships `glibc-2.39-147.el10_3`, well above), plus `libxkbcommon(.x11)`, `libwayland-client`, `libX11(-xcb)`, `libxcb`, `libXcursor`, `libXi`, and `(libvulkan.so.1 or libEGL.so.1)` — all resolve from AppStream/CRB, no new EPEL dependency. Confirmed via a real `dnf install` in the build container: installs cleanly, 0 errors. This is a **pre-built third-party binary RPM**, not something we compile — the correct pattern is the same as EPEL vendoring (download, verify, re-sign, add to repo), not a `.spec` that builds anything.
- Every RPM added to the repo by this plan must end up signed with the project's own (already-rotated) GPG key, exactly like Plan 1's packages — `--nogpgcheck` is only ever a scratch exception before signing happens, never a permanent state.

## Review Focus

1. **A `%post` scriptlet that calls `systemctl enable`/`set-default` behaves differently in a real chroot/offline install (Anaconda's `%post --nochroot` vs. in-chroot, or a plain `rpm --root`) than it did in this plan's own interactive container test.** Already confirmed the symlink-based fallback works without a live PID 1 in this plan's test container — the task that packages this must still verify it concretely against the real built RPM, not just carry the interactive-shell finding forward as proof.
2. **`/etc/skel` population assumption**: the plan assumes any new user created on the installed system automatically gets `~/.config/cutefish/services.conf` by the standard `useradd`/`/etc/skel` copy mechanism. This is standard RHEL-family behavior but is never exercised directly by any task unless one explicitly creates a test user and checks the file lands.
3. **Extending `vendor-epel-runtime.sh`'s seed list with `sddm` could surface new EPEL-only transitive dependencies** (the same failure mode Plan 1's Task 13 fix wave hardened against) that were never vetted before — the task doing this must re-run the full BFS and clean-room-without-EPEL test, not just add `sddm` to the install list and assume the existing 71-package closure already covers it.
4. **`artcraft-launcher`'s own release signature (`.rpm.asc`, EdDSA) is never verified against ArtCraft's own public key** in this plan — only the SHA-256 reported by GitHub's API is checked. This is a real, if lower, trust bar than ideal; worth being explicit about accepting it rather than silently treating SHA-256-from-GitHub as equivalent to a real signature check.
5. **The final package-list manifest this plan produces for Plan 3 must come from a real, captured `dnf install` transaction** (what actually got installed in the final clean-room test), not hand-typed from the design doc's prose — a hand-typed list silently drifting from reality would only surface much later, inside Plan 3's kickstart.

---

## Task 1: Extender el cierre de EPEL vendorizado con `sddm`

**Files:**
- Modify: `build/scripts/vendor-epel-runtime.sh` (the 7-name seed list)
- Modify: `build/manifests/epel-vendor.expected.txt` (regenerated output, not hand-edited)

**Interfaces:**
- Consumes: the existing `vendor-epel-runtime.sh` from Plan 1 (already hardened: real BFS closure, stderr-surfaced failures, post-download completeness check).
- Produces: an updated `build/repo-staging/x86_64/` (and `noarch/` if applicable) containing `sddm` plus whatever new EPEL-only transitive dependencies the BFS discovers, on top of the existing 71-package closure. Later tasks and Plan 3 consume the repo as a whole, not this task's own output file directly.

- [ ] **Step 1: Add `sddm` to the seed list in `build/scripts/vendor-epel-runtime.sh`**

Find the existing array/list of 7 seed package names (`ffmpeg-free highway abseil-cpp libheif libjxl libseat lzfse-libs`) and add `sddm` as an 8th entry. Do not change the BFS/filter/download logic itself — this task is a data change, not a logic change.

- [ ] **Step 2: Re-run the script for real**

Run: `bash build/scripts/vendor-epel-runtime.sh`
Expected: exits 0. The script's own stderr-checking and post-download completeness check (both added in Plan 1's fix wave) must pass without being bypassed. Compare the new `build/manifests/epel-vendor.expected.txt` against the previous one (e.g. `diff`) and confirm it's a superset — every one of the previous 71 names still present, plus `sddm` and any new transitive EPEL-only names it pulled in.

- [ ] **Step 3: Verify the new closure installs with EPEL fully disabled**

Run (fresh container from plain `rockylinux:10.3`, only `baseos`/`appstream`/`crb` enabled, `epel-release` never installed, confirm its absence first the same way Plan 1's Task 13 did): `dnf install -y --nogpgcheck <every RPM in the updated build/repo-staging/x86_64/>`.
Expected: exit 0, all packages install, including `sddm` and the previous 71, with no EPEL repo present before or after.

- [ ] **Step 4: Commit**

```bash
git add build/scripts/vendor-epel-runtime.sh build/manifests/epel-vendor.expected.txt
git commit -m "build: extend EPEL vendor closure with sddm for Plan 2"
```

---

## Task 2: Paquete `cutefish-el-defaults` (tema por defecto + habilitar SDDM)

**Files:**
- Create: `build/specs/cutefish-el-defaults.spec`
- Create: `build/manifests/cutefish-el-defaults.expected.txt`

**Interfaces:**
- Consumes: nothing from other tasks (`BuildArch: noarch`, no compiler).
- Produces: `cutefish-el-defaults` RPM providing `/etc/skel/.config/cutefish/services.conf` and a `%post` scriptlet that runs `systemctl enable sddm.service` and `systemctl set-default graphical.target`. `Requires: sddm` (the package whose service this `%post` enables must actually be present). Later tasks (Task 6's final clean-room test) install this package as part of the full set.

- [ ] **Step 1: Write `build/specs/cutefish-el-defaults.spec`**

`Name: cutefish-el-defaults`, `BuildArch: noarch`, `Version: 0.1`, `Release: 1%{?dist}`, no `Source0`/`%autosetup` needed (this package has no upstream source — write the one config file directly in `%install` via a heredoc or `install -D -m644`, not fetched from anywhere). `Requires: sddm` (before `%description`, per the plan-wide `Requires`-placement rule already fixed in Plan 1). `%files`: `%config(noreplace) /etc/skel/.config/cutefish/services.conf`.

Content of `/etc/skel/.config/cutefish/services.conf`, written via `%install`:
```ini
[Appearance]
IconTheme=MacTahoe-light
SystemFontName=Noto Sans
```
(Exactly these two lines in the `[Appearance]` group — no `AccentColor`, no `CursorTheme`, per the Global Constraints' reasoning: the upstream defaults for both already fit or have no better candidate yet.)

`%post`:
```bash
systemctl enable sddm.service >/dev/null 2>&1 || :
systemctl set-default graphical.target >/dev/null 2>&1 || :
```
(Guarded with `|| :` so a transaction running in an environment where this genuinely can't apply — e.g. a future container-only rebuild context — doesn't fail the whole package install; the real target environment already confirmed both commands succeed via symlink fallback.)

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-el-defaults.spec`
Expected: exits 0 (the existing `build-rpm.sh` already resolves `BuildRequires` against the repo-staging scratch index — this spec has none beyond what's implicit, but the `Requires: sddm` at install time will need `sddm` present in whatever container verifies it).

- [ ] **Step 3: Verify the `%post` scriptlet actually runs and produces the real symlinks, against the real built RPM**

In a fresh container with `sddm` already installed (stage `sddm*.rpm` from `build/repo-staging/` alongside this new RPM): `dnf install -y --nogpgcheck cutefish-el-defaults*.rpm sddm*.rpm`. Then check, with real pasted command output: `test -L /etc/systemd/system/display-manager.service && readlink /etc/systemd/system/display-manager.service`, and `test -L /etc/systemd/system/default.target && readlink /etc/systemd/system/default.target`. Expected: both symlinks exist and point at `sddm.service`/`graphical.target` respectively. This directly addresses Review Focus item 1 — the `%post` is checked against the real built RPM in a transaction, not just carried forward from the earlier interactive-shell finding.

- [ ] **Step 4: Verify `/etc/skel` population works the way the plan assumes**

In the same container, after installing `cutefish-el-defaults`: create a real test user (`useradd -m testuser`) and check, with real pasted output: `cat /home/testuser/.config/cutefish/services.conf`. Expected: the file exists and contains the exact two lines from Step 1. This directly addresses Review Focus item 2.

- [ ] **Step 5: Commit**

```bash
git add build/specs/cutefish-el-defaults.spec build/manifests/cutefish-el-defaults.expected.txt
git commit -m "package: cutefish-el-defaults RPM (default theme config + SDDM enablement)"
```

---

## Task 3: Vendorizar `artcraft-launcher` v0.20.1

**Files:**
- Create: `build/scripts/vendor-artcraft-launcher.sh`

**Interfaces:**
- Consumes: nothing from other tasks (independent third-party binary).
- Produces: `artcraft-launcher-0.20.1-1.x86_64.rpm` staged into `build/repo-staging/x86_64/`, re-signed with the project's own key once Task 4's repo-signing step runs.

- [ ] **Step 1: Write `build/scripts/vendor-artcraft-launcher.sh`**

Bash script, same defensive shape as `vendor-epel-runtime.sh` (real exit-code checks, no swallowed stderr): downloads exactly `https://github.com/storytold/craft-launcher/releases/download/v0.20.1/artcraft-launcher-0.20.1-linux-x86_64.rpm` into `build/repo-staging/x86_64/`, verifies its SHA-256 against the pinned value `ac2755d7751c425675dc30f570312e2173021469bfab89ab71673eb591bfdea2` exactly (hard-fail with a clear message naming both hashes if it doesn't match — never proceed on a mismatch), and also downloads the companion `artcraft-launcher-0.20.1-linux-x86_64.rpm.asc` alongside it purely for provenance (store it under `build/manifests/` or similar — this plan does not verify it against ArtCraft's own key, per the accepted trust-level note in Global Constraints/Review Focus item 4; just keep it on disk for a future task to use if that verification is ever added).

- [ ] **Step 2: Run it**

Run: `bash build/scripts/vendor-artcraft-launcher.sh`
Expected: exits 0, `build/repo-staging/x86_64/artcraft-launcher-0.20.1-1.x86_64.rpm` exists, checksum verified.

- [ ] **Step 3: Verify it installs cleanly on its own, with real pasted output**

In a fresh container (from `cutefish-el-rpmbuild:latest`, which already has all of AppStream/CRB enabled): `dnf install -y --nogpgcheck build/repo-staging/x86_64/artcraft-launcher-0.20.1-1.x86_64.rpm`.
Expected: exits 0, no missing dependencies (already confirmed once interactively in this plan's own research — re-confirm here as this task's own evidence, not a carried-forward claim).

- [ ] **Step 4: Commit**

```bash
git add build/scripts/vendor-artcraft-launcher.sh
git commit -m "build: vendor artcraft-launcher v0.20.1 into the Cutefish-EL repo"
```

---

## Task 4: Re-firmar e indexar el repo ampliado

**Files:**
- Modify: none (reuses `build/scripts/sign-repo.sh` from Plan 1 as-is)

**Interfaces:**
- Consumes: `sign-repo.sh` (Plan 1), the now-larger `build/repo-staging/` from Tasks 1-3.
- Produces: a fully re-signed, re-indexed repo covering the original 11 packages + the extended EPEL closure (with `sddm`) + `cutefish-el-defaults` + `artcraft-launcher`.

- [ ] **Step 1: Re-run the existing signing script**

Run: `bash build/scripts/sign-repo.sh`
Expected: exits 0. This script already (per Plan 1's fix wave) clears stale `repodata/` before its own `createrepo_c` run and signs every RPM under `build/repo-staging/{x86_64,noarch}/` — it needs no code change, only a re-run now that more RPMs are staged. Confirm with `rpm -K` on `cutefish-el-defaults`'s and `artcraft-launcher`'s RPMs specifically (the two newest ones) that both show real signatures, not `(none)`.

- [ ] **Step 2: Commit**

```bash
git add build/repo-staging build/gpg/cutefish-el-release.asc 2>/dev/null || true
git commit -m "build: re-sign and re-index the Cutefish-EL repo with Plan 2's additions" --allow-empty
```
(`build/repo-staging/` is gitignored, so this commit is likely empty or only touches the public key if it somehow changed — run `git status` first and only commit if there's something real to commit; otherwise skip this step's commit and say so in the task report.)

---

## Task 5: Verificar impresión e i18n, y escribir la lista final de paquetes

**Files:**
- Create: `build/manifests/final-package-list.txt`

**Interfaces:**
- Consumes: the final signed repo from Task 4.
- Produces: `build/manifests/final-package-list.txt`, the authoritative package list Plan 3's kickstart will consume — must be derived from a real captured `dnf install` transaction, not typed from memory (Review Focus item 5).

- [ ] **Step 1: Verify i18n completeness for Spanish**

For each Cutefish component repo already cloned in this project's research containers (or re-clone at the pinned commits from Plan 1's Global Constraints if needed), run `msgfmt --statistics po/es.po` (or the equivalent `cmake --build build/<repo> --target check-translations` target Plan 1's design doc already documented). Capture the real output (translated/fuzzy/untranslated counts) for each component into the task report. Expected: a low or zero untranslated count; if any component shows a meaningfully incomplete `es.po`, note it plainly as a finding rather than silently passing.

- [ ] **Step 2: Confirm the printing package set with real package metadata**

Run (in a container with AppStream/CRB enabled): `dnf info cups cups-filters ghostscript hplip`. Confirm all four resolve from `appstream` (not `epel`), matching the Global Constraints claim. Paste the real output.

- [ ] **Step 3: Produce `build/manifests/final-package-list.txt` from a real transaction, not from memory**

In a fresh clean-room container (no EPEL, same as Task 6 will use), run `dnf install -y --assumeno <the full intended package set: the 11 Plan 1 packages + sddm + cutefish-el-defaults + artcraft-launcher + firefox + cups cups-filters ghostscript hplip>` and capture dnf's own dependency-resolution package list from the `--assumeno` dry-run output (dnf prints the full resolved transaction list — including every transitive dependency — before asking for confirmation, even with `--assumeno`). Write that captured list verbatim to `build/manifests/final-package-list.txt`, with a one-line header noting it was captured this way and the date.

- [ ] **Step 4: Commit**

```bash
git add build/manifests/final-package-list.txt
git commit -m "docs: capture i18n verification and the real final package list for Plan 3"
```

---

## Task 6: Prueba final de extremo a extremo del Plan 2

**Files:**
- Modify: `build/scripts/test-cleanroom-install.sh` (extend the package list it installs)

**Interfaces:**
- Consumes: everything from Tasks 1-5.
- Produces: confirmation that the complete Plan 1 + Plan 2 package set installs together, with `gpgcheck=1`, with no EPEL enabled, in one transaction — this plan's own real final gate, mirroring Plan 1's Task 14.

- [ ] **Step 1: Extend `build/scripts/test-cleanroom-install.sh`'s package list**

Add `sddm cutefish-el-defaults artcraft-launcher firefox cups cups-filters ghostscript hplip` to the existing 11-package install command this script already runs. Do not change the script's container setup, repo-enablement, or `gpgcheck`/`repo_gpgcheck` logic — only the package list argument.

- [ ] **Step 2: Run it for real**

Run: `bash build/scripts/test-cleanroom-install.sh`
Expected: exits 0. Fresh `rockylinux:10.3` container, only `baseos`/`appstream`/`crb` enabled, no EPEL anywhere before or after, `gpgcheck=1` and `repo_gpgcheck=1` (no `--nogpgcheck`), the full expanded package set installs in one transaction with real signature verification passing. Paste the real output, including the final package count.

- [ ] **Step 3: Spot-check the two new RPM-level additions inside the installed container**

With real pasted output: `rpm -q cutefish-el-defaults artcraft-launcher sddm`, and `readlink /etc/systemd/system/display-manager.service /etc/systemd/system/default.target`, and `cat /etc/skel/.config/cutefish/services.conf`. Expected: all present and correct, confirming Task 2's `%post` effects and defaults file survived the full combined-transaction install, not just Task 2's own isolated test.

- [ ] **Step 4: Commit**

```bash
git add build/scripts/test-cleanroom-install.sh
git commit -m "build: Plan 2 final end-to-end clean-room gate — SDDM, defaults, printing, artcraft-launcher, firefox"
```
