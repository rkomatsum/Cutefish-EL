# Empaquetado RPM de Cutefish-EL (Plan 1 de 3) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Produce a signed, offline-installable custom DNF repo containing RPMs for the full required Cutefish desktop stack + MacTahoe theming, such that a clean Rocky Linux 10.3 container with only BaseOS/AppStream/CRB + this repo enabled (no EPEL, no network) can `dnf install` the complete "Cutefish-EL Desktop" package set successfully.

**Architecture:** Each Cutefish component (already proven to compile on Rocky 10.3 in the pre-plan spike — see `Estado.md`) gets its own `.spec` built from a shared CMake-component pattern inside a reproducible Rocky 10 container image. `install_manifest.txt` files already captured from the spike (`build/manifests/*.txt`) are the ground truth for each spec's `%files`. MacTahoe's two theme repos get their own specs that drive their existing `install.sh` into system paths. EPEL-only runtime dependencies are vendored (copied, not left as a live EPEL dependency) into the same repo. The repo is signed with a project GPG key and verified end-to-end in a throwaway container before this plan is considered done.

**Tech Stack:** RPM/`rpmbuild`, CMake/Ninja, Podman (Rocky Linux 10.3 containers), `createrepo_c`, GnuPG.

**Spec:** `/home/ricardo/Nextcloud/00-IA/Cutefish-EL/Diseno-Cutefish-EL.md` (design doc this plan implements). Build evidence and exact dependency/package mappings: `/home/ricardo/Nextcloud/00-IA/Cutefish-EL/Estado.md`. Captured install manifests: `/home/ricardo/Nextcloud/00-IA/Cutefish-EL/build/manifests/*.txt`.

**This is Plan 1 of 3** (the design doc covers more ground than one plan should — see Scope Check below). Plan 2 (tema por defecto + impresión/i18n) and Plan 3 (remaster de ISO) depend on this plan's repo existing, and are written separately once this one is done.

## Scope Check

The design doc (`Diseno-Cutefish-EL.md`) covers three largely independent subsystems: (1) RPM packaging of the Cutefish stack + MacTahoe themes into a signed repo — **this plan**; (2) wiring MacTahoe as the default theme, SDDM session launch, and printing/i18n verification — depends on (1)'s artifacts, planned separately; (3) the actual `xorriso` ISO remaster — depends on (1) and (2)'s artifacts, planned separately. Each produces working, testable output on its own: this plan's output is a repo a container can `dnf install` from.

## Global Constraints

- Base OS for every build and every verification container: Rocky Linux 10.3, x86_64 only.
- All builds happen inside Rocky Linux 10 containers via Podman — never natively on the Debian 13 build host.
- CMake install prefix for every Cutefish component: `/usr` exactly (hard requirement from upstream docs — the compositor trusts programs by their `/usr/bin` paths).
- Repos enabled at build time: `baseos`, `appstream`, `crb` (`dnf config-manager --set-enabled crb`), `epel` (`epel-release`). CRB and EPEL are build-time only; the installed target system must not require either.
- Any EPEL-only *runtime* library this stack needs must be re-hosted (copied) into the Cutefish-EL repo itself — never left as a live `epel` dependency on the installed system.
- The Cutefish-EL repo is GPG-signed with a project-owned key; nothing in this plan uses `--nogpgcheck` or `gpgcheck=0` as a permanent setting (only as a scratch step before the key exists, explicitly called out where used).
- Scope of packages this plan produces: `cutefish-toolkit`, `cutefish-framework`, `cutefish-core`, `cutefish-compositor`, `cutefish-filemanager`, `cutefish-settings`, `xdg-desktop-portal-cutefish`, `cutefish-icons`, `cutefish-wallpapers`, `mactahoe-gtk-theme`, `mactahoe-icon-theme`, plus vendored EPEL runtime libraries. `terminal` and `cutefish-dm` are explicitly out of scope for this plan (design doc: conditional/deferred).
- Pinned commit SHAs (exact, from the spike's clones — used as `%global commit` in every spec, no floating branches):
  - `cutefish-toolkit`: `111537ff7c6a92f41dcd96ca60f53cacc83b770c`
  - `cutefish-framework`: `14c7d5788a48930bf980d84164bdf9721f379e33`
  - `cutefish-core`: `a4c62455ff628dda79d6650bae7be2eddce05099`
  - `cutefish-compositor`: `ee710a6b869997a06b7cb25917285fdf551bb187`
  - `filemanager`: `3887a8548995affa96281631ead5eb9915e0c98b`
  - `icons`: `79e92537a2c67d7023db9fd9395b36f09de18218`
  - `wallpapers`: `d0e37fb7e9a6498b0d5f31c51a7df3facbae15c9`
  - `settings`: `ea2b36b596c75c3b9eebbdab1d6f2a166b8d5dbb`
  - `xdg-desktop-portal-cutefish`: `19765bcce46880e36a8cfb6b7bdcc6bd09076b59`
  - `MacTahoe-gtk-theme`: `1e45e19f510edb8cde18fa84d6cd5319f60b086b`
  - `MacTahoe-icon-theme`: `839848b9a8a38a92a6936e30c4abe35cc6f2546d`
- `cutefish-toolkit`'s and `cutefish-framework`'s `%build` steps need network access (`scripts/fetch-skia.sh`, `scripts/fetch-pdfium.sh` each `git clone` from Google's source servers) — a deliberate deviation from Fedora packaging convention, acceptable because this is our own unofficial repo, not an official Rocky/EPEL submission.
- Versioning convention for every spec in this plan: `Version: 0.1`, `Release: 1%{?dist}`, `%global commit <pinned sha>`, `%global shortcommit %(c=%{commit}; echo ${c:0:12})`, `Source0: https://github.com/<org>/<repo>/archive/%{commit}/<repo>-%{shortcommit}.tar.gz`, `%autosetup -n <repo>-%{commit}`.

## Review Focus

1. **A component's RPM builds, but `find_package(CutefishX REQUIRED)` fails for a dependent package built from the RPM (not from the in-place build tree).** The spike always ran `cmake --install` straight after `cmake --build` in the same tree, which never exercises "install this RPM on a clean system, then build something that depends on it." Task 1's verification harness installs from the built `.rpm` into a *fresh* container before any dependent spec is built, which is exactly the condition that would expose this.
2. **A `%files` line misses a path that exists in the real `install_manifest.txt`/filelist, so `rpmbuild` either fails on "unpackaged files" or (worse) silently builds a package missing a runtime file.** Every component task's `%files` step is written against the real captured manifest in `build/manifests/`, and the verification step diffs the installed file set against that manifest rather than against a guess.
3. **The MacTahoe theme specs, built by driving `install.sh`, land files with the wrong ownership/mode because `install.sh` was written for `$HOME`, not `%buildroot`.** Task 11/12 verification explicitly checks `rpm -qlvp` output for `root/root` ownership and sane modes (not world-writable), not just "the files exist."
4. **A vendored EPEL runtime package has its own further EPEL-only dependency that wasn't individually identified (e.g. `ffmpeg-free` pulling in another EPEL-only codec library), so the final "install from our repo alone" test fails on a resolver error.** Task 13 resolves the *transitive* closure via `dnf repoquery --requires --resolve`, not just the names already named in `Estado.md`, specifically to catch this.
5. **The repo is built and signed, but a clean container configured with only our repo (and Rocky's own repos, no EPEL) can't actually `dnf install` the full package set because of a signing/trust mismatch (key not imported, or a package accidentally left unsigned).** Task 14 is exactly this end-to-end clean-room test, run with `gpgcheck=1` and no `--nogpgcheck`, as the plan's final gate.

---

## Task 1: Entorno de build reproducible + arnés de verificación

**Files:**
- Create: `build/Containerfile.rpmbuild`
- Create: `build/scripts/build-rpm.sh`
- Create: `build/scripts/verify-rpm-install.sh`

**Interfaces:**
- Produces: a local container image tagged `cutefish-el-rpmbuild:latest`; `build-rpm.sh <spec-path>` → drops built RPM(s) into `build/repo-staging/{x86_64,noarch}/`; `verify-rpm-install.sh <rpm-path>... <manifest-path>` → exits 0 if a **fresh** container can install the RPM(s) and every path in `<manifest-path>` (one path per line, `/usr/...` style, matching the captured `build/manifests/*.txt` format) exists afterward via `rpm -ql`; exits non-zero with the first missing/extra path otherwise.
- Consumes: nothing from other tasks (this is the foundation).

- [ ] **Step 1: Write `build/Containerfile.rpmbuild`**

`FROM docker.io/library/rockylinux:10`, then: enable `crb` (`dnf -y install dnf-plugins-core && dnf config-manager --set-enabled crb`), install `epel-release`, then `dnf -y install` the full accumulated package list from `Estado.md`'s "Mapeo de dependencias" section: `rpm-build rpmdevtools gnupg2 createrepo_c git clang clang++ gcc gcc-c++ cmake ninja-build python3 pkgconf-pkg-config gettext minisign wayland-devel wayland-protocols-devel mesa-libEGL-devel mesa-libGLES-devel mesa-libgbm-devel fontconfig-devel libxkbcommon-devel systemd-devel libicu-devel libpng-devel libwebp-devel libtiff-devel libheif-devel libjxl-devel freetype-devel harfbuzz-devel libjpeg-turbo-devel zlib-ng-compat-devel expat-devel pipewire-devel lcms2-devel openjpeg2-devel highway-devel abseil-cpp-devel libva-devel libdrm-devel ffmpeg-free-devel libseat-devel libinput-devel libudev-devel pam-devel libxcb-devel xcb-util-devel fuse3-devel libssh-devel libsmbclient-devel libmtp-devel libzip-devel libarchive-devel lzfse-devel xz-devel libXcursor-devel libXfixes-devel sassc libxml2`.

- [ ] **Step 2: Build and sanity-check the image**

Run: `podman build -t cutefish-el-rpmbuild -f build/Containerfile.rpmbuild build/`
Then: `podman run --rm cutefish-el-rpmbuild rpmbuild --version && podman run --rm cutefish-el-rpmbuild createrepo_c --version`
Expected: both print a version string, exit 0.

- [ ] **Step 3: Write `build/scripts/build-rpm.sh`**

Bash script: takes one argument (a `.spec` path relative to `build/specs/`). Sets up `~/rpmbuild/{SOURCES,SPECS,RPMS,SRPMS,BUILD}` inside a container started from `cutefish-el-rpmbuild` with `build/` bind-mounted at `/work`, downloads/stages the spec's `Source0` if not already cached under `build/sources-cache/`. **Before calling `rpmbuild`, runs `dnf -y install $(rpmspec -q --buildrequires /work/specs/<name>.spec | awk '{print $1}')`** inside the same container — this resolves each spec's actual `BuildRequires` from its own text, rather than relying only on the Containerfile's baked-in list (Step 1's list is a cache-warming convenience so this step usually installs nothing new; it is not the only source of build dependencies, precisely so a spec like Task 11/12's, which needs packages Step 1 didn't anticipate, still builds). Then runs `rpmbuild -ba --define "_topdir /root/rpmbuild" --define "_sourcedir /work/sources-cache" /work/specs/<name>.spec`, then copies everything under `/root/rpmbuild/RPMS/` and `/root/rpmbuild/SRPMS/` out to `build/repo-staging/`.

- [ ] **Step 4: Write `build/scripts/verify-rpm-install.sh`**

Bash script: takes one or more `.rpm` paths followed by one `manifest.txt` path. Starts a **fresh** container from `cutefish-el-rpmbuild` (no state from any previous build), copies the RPM(s) in, runs `dnf install -y --nogpgcheck /path/to/*.rpm` (the `--nogpgcheck` here is explicitly scratch-only — Task 14 is the one real signed install test), then for each line in the manifest runs `rpm -ql <associated-package>` and `grep -qxF "<line>" `; any missing line prints it and the script exits 1; prints `OK: N/N paths present` and exits 0 otherwise.

- [ ] **Step 5: Verify the harness script is syntactically valid**

Run: `bash -n build/scripts/build-rpm.sh && bash -n build/scripts/verify-rpm-install.sh`
Expected: no output, exit 0 (there is nothing to install yet, so this is the only check possible at this step — Task 2 exercises both scripts for real).

- [ ] **Step 6: Commit**

```bash
git add build/Containerfile.rpmbuild build/scripts/build-rpm.sh build/scripts/verify-rpm-install.sh
git commit -m "build: reproducible Rocky 10 RPM build image and verification harness"
```

---

## Task 2: `cutefish-toolkit.spec`

**Files:**
- Create: `build/specs/cutefish-toolkit.spec`
- Reference (already captured, read-only): `build/manifests/cutefish-toolkit.install_manifest.txt`

**Interfaces:**
- Consumes: `build/scripts/build-rpm.sh`, `build/scripts/verify-rpm-install.sh` (Task 1).
- Produces: `cutefish-toolkit-0.1-1.<dist>.x86_64.rpm` providing `/usr/lib64/libcutefish-toolkit.so.1*`, `/usr/lib64/libcutefish-toolkit-base.so.1*`, `/usr/lib64/cmake/CutefishToolkit*/` (needed by every other component's `find_package(CutefishToolkit REQUIRED)`), `/usr/include/cutefish-toolkit*/`, `/usr/share/locale/*/LC_MESSAGES/cutefish-toolkit.mo`. This is the dependency every later task's spec declares via `BuildRequires: cutefish-toolkit-devel` (a `-devel` subpackage holding the headers + cmake files) and `Requires: cutefish-toolkit`.

- [ ] **Step 1: Write `build/specs/cutefish-toolkit.spec`**

Header per the Global Constraints versioning convention, `Name: cutefish-toolkit`, `Source0` pinned to commit `111537ff7c6a92f41dcd96ca60f53cacc83b770c`.
`BuildRequires:` the full `cutefish-toolkit` list from `Estado.md` plus `clang clang++ ninja-build python3 git` (needed by `scripts/fetch-skia.sh` and the Skia build itself).
`%build`: `bash scripts/fetch-skia.sh` (network access — see Global Constraints), then `%cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -G Ninja` / `%cmake_build`.
`%install`: `%cmake_install`.
Split into two subpackages: base `cutefish-toolkit` (the two `.so.1*` runtime libraries + `%{_datadir}/locale/*/LC_MESSAGES/cutefish-toolkit.mo`) and `cutefish-toolkit-devel` (`%{_includedir}/cutefish-toolkit*/`, `%{_libdir}/libcutefish-toolkit*.so` unversioned symlinks, `%{_libdir}/cmake/CutefishToolkit*/`). Standard Fedora convention, used consistently by every later task in this plan: the **`-devel` subpackage declares `Requires: cutefish-toolkit%{?_isa} = %{version}-%{release}`** (devel depends on the runtime base package it extends) — never the reverse, which would be backwards and risks a circular dependency once other `-devel` packages reference each other. Cross-check every path against `build/manifests/cutefish-toolkit.install_manifest.txt` before finalizing — every line in that file must be covered by exactly one `%files` entry across the two subpackages.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-toolkit.spec`
Expected: exits 0; `build/repo-staging/x86_64/cutefish-toolkit-0.1-1.*.rpm` and `cutefish-toolkit-devel-0.1-1.*.rpm` exist.

- [ ] **Step 3: Verify install in a fresh container against the real manifest**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/x86_64/cutefish-toolkit*.rpm build/manifests/cutefish-toolkit.install_manifest.txt`
Expected: `OK: N/N paths present`, exit 0.

- [ ] **Step 4: Commit**

```bash
git add build/specs/cutefish-toolkit.spec
git commit -m "package: cutefish-toolkit RPM (base + devel)"
```

---

## Task 3: `cutefish-framework.spec`

**Files:**
- Create: `build/specs/cutefish-framework.spec`
- Reference: `build/manifests/cutefish-framework.install_manifest.txt`

**Interfaces:**
- Consumes: `cutefish-toolkit-devel` (Task 2).
- Produces: `cutefish-framework` RPM(s) providing the 14 client libraries seen in the manifest (`libcutefish-accounts-client`, `-appearance-client`, `-audio-client`, `-bluez-client`, `-display-client`, `-files`, `-files-thumbnails`, `-fprint-client`, `-networkmanager-client`, `-packagekit-client`, `-pdf`, `-powerprofiles-client`, `-timedate-client`, `-upower-client`) plus `%{_includedir}/cutefish/`, `%{_libdir}/cmake/*` entries, locale `.mo` files. Declares `BuildRequires: cutefish-toolkit-devel`, and a `cutefish-framework-devel` subpackage mirroring Task 2's split (headers + cmake exports), `Requires: cutefish-toolkit%{?_isa}` on the runtime package (the client libraries link against the toolkit).

- [ ] **Step 1: Write `build/specs/cutefish-framework.spec`**

Same pattern as Task 2. Pinned commit `14c7d5788a48930bf980d84164bdf9721f379e33`. `%build` runs `bash scripts/fetch-pdfium.sh` first (network — see Global Constraints) before `%cmake`/`%cmake_build`. `BuildRequires` adds the `cutefish-framework`-specific set from `Estado.md` (`pipewire-devel`, `lcms2-devel`, `openjpeg2-devel`, `highway-devel`, `abseil-cpp-devel`) on top of the toolkit's own list and `cutefish-toolkit-devel`. Split runtime/`-devel` as in Task 2, cross-checked line-by-line against `build/manifests/cutefish-framework.install_manifest.txt`.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-framework.spec`
Expected: exit 0, RPMs present in `build/repo-staging/x86_64/`.

- [ ] **Step 3: Verify install in a fresh container that only has `cutefish-toolkit*` pre-staged**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/x86_64/cutefish-toolkit*.rpm build/repo-staging/x86_64/cutefish-framework*.rpm build/manifests/cutefish-framework.install_manifest.txt`
Expected: `OK: N/N paths present` — this specifically exercises Review Focus item 1 (RPM-to-RPM `find_package` resolution, not build-tree resolution).

- [ ] **Step 4: Commit**

```bash
git add build/specs/cutefish-framework.spec
git commit -m "package: cutefish-framework RPM (base + devel)"
```

---

## Task 4: `cutefish-core.spec`

**Files:**
- Create: `build/specs/cutefish-core.spec`
- Reference: `build/manifests/cutefish-core.install_manifest.txt`

**Interfaces:**
- Consumes: `cutefish-toolkit-devel` (Task 2).
- Produces: `cutefish-core` RPM providing `/usr/bin/{cutefish-appruntime,cutefish-polkit-agent,cutefish-services,cutefish-session,cutefish-wayland-session}`, `/usr/libexec/{cutefish-applications-folder,cutefish-locales,cutefish-privacy,cutefish-screenrecorder}`, `/usr/lib/systemd/{system/cutefish-*.service,user/xdg-document-portal.service.d/cutefish-session.conf}`, `/usr/lib/udev/rules.d/60-cutefish-*.rules`, `/usr/lib/modules-load.d/cutefish-ddc.conf`, `/usr/share/wayland-sessions/cutefish-wayland.desktop`, `/usr/share/applications/*`, `/usr/share/dbus-1/*`, `/usr/share/polkit-1/*`, `/usr/share/locale/*`. One `%config(noreplace)` entry: `/etc/fonts/conf.d/56-cutefish-sans.conf`.

- [ ] **Step 1: Write `build/specs/cutefish-core.spec`**

Pinned commit `a4c62455ff628dda79d6650bae7be2eddce05099`. `BuildRequires` adds `libva-devel libdrm-devel ffmpeg-free-devel` (the screen recorder's `libavcodec;libavformat;libavutil;libswscale` + `libva` + `libdrm`, confirmed resolvable by `ffmpeg-free-devel` alone per `Estado.md`) on top of `cutefish-toolkit-devel`. No subpackage split needed (no other component links against `cutefish-core`'s own libraries per the manifest — it only produces binaries/services). `%files` mirrors the top-level dirs listed above; `/etc/fonts/conf.d/56-cutefish-sans.conf` marked `%config(noreplace)`. Cross-check every line in `build/manifests/cutefish-core.install_manifest.txt`.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-core.spec`
Expected: exit 0.

- [ ] **Step 3: Verify install in a fresh container with `cutefish-toolkit*` pre-staged**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/x86_64/cutefish-toolkit*.rpm build/repo-staging/x86_64/cutefish-core*.rpm build/manifests/cutefish-core.install_manifest.txt`
Expected: `OK: N/N paths present`.

- [ ] **Step 4: Commit**

```bash
git add build/specs/cutefish-core.spec
git commit -m "package: cutefish-core RPM"
```

---

## Task 5: `cutefish-compositor.spec`

**Files:**
- Create: `build/specs/cutefish-compositor.spec`
- Reference: `build/manifests/cutefish-compositor.install_manifest.txt`

**Interfaces:**
- Consumes: `cutefish-toolkit-devel` (Task 2).
- Produces: `cutefish-compositor` RPM providing `/usr/bin/{cutefish-compositor,cutefish-displayctl,cutefish-screenshot}`, `/usr/libexec/cutefish-auth-helper`, `/usr/share/{applications,cutefish-compositor,licenses,locale}/*`. Two `%config(noreplace)` entries: `/etc/pam.d/cutefish-auth`, `/etc/pam.d/cutefish-auth-fingerprint`.

- [ ] **Step 1: Write `build/specs/cutefish-compositor.spec`**

Pinned commit `ee710a6b869997a06b7cb25917285fdf551bb187`. `BuildRequires` adds the compositor-specific set from `Estado.md` (`libseat-devel mesa-libgbm-devel libinput-devel libudev-devel pam-devel libxcb-devel xcb-util-devel`) on top of `cutefish-toolkit-devel`. `cutefish-auth-helper` installs at mode `0755` owned by `root:root` (confirmed in the spike — no setuid bit, no special `%attr` needed). Both `/etc/pam.d/*` files `%config(noreplace)`. Cross-check against `build/manifests/cutefish-compositor.install_manifest.txt`.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-compositor.spec`
Expected: exit 0.

- [ ] **Step 3: Verify install in a fresh container with `cutefish-toolkit*` pre-staged**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/x86_64/cutefish-toolkit*.rpm build/repo-staging/x86_64/cutefish-compositor*.rpm build/manifests/cutefish-compositor.install_manifest.txt`
Expected: `OK: N/N paths present`.

- [ ] **Step 4: Commit**

```bash
git add build/specs/cutefish-compositor.spec
git commit -m "package: cutefish-compositor RPM"
```

---

## Task 6: `cutefish-filemanager.spec`

**Files:**
- Create: `build/specs/cutefish-filemanager.spec`
- Reference: `build/manifests/filemanager.install_manifest.txt`

**Interfaces:**
- Consumes: `cutefish-toolkit-devel` (Task 2), `cutefish-framework-devel` (Task 3, for the `CutefishFiles` cmake package it exports).
- Produces: `cutefish-filemanager` RPM providing `/usr/bin/cutefish-filemanager`, `/usr/libexec/{cutefish-filemanager-daemon,cutefish-mountd}`, `/usr/share/{applications,dbus-1,locale,polkit-1}/*`.

- [ ] **Step 1: Write `build/specs/cutefish-filemanager.spec`**

Note: upstream repo is named `filemanager`; package name is `cutefish-filemanager` for namespace consistency with every other component (this task's own call, not contested by the design doc). Pinned commit `3887a8548995affa96281631ead5eb9915e0c98b`. `BuildRequires` adds `fuse3-devel libssh-devel libsmbclient-devel libmtp-devel libzip-devel libarchive-devel lzfse-devel xz-devel` on top of `cutefish-toolkit-devel` and `cutefish-framework-devel`. Cross-check against `build/manifests/filemanager.install_manifest.txt`.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-filemanager.spec`
Expected: exit 0.

- [ ] **Step 3: Verify install in a fresh container with `cutefish-toolkit*` and `cutefish-framework*` pre-staged**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/x86_64/cutefish-toolkit*.rpm build/repo-staging/x86_64/cutefish-framework*.rpm build/repo-staging/x86_64/cutefish-filemanager*.rpm build/manifests/filemanager.install_manifest.txt`
Expected: `OK: N/N paths present`.

- [ ] **Step 4: Commit**

```bash
git add build/specs/cutefish-filemanager.spec
git commit -m "package: cutefish-filemanager RPM"
```

---

## Task 7: `cutefish-settings.spec`

**Files:**
- Create: `build/specs/cutefish-settings.spec`
- Reference: `build/manifests/settings.install_manifest.txt`

**Interfaces:**
- Consumes: `cutefish-toolkit-devel` (Task 2), `cutefish-framework` (Task 3).
- Produces: `cutefish-settings` RPM providing `/usr/bin/cutefish-settings`, `/usr/share/{applications,cutefish-settings,locale,polkit-1}/*`.

- [ ] **Step 1: Write `build/specs/cutefish-settings.spec`**

Pinned commit `ea2b36b596c75c3b9eebbdab1d6f2a166b8d5dbb`. `BuildRequires` adds `libXcursor-devel libXfixes-devel` on top of `cutefish-toolkit-devel` and `cutefish-framework-devel` — **this is the dependency the pre-plan spike initially missed** (its first verification attempt silently reported success because of a `| tail` piping mistake; the real configure failed on the `xcursor` pkgconfig module until `libXcursor-devel` was installed — see `Estado.md`). Cross-check against `build/manifests/settings.install_manifest.txt`.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-settings.spec`
Expected: exit 0.

- [ ] **Step 3: Verify install in a fresh container with `cutefish-toolkit*` and `cutefish-framework*` pre-staged**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/x86_64/cutefish-toolkit*.rpm build/repo-staging/x86_64/cutefish-framework*.rpm build/repo-staging/x86_64/cutefish-settings*.rpm build/manifests/settings.install_manifest.txt`
Expected: `OK: N/N paths present`. This step's success is the actual proof the earlier spike's false-positive mistake didn't recur — it uses a fresh container and an explicit exit-code-checked harness, not a `| tail` pipeline.

- [ ] **Step 4: Commit**

```bash
git add build/specs/cutefish-settings.spec
git commit -m "package: cutefish-settings RPM"
```

---

## Task 8: `xdg-desktop-portal-cutefish.spec`

**Files:**
- Create: `build/specs/xdg-desktop-portal-cutefish.spec`
- Reference: `build/manifests/xdg-desktop-portal-cutefish.install_manifest.txt`

**Interfaces:**
- Consumes: `cutefish-toolkit-devel` (Task 2).
- Produces: `xdg-desktop-portal-cutefish` RPM providing `/usr/libexec/xdg-desktop-portal-cutefish`, `/usr/lib/systemd/user/xdg-desktop-portal-cutefish.service`, `/usr/share/dbus-1/services/org.freedesktop.impl.portal.desktop.cutefish.service`, `/usr/share/xdg-desktop-portal/{portals/cutefish.portal,cutefish-portals.conf}`.

- [ ] **Step 1: Write `build/specs/xdg-desktop-portal-cutefish.spec`**

Pinned commit `19765bcce46880e36a8cfb6b7bdcc6bd09076b59`. `BuildRequires` adds `libpipewire-0.3-devel`/`pipewire-devel`, `mesa-libgbm-devel`, `libdrm-devel` on top of `cutefish-toolkit-devel` (the compositor-capture dependencies — already confirmed available, see Task 5's list). `Requires: xdg-desktop-portal` (the base portal framework, from Rocky AppStream). Cross-check against `build/manifests/xdg-desktop-portal-cutefish.install_manifest.txt` (only 4 lines — the smallest spec in this plan).

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh xdg-desktop-portal-cutefish.spec`
Expected: exit 0.

- [ ] **Step 3: Verify install in a fresh container with `cutefish-toolkit*` pre-staged**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/x86_64/cutefish-toolkit*.rpm build/repo-staging/x86_64/xdg-desktop-portal-cutefish*.rpm build/manifests/xdg-desktop-portal-cutefish.install_manifest.txt`
Expected: `OK: N/N paths present`.

- [ ] **Step 4: Commit**

```bash
git add build/specs/xdg-desktop-portal-cutefish.spec
git commit -m "package: xdg-desktop-portal-cutefish RPM"
```

---

## Task 9: `cutefish-icons.spec`

**Files:**
- Create: `build/specs/cutefish-icons.spec`
- Reference: `build/manifests/icons.filelist.txt` (809 paths under `/usr/share/icons/Cutefish/`, captured via `find` because the upstream `CMakeLists.txt` installs through `install(SCRIPT ...)` and leaves no `install_manifest.txt`)

**Interfaces:**
- Consumes: nothing (pure data package, `BuildArch: noarch`).
- Produces: `cutefish-icons` RPM providing the whole `%{_datadir}/icons/Cutefish/` tree (freedesktop-spec icon theme, `Name=Cutefish`, `Inherits=hicolor,breeze` — confirmed in the spike). `%post`/`%postun` run `gtk-update-icon-cache` (standard practice for any icon theme package, needed so icon lookups pick it up without a logout).

- [ ] **Step 1: Write `build/specs/cutefish-icons.spec`**

`BuildArch: noarch`. Pinned commit `79e92537a2c67d7023db9fd9395b36f09de18218`. `%build`: none (data-only; `cmake -DINSTALL_PREFIX=/usr` + the install script, no compiler needed — `BuildRequires: cmake` only). `%files`: a single recursive entry `%{_datadir}/icons/Cutefish/` (RPM packages the whole directory tree; do not enumerate the 809 individual paths). `%post`: `/usr/bin/gtk-update-icon-cache -f -t %{_datadir}/icons/Cutefish &>/dev/null || :`. `%postun`: same, guarded on `$1 == 0`. Spot-check (not full diff, since this package uses one glob) that `%{_datadir}/icons/Cutefish/index.theme` and a sample of 5 paths from `build/manifests/icons.filelist.txt` land correctly.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-icons.spec`
Expected: exit 0; produces a `noarch` RPM.

- [ ] **Step 3: Verify install in a fresh container**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/noarch/cutefish-icons*.rpm build/manifests/icons.filelist.txt`
Expected: `OK: N/N paths present` (all 809 paths, since the harness checks every manifest line regardless of how the spec's `%files` expressed them).

- [ ] **Step 4: Commit**

```bash
git add build/specs/cutefish-icons.spec
git commit -m "package: cutefish-icons RPM (noarch)"
```

---

## Task 10: `cutefish-wallpapers.spec`

**Files:**
- Create: `build/specs/cutefish-wallpapers.spec`
- Reference: `build/manifests/wallpapers.install_manifest.txt` (21 paths: `/usr/share/backgrounds/cutefishos/*.jpg`, `/usr/share/cutefish/avatars/*.jpg`)

**Interfaces:**
- Consumes: nothing (`BuildArch: noarch`).
- Produces: `cutefish-wallpapers` RPM providing `%{_datadir}/backgrounds/cutefishos/` and `%{_datadir}/cutefish/avatars/`.

- [ ] **Step 1: Write `build/specs/cutefish-wallpapers.spec`**

`BuildArch: noarch`. Pinned commit `d0e37fb7e9a6498b0d5f31c51a7df3facbae15c9`. `%build`: none. `%files`: `%{_datadir}/backgrounds/cutefishos/` and `%{_datadir}/cutefish/avatars/` as two directory globs. Cross-check against the 21 lines in `build/manifests/wallpapers.install_manifest.txt`.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh cutefish-wallpapers.spec`
Expected: exit 0.

- [ ] **Step 3: Verify install in a fresh container**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/noarch/cutefish-wallpapers*.rpm build/manifests/wallpapers.install_manifest.txt`
Expected: `OK: N/N paths present`.

- [ ] **Step 4: Commit**

```bash
git add build/specs/cutefish-wallpapers.spec
git commit -m "package: cutefish-wallpapers RPM (noarch)"
```

---

## Task 11: `mactahoe-gtk-theme.spec`

**Files:**
- Create: `build/specs/mactahoe-gtk-theme.spec`

**Interfaces:**
- Consumes: nothing (`BuildArch: noarch`).
- Produces: `mactahoe-gtk-theme` RPM providing `%{_datadir}/themes/MacTahoe*/` (system-wide, not the script's `~/.themes` default).

- [ ] **Step 1: Write `build/specs/mactahoe-gtk-theme.spec`**

`BuildArch: noarch`. Pinned commit `1e45e19f510edb8cde18fa84d6cd5319f60b086b`. `BuildRequires: sassc libxml2 optipng inkscape` (the README's "install from source" dependencies). `%build`: none. `%install`: run the upstream script against the buildroot: `./install.sh -d %{buildroot}%{_datadir}/themes -n MacTahoe -c default` — a single explicit color variant (`default`), not `-c all`, to keep the package small per the design doc's DVD-size anti-objetivo (this task's own call). `%files`: `%{_datadir}/themes/MacTahoe*/`.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh mactahoe-gtk-theme.spec`
Expected: exit 0.

- [ ] **Step 3: Verify install in a fresh container, including ownership/permissions**

Run: `bash build/scripts/verify-rpm-install.sh build/repo-staging/noarch/mactahoe-gtk-theme*.rpm build/manifests/mactahoe-gtk-theme.expected.txt` (write this small expected-paths file — `%{_datadir}/themes/MacTahoe/...` top-level entries — as part of this step, since no spike manifest exists for this component yet).
Then, inside the same verification container, additionally run: `rpm -qlv mactahoe-gtk-theme | awk '$3!="root" || $4!="root" {print; exit 1}'` and `rpm -qlv mactahoe-gtk-theme | grep -E '^.w.......' | grep -v '^d' && exit 1 || true` (no non-directory file world-writable).
Expected: both the path check and the ownership/permission checks pass — this is the task that specifically covers Review Focus item 3.

- [ ] **Step 4: Commit**

```bash
git add build/specs/mactahoe-gtk-theme.spec build/manifests/mactahoe-gtk-theme.expected.txt
git commit -m "package: mactahoe-gtk-theme RPM (noarch, system-wide paths)"
```

---

## Task 12: `mactahoe-icon-theme.spec`

**Files:**
- Create: `build/specs/mactahoe-icon-theme.spec`

**Interfaces:**
- Consumes: nothing (`BuildArch: noarch`).
- Produces: `mactahoe-icon-theme` RPM providing `%{_datadir}/icons/MacTahoe*/` (system-wide, not `~/.local/share/icons`). `%post`/`%postun` run `gtk-update-icon-cache` as in Task 9.

- [ ] **Step 1: Write `build/specs/mactahoe-icon-theme.spec`**

`BuildArch: noarch`. Pinned commit `839848b9a8a38a92a6936e30c4abe35cc6f2546d`. `%build`: none. `%install`: `./install.sh -d %{buildroot}%{_datadir}/icons -n MacTahoe -t default` (single color variant, same reasoning as Task 11). `%files`: `%{_datadir}/icons/MacTahoe*/`. `%post`/`%postun`: `gtk-update-icon-cache` as in Task 9.

- [ ] **Step 2: Build it**

Run: `bash build/scripts/build-rpm.sh mactahoe-icon-theme.spec`
Expected: exit 0.

- [ ] **Step 3: Verify install in a fresh container, including ownership/permissions**

Same pattern as Task 11 Step 3: write `build/manifests/mactahoe-icon-theme.expected.txt`, run `verify-rpm-install.sh` against it, then the same `rpm -qlv` ownership/world-writable checks.
Expected: all pass.

- [ ] **Step 4: Commit**

```bash
git add build/specs/mactahoe-icon-theme.spec build/manifests/mactahoe-icon-theme.expected.txt
git commit -m "package: mactahoe-icon-theme RPM (noarch, system-wide paths)"
```

---

## Task 13: Vendorizar los runtimes solo-EPEL

**Files:**
- Create: `build/scripts/vendor-epel-runtime.sh`
- Create: `build/manifests/epel-vendor.expected.txt`

**Interfaces:**
- Consumes: nothing (operates against the `cutefish-el-rpmbuild` image's enabled `epel` repo).
- Produces: every *runtime* RPM (no `-devel`) in the transitive closure of `ffmpeg-free`, `highway`, `abseil-cpp`, `libheif`, `libjxl`, `libseat`, `lzfse-libs` copied into `build/repo-staging/x86_64/` — these become part of the Cutefish-EL repo so the installed target system never needs `epel` enabled.

- [ ] **Step 1: Write `build/scripts/vendor-epel-runtime.sh`**

Inside a `cutefish-el-rpmbuild`-based container: for each of the seven named packages, run `dnf repoquery --requires --resolve --qf '%{name}' <pkg> | sort -u` and union the results with the seven names themselves — this is the full transitive closure, not just the names already enumerated in `Estado.md` (Review Focus item 4). Then `dnf download --resolve <every name in the closure>` into `build/repo-staging/x86_64/` (and `noarch/` for any arch-independent ones). Write the final resolved package-name list to `build/manifests/epel-vendor.expected.txt`.

- [ ] **Step 2: Run it**

Run: `bash build/scripts/vendor-epel-runtime.sh`
Expected: exit 0; `build/manifests/epel-vendor.expected.txt` lists more than the 7 seed names if any transitive dependency exists beyond Rocky's own base repos.

- [ ] **Step 3: Verify the vendored set installs with EPEL disabled**

Run (in a fresh container built from `rockylinux:10` with only `baseos`/`appstream`/`crb` enabled — **no** `epel-release`): `dnf install -y --nogpgcheck build/repo-staging/x86_64/<each vendored rpm>`.
Expected: exit 0 with EPEL absent — this is the test that proves vendoring actually removed the live EPEL dependency, not just copied files that still secretly need it.

- [ ] **Step 4: Commit**

```bash
git add build/scripts/vendor-epel-runtime.sh build/manifests/epel-vendor.expected.txt
git commit -m "build: vendor EPEL-only runtime closure into the Cutefish-EL repo"
```

---

## Task 14: Crear y firmar el repo + prueba de extremo a extremo

**Files:**
- Create: `build/scripts/sign-repo.sh`
- Create: `build/gpg/cutefish-el-release.asc` (exported **public** key only — the private key is generated by this step but must not be committed; the step says explicitly where it is kept instead)
- Create: `build/cutefish-el.repo` (a `dnf`-style `.repo` file pointing at the local repo path, for use by Plan 2/3 and by this task's own test)

**Interfaces:**
- Consumes: every `.rpm` staged under `build/repo-staging/` by Tasks 2–13.
- Produces: a signed, `createrepo_c`-indexed repo at `build/repo-staging/` (now with `repodata/`), importable via `build/gpg/cutefish-el-release.asc` and usable via `build/cutefish-el.repo`. This is this plan's final deliverable — Plan 2 and Plan 3 both consume this repo directly.

- [ ] **Step 1: Write `build/scripts/sign-repo.sh`**

Inside a `cutefish-el-rpmbuild`-based container (has `gnupg2`): generate a GPG key for `Cutefish-EL Release <noreply@localhost>` if `build/gpg/private` doesn't already hold one (store the private key under `build/gpg/private/` — **not** committed, add that path to `.gitignore` in this same step), export the public key to `build/gpg/cutefish-el-release.asc`, run `rpm --addsign build/repo-staging/{x86_64,noarch}/*.rpm` with that key, then `createrepo_c build/repo-staging/`, then `gpg --detach-sign --armor build/repo-staging/repodata/repomd.xml`.

- [ ] **Step 2: Write `build/cutefish-el.repo`**

```ini
[cutefish-el]
name=Cutefish-EL
baseurl=file:///work/repo-staging
enabled=1
gpgcheck=1
gpgkey=file:///work/gpg/cutefish-el-release.asc
```

- [ ] **Step 3: Run the signing script**

Run: `bash build/scripts/sign-repo.sh`
Expected: exit 0; `build/repo-staging/repodata/repomd.xml.asc` exists; `rpm -K build/repo-staging/x86_64/cutefish-toolkit*.rpm` reports `(sha256) (RSA) ... pgp md5 OK` (signed), not `(none)`.

- [ ] **Step 4: End-to-end clean-room install test (this plan's real gate)**

In a **fresh** container from plain `rockylinux:10` (not the `cutefish-el-rpmbuild` build image — a true clean target-like room) with only `baseos`/`appstream`/`crb` enabled, **no** `epel-release`: import the public key (`rpm --import build/gpg/cutefish-el-release.asc`), drop in `build/cutefish-el.repo`, then run `dnf install -y cutefish-toolkit cutefish-framework cutefish-core cutefish-compositor cutefish-filemanager cutefish-settings xdg-desktop-portal-cutefish cutefish-icons cutefish-wallpapers mactahoe-gtk-theme mactahoe-icon-theme` **without** `--nogpgcheck`.
Expected: `dnf` resolves and installs all eleven packages and their vendored EPEL-closure dependencies successfully, with signature verification passing (no `gpgcheck` warnings), and no `epel` repo configured anywhere in the container. This is the test Review Focus item 5 names, and the condition under which this plan is actually done.

- [ ] **Step 5: Commit**

```bash
git add build/scripts/sign-repo.sh build/cutefish-el.repo build/gpg/cutefish-el-release.asc .gitignore
git commit -m "build: sign and index the Cutefish-EL repo; end-to-end clean-room install verified"
```
