%global commit 1e45e19f510edb8cde18fa84d6cd5319f60b086b
%global shortcommit %(c=%{commit}; echo ${c:0:12})

Name:           mactahoe-gtk-theme
Version:        0.1
Release:        1%{?dist}
Summary:        MacOS Tahoe-styled GTK theme (MacTahoe), system-wide install

License:        MIT
URL:            https://github.com/vinceliuice/MacTahoe-gtk-theme
Source0:        https://github.com/vinceliuice/MacTahoe-gtk-theme/archive/%{commit}/MacTahoe-gtk-theme-%{shortcommit}.tar.gz

BuildArch:      noarch

# sassc/libxml2 (xmllint) are the README's documented "install from source"
# dependencies that install.sh actually exercises (libs/lib-install.sh
# install_theme_deps(): sassc to compile the theme's .scss, xmllint to
# process some XML assets). glib2-devel (glib-compile-resources) is a third
# real dependency of that same function: the README's "Install from source
# deps" section does list it by name for Fedora/RedHat, it was just missed
# on the first pass here. sudo is required too, for an unrelated reason:
# install.sh sources libs/lib-core.sh, which unconditionally evaluates
# SUDO_BIN="$(command -v sudo)" near the top of the file (not gated by any
# "if present" check). Under rpmbuild's `set -Eeo pipefail` environment, a
# missing sudo binary makes that assignment's command substitution fail,
# which aborts the whole script via the ERR trap before any theme files
# are written -- confirmed by an actual trial run in this project's build
# image. The README also lists optipng and
# inkscape as "(optional for asset rendering)" -- confirmed by source
# inspection (src/assets/*/render-*.sh) to be used *only* by standalone
# asset-regeneration scripts that install.sh never calls; optipng is kept
# here anyway (resolvable from EPEL, matches the plan's literal ask, and is
# cheap to carry), but inkscape is deliberately dropped: it has no
# installable package in this build image's BaseOS/AppStream/CRB/EPEL for
# el10, and dropping it costs nothing since it is genuinely unused by the
# install path this spec drives.
BuildRequires:  sassc libxml2 optipng glib2-devel sudo

%description
The "MacTahoe" GTK theme (GTK2/GTK3/GTK4, GNOME Shell, Cinnamon, Metacity,
Unity, XFWM4, Plank, labwc), built from upstream's own install.sh rather
than a CMake build -- this project never ships a CMake manifest for it.
Installed system-wide under %{_datadir}/themes/ (not the script's
user-home ~/.themes default), as the default GTK-app theming for
Cutefish-EL's Tahoe-inspired desktop look. Only a single explicit
color/opacity variant (Light, normal opacity) is installed, not every
combination upstream's installer can produce, to keep package size down.

%prep
%autosetup -n MacTahoe-gtk-theme-%{commit}

%build
# Pure data package: no compiled binaries. install.sh (run in %%install)
# does the real work -- compiling the theme's .scss with sassc into CSS
# and assembling the rest of the theme tree -- there is nothing of our own
# to configure or build first.

%install
# install.sh's own argument validation (libs/lib-core.sh check_param(),
# case "-d") requires that either the destination directory already exists
# and is writable, or its *parent* directory is writable so install.sh can
# mkdir -p the destination itself. Under rpmbuild, %{buildroot}%{_datadir}
# does not exist yet when %%install starts, so both checks fail and
# install.sh aborts immediately with "ERROR: You have no permission to
# access that directory." before writing anything -- confirmed by an
# actual trial run in this project's build image. Pre-create the
# destination ourselves to avoid that.
mkdir -p %{buildroot}%{_datadir}/themes

# Three deviations from a literal reading of the plan, each confirmed
# against the real install.sh (libs/lib-core.sh, libs/lib-install.sh) at
# the pinned commit by an actual trial run in this project's build image,
# not guessed:
#
#   1. "-c default" (as literally written in the plan) is not a valid
#      invocation: -c/--color only accepts the COMMAND_COLOR_VARIANTS
#      values 'light'/'dark' (lib-core.sh). 'default' is actually a value
#      of the unrelated -t/--theme *accent-color* axis, which already
#      defaults to the single 'default' variant when -t is left unset --
#      so no -t flag is needed to satisfy the plan's "single explicit
#      variant, not all" intent on that axis. We pick a single explicit
#      *color* variant via "-c light" instead (the safer general-purpose
#      default for a GTK theme -- GTK apps' own expected default look, and
#      it matches Cutefish's native shell default of light-during-the-day
#      rather than permanently forcing dark chrome on every GTK app), since
#      leaving -c unset would install BOTH Light and Dark top-level theme
#      directories.
#   2. "-o normal" pins a single opacity variant for the same reason: left
#      unset, install.sh installs BOTH 'normal' and 'solid' opacity
#      variants (doubling installed size, confirmed by trial: ~11 MiB vs.
#      ~5.4 MiB), which runs against the plan's own "keep package size
#      down" rationale for constraining -c in the first place.
#   3. "--silent-mode" is required, not optional: without it,
#      start_animation() (lib-core.sh) unconditionally runs
#      `setterm -cursor off`, which fails under rpmbuild's non-interactive,
#      no-$TERM environment and -- because the whole script runs under
#      `set -Eeo pipefail` with an ERR trap -- aborts the entire install
#      with exit 1 before any theme files are written. --silent-mode skips
#      the animation entirely (and makes argument validation stricter,
#      which we want for a scripted build).
#
# Separately: install.sh unconditionally also copies a small
# "gnome-theme-switcher" helper app into the *real* /usr/bin and
# /usr/share/applications of the build container (install_app() in
# libs/lib-install.sh resolves those paths independently of our -d value).
# This is harmless here -- build-rpm.sh's container is throwaway -- but it
# does mean that helper app is not part of this package; only
# %{_datadir}/themes/MacTahoe*/ (built via -d) is.
./install.sh --silent-mode -d %{buildroot}%{_datadir}/themes -n MacTahoe -c light -o normal

%files
%license COPYING
%{_datadir}/themes/MacTahoe*/

%changelog
* Wed Nov 25 2026 Cutefish-EL packaging <packaging@cutefish-el.local> - 0.1-1
- Initial RPM packaging of mactahoe-gtk-theme, driving upstream's install.sh
  into %{_datadir}/themes (system-wide) with a single explicit Light/normal
  variant, pinned to commit %{commit}.
