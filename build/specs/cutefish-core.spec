%global commit a4c62455ff628dda79d6650bae7be2eddce05099
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           cutefish-core
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish core services, session and screen recorder

License:        BSD-3-Clause
URL:            https://github.com/cutefishos/cutefish-core
Source0:        https://github.com/cutefishos/cutefish-core/archive/%{commit}/cutefish-core-%{shortcommit}.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  cutefish-toolkit-devel
# Correction vs. the task brief (which lists only cutefish-toolkit-devel
# under "Consumes"): the real build fails without this. cutefish-core's
# cutefish-services/CMakeLists.txt does find_package(CutefishClients
# REQUIRED) directly (confirmed by the actual configure error: "Could not
# find a package configuration file provided by CutefishClients") — i.e.
# cutefish-services links against cutefish-framework's client libraries
# (accounts/appearance/audio/etc.), not just cutefish-toolkit. Needs
# cutefish-framework-devel's CutefishClientsConfig.cmake (Task 3).
BuildRequires:  cutefish-framework-devel
# cutefish-toolkit's own BuildRequires list, repeated here for the same
# reason as cutefish-framework.spec (Task 3): this component's session/
# services/screenrecorder targets link against system libraries already
# resolved for the toolkit build (wayland/EGL/GLES/fontconfig/icu/image
# codecs/etc.) on top of the toolkit package itself.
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
# build (no Skia fetch here), kept only because it was part of the
# toolkit's inherited list per the brief; harmless to include.
BuildRequires:  clang
BuildRequires:  ninja-build
BuildRequires:  python3
BuildRequires:  git
# cutefish-core-specific additions (Estado.md "Mapeo de dependencias" /
# task brief): the screenrecorder (cutefish-core/screenrecorder) needs
# libavcodec;libavformat;libavutil;libswscale (all four resolved by the
# single EPEL package ffmpeg-free-devel, confirmed in Estado.md: "expone
# esos cuatro modulos pkgconfig con los nombres exactos que Cutefish
# espera") plus libva and libdrm.
BuildRequires:  libva-devel
BuildRequires:  libdrm-devel
BuildRequires:  ffmpeg-free-devel
# Two more additions not mentioned in the task brief at all, found only by
# reading screenrecorder/CMakeLists.txt directly after the real build
# failed past the brief's BuildRequires list: it also does
# pkg_check_modules(... REQUIRED IMPORTED_TARGET gbm) and
# pkg_check_modules(... REQUIRED IMPORTED_TARGET libpipewire-0.3) (screen
# capture buffer allocation and audio capture, respectively). Both
# confirmed as real, installable Rocky 10.3 AppStream packages (`dnf list
# mesa-libgbm-devel pipewire-devel`).
BuildRequires:  mesa-libgbm-devel
BuildRequires:  pipewire-devel

# This component links against cutefish-toolkit's libraries at runtime
# (same rationale as cutefish-framework.spec, Task 3). cutefish-services
# additionally links against cutefish-framework's display/packagekit/
# powerprofiles client libraries (cutefish-services/CMakeLists.txt:
# find_package(CutefishClients REQUIRED COMPONENTS display packagekit
# powerprofiles)), confirmed by the real build failure that led to adding
# cutefish-framework-devel above.
Requires:       cutefish-toolkit%{?_isa}
Requires:       cutefish-framework%{?_isa}
# cutefish-session hard-codes the path /usr/bin/cutefish-compositor (it execs
# the compositor directly, not via any resolvable find_package/soname
# dependency) and cutefish-services starts cutefish-filemanager as the
# desktop shell. Neither is covered by the auto-generated Requires, so both
# must be declared explicitly or a session can install and still fail to
# start.
Requires:       cutefish-compositor
Requires:       cutefish-filemanager

%description
Cutefish core: the session/compositor-launch binaries
(cutefish-session, cutefish-wayland-session), the privileged system
services (applications-folder, locales, privacy, appearance/GTK sync
via cutefish-services), the polkit authentication agent, and the
screen recorder, plus their systemd units, D-Bus policy/service
files, polkit actions and udev rules.

%prep
%autosetup -n cutefish-core-%{commit}

%build
# No network fetch needed for this component (unlike cutefish-toolkit's
# Skia and cutefish-framework's PDFium) — per the task brief.
%cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -G Ninja
%cmake_build

%install
%cmake_install

%files
%license LICENSE
%{_bindir}/cutefish-appruntime
%{_bindir}/cutefish-polkit-agent
%{_bindir}/cutefish-services
%{_bindir}/cutefish-session
%{_bindir}/cutefish-wayland-session
%{_libexecdir}/cutefish-applications-folder
%{_libexecdir}/cutefish-locales
%{_libexecdir}/cutefish-privacy
%{_libexecdir}/cutefish-screenrecorder
%{_unitdir}/cutefish-applications-folder.service
%{_unitdir}/cutefish-locales.service
%{_unitdir}/cutefish-privacy.service
%{_userunitdir}/xdg-document-portal.service.d/cutefish-session.conf
%{_udevrulesdir}/60-cutefish-privacy.rules
%{_udevrulesdir}/60-cutefish-ddc.rules
%{_modulesloaddir}/cutefish-ddc.conf
%{_datadir}/wayland-sessions/cutefish-wayland.desktop
%{_datadir}/applications/cutefish-mimeapps.list
%{_datadir}/dbus-1/system.d/org.cutefish.ApplicationsFolder.conf
%{_datadir}/dbus-1/system.d/org.cutefish.Locales.conf
%{_datadir}/dbus-1/system.d/org.cutefish.Privacy.conf
%{_datadir}/dbus-1/system-services/org.cutefish.ApplicationsFolder.service
%{_datadir}/dbus-1/system-services/org.cutefish.Locales.service
%{_datadir}/dbus-1/system-services/org.cutefish.Privacy.service
%{_datadir}/polkit-1/actions/org.cutefish.applications-folder.policy
%{_datadir}/polkit-1/actions/org.cutefish.locales.policy
%{_datadir}/polkit-1/actions/org.cutefish.privacy.policy
%{_datadir}/cutefish-services/gtk/gtk-3.0.css
%{_datadir}/cutefish-services/gtk/gtk-4.0.css
%config(noreplace) /etc/fonts/conf.d/56-cutefish-sans.conf
%{_datadir}/locale/*/LC_MESSAGES/cutefish-core.mo

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-core, pinned to commit %{commit}.
