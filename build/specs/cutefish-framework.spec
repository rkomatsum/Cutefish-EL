%global commit 14c7d5788a48930bf980d84164bdf9721f379e33
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           cutefish-framework
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish desktop framework (hardware/service client libraries)

License:        BSD-3-Clause
URL:            https://github.com/cutefishos/cutefish-framework
Source0:        https://github.com/cutefishos/cutefish-framework/archive/%{commit}/cutefish-framework-%{shortcommit}.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  cutefish-toolkit-devel
# cutefish-toolkit's own BuildRequires list, repeated here because this
# component's clients/pdf/files targets link against system libraries
# already resolved for the toolkit build (wayland/EGL/GLES/fontconfig/
# icu/image codecs/etc.) on top of the toolkit package itself.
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
# cutefish-framework-specific additions (Estado.md "Mapeo de dependencias"):
# clients/audio needs libpipewire-0.3/libspa-0.2; pdf (PDFium bridge) needs
# lcms2, openjpeg2, highway (EPEL) and abseil-cpp (EPEL).
BuildRequires:  pipewire-devel
BuildRequires:  lcms2-devel
BuildRequires:  openjpeg2-devel
BuildRequires:  highway-devel
BuildRequires:  abseil-cpp-devel
# scripts/fetch-pdfium.sh needs curl/git/base64, all already pulled in
# above or part of the base image.

# The client libraries built here link against libcutefish-toolkit*.so.1
# at runtime (per the task brief). Rpmbuild's automatic ELF dependency
# generator would likely infer this anyway, but it is declared explicitly
# per the brief.
Requires:       cutefish-toolkit%{?_isa}

%description
Cutefish desktop framework: the client libraries used by Cutefish shell
components to talk to system services (accounts, appearance, audio,
bluez, display, fprint, networkmanager, packagekit, powerprofiles,
timedate, upower), plus the files and PDF (PDFium-backed) libraries.

%package devel
Summary:        Development files for %{name}
Requires:       %{name}%{?_isa} = %{version}-%{release}
# Not spelled out verbatim in the task brief, but required for correctness
# (Review Focus item 1 in the plan: "find_package(CutefishX REQUIRED) fails
# for a dependent package built from the RPM, not the build tree"):
# clients/CutefishClientsConfig.cmake.in, files/CutefishFilesConfig.cmake.in
# and pdf/CutefishPdfConfig.cmake.in (confirmed by reading the upstream
# source at the pinned commit) each call
# find_dependency(CutefishToolkit) — i.e. they need
# cutefish-toolkit-devel's CutefishToolkitConfig.cmake installed, not just
# the cutefish-toolkit runtime library. Without this Requires, a consumer
# that installs only cutefish-framework-devel would hit exactly that
# find_package failure.
Requires:       cutefish-toolkit-devel%{?_isa}

%description devel
Headers and CMake package files for building against %{name}, the
Cutefish desktop framework client libraries.

%prep
%autosetup -n cutefish-framework-%{commit}

%build
# Fetches the pinned PDFium revision (sparse checkout) from Google's
# source servers. Requires network access at build time — a deliberate,
# documented deviation from normal Fedora packaging convention for this
# unofficial repo (same deviation as cutefish-toolkit's fetch-skia.sh).
bash scripts/fetch-pdfium.sh

%cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -G Ninja
%cmake_build

%install
%cmake_install

%files
%license LICENSE
%{_libdir}/libcutefish-accounts-client.so.1*
%{_libdir}/libcutefish-appearance-client.so.1*
%{_libdir}/libcutefish-audio-client.so.1*
%{_libdir}/libcutefish-bluez-client.so.1*
%{_libdir}/libcutefish-display-client.so.1*
%{_libdir}/libcutefish-fprint-client.so.1*
%{_libdir}/libcutefish-networkmanager-client.so.1*
%{_libdir}/libcutefish-packagekit-client.so.1*
%{_libdir}/libcutefish-powerprofiles-client.so.1*
%{_libdir}/libcutefish-timedate-client.so.1*
%{_libdir}/libcutefish-upower-client.so.1*
%{_libdir}/libcutefish-files.so.1*
%{_libdir}/libcutefish-files-thumbnails.so.1*
%{_libdir}/libcutefish-pdf.so.1*
%{_datadir}/locale/*/LC_MESSAGES/cutefish-framework.mo

%files devel
%{_includedir}/cutefish/
%{_libdir}/libcutefish-accounts-client.so
%{_libdir}/libcutefish-appearance-client.so
%{_libdir}/libcutefish-audio-client.so
%{_libdir}/libcutefish-bluez-client.so
%{_libdir}/libcutefish-display-client.so
%{_libdir}/libcutefish-fprint-client.so
%{_libdir}/libcutefish-networkmanager-client.so
%{_libdir}/libcutefish-packagekit-client.so
%{_libdir}/libcutefish-powerprofiles-client.so
%{_libdir}/libcutefish-timedate-client.so
%{_libdir}/libcutefish-upower-client.so
%{_libdir}/libcutefish-files.so
%{_libdir}/libcutefish-files-thumbnails.so
%{_libdir}/libcutefish-pdf.so
%{_libdir}/cmake/CutefishClients/
%{_libdir}/cmake/CutefishFiles/
%{_libdir}/cmake/CutefishPdf/

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-framework, pinned to commit %{commit}.
