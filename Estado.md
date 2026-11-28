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

## Próximos pasos

1. ~~Spike de compilación~~ — hecho, viable.
2. ~~Escribir el documento de diseño~~ — hecho.
3. ~~Plan 1 — Empaquetado RPM~~ — hecho, fusionado a `main`.
4. ~~Plan 2 — Tema/sesión/impresión/Firefox/Artcraft Launcher~~ — hecho, fusionado a `main`.
5. ~~Plan 3 — Remaster de la ISO + kickstart~~ — hecho, fusionado a `main`, ISO publicada como Release `v1.0.0`.
6. ~~Corrección: instalador en modo gráfico~~ — hecho, verificado, pendiente de republicar la ISO corregida.
7. ~~Diagnóstico del fallo de GPU Intel en hardware físico (caída a texto por símbolos `drm_dp_tunnel_*`)~~ — causa raíz confirmada por extracción directa de `install.img`; es un defecto del runtime de instalación de Rocky Linux (Lorax/Anaconda), fuera del alcance de este proyecto. Documentado arriba.
8. Pendiente: confirmar si el sistema ya instalado arranca gráfico (SDDM/Cutefish) en esa misma máquina física — determina si el impacto es solo del instalador en vivo o más amplio.
9. Pendiente: el usuario reportará este hallazgo al equipo de Rocky Linux (y buscará alojamiento alterno para la ISO completa, ya que se borró el Release `v1.0.0` de GitHub por el límite de tamaño).
10. Pendiente: evaluar si `terminal` (necesita Zig 0.17.1 pinneado + libghostty-vt) se incorpora en una futura revisión — quedó fuera del alcance de los 3 planes ejecutados.
11. Sin otras tareas abiertas conocidas del proyecto que dependan de nosotros. Mantener este archivo actualizado si se reabre trabajo nuevo.
