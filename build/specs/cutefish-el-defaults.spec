Name:           cutefish-el-defaults
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish-EL default session configuration and SDDM enablement

License:        MIT
URL:            https://github.com/cutefishos
BuildArch:      noarch

Requires:       sddm

%description
Project-specific glue package for Cutefish-EL: ships the default
skeleton configuration for new users (%{_sysconfdir}/skel/.config/cutefish/
services.conf, setting the default icon theme and system font) and a post
install scriptlet that enables sddm.service and sets the default systemd
target to graphical.target, so a freshly installed system boots straight
into a graphical SDDM login screen with Cutefish's intended defaults
already in place for any new user account. No upstream source: this is
packaging-only, written for this project.

%build
# Nothing to compile: this package only writes one config file in
# %%install and carries a %%post scriptlet.

%install
mkdir -p %{buildroot}%{_sysconfdir}/skel/.config/cutefish
cat > %{buildroot}%{_sysconfdir}/skel/.config/cutefish/services.conf <<'EOF'
[Appearance]
IconTheme=MacTahoe-light
SystemFontName=Noto Sans
EOF

%files
%config(noreplace) %{_sysconfdir}/skel/.config/cutefish/services.conf

%post
systemctl enable sddm.service >/dev/null 2>&1 || :
systemctl set-default graphical.target >/dev/null 2>&1 || :

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-el-defaults.
