%global commit ea2b36b596c75c3b9eebbdab1d6f2a166b8d5dbb
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           cutefish-settings
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish system settings application

License:        BSD-3-Clause
URL:            https://github.com/cutefishos/settings
Source0:        https://github.com/cutefishos/settings/archive/%{commit}/settings-%{shortcommit}.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  cutefish-toolkit-devel
BuildRequires:  cutefish-framework-devel
# cutefish-toolkit's own BuildRequires list, repeated here for the same
# reason as cutefish-framework.spec (Task 3), cutefish-core.spec (Task 4),
# cutefish-compositor.spec (Task 5) and cutefish-filemanager.spec (Task 6):
# this component links against system libraries already resolved for the
# toolkit build (wayland/EGL/GLES/fontconfig/icu/image codecs/etc.) on top
# of the toolkit package itself.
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
# cutefish-settings-specific addition (task brief / Estado.md): this is
# the dependency the pre-plan spike initially missed. Its first
# verification attempt silently reported "exit 0" because of a `| tail`
# piping mistake that always reports pipeline success regardless of the
# real command's exit code; the real configure had actually failed —
# src/pages/cursortheme/page.cmake does pkg_check_modules(... xcursor ...),
# which needs the "xcursor" pkgconfig module, only provided once
# libXcursor-devel (and libXfixes-devel alongside it, also from AppStream)
# were installed and the build was re-verified with an explicit exit code
# check instead of a piped command.
BuildRequires:  libXcursor-devel
BuildRequires:  libXfixes-devel

# Links against cutefish-toolkit's libraries at runtime (same rationale
# as cutefish-framework.spec/cutefish-core.spec/cutefish-compositor.spec/
# cutefish-filemanager.spec) and against cutefish-framework's client
# libraries (accounts/appearance/display/network/etc.) per the task
# brief's "Consumes" line.
Requires:       cutefish-toolkit%{?_isa}
Requires:       cutefish-framework%{?_isa}

%description
Cutefish system settings: the cutefish-settings GUI application for
configuring appearance, network, bluetooth, accounts, display, power,
date/time, cursor theme and other desktop settings, plus its desktop
entry, translations and polkit rules for date/time and device-name
changes.

%prep
%autosetup -n settings-%{commit}

%build
# No network fetch needed for this component (unlike cutefish-toolkit's
# Skia and cutefish-framework's PDFium) — per the task brief.
%cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -G Ninja
%cmake_build

%install
%cmake_install

%files
%license LICENSE
%{_bindir}/cutefish-settings
%{_datadir}/cutefish-settings/
%{_datadir}/applications/cutefish-settings.desktop
%{_datadir}/polkit-1/rules.d/60-cutefish-datetime.rules
%{_datadir}/polkit-1/rules.d/60-cutefish-device-name.rules
%{_datadir}/locale/*/LC_MESSAGES/cutefish-settings.mo

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-settings, pinned to commit %{commit}.
