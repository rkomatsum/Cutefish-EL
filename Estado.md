# Estado del proyecto Cutefish-EL

Registro vivo del proceso de construcción de Cutefish-EL (Rocky Linux 10.3 + escritorio Cutefish + tema/iconos MacTahoe + ES/EN + mínimos de impresión). Se va actualizando a medida que avanza el trabajo.

## Objetivo

Distro instalable en ISO (USB o DVD) basada en Rocky Linux 10.3, con:
- Escritorio Cutefish como entorno por defecto.
- Tema MacTahoe-gtk-theme e iconos MacTahoe-icon-theme, siguiendo las reglas de diseño de Cutefish.
- Interfaz y documentación en español e inglés.
- Paquetes: mínimos de la instalación "Minimal" de Rocky + CUPS + HPLIP + relacionados de impresión. Sin paquetes de más.
- Sin número de versión por ahora (si lo hubiera, sería 1.0).

Fuentes originales: `Build-Cutefish-EL.md` (enlaces a Rocky 10.3, docs de building/translating/design-rules de Cutefish, y los repos MacTahoe-gtk-theme / MacTahoe-icon-theme).

## Decisión de enfoque (2026-11-24/25)

Tras la investigación inicial se plantearon dos caminos:
- **A — Spike primero** (elegido por el usuario): antes de montar specs RPM, repo propio y pipeline de ISO, comprobar en un contenedor Rocky Linux 10 limpio si Cutefish (ahora un compositor Wayland propio en C++20, no el Cutefish OS clásico de Qt Widgets) siquiera compila contra las librerías que trae EL10.
- B — ir directo al pipeline completo de empaquetado/ISO. Descartado por mayor riesgo de descubrir tarde un bloqueo de base.

## Hallazgos clave de la investigación

1. **Cutefish ya no es Qt Widgets/QML "clásico".** Es un compositor Wayland propio (`cutefish-toolkit`, `cutefish-framework`, `cutefish-core`, `cutefish-compositor`, `filemanager`, `icons`, `wallpapers` como componentes requeridos; `settings`, `terminal`, `xdg-desktop-portal-cutefish` recomendados). Usa su propio toolkit UI con Skia (compilado como parte del build, revisión fijada) y PDFium (idem). Qt6 solo para un componente opcional (`qt-plugins`). Requiere Wayland 1.23+, wayland-protocols 1.39+, PipeWire 0.3.65+, systemd, C++20, CMake 3.22+.
2. **Solo documentado y probado oficialmente en Debian 13.** No hay specs RPM, ni mención de soporte RHEL/CentOS/Rocky. Fedora aparece solo de paso.
3. **MacTahoe-gtk-theme es GNOME/GTK puro** (sin variante Qt/Kvantum, sin mención de KDE/Cutefish). El shell de Cutefish no usa GTK ni Qt Widgets, sino su propio sistema de `ColorId` (ver `docs/design-rules`), así que el tema GTK solo cubrirá apps GTK que corran encima; para que el propio shell de Cutefish "se vea Tahoe" habrá que traducir la paleta a un tema de `ColorId` propio.
4. **MacTahoe-icon-theme**: instalador fuente (`install.sh`) que por defecto instala en rutas de usuario (`~/.local/share/icons`); no confirma en su README seguir el spec freedesktop/XDG. Falta revisar si el paquete `icons` propio de Cutefish admite sustituirse por este.
5. **Rocky 10.3 ISOs oficiales** (`download.rockylinux.org/pub/rocky/10.3/isos/x86_64/`): `boot.iso` (~956 MB), `minimal.iso` (~1.59 GB), `dvd1.iso` (~10.8 GB — no entra en un DVD de capa simple de 4.7 GB). Para que el resultado sea grabable en DVD normal, conviene partir de **minimal.iso** y mantener el conjunto de paquetes reducido (coincide con el pedido original).
6. Entorno de build local del usuario: Debian 13 (trixie) — coincide con el único target oficial de Cutefish, pero el target final (Rocky 10, familia RPM) es distinto, así que el build de los componentes Cutefish para Rocky debe hacerse dentro de un contenedor/chroot Rocky 10, no nativamente en el host.

## Spike: entorno

- Podman instalado por el usuario (`apt install podman`, 5.4.2) en su Debian 13.
- Imagen `docker.io/library/rockylinux:10` → confirma `Rocky Linux 10.3 (Red Quartz)`, `PLATFORM_ID="platform:el10"`.
- Contenedor persistente `cutefish-spike` (no `--rm`), con repos habilitados: `baseos`, `appstream`, `crb` (`dnf config-manager --set-enabled crb`), `extras`, y **`epel`** (`epel-release`).
- Toolchain base: gcc/g++ 14.4.1, clang 22.1.8 (requiere instalar el paquete `clang` explícitamente; trae como dependencia `gcc-toolset-15`), cmake 3.31.8, ninja-build 1.11.1 (provee los binarios `/usr/bin/ninja` y `/usr/bin/ninja-build`; el build de Cutefish busca el nombre `ninja`, que sí está presente).

## Mapeo de dependencias Cutefish → paquetes Rocky 10 / EPEL / CRB

Confirmado por `pkg_check_modules`/`find_package` reales en los repos clonados (no solo por la lista "Debian" de la doc de building):

### cutefish-toolkit
Todas resueltas con: `wayland-devel`, `wayland-protocols-devel`, `mesa-libEGL-devel`, `mesa-libGLES-devel`, `fontconfig-devel`, `libxkbcommon-devel`, `systemd-devel`, `libicu-devel`, `libpng-devel`, `libwebp-devel`, `libtiff-devel`, `libheif-devel`, `libjxl-devel`, `freetype-devel`, `harfbuzz-devel`, `libjpeg-turbo-devel`, `zlib-ng-compat-devel`, `expat-devel`. Todas en BaseOS/AppStream/CRB salvo `libheif-devel`/`libjxl-devel` que vienen de **EPEL**.
- Build real requiere además: `clang`/`clang++` explícitos (para compilar Skia), `ninja-build`, `python3`, `git`.
- `scripts/fetch-skia.sh` descarga Skia (rama `chrome/m156`, revisión fijada) — **funcionó sin problemas** desde el contenedor (red abierta).
- CMake configure completo: **OK**, sin ningún `REQUIRED` sin resolver.
- Compilación (`cmake --build`): en curso al momento de este registro (ver "Estado actual").

### cutefish-framework
- `clients/audio`: `libpipewire-0.3>=0.3.65` y `libspa-0.2` → paquete `pipewire-devel` (1.4.11, sobra margen).
- `pdf` (usa PDFium, `scripts/fetch-pdfium.sh`): `fontconfig`, `freetype2`, `harfbuzz-subset`, `lcms2`, `libopenjp2`, `libjpeg`, `zlib`, `icu-uc`, `libhwy`, `absl_flat_hash_set/inlined_vector/cleanup` → paquetes `lcms2-devel` (AppStream), `openjpeg2-devel` (CRB), `highway-devel` (**EPEL**, ojo: no confundir con `highway-doc`, que no trae las cabeceras), `abseil-cpp-devel` (**EPEL**).
- `files`: `icu-uc`, `libpng` → ya cubiertos.
- No se encontró ninguna dependencia de `libavcodec`/ffmpeg en este repo (a pesar de que la lista "Debian" de la doc de building la mencionaba) — puede ser de otro componente aún no revisado (video-player, preview, etc., ambos opcionales). **Dato importante**: si hiciera falta, Rocky Linux **no** trae `ffmpeg`/`libavcodec-devel` propios (por temas de patentes), pero **EPEL sí ofrece `ffmpeg-free-devel` / `libavcodec-free-devel`** (compilación libre de códecs patentados), que expone `libavcodec.so` y debería resolver el `pkg_check_modules` igual.

### cutefish-compositor
Resuelto con: `libseat-devel` (EPEL), `libdrm-devel` (AppStream), `mesa-libgbm-devel`, `libinput-devel` (CRB), `libudev-devel`, `pam-devel`, `libxcb-devel` (provee también `xcb-composite`, `xcb-xfixes`, `xcb-shape`, `xcb-sync` vía pkgconfig), más lo ya instalado de toolkit (harfbuzz, freetype, fontconfig, icu, wayland-server, egl, glesv2, xkbcommon, wayland-protocols). Depende también de `CutefishClients` (target de `cutefish-framework`, componente `accounts`) — pendiente de build conjunto para confirmar.

### filemanager
Resuelto con: `libicu-devel`, `fuse3-devel` (CRB), `libssh-devel`, `libsmbclient-devel` (CRB, pkgconfig name `smbclient`), `libmtp-devel`, `libudev-devel`, `zlib-devel`/`libbz2-devel`, `xz-devel` (liblzma), `libzip-devel`, `libarchive-devel`. Único caso especial: `lzfse` (compresión de formatos Apple) — **no está en Rocky base, pero sí en EPEL** (`lzfse-devel`).

### Repos de Rocky necesarios en total
`baseos` + `appstream` + `crb` (ya en Rocky, solo hay que habilitar CRB) + **`epel`** (externo, necesario para: `ffmpeg-free-devel`, `highway-devel`, `abseil-cpp-devel`, `libheif-devel`, `libjxl-devel`, `libseat-devel`, `lzfse-devel`). Importante para el diseño final: la ISO deberá traer EPEL embebido o sus paquetes ya compilados en el repo propio, porque un usuario que instale desde USB/DVD sin red no tendrá acceso a EPEL.

## Estado actual (última actualización: ver fecha de este archivo)

- Contenedor `cutefish-spike` activo con `cutefish-toolkit`, `cutefish-framework`, `cutefish-core`, `cutefish-compositor`, `filemanager`, `icons`, `wallpapers` clonados en `/root/`.
- **`cutefish-toolkit`: compiló e instaló con éxito** (incluye compilar Skia desde cero). Instala también catálogos de traducción (`es.mo` entre ellos).
- **`cutefish-framework`: CMake configure OK** (incluye PDFium ya descargado con `fetch-pdfium.sh`, también sin problemas). Compilación en curso.
- `icons`: tiene un `index.theme` real, estándar freedesktop (`Inherits=hicolor,breeze`, categorías actions/apps/devices/emblems/mimetypes/places/status en varios tamaños y variantes `@2x`/`@3x`/`symbolic`). Buena señal: el tema de iconos de Cutefish no es un esquema propietario, así que un reemplazo tipo MacTahoe-icon-theme (si también sigue el spec) es viable en principio.
- Se encontró un subsistema de apariencia propio en `cutefish-core`: `cutefish-services/appearance/thememanager.{h,cpp}` y **`gtksettings.cpp`** — indica que Cutefish ya tiene un mecanismo para fijar/sincronizar el tema GTK de las apps GTK que corran encima, y un `theme.h`/`icon_loader.cpp` en el toolkit para la carga de iconos. Falta leer estos archivos a fondo para confirmar cómo se selecciona el tema (archivo de config, variable de entorno, D-Bus) y si acepta un tema de iconos de terceros sin tocar código.
- **Localizado el uso de `libavcodec`**: es `cutefish-core/screenrecorder` (grabador de pantalla), que pide `libavcodec;libavformat;libavutil;libswscale` + `libva` + `libdrm`. Confirmado que `ffmpeg-free-devel` (EPEL) expone esos cuatro módulos pkgconfig **con los nombres exactos que Cutefish espera** (`libavcodec`, `libavformat`, `libavutil`, `libswscale` — no hace falta ningún alias ni parche). `libva-devel` y `libdrm-devel` (ambos en Rocky base) completan la dependencia.
- **`cutefish-core`: compiló e instaló con éxito** (instala además `/usr/share/wayland-sessions/cutefish-wayland.desktop`, listo para que un display/login manager lo detecte como sesión).
- **`cutefish-compositor`: compiló e instaló con éxito** (el compositor Wayland en sí — el componente más crítico de todos junto al toolkit). Instala también `cutefish-screenshot.desktop`.
- **`filemanager`: compiló e instaló con éxito.**
- **`icons` y `wallpapers`: instalados sin problema** (son solo datos — SVG con `index.theme` real, y JPG de fondos/avatares — no requieren compilación).
- Con esto, **los 7 componentes requeridos por la doc de building (toolkit, framework, core, compositor, filemanager, icons, wallpapers) compilan e instalan en Rocky Linux 10 sin ningún parche al código fuente**, solo añadiendo paquetes de BaseOS/AppStream/CRB + EPEL.
- **`xdg-desktop-portal-cutefish`: verificado por build real** (configure+build+install reales, con salida de `cmake --install` mostrando archivos instalados de verdad) — sin dependencias nuevas.
- **Corrección importante sobre `settings`**: el primer intento de verificación reportó "exit 0", pero ese resultado era falso — venía de un comando con `| tail`, que siempre devuelve éxito aunque el comando real (cmake) falle. El configure real de `settings` **sí falló**: faltaba `libXcursor-devel` (módulo pkgconfig `xcursor`, usado en `src/pages/cursortheme/page.cmake`). Ya instalado (viene de AppStream, junto con `libXfixes-devel`) y reconfigurando/recompilando con verificación de exit code explícita (no con `| tail`). Lección: de ahora en adelante, verificar builds con `; echo EXIT=$?` o con la salida real de `cmake --install` (que falla de forma visible si no hay nada que instalar), nunca confiando en el código de salida de un pipe con `tail`.
- **`settings`: ahora sí verificado de verdad** — con `libXcursor-devel` instalado, configure+build+install reales (`EXIT=0` explícito, log completo hasta `[137/137] Linking CXX executable cutefish-settings`, `cmake --install` con archivos reales incluyendo `.desktop` y reglas de polkit). Confirmado para el primer corte.
- **Manifiestos de instalación capturados** para los 9 componentes de código + `icons` (809 archivos, vía `find` porque usa `install(SCRIPT)` y no deja `install_manifest.txt`) + `wallpapers` (21 archivos), guardados en `build/manifests/` dentro del proyecto. Sirven de base real para los `%files` de cada `.spec`, en vez de adivinar rutas.
- Pendiente (para una siguiente fase, no bloquea la conclusión del spike): `terminal` (necesita Zig 0.17.1 + libghostty-vt, no probado aún).
- **Confirmado: Cutefish tiene un servicio D-Bus de apariencia propio** (`org.cutefish.Services.Appearance`, implementado en `cutefish-core/cutefish-services/appearance/thememanager.{h,cpp}`) con API para: `iconTheme()`/`setIconTheme()`, `cursorTheme()`/`setCursorTheme()`, `accentColor()`/`setAccentColor()`, `darkMode`/`darkModeSchedule`, `wallpaper()`, tipografías del sistema, y **`updateGtk3Config()`** (escribe la config GTK3 para que las apps GTK sigan el tema/ajustes elegidos). Esto confirma que:
  - El tema de iconos **sí es sustituible sin tocar código**: basta instalar el paquete de iconos (p. ej. MacTahoe-icon-theme) en `/usr/share/icons` y apuntar `setIconTheme()`/el valor por defecto a su nombre.
  - La sincronización con GTK (para que apps GTK usen MacTahoe-gtk-theme) **ya es una función nativa** de Cutefish, no hay que inventarla.
  - Para el "look Tahoe" del propio shell de Cutefish (no GTK), el camino natural es `accentColor` + `darkMode` + la paleta de `ColorId` (ver design-rules) en vez de intentar portar el tema GTK al shell.

## Conclusión del spike (cierre)

**Viable.** Los 7 componentes requeridos de Cutefish compilan e instalan en Rocky Linux 10.3 sin tocar una línea de código fuente, usando únicamente repos BaseOS/AppStream/CRB (ya en Rocky) + EPEL (externo, pero oficial del ecosistema RHEL/Rocky). El único repo adicional necesario es EPEL, y la única pieza no estándar de Rocky que se resuelve ahí es el paquete `ffmpeg-free-devel`/`libavcodec-free-devel` (build libre de patentes de FFmpeg) para el grabador de pantalla de `cutefish-core`.

Esto cambia el riesgo del proyecto: ya no es "¿compila Cutefish en EL10?" sino trabajo de ingeniería conocido (escribir specs RPM, repo propio, kickstart, pipeline de ISO).

Lista completa de paquetes Rocky10+EPEL+CRB+AppStream usados en el spike (para armar luego los `BuildRequires` de los `.spec`):

```
# Toolchain
clang clang++ gcc gcc-c++ cmake ninja-build python3 git pkgconf-pkg-config gettext minisign

# cutefish-toolkit
wayland-devel wayland-protocols-devel mesa-libEGL-devel mesa-libGLES-devel
fontconfig-devel libxkbcommon-devel systemd-devel libicu-devel libpng-devel
libwebp-devel libtiff-devel libheif-devel(EPEL) libjxl-devel(EPEL)
freetype-devel harfbuzz-devel libjpeg-turbo-devel zlib-ng-compat-devel expat-devel

# cutefish-framework
pipewire-devel lcms2-devel openjpeg2-devel highway-devel(EPEL) abseil-cpp-devel(EPEL)

# cutefish-core
libva-devel libdrm-devel ffmpeg-free-devel(EPEL) [provee libavcodec/libavformat/libavutil/libswscale]

# cutefish-compositor
libseat-devel(EPEL) mesa-libgbm-devel libinput-devel libudev-devel pam-devel
libxcb-devel xcb-util-devel

# filemanager
fuse3-devel libssh-devel libsmbclient-devel libmtp-devel libzip-devel
libarchive-devel lzfse-devel(EPEL) xz-devel
```

## Plan 1 — Empaquetado RPM (completado, fusionado a `main`)

Specs RPM para los componentes de Cutefish (toolkit, framework, core, compositor, filemanager, icons, wallpapers, settings, xdg-desktop-portal-cutefish) construidos dentro de un contenedor Rocky Linux 10, repo propio firmado (GPG, `sign-repo.sh`), vendorizado de EPEL para las dependencias externas (`libheif`, `libjxl`, `highway`, `abseil-cpp`, `ffmpeg-free`, `libseat`, `lzfse`, etc.). Ejecutado con `subagent-driven-development`, revisión final de todo el branch, y fusionado a `main` antes de iniciar Plan 2.

## Plan 2 — Tema, sesión, impresión, Firefox, Artcraft Launcher (completado, fusionado a `main`)

Integración de MacTahoe-gtk-theme / MacTahoe-icon-theme, sesión Wayland de Cutefish como opción de login (SDDM), paquetes mínimos de impresión (CUPS + HPLIP), Firefox localizado ES/EN, y un launcher propio ("Artcraft Launcher"). Mismo método de ejecución que Plan 1, también fusionado a `main`.

## Plan 3 — Remaster de la ISO + kickstart (completado, fusionado a `main`, publicado)

Diseño en `Diseno-Plan3-ISO-Kickstart.md`, plan de implementación en `docs/superpowers/plans/2026-11-25-plan3-iso-kickstart.md`, ejecutado en 10 tareas vía `subagent-driven-development` más una revisión final de todo el branch, una ronda de correcciones, y un hallazgo adicional escalado (arranque UEFI+USB) verificado y corregido.

**Decisiones clave del usuario en este plan:**
- El sistema instalado arranca a modo gráfico por defecto.
- La instalación ofrece modo desatendido y modo interactivo, elegibles desde el menú de arranque de GRUB (4 entradas: Automática, Automática + Google Chrome, Interactiva, Interactiva + Google Chrome).
- Google Chrome se vendoriza offline (como EPEL) y se selecciona vía menú de arranque, no vía checkbox de `comps.xml`.
- Branding aprobado tal cual se propuso; se mantiene `rootpw --plaintext cutefish` sin cuenta de usuario separada (decisión de producto explícita, no reabierta por la revisión final).
- Ante un hallazgo de seguridad de la revisión final (la entrada por defecto de GRUB "Automática" podía borrar un disco sin confirmación si nadie interactuaba a tiempo), el usuario eligió "Interactiva" como entrada por defecto.
- Ante el hallazgo adicional de que el arranque UEFI+USB caía al menú de Rocky de fábrica (la partición GPT de la ESP se copia en bruto desde la ISO base de `xorriso`, independiente del archivo `images/efiboot.img` del árbol), el usuario eligió corregirlo de inmediato; quedó verificado con arranque real OVMF+USB.

**Verificación real realizada:** instalación completa BIOS y UEFI, arranque desde DVD/CD-attach y desde USB en bruto, los 4 modos de arranque, Chrome presente/ausente según variante, segundo arranque llegando al saludo gráfico de SDDM con el branding correcto — todo con pruebas QEMU reales, no solo revisión de código.

**Entrega final:**
- Código: 21 commits locales empujados a `origin/main` (`8420075..0a465a1`) el 2026-11-26.
- ISO: `Cutefish-EL-10.3-x86_64.iso` (2,314,201,088 bytes, SHA-256 `41d7fa40498dd5c95d3fed9a2c92870b5e059db49f21e241d8f4ef93bf774fcc`), generada en `${CUTEFISH_EL_ISO_WORK}/out/` (fuera del repo, no sincronizado con Nextcloud).
- Publicada como GitHub Release `v1.0.0`: https://github.com/rkomatsum/Cutefish-EL/releases/tag/v1.0.0 — dividida en 2 partes (`part00`/`part01`) por superar el límite de 2 GiB de GitHub Releases; incluye el `.sha256` y `REASSEMBLE.md` con instrucciones para reconstruirla (`cat part00 part01 > Cutefish-EL-10.3-x86_64.iso`) y verificarla.

## Corrección post-publicación — instalador en modo texto (2026-11-27)

El usuario probó el instalador real de la Release `v1.0.0` y reportó que arrancaba en modo texto, no gráfico. Diagnóstico con `superpowers:systematic-debugging`:

- **Causa raíz confirmada**: `build/scripts/generate-kickstarts.sh` tenía un comando `text` literal en el header común de las 4 kickstarts — un *Global Constraint* que yo mismo escribí en el plan de implementación de Plan 3, heredado sin revisar del spike inicial (que usaba texto solo para pruebas rápidas en VM). Nunca fue algo pedido explícitamente por el usuario.
- Se verificó por extracción directa de `images/install.img` que el runtime de Anaconda en el ISO *minimal* ya trae todo lo necesario para modo gráfico (gnome-kiosk, mutter, GTK3, módulo `pyanaconda.ui.gui`) — **no hizo falta crecer la imagen ni cambiar a la ISO completa de DVD**, contrario a lo que se esperaba al reportar el problema.
- Corrección: `text` → `graphical` en el header de `generate-kickstarts.sh`.
- Hallazgo adicional durante la verificación: con cero dispositivo de video (`-vga none`, un caso que no se da en hardware real), el kickstart "Automática" (desatendido) se queda esperando una pregunta interactiva de RDP-vs-texto indefinidamente — comportamiento propio de Anaconda, no reproducible en el hardware típico al que apunta esta distro (PC de escritorio con algún adaptador de video). Documentado como riesgo conocido en `test-boot-iso.sh`/`test-boot-uefi.sh`, no corregido en el producto por no aplicar al hardware objetivo.
- Verificado con arranque real en QEMU (BIOS los 4 modos, UEFI Automática, segundo arranque a SDDM): capturas de pantalla confirman la pantalla de bienvenida gráfica de Anaconda, y que "Automática" sigue completando sin ninguna interacción humana.
- Arnés de pruebas actualizado (`test-boot-iso.sh`, `test-boot-uefi.sh`): el marcador de texto `"Starting automated install."` ya no aparece en modo gráfico, reemplazado por el banner de arranque de Anaconda (`anaconda X.Y.Z... started.`); la prueba de humo de "Interactiva" ya no puede leer un hub de texto, reemplazada por captura de pantalla + heurística de cantidad de colores (igual que la ya usada para el saludo de SDDM).

## Hallazgo en hardware físico real — instalador cae a texto en GPU Intel (2026-11-28)

Tras la corrección anterior (modo gráfico habilitado y verificado en QEMU), el usuario probó la ISO corregida en una **máquina física real** con GPU Intel integrada y monitor LG conectado, usando la entrada "Interactiva + Google Chrome" del menú. El instalador volvió a caer a modo texto — pero por una causa completamente distinta a la anterior, y esta vez **fuera de nuestro control**.

**Evidencia recogida** (fotos del usuario, consola del instalador):

1. `Wayland startup failed, falling back to text mode.` — mismo punto de fallo que en el hallazgo anterior, pero en hardware real con GPU real (no es el caso de "cero dispositivo de video" de las pruebas en QEMU).
2. Log del kernel/systemd en el mismo arranque:
   ```
   kernel: i915: Unknown symbol drm_dp_tunnel_disalloc (err -2)
   kernel: i915: Unknown symbol drm_dp_clock_recovery_ok (err -2)
   kernel: i915: Unknown symbol drm_dp_read_channel_eq_delay (err -2)
   ... (9 símbolos drm_dp_* más, todos "Unknown symbol ... (err -2)")
   gnome-kiosk[3105]: Running Kiosk (using mutter 49.4) as a Wayland display server
   run-in-new-session[3105]: gnome-kiosk: Setup failed: No GPUs found
   anaconda: display: Wayland startup failed: /usr/libexec/anaconda/run-in-new-session exited with status 1
   ```
3. El driver `i915` (Intel) del kernel 6.12.0-264.16.1.el10_3 (el que trae el `install.img` del ISO base de Rocky, sin tocar por nuestro proceso de build) no pudo resolver ~17 símbolos `drm_dp_tunnel_*`/`drm_dp_clock_*` que necesita para inicializar KMS/DRM en esta GPU, así que nunca aparece un dispositivo `/dev/dri/*` utilizable, y `gnome-kiosk`/mutter no tienen dónde renderizar ("No GPUs found").

**Investigación de causa raíz** (extracción directa de `images/install.img` vía `unsquashfs`, confirmado con `nm`/`modinfo`, no especulación):

- `modules.dep` del propio `install.img` **sí** lista correctamente `drm_display_helper.ko.xz` como dependencia de `i915.ko.xz` — la metadata de dependencias está bien.
- Se extrajo `drm_display_helper.ko` y se confirmó con `nm` que **sí** define y exporta (símbolos `T`, con su `__ksymtab_*`/`__crc_*` correspondiente) absolutamente todos los símbolos `drm_dp_tunnel_*` que `i915.ko` necesita — están presentes en el archivo, en disco, en este ISO exacto. No es un módulo incompatible ni una build distinta (el `vermagic` de ambos módulos coincide exactamente: `6.12.0-264.16.1.el10_3.x86_64 SMP preempt mod_unload modversions`).
- Se revisó el *changelog* de los 3 builds de `kernel-core` más nuevos que el nuestro, ya publicados por Rocky (`264.17.1`, `264.20.1`, `264.21.1`) — ninguno menciona `i915`/DRM/tunnel; son parches de red/Bluetooth/seguridad no relacionados. **Actualizar el kernel no corregiría esto.**
- Conclusión: los símbolos existen y coinciden, pero al momento en que `i915` intenta cargar, `drm_display_helper` todavía no estaba cargado en el kernel en memoria — un problema de **orden de carga de módulos específico del entorno de arranque en vivo del instalador** (`install.img`, generado por Lorax/Rocky), no un defecto en nuestro remaster ni en nuestras kickstarts. `images/install.img` es el ISO base de Rocky sin modificar — Task 7 del Plan 3 verifica con hash SHA-256 en cada build que ese archivo nunca se toca.

**Por qué esto NO lo podemos arreglar desde este proyecto:**

- No tocamos (ni deberíamos tocar) el kernel/initrd/módulos del instalador en vivo de Rocky — es binario de Red Hat/Rocky, firmado, fuera del alcance de un remaster de escritorio.
- No hay forma de reproducir/iterar esto localmente (no tenemos esta GPU Intel específica ni acceso remoto a la máquina física del usuario) — solo se pudo diagnosticar con las fotos que el usuario compartió.
- Esto corresponde exactamente a lo que el usuario ya decidió hacer: **reportarlo al equipo de Rocky Linux** (y opcionalmente al de Cutefish, aunque Cutefish no interviene aquí — el fallo es puramente del runtime de Anaconda de Rocky). Es un defecto de empaquetado/orden-de-carga en el `install.img` oficial de Rocky Linux 10.3 (build `20261113.0`, kernel `6.12.0-264.16.1.el10_3`), independiente de Cutefish-EL.

**Impacto real para el usuario, confirmado — no es bloqueante:**

- El instalador **no se cuelga ni crashea**: cae a modo texto automáticamente y el hub de Anaconda se alcanza limpio, sin errores de paquetes/dependencias, totalmente operable (se puede completar la instalación presionando 'b').
- **Pendiente de confirmar con el usuario**: si, tras completar la instalación y reiniciar al sistema ya instalado, el propio escritorio Cutefish (SDDM + cutefish-compositor) renderiza gráficamente en esta misma GPU. Esto es clave: el `initrd` del sistema YA instalado lo regenera `dracut` de forma estándar en el primer arranque (vía el script de post-instalación del paquete `kernel-core`), un proceso distinto al `install.img` bespoke de Lorax que falló aquí — por lo que es plausible (no confirmado aún) que el fallo sea exclusivo del entorno *live* del instalador y que el sistema instalado arranque gráfico sin problema en el mismo hardware.

## Plan 4 — ISO Live basada en Rocky 10 Workstation (completado, 2026-11-28 en adelante)

Ante los dos hallazgos del instalador gráfico del Plan 3 (el bug de `text`/modo gráfico, y el defecto de `i915`/Lorax en hardware físico — ambos arriba), el usuario propuso un cambio de arquitectura: en vez de remasterizar el ISO *Minimal* con kickstarts propios, partir del ISO **Live** de Rocky 10 Workstation (que arranca directo a un escritorio ya funcionando, con su compositor ya levantado por el camino estándar de arranque) y reemplazar GNOME por Cutefish dentro de ese `squashfs.img`. Diseño completo en `Diseno-Plan4-Live-ISO.md`, plan de implementación en `docs/superpowers/plans/2026-11-28-plan4-live-iso.md`, ejecutado con `subagent-driven-development`.

**Decisiones del usuario para este plan:**
- Reemplazar por completo el pipeline del Plan 3 (no se mantiene en paralelo).
- Instalación siempre interactiva desde el escritorio en vivo (se abandona la vía desatendida por kickstart).
- Cuenta de usuario real (no `rootpw` sin usuario, como en el diseño anterior).
- Google Chrome instalado por defecto (ya no hay menú de GRUB para elegirlo).
- Volumen de la ISO renombrado a `Rocky-10-3-Cutefish-Edition`.

**Progreso (Tareas 1-10 de 10, completas — implementación de Plan 4 terminada, pendiente de revisión final de todo el branch):**
1. ISO Workstation pineado y verificado (`Rocky-10.3-Workstation-x86_64-20261112.0.iso`, mismo kernel exacto que el Minimal ya pineado — mismo compose de Rocky 10.3).
2. Set de paquetes GNOME a quitar calculado y verificado en vivo con `dnf repoquery --whatrequires` (26 paquetes reales, no los "33" estimados en el diseño — la verificación en vivo corrigió la estimación).
3-4. Intercambio GNOME→Cutefish+SDDM+Chrome en el rootfs en vivo, con script `livesys-cutefish` propio para el autologin y el lanzador de instalación — confirmado con evidencia binaria real (símbolos `cutefish::base::DesktopEntry::parse/shouldShow`) que el *launcher* de Cutefish sí respeta `NoDisplay` como cualquier lanzador XDG estándar.
5. Re-empaquetado del squashfs y remaster con `xorriso` — un revisor verificó de forma independiente (escribiendo su propio decodificador de la tabla de arranque El Torito) que las diferencias binarias encontradas eran auto-referencias legítimas de GRUB2, no corrupción.
6. Orquestador de build de punta a punta. Encontró y corrigió dos bugs reales solo visibles al correr el pipeline completo: un `live-root` obsoleto corrompía el manifiesto de paquetes en una segunda corrida, y el script de Google Chrome nunca importaba su propia llave GPG (sin impacto de seguridad real, ya que Chrome se verifica con nuestro repo firmado, pero corregido).
7. Primera prueba real de arranque: encontró que el ISO **no arrancaba en absoluto** con SELinux en modo "enforcing" (el modo de fábrica) — causa raíz: el rootfs se construyó con *podman* sin privilegios, que no puede etiquetar archivos SELinux reales. Se probó el mecanismo estándar (`/.autorelabel`) y se demostró, con evidencia real, que **no funciona** en una imagen live (squashfs de solo lectura + overlay volátil, el relabel nunca puede persistir). Solución real verificada: SELinux en modo "permissive" solo en el medio en vivo, más un mecanismo propio de Anaconda (`/etc/anaconda/conf.d/`) para forzar "enforcing" de vuelta en el sistema ya instalado — verificado directamente contra el código fuente real de Anaconda.

**Hallazgo durante la Tarea 8 (instalación completa + segundo arranque), ya aclarado:**
- El instalador gráfico de Anaconda (`liveinst`) no se puede automatizar con kickstart (Anaconda lo rechaza explícitamente en medios Live) ni con clics de mouse simulados en QEMU — el cursor aparecía congelado y la ventana de Anaconda nunca recibía foco de teclado, incluso probando un *tablet* USB (el arreglo típico para este problema). Esto obligó a usar, solo para la prueba automatizada, un rodeo por teclado hasta una terminal con el instalador en modo texto.
- Esa ruta de prueba, al instalar de verdad, reveló dos problemas: el sistema instalado arrancaba a consola de texto en vez de gráfico (causa: Anaconda fuerza eso específicamente en modo `--text` sin kickstart — una ruta que un usuario real con mouse funcional nunca tocaría), y SELinux seguía en "permissive" tras instalar (se encontró y verificó el fix real -- un conf.d de Anaconda que fuerza `enforcing` -- pero reveló un problema más grave aún: forzar "enforcing" sin las etiquetas reales de archivo cuelga el sistema para siempre al arrancar — revertido a propósito, documentado como pendiente de una futura revisión del proceso de build).
- **Aclarado por el usuario, probando en hardware físico real**: el mouse y todas las funciones del escritorio en vivo **sí funcionan normalmente** en una máquina física. Es decir, el "bug del compositor" era en realidad una limitación específica de este host de pruebas QEMU/KVM (no se descubrió exactamente cuál), **no un defecto real de Cutefish**.

**CORRECCIÓN (revisión final de todo el branch, post-Tarea 10): los dos hallazgos de la ruta de texto NO tienen el mismo origen y no deben agruparse como "artefactos de la ruta de prueba forzada" por igual.** Una revisión final, releyendo el propio código fuente de Anaconda citado en `build-live-rootfs.sh` y en el reporte de la Tarea 8, encontró que solo uno de los dos es realmente específico del modo `--text`:
  - **Consola de texto en vez de gráfica**: SÍ es específico de la ruta de prueba. `startup_utils.initialize_default_systemd_target()` fuerza `multi-user.target` únicamente cuando `anaconda.tui_mode` es verdadero (modo texto); en el modo gráfico real que usaría un usuario con mouse funcional, ese forzado no ocurre y el propio fallback de Anaconda detecta correctamente que `sddm` provee `service(graphical-login)`. Expectativa correcta: un usuario real instalando con mouse normal no debería ver este problema.
  - **SELinux permissive tras instalar**: NO es específico de la ruta de prueba — es determinista en **cualquier** modo de instalación, gráfico o texto. `AnacondaConfiguration.set_from_opts()` resetea `security.selinux` a `-1` de la misma manera sin importar `tui_mode`, a menos que `inst.selinux=`/`inst.noselinux` esté en la línea de comandos del kernel — algo que este proyecto nunca pone, por diseño (ponerlo expondría el hueco de etiquetado de archivos ya documentado y colgaría el segundo arranque). **Expectativa correcta para la instalación real pendiente del usuario (ver "Próximos pasos"): su instalación con mouse normal en hardware físico TAMBIÉN saldrá con SELinux permissive** — no es un artefacto de esta prueba automatizada, es el comportamiento real y deliberado de este pipeline en cualquier camino de instalación, hasta que se cierre el hueco de etiquetado (ver abajo).

**Cierre de la Tarea 8 (entendimiento final, no el retractado):** el hallazgo del mouse/teclado congelado se confirmó, con evidencia del usuario en hardware físico real, como una limitación específica de este host de pruebas QEMU/KVM, no un defecto del compositor de Cutefish — la calificación inicial de "posible bug grave del compositor, fuera del alcance de Plan 4" queda retractada. De los dos problemas que aparecieron en la ruta de modo texto, solo la consola de texto (en vez de gráfica) es un artefacto de esa ruta de prueba forzada; **SELinux permissive es un comportamiento real y determinista de este pipeline en cualquier camino de instalación** (ver corrección arriba), no un defecto confirmado exclusivo del rodeo de prueba. La ruta de SELinux "enforcing" con etiquetas reales de archivo no se cerró dentro de Plan 4 — requiere un cambio de arquitectura de build (un paso de etiquetado real fuera de un `podman` sin privilegios), fuera de alcance de una tarea SDD individual. Se mantiene "permissive" en el medio en vivo y en el sistema instalado como decisión deliberada (funciona; "enforcing" sin etiquetas reales cuelga el arranque para siempre), documentada como pendiente para una futura revisión del proceso de build.

**Hallazgo adicional de la revisión final de todo el branch (mismo origen que el hueco de etiquetado SELinux): capacidades de archivo (`security.capability`) también se pierden.** `compute-gnome-removal-set.sh` desempaqueta el squashfs base con `unsquashfs -no-xattrs`, lo cual, combinado con el build sin privilegios (rootless podman, sin `CAP_MAC_ADMIN`), no solo impide etiquetar SELinux (ya documentado arriba) sino que también elimina **todas** las demás xattrs, incluidas las capacidades de archivo (`security.capability`) que varios binarios necesitan para funcionar sin ser root. Verificado directamente contra `live-root` real (no asumido): la base de datos de `rpm` sí declara las capacidades esperadas (`rpm -q --filecaps`), pero `getfattr -d -m security.capability` devuelve vacío en el archivo real para cada uno de ellos. Binarios afectados confirmados: `/usr/bin/newuidmap` (`cap_setuid=ep`, paquete `shadow-utils`), `/usr/bin/newgidmap` (`cap_setgid=ep`, `shadow-utils`), `/usr/bin/arping` (`cap_net_raw=p`, `iputils`), `/usr/bin/clockdiff` (`cap_net_raw=p`, `iputils`), `/usr/sbin/mtr-packet` (`cap_net_raw=ep`, `mtr`), `/usr/libexec/gstreamer-1.0/gst-ptp-helper` (`cap_net_bind_service,cap_net_admin,cap_sys_nice=ep`, `gstreamer1`), y varios ayudantes de `sssd` (`/usr/libexec/sssd/sssd_pam`, `selinux_child`, `krb5_child`, `ldap_child`). Impacto real: `podman`/`toolbox` sin privilegios (rootless) fallará en el sistema instalado porque `newuidmap` no puede hacer `setuid`; `arping`/`clockdiff`/`mtr` fallarán para usuarios no-root. **No se intentó un arreglo de arquitectura completo en esta ronda** (la solución correcta -- generar reglas de pseudo-archivo de `mksquashfs -pf` a partir de `%{FILECAPS}` de rpm más `file_contexts` de SELinux -- es trabajo de arquitectura de build de la misma categoría que el hueco de etiquetado SELinux ya diferido, y corresponde a una tarea futura, no a una ronda de corrección final). Queda documentado aquí como hueco conocido, real, no decidido explícitamente por el usuario (a diferencia de la decisión deliberada sobre SELinux permissive) — alguien podría de verdad encontrarse con `podman`/`toolbox` rotos en un sistema instalado desde esta ISO.

**Tarea 9 — prueba de arranque UEFI:** arranque real bajo firmware OVMF confirmado, con el mismo ISO final, llegando al mismo escritorio Cutefish funcionando (heurística de conteo de colores: 86008-86026 colores distintos, 0% casi-negro, sin coincidencias del patrón de fallo en el log serie). Reutiliza la lógica de detección de firmware UEFI del ya retirado `test-boot-uefi.sh` (Plan 3) y la heurística de render de la Tarea 7 verbatim, sin arrastrar ninguna lógica de kickstart/instalación desatendida (Plan 4 no tiene esa vía en absoluto).

**Tarea 10 — retiro del pipeline del Plan 3:** eliminados del árbol de trabajo (vía `git rm`, permanecen accesibles en el historial de git) los seis scripts del pipeline del Plan 3 ya reemplazados por Plan 4: `generate-kickstarts.sh`, `build-iso.sh`, `build-iso-all.sh`, `test-boot-iso.sh`, `test-boot-uefi.sh`, `test-second-boot.sh`. Confirmado que ningún manifiesto, README o configuración de CI seguía invocándolos funcionalmente — las únicas menciones restantes son comentarios históricos/documentos de diseño, que se dejan como registro. El pipeline vigente desde aquí es exclusivamente el de la ISO Live: `build-live-iso-all.sh` para construir (orquesta `download-and-verify-iso.sh`, `compute-gnome-removal-set.sh`, `build-live-rootfs.sh` y `build-live-iso.sh`), y `test-live-boot.sh` / `test-live-boot-uefi.sh` / `test-live-install.sh` para verificar. `build/README.md` fue reescrito para documentar solo este pipeline.

**Revisión final de todo el branch (f211d1a..6e6569d, 21 commits) y ronda de correcciones:** un revisor final (modelo más capaz, lectura de solo lectura sobre el checkout real) encontró 1 hallazgo Crítico, 6 Importantes y 7 Menores que se habían escapado entre las revisiones de tareas individuales:
- **Crítico (ya corregido):** con el árbol limpio tal como quedó tras la Tarea 10, el proyecto **no se podía compilar desde cero** — `build-live-iso-all.sh` nunca llamaba a `vendor-google-chrome.sh`/`vendor-appstream-crb-runtime.sh`/`sign-repo.sh` (el único script que antes los llamaba, `build-iso-all.sh`, se borró en la Tarea 10 sin reemplazar esas llamadas). Corregido agregando esos tres pasos al inicio del orquestador; verificado con un re-firmado real del repo.
- **Importantes (ya corregidos):** una prueba (`test-live-install.sh`) que exigía SELinux "enforcing" y por lo tanto **siempre fallaba** contra el estado "permissive" que de verdad enviamos (ocultando regresiones reales) — corregida para exigir "permissive" y revisar denegaciones AVC de verdad, no solo si el archivo de log existe; un comentario que afirmaba falsamente que un mecanismo de Anaconda sí forzaba "enforcing" en la instalación (la Tarea 8 ya había probado que no) — corregido el texto; el hallazgo nuevo de capacidades de archivo perdidas (documentado arriba, no resuelto a propósito); aplicaciones de GNOME sin el prefijo `gnome-*` (Nautilus, Loupe, Snapshot, baobab, Papers, etc.) seguían visibles en el escritorio — el conjunto de paquetes a remover se amplió de 26 a 34 usando el mismo método ya probado de la Tarea 2, exceptuando explícitamente `ptyxis` porque todavía no existe una terminal de reemplazo; faltaba una verificación de que la sesión de autologin de SDDM coincide con un archivo `.desktop` real — agregada; y este mismo documento mezclaba el hallazgo del mouse (retractado) con el de SELinux permissive (real) — ya separados arriba.
- **Menores (ya corregidos):** comentarios obsoletos en varios scripts que seguían narrando bugs ya corregidos, constantes duplicadas sin advertencia de "deben coincidir", dos resguardos nuevos contra corridas manuales fuera de orden, y el repositorio `crb` deshabilitado para igualar la postura de Rocky de fábrica (se confirmó con el historial real de transacciones `dnf` que nada lo necesitaba).
- Todo verificado con una corrida real y completa del pipeline (`compute-gnome-removal-set.sh` → `build-live-rootfs.sh` → `build-live-iso.sh` → `test-live-boot.sh` → `test-live-install.sh`), terminando en una instalación `liveinst` real exitosa, y confirmado sin problemas nuevos por una re-revisión. Un corte de energía real interrumpió esta ronda a mitad de camino; no se perdió nada, se reanudó solo.

Con esto se cierra por completo la implementación de Plan 4: las 10 tareas, la revisión final de todo el branch, y la ronda de correcciones. Publicado en GitHub (`origin/main`).

**Confirmación del usuario en hardware físico real (instalación completa, no solo modo live):** el usuario completó la instalación real (no solo arrancar el modo live) en su máquina física y reporta que "todo va bien por ahora". Esto confirma, para el camino de instalación gráfica real (con mouse funcional), lo que ya se esperaba: sin la consola de texto (ese problema era específico de la ruta de prueba QEMU/`--text`, como se documentó arriba). Pendiente de que el usuario confirme explícitamente el estado de SELinux (`getenforce`) en esa instalación real, para verificar del todo la expectativa documentada arriba de que saldrá "permissive" también ahí.

## Próximos pasos

1. ~~Spike de compilación~~ — hecho, viable.
2. ~~Escribir el documento de diseño~~ — hecho.
3. ~~Plan 1 — Empaquetado RPM~~ — hecho, fusionado a `main`.
4. ~~Plan 2 — Tema/sesión/impresión/Firefox/Artcraft Launcher~~ — hecho, fusionado a `main`.
5. ~~Plan 3 — Remaster de la ISO + kickstart~~ — hecho, fusionado a `main`, ISO publicada como Release `v1.0.0` (luego borrado).
6. ~~Corrección: instalador en modo gráfico (Plan 3)~~ — hecho, verificado.
7. ~~Diagnóstico del fallo de GPU Intel en hardware físico (Plan 3)~~ — causa raíz confirmada, defecto de Rocky/Lorax fuera de nuestro alcance. Documentado arriba.
8. ~~Plan 4 — ISO Live basada en Workstation~~ — hecho, las 10 tareas completas, revisión final de todo el branch completa (1 crítico + 6 importantes + 7 menores encontrados y corregidos), publicado en `origin/main`.
9. ~~El usuario probó la instalación completa (no solo el modo live) en su máquina física real~~ — hecho, reporta que "todo va bien por ahora". Pendiente aún: confirmar explícitamente el estado de SELinux (`getenforce`) en esa instalación real para verificar del todo la expectativa documentada arriba (debería salir "permissive", es determinista en cualquier camino de instalación).
10. Pendiente: el usuario reportará el hallazgo de GPU Intel del Plan 3 al equipo de Rocky Linux (y buscará alojamiento alterno para la ISO completa).
11. Pendiente: evaluar si `terminal` (necesita Zig 0.17.1 pinneado + libghostty-vt) se incorpora en una futura revisión.
12. Mantener este archivo actualizado conforme avance el proyecto.
