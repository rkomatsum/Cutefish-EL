%global commit 19765bcce46880e36a8cfb6b7bdcc6bd09076b59
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           xdg-desktop-portal-cutefish
Version:        0.1
Release:        1%{?dist}
Summary:        xdg-desktop-portal backend for the Cutefish desktop

License:        BSD-3-Clause
URL:            https://github.com/cutefishos/xdg-desktop-portal-cutefish
Source0:        https://github.com/cutefishos/xdg-desktop-portal-cutefish/archive/%{commit}/xdg-desktop-portal-cutefish-%{shortcommit}.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  cutefish-toolkit-devel
# cutefish-toolkit's own BuildRequires list, repeated here for the same
# reason as cutefish-framework.spec (Task 3), cutefish-core.spec (Task 4),
# cutefish-compositor.spec (Task 5), cutefish-filemanager.spec (Task 6) and
# cutefish-settings.spec (Task 7): this component's CMakeLists.txt does
# find_package(CutefishToolkit REQUIRED) and links Cutefish::ToolkitBase,
# which needs the system libraries already resolved for the toolkit build
# (wayland/EGL/GLES/fontconfig/icu/image codecs/etc.) on top of the toolkit
# package itself. Confirmed concretely for this component: the real
# pkg_check_modules(... IMPORTED_TARGET wayland-client) and
# pkg_check_modules(Systemd REQUIRED IMPORTED_TARGET libsystemd) calls in
# this component's own CMakeLists.txt (not just transitively from the
# toolkit) need wayland-devel and systemd-devel present, and
# pkg_check_modules(WaylandProtocols REQUIRED wayland-protocols>=1.39)
# needs wayland-protocols-devel.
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
# xdg-desktop-portal-cutefish-specific additions (task brief / Estado.md):
# the screencast portal's compositor-capture path. Confirmed directly
# against this component's own CMakeLists.txt:
# pkg_check_modules(PipeWire REQUIRED IMPORTED_TARGET libpipewire-0.3),
# pkg_check_modules(Gbm REQUIRED IMPORTED_TARGET gbm) and
# pkg_check_modules(Libdrm REQUIRED IMPORTED_TARGET libdrm).
BuildRequires:  pipewire-devel
BuildRequires:  mesa-libgbm-devel
BuildRequires:  libdrm-devel

# Links against cutefish-toolkit's libraries at runtime (Cutefish::ToolkitBase;
# same rationale as cutefish-framework.spec/cutefish-core.spec/etc. — also
# already covered by the auto-generated libcutefish-toolkit-base.so.1()(64bit)
# Requires, kept explicit for readability). This component is itself a
# backend plugged into the base xdg-desktop-portal framework
# (org.freedesktop.impl.portal.desktop.cutefish.service's SystemdService=
# and the installed cutefish.portal/cutefish-portals.conf files are only
# meaningful with that framework installed; nothing in this package links
# against it, so it is not covered by any auto-generated Requires and needs
# an explicit one here).
#
# NOTE for whoever reviews this: these two tags are placed here, BEFORE
# %%description, deliberately. Placing "Requires:" lines AFTER %%description
# does NOT work — rpmbuild treats everything after %%description as literal
# description text until the next recognized section, so those Requires:
# lines get swallowed into the rendered Description field instead of being
# parsed as real header tags. Confirmed concretely at the time: `rpm -qp
# --info` on the then-built cutefish-compositor-0.1-1.el10.x86_64.rpm
# printed "Requires:       cutefish-toolkit(x86-64)" as literal text inside
# its Description, while `rpm -qp --requires` on that same RPM showed no
# cutefish-toolkit/cutefish-framework dependency at all (only the
# auto-generated soname Requires happened to still cover it in that
# particular case). This was flagged in the Task 8 report for the plan
# owner, and remediation commit 6b2634b ("package: fix Requires: placed
# after %%description in 5 specs") subsequently fixed all 5 affected specs
# (cutefish-compositor, cutefish-filemanager, cutefish-settings, and two
# others) to place their Requires: tags before %%description as well.
Requires:       cutefish-toolkit%{?_isa}
Requires:       xdg-desktop-portal

%description
xdg-desktop-portal-cutefish: the xdg-desktop-portal backend implementing
the Settings, FileChooser, Inhibit and ScreenCast portal interfaces for
the Cutefish desktop (Wayland screen capture via PipeWire/GBM/DRM).

%prep
%autosetup -n xdg-desktop-portal-cutefish-%{commit}

%build
# No network fetch needed for this component (unlike cutefish-toolkit's
# Skia and cutefish-framework's PDFium) — per the task brief.
%cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -G Ninja
%cmake_build

%install
%cmake_install

%files
%license LICENSE
%{_libexecdir}/xdg-desktop-portal-cutefish
%{_datadir}/xdg-desktop-portal/portals/cutefish.portal
%{_datadir}/xdg-desktop-portal/cutefish-portals.conf
%{_datadir}/dbus-1/services/org.freedesktop.impl.portal.desktop.cutefish.service
/usr/lib/systemd/user/xdg-desktop-portal-cutefish.service

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of xdg-desktop-portal-cutefish, pinned to commit %{commit}.
