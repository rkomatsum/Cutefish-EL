%global commit 111537ff7c6a92f41dcd96ca60f53cacc83b770c
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           cutefish-toolkit
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish UI toolkit

License:        BSD-3-Clause
URL:            https://github.com/cutefishos/cutefish-toolkit
Source0:        https://github.com/cutefishos/cutefish-toolkit/archive/%{commit}/cutefish-toolkit-%{shortcommit}.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  wayland-devel
BuildRequires:  wayland-protocols-devel
BuildRequires:  mesa-libEGL-devel
# "mesa-libGLES-devel" (the name used in Estado.md/the plan text) is not an
# installable package on Rocky 10.3 — confirmed in build/Containerfile.rpmbuild
# (Task 1). The real package providing glesv2.pc / GLES2/gl2.h / libGLESv2.so
# is libglvnd-devel.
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
# Needed by scripts/fetch-skia.sh and the Skia build it drives (cmake/Skia.cmake
# finds clang/clang++/ninja directly, independent of the project's own gcc/g++).
# "clang++" is not a separate installable package (confirmed in
# build/Containerfile.rpmbuild, Task 1) — the clang package already provides
# the /usr/bin/clang++ binary.
BuildRequires:  clang
BuildRequires:  ninja-build
BuildRequires:  python3
BuildRequires:  git

# cutefish-toolkit dlopen()s libjxl at runtime (upstream src/ui/jxl_library.cpp)
# rather than linking it directly, so RPM's automatic dependency generator
# (which only scans ELF NEEDED entries) never picks it up. Without this
# explicit Requires, a session can install cleanly and still fail to start
# whenever JPEG XL decoding is touched, on a system that never separately
# pulled in libjxl.
Requires:       libjxl%{?_isa}

%description
Cutefish UI toolkit: the Skia-backed UI library and base/support library
shared by every Cutefish desktop component.

%package devel
Summary:        Development files for %{name}
Requires:       %{name}%{?_isa} = %{version}-%{release}

%description devel
Headers and CMake package files for building against %{name}, the Cutefish
UI toolkit.

%prep
%autosetup -n cutefish-toolkit-%{commit}

%build
# Fetches the pinned Skia revision (and GN) from Google's source servers.
# Requires network access at build time — a deliberate, documented deviation
# from normal Fedora packaging convention for this unofficial repo.
bash scripts/fetch-skia.sh

%cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -G Ninja
%cmake_build

%install
%cmake_install

%files
%license LICENSE
%{_libdir}/libcutefish-toolkit.so.1*
%{_libdir}/libcutefish-toolkit-base.so.1*
%{_datadir}/locale/*/LC_MESSAGES/cutefish-toolkit.mo

%files devel
%{_includedir}/cutefish-toolkit/
%{_includedir}/cutefish-toolkit-base/
%{_libdir}/libcutefish-toolkit.so
%{_libdir}/libcutefish-toolkit-base.so
%{_libdir}/cmake/CutefishToolkit/

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-toolkit, pinned to commit %{commit}.
