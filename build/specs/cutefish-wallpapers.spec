%global commit d0e37fb7e9a6498b0d5f31c51a7df3facbae15c9
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           cutefish-wallpapers
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish default wallpapers and user avatar images

License:        LicenseRef-Unsplash
URL:            https://github.com/cutefishos/wallpapers
Source0:        https://github.com/cutefishos/wallpapers/archive/%{commit}/wallpapers-%{shortcommit}.tar.gz

BuildArch:      noarch

%description
Default desktop wallpapers (installed under
%{_datadir}/backgrounds/cutefishos/) and the stock user avatar images
(installed under %{_datadir}/cutefish/avatars/) shipped with Cutefish.
Pure data package: no binaries, no build step.

%prep
%autosetup -n wallpapers-%{commit}

%build
# Pure data package: nothing to compile.

%install
# Mirrors upstream's CMakeLists.txt install() rules (sources/ and avatars/)
# without requiring cmake: plain JPEG files copied with mode 0644.
install -d %{buildroot}%{_datadir}/backgrounds/cutefishos
install -m 0644 sources/*.jpg %{buildroot}%{_datadir}/backgrounds/cutefishos/
install -d %{buildroot}%{_datadir}/cutefish/avatars
install -m 0644 avatars/*.jpg %{buildroot}%{_datadir}/cutefish/avatars/

%files
%license LICENSE
%{_datadir}/backgrounds/cutefishos/
%{_datadir}/cutefish/avatars/

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-wallpapers, pinned to commit %{commit}.
