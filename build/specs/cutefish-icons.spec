%global commit 79e92537a2c67d7023db9fd9395b36f09de18218
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           cutefish-icons
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish freedesktop icon theme

License:        GPL-3.0-only
URL:            https://github.com/cutefishos/icons
Source0:        https://github.com/cutefishos/icons/archive/%{commit}/icons-%{shortcommit}.tar.gz

BuildArch:      noarch

BuildRequires:  cmake

%description
Cutefish's own icon theme ("Cutefish", freedesktop icon theme spec,
Name=Cutefish, Inherits=hicolor,breeze): SVG icons for actions, apps,
devices, emblems, mimetypes, places and status, installed system-wide
under %{_datadir}/icons/Cutefish/.

%prep
%autosetup -n icons-%{commit}

%build
# Pure data package: upstream's CMakeLists.txt declares
# project(Cutefish VERSION 1.0 LANGUAGES NONE) -- there is nothing to
# compile, so this step only configures cmake. The install step's
# cmake_install macro then drives the upstream install(SCRIPT ...)
# (cmake/install-theme.cmake.in), which copies src/ and links/ into the
# theme directory, creates the actions@2x/@3x-style symlinks for every
# category, and (when gtk-update-icon-cache is available, as it is in
# this build image) regenerates icon-theme.cache.
%cmake -DINSTALL_PREFIX=/usr

%install
%cmake_install

%files
%license LICENSE
%{_datadir}/icons/Cutefish/

%post
/usr/bin/gtk-update-icon-cache -f -t %{_datadir}/icons/Cutefish &>/dev/null || :

%postun
if [ $1 -eq 0 ] ; then
    /usr/bin/gtk-update-icon-cache -f -t %{_datadir}/icons/Cutefish &>/dev/null || :
fi

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-icons, pinned to commit %{commit}.
