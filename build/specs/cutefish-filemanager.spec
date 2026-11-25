%global commit 3887a8548995affa96281631ead5eb9915e0c98b
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           cutefish-filemanager
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish file manager

License:        BSD-3-Clause
URL:            https://github.com/cutefishos/filemanager
Source0:        https://github.com/cutefishos/filemanager/archive/%{commit}/filemanager-%{shortcommit}.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  cutefish-toolkit-devel
BuildRequires:  cutefish-framework-devel
# cutefish-toolkit's own BuildRequires list, repeated here for the same
# reason as cutefish-framework.spec (Task 3), cutefish-core.spec (Task 4)
# and cutefish-compositor.spec (Task 5): this component links against
# system libraries already resolved for the toolkit build (wayland/EGL/
# GLES/fontconfig/icu/image codecs/etc.) on top of the toolkit package
# itself.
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
# cutefish-filemanager-specific additions (task brief / Estado.md "Mapeo
# de dependencias" → filemanager): FUSE-mounted filesystems (sshfs/smb/
# mtp via cutefish-mountd), archive handling (zip/7z/tar/lzfse-compressed
# Apple archives) and xz/lzma support.
BuildRequires:  fuse3-devel
BuildRequires:  libssh-devel
BuildRequires:  libsmbclient-devel
BuildRequires:  libmtp-devel
BuildRequires:  libzip-devel
BuildRequires:  libarchive-devel
BuildRequires:  lzfse-devel
BuildRequires:  xz-devel
# Upstream's CMakeLists.txt does find_package(BZip2 REQUIRED) and links
# BZip2::BZip2 (archive handling). Only built before without this because
# the build image happened to already have bzip2-devel installed
# transitively; declare it explicitly so the real BuildRequires list
# doesn't depend on that accident.
BuildRequires:  bzip2-devel

# Links against cutefish-toolkit's libraries at runtime (same rationale
# as cutefish-framework.spec/cutefish-core.spec/cutefish-compositor.spec)
# and against cutefish-framework's CutefishFiles library (per the task
# brief's "Consumes" line: the CutefishFiles cmake package).
Requires:       cutefish-toolkit%{?_isa}
Requires:       cutefish-framework%{?_isa}

%description
Cutefish file manager: the cutefish-filemanager GUI application, its
background daemon (cutefish-filemanager-daemon, exposing the
org.cutefish.FileOperations/FileManager1/FilePreview D-Bus services)
and the remote/removable filesystem mount helper (cutefish-mountd,
exposing org.cutefish.Mounts1), plus their D-Bus service files, polkit
rules, desktop entry and translations.

%prep
%autosetup -n filemanager-%{commit}

%build
# No network fetch needed for this component (unlike cutefish-toolkit's
# Skia and cutefish-framework's PDFium) — per the task brief.
%cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -G Ninja
%cmake_build

%install
%cmake_install

%files
%license LICENSE
%{_bindir}/cutefish-filemanager
%{_libexecdir}/cutefish-filemanager-daemon
%{_libexecdir}/cutefish-mountd
%{_datadir}/applications/cutefish-filemanager.desktop
%{_datadir}/dbus-1/services/org.cutefish.FileManager1.service
%{_datadir}/dbus-1/services/org.cutefish.FileOperations.service
%{_datadir}/dbus-1/services/org.cutefish.FilePreview.service
%{_datadir}/dbus-1/services/org.cutefish.Mounts1.service
%{_datadir}/polkit-1/rules.d/60-cutefish-filemanager.rules
%{_datadir}/locale/*/LC_MESSAGES/cutefish-filemanager.mo

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-filemanager, pinned to commit %{commit}.
