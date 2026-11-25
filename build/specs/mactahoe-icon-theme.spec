%global commit 839848b9a8a38a92a6936e30c4abe35cc6f2546d
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           mactahoe-icon-theme
Version:        0.1
Release:        1%{?dist}
Summary:        MacOS Tahoe-styled icon theme (MacTahoe), system-wide install

License:        GPL-3.0-only
URL:            https://github.com/vinceliuice/MacTahoe-icon-theme
Source0:        https://github.com/vinceliuice/MacTahoe-icon-theme/archive/%{commit}/MacTahoe-icon-theme-%{shortcommit}.tar.gz

BuildArch:      noarch

# install.sh's install() function calls gtk-update-icon-cache
# unconditionally (not gated by any "if available" check, unlike
# cutefish-icons.spec's CMake-driven install path) every time it writes a
# theme directory, so the binary must exist at build time or %%install
# aborts under `set -eo pipefail`. gtk-update-icon-cache already happens to
# be present transitively in this build image, but declaring it here keeps
# that build-time dependency explicit rather than accidental.
BuildRequires:  gtk-update-icon-cache

%description
The "MacTahoe" freedesktop icon theme (Name=MacTahoe, Inherits=hicolor,breeze),
built from upstream's own install.sh rather than a CMake build -- this
project never ships a CMake manifest for it. Installed system-wide under
%{_datadir}/icons/ (not the script's user-home ~/.local/share/icons
default), as the default icon theming for Cutefish-EL's Tahoe-inspired
desktop look, pairing with the mactahoe-gtk-theme package's Light GTK
variant. Each installed theme directory also bundles upstream's own
Xcursor cursor theme (cursors/, cursors_scalable/ subdirectories), which
install.sh writes unconditionally alongside the icon set -- there is no
flag to disable that.

%prep
%autosetup -n MacTahoe-icon-theme-%{commit}

%build
# Pure data package: no compiled binaries. install.sh (run in %%install)
# does the real work -- assembling the icon/cursor theme tree -- there is
# nothing of our own to configure or build first.

%install
# Unlike MacTahoe-gtk-theme's install.sh (Task 11), THIS install.sh (same
# upstream org, different repo/script) has no -c/--color flag at all: its
# `colors` array is declared empty and nothing in the whole argument-parsing
# loop ever appends to it, so it always falls back to installing every
# entry of COLOR_VARIANTS=('' '-light' '-dark') for whichever -t accent is
# chosen -- confirmed by reading install.sh's source at the pinned commit,
# not assumed from the plan's suggested invocation. "-t default" IS a real,
# valid flag here (THEME_VARIANTS[0] = '', the un-accented color-accent
# variant), unlike MacTahoe-gtk-theme's invalid "-c default".
#
# Running install.sh with just "-t default" therefore unconditionally
# produces THREE top-level theme directories: MacTahoe (base), MacTahoe-light
# and MacTahoe-dark -- each one also gets upstream's Xcursor cursor theme
# (cursors/, cursors_scalable/) merged in by install_cursor_theme(), which
# likewise loops over all of COLOR_VARIANTS with no flag to restrict it.
#
# Source inspection of the install() function shows the "-light" variant is
# NOT self-contained: it symlinks several categories (actions, animations,
# apps, categories, devices, emotes, emblems, mimes, places, preferences,
# status/symbolic) back into the base (no-suffix) MacTahoe directory via
# relative symlinks (../MacTahoe/...). So keeping "-light" requires also
# keeping the un-suffixed base directory; there is no way to ship a
# self-contained "light-only" result.
#
# Applying the same ruling as Task 11 (prefer the light-leaning/default
# variant, matching Cutefish's light-by-day native shell default and
# pairing with mactahoe-gtk-theme's installed Light variant): keep MacTahoe
# (base, required as -light's symlink target) and MacTahoe-light (the
# variant meant to pair with a Light GTK/shell theme), and prune
# MacTahoe-dark below -- confirmed nothing else symlinks into it, so
# removing it is safe and roughly halves installed size (~40 MiB of the
# ~125 MiB three-variant result, verified by an actual trial run in this
# project's build image).
./install.sh -d %{buildroot}%{_datadir}/icons -n MacTahoe -t default
rm -rf %{buildroot}%{_datadir}/icons/MacTahoe-dark

%files
%license COPYING
%{_datadir}/icons/MacTahoe/
%{_datadir}/icons/MacTahoe-light/

%post
/usr/bin/gtk-update-icon-cache -f -t %{_datadir}/icons/MacTahoe &>/dev/null || :
/usr/bin/gtk-update-icon-cache -f -t %{_datadir}/icons/MacTahoe-light &>/dev/null || :

%postun
if [ $1 -eq 0 ] ; then
    /usr/bin/gtk-update-icon-cache -f -t %{_datadir}/icons/MacTahoe &>/dev/null || :
    /usr/bin/gtk-update-icon-cache -f -t %{_datadir}/icons/MacTahoe-light &>/dev/null || :
fi

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of mactahoe-icon-theme, driving upstream's install.sh
  into %{_datadir}/icons (system-wide) with the base MacTahoe directory plus
  its MacTahoe-light companion variant (MacTahoe-dark pruned), pinned to
  commit %{commit}.
