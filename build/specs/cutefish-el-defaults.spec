Name:           cutefish-el-defaults
Version:        0.1
Release:        1%{?dist}
Summary:        Cutefish-EL default session configuration and SDDM enablement

License:        MIT
URL:            https://github.com/rkomatsum/Cutefish-EL
BuildArch:      noarch

Requires:       sddm
Requires:       mactahoe-icon-theme
Requires:       google-noto-sans-fonts
Requires:       cutefish-core
Requires(post): systemd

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
# NOTE (final-review fix, finding C1): the real settings key Cutefish's
# ThemeManager reads is "Appearance/Font" (confirmed against the actual
# source, cutefish-core/cutefish-services/appearance/thememanager.cpp:
# `static const std::string s_systemFontName = "Appearance/Font";`).
# "SystemFontName" is only the C++ *variable* name, never a literal
# settings key -- using it here as the key would make this setting
# silently no-op. The on-disk INI key is just "Font" within the
# [Appearance] group (the "Appearance/" prefix is the group name).
#
# NOTE (final-review fix, finding I2): this file's IconTheme is the one
# setting that genuinely gets synced to GTK automatically, via
# ThemeManager::updateGtk3Config() -- but only the GTK *icon* theme.
# Current Cutefish hard-codes the GTK *widget* theme to Adwaita/
# Adwaita-dark (gtksettings.cpp: `gtkTheme = darkMode ? "Adwaita-dark" :
# "Adwaita"`) with no settable override, so mactahoe-gtk-theme is
# installed and available but never automatically made the active GTK
# widget theme. That gap is formally descoped from this plan -- see
# Diseno-Plan2-Tema-Sesion-Impresion.md, "Known gaps carried into Plan 3".
cat > %{buildroot}%{_sysconfdir}/skel/.config/cutefish/services.conf <<'EOF'
[Appearance]
IconTheme=MacTahoe-light
Font=Noto Sans
FixedFont=Noto Mono
EOF

%files
%dir %{_sysconfdir}/skel/.config/cutefish
%config(noreplace) %{_sysconfdir}/skel/.config/cutefish/services.conf

%post
# $1 -eq 1: fresh install only. On upgrade ($1 > 1) these must NOT re-run:
# re-running systemctl set-default/enable on every upgrade would silently
# overwrite an admin who deliberately chose multi-user.target, or a
# different display manager, after the initial install. Standard RPM
# %%post convention -- see rpm(8), "Triggers and Scriplets".
#
# stderr is intentionally left unredirected (not sent to /dev/null): a
# real failure here (e.g. "File exists" if something else already owns
# display-manager.service) should still be visible in the transaction
# log, even though `|| :` deliberately keeps it from aborting the
# package transaction -- matching this project's "no swallowed stderr"
# convention everywhere else in build/.
if [ "$1" -eq 1 ]; then
    systemctl enable sddm.service || :
    systemctl set-default graphical.target || :
fi

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of cutefish-el-defaults.
