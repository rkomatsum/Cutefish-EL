%global commit ee710a6b869997a06b7cb25917285fdf551bb187
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           cutefish-compositor
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish Wayland compositor

License:        BSD-3-Clause
URL:            https://github.com/cutefishos/cutefish-compositor
Source0:        https://github.com/cutefishos/cutefish-compositor/archive/%{commit}/cutefish-compositor-%{shortcommit}.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  cutefish-toolkit-devel
# Correction vs. the task brief (which lists only cutefish-toolkit-devel
# under "Consumes"): the real build fails without this. Estado.md's spike
# notes already flagged this as pending ("Depende tambien de
# CutefishClients (target de cutefish-framework, componente accounts) -
# pendiente de build conjunto para confirmar") and the real configure
# confirms it: CMakeLists.txt does find_package(CutefishClients REQUIRED)
# directly (error: "Could not find a package configuration file provided
# by CutefishClients"), same root cause as cutefish-core.spec (Task 4).
# Needs cutefish-framework-devel's CutefishClientsConfig.cmake (Task 3).
BuildRequires:  cutefish-framework-devel
# cutefish-toolkit's own BuildRequires list, repeated here for the same
# reason as cutefish-framework.spec (Task 3) and cutefish-core.spec
# (Task 4): this component's compositor/displayctl/screenshot/auth-helper
# targets link against system libraries already resolved for the toolkit
# build (wayland/EGL/GLES/fontconfig/icu/image codecs/etc.) on top of the
# toolkit package itself.
BuildRequires:  wayland-devel
BuildRequires:  wayland-protocols-devel
BuildRequires:  mesa-libEGL-devel
# Same correction as cutefish-toolkit.spec (Task 2): "mesa-libGLES-devel"
# (the name used in Estado.md/the plan text) is not an installable package
# on Rocky 10.3 — confirmed in build/Containerfile.rpmbuild (Task 1). The
# real package providing glesv2.pc / GLES2/gl2.h / libGLESv2.so is
# libglvnd-devel.
BuildRequires:  libglvnd-devel
BuildRequires:  fontconfig-devel
BuildRequires:  libxkbcommon-devel
BuildRequires:  systemd-devel
BuildRequires:  libicu-devel
BuildRequires:  libpng-devel
BuildRequires:  libwebp-devel
BuildRequires:  libtiff-devel
BuildRequires:  libheif-devel
BuildRequires:  libjxl-devel
BuildRequires:  freetype-devel
BuildRequires:  harfbuzz-devel
BuildRequires:  libjpeg-turbo-devel
BuildRequires:  zlib-ng-compat-devel
BuildRequires:  expat-devel
# Same correction as cutefish-toolkit.spec (Task 2): "clang++" is not a
# separate installable package — the clang package already provides the
# /usr/bin/clang++ binary. Not actually required by this component's own
# build (no Skia/PDFium fetch here), kept only because it was part of the
# toolkit's inherited list per the brief; harmless to include.
BuildRequires:  clang
BuildRequires:  ninja-build
BuildRequires:  python3
BuildRequires:  git
# cutefish-compositor-specific additions (Estado.md "Mapeo de
# dependencias" / task brief): seat management, GBM buffer allocation,
# libinput, udev, PAM (cutefish-auth-helper) and the XCB/XWayland bridge.
BuildRequires:  libseat-devel
BuildRequires:  mesa-libgbm-devel
BuildRequires:  libinput-devel
BuildRequires:  libudev-devel
BuildRequires:  pam-devel
BuildRequires:  libxcb-devel
BuildRequires:  xcb-util-devel

# This component links against cutefish-toolkit's libraries at runtime
# (same rationale as cutefish-framework.spec and cutefish-core.spec).
# It additionally links against cutefish-framework's CutefishClients
# (accounts) library at runtime, per the find_package(CutefishClients
# REQUIRED) discovered above.
Requires:       cutefish-toolkit%{?_isa}
Requires:       cutefish-framework%{?_isa}
# cutefish-compositor launches /usr/bin/Xwayland directly (XWayland bridge),
# but nothing in this package links against it, so no auto-generated
# Requires covers it. Without xorg-x11-server-Xwayland installed, XWayland
# app support silently fails at runtime.
Requires:       xorg-x11-server-Xwayland

%description
Cutefish compositor: the Wayland compositor/shell itself
(cutefish-compositor), the display configuration CLI
(cutefish-displayctl), the screenshot/screen-recording picker
(cutefish-screenshot), and the privileged login/unlock authentication
helper (cutefish-auth-helper) with its PAM service files.

%prep
%autosetup -n cutefish-compositor-%{commit}

%build
# No network fetch needed for this component (unlike cutefish-toolkit's
# Skia and cutefish-framework's PDFium) — per the task brief.
%cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -G Ninja
%cmake_build

%install
%cmake_install

%files
# Unlike cutefish-toolkit/cutefish-core/cutefish-framework (Tasks 2-4),
# where the bare "%%license LICENSE" form auto-copies the source tree's
# top-level LICENSE into %%{_datadir}/licenses/%%{name}/ for us, this
# component's own CMakeLists.txt already installs these 6 files directly
# under that same path via install(FILES ...) (upstream CMakeLists.txt:989
# for LICENSE/LICENSE.chromium/LICENSE.sommelier, :996-997 for the three
# *.xml protocol license files). They are therefore listed here by their
# real absolute path instead of the auto-copy form, to match what
# %%cmake_install actually puts on disk.
%license %{_datadir}/licenses/%{name}/LICENSE
%license %{_datadir}/licenses/%{name}/LICENSE.chromium
%license %{_datadir}/licenses/%{name}/LICENSE.sommelier
%{_datadir}/licenses/%{name}/input-method-unstable-v2.xml
%{_datadir}/licenses/%{name}/virtual-keyboard-unstable-v1.xml
%{_datadir}/licenses/%{name}/xwayland-shell-v1.xml
%{_bindir}/cutefish-compositor
%{_bindir}/cutefish-displayctl
%{_bindir}/cutefish-screenshot
%{_libexecdir}/cutefish-auth-helper
%config(noreplace) /etc/pam.d/cutefish-auth
%config(noreplace) /etc/pam.d/cutefish-auth-fingerprint
%{_datadir}/cutefish-compositor/
%{_datadir}/applications/cutefish-screenshot.desktop
%{_datadir}/locale/*/LC_MESSAGES/cutefish-compositor.mo

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-compositor, pinned to commit %{commit}.
