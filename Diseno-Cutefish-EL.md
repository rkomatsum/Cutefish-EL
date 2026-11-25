# Diseño: Cutefish-EL

Documento de diseño del proyecto, para aprobación antes de pasar a la planificación de construcción (specs RPM, repo propio, pipeline de ISO). Complementa `Estado.md` (registro del proceso) y `Build-Cutefish-EL.md` (fuentes originales).

## Intención y por qué

Construir una distribución Linux instalable, "Cutefish-EL", basada en Rocky Linux 10.3, que lleve el escritorio Cutefish (y la estética Tahoe vía los temas MacTahoe) al ecosistema RHEL/Rocky, en español e inglés. Sin número de versión por ahora; si llegara a tenerlo, sería 1.0.

Un spike de compilación (ver `Estado.md`) ya confirmó que los 7 componentes requeridos de Cutefish (toolkit, framework, core, compositor, filemanager, icons, wallpapers) compilan e instalan en Rocky Linux 10.3 sin tocar código fuente, usando BaseOS/AppStream/CRB + EPEL. El proyecto es viable; lo que queda es trabajo de empaquetado e integración conocido, no una incógnita de "¿funciona?".

## Objetivos

- ISO instalable para x86_64, basada en Rocky Linux 10.3, usable desde USB o grabada en DVD.
- Cutefish como escritorio por defecto (y único) del sistema instalado.
- Iconos MacTahoe-icon-theme y tema MacTahoe-gtk-theme aplicados por defecto a las apps GTK; el shell nativo de Cutefish (no GTK) ajustado a una paleta inspirada en Tahoe usando su propio sistema de `ColorId`/`accentColor`.
- Interfaz en español e inglés, tanto en el instalador como en el escritorio.
- Conjunto de paquetes: grupo "Minimal Install" de Rocky + CUPS + HPLIP + paquetes relacionados de impresión + la pila de Cutefish + los temas. Nada de más.
- Instalación completamente offline: ni el USB/DVD ni el sistema instalado dependen de tener red (ver "Constraints" sobre EPEL).
- Tamaño que permita grabar en un DVD de capa simple (4.7 GB) sin apretar — referencia: `minimal.iso` de Rocky pesa ~1.6 GB.

## No-objetivos (fuera de alcance por ahora)

- Soporte multi-arquitectura (aarch64, etc.): solo x86_64.
- Infraestructura de versionado/releases: no aplica mientras no se numere.
- Componentes opcionales de Cutefish no esenciales para un escritorio funcional: `video-player`, `calculator`, `calendar`, `preview`, `system-monitor`, `cutefish-computer-use`, `qt-plugins`, `cutefish-dm` quedan fuera del primer corte (se pueden añadir después sin rediseñar nada).
- Desarrollo de aplicaciones Cutefish nuevas: este proyecto empaqueta, tematiza e integra: no modifica el código de Cutefish salvo que algo no compile (no fue el caso en el spike).

## Anti-objetivos (que harían fallar el proyecto aunque "funcione")

- Que la ISO crezca tanto que no entre en un DVD de capa simple.
- Que instalar desde USB/DVD requiera conexión a internet.
- Que el shell nativo de Cutefish se quede con su aspecto por defecto mientras solo las apps GTK se ven "Tahoe" — rompería el objetivo central de la estética.
- Romper la gestión de paquetes esperada de una base RHEL/Rocky (paquetes que choquen con BaseOS/AppStream, o que no se puedan actualizar luego vía un repo propio normal).

## Restricciones

- Base exacta: Rocky Linux **10.3**, x86_64.
- Máquina de build real del usuario: Debian 13 (trixie) con Podman. La compilación/empaquetado para Rocky 10 ocurre dentro de contenedores Rocky 10 (ya probado con el contenedor `cutefish-spike`), no nativamente en el host.
- Cutefish no tiene empaquetado RPM oficial ni soporte RHEL/Rocky documentado: este proyecto es quien escribe y mantiene todos los `.spec`.
- Dependencias que solo existen en **EPEL** (no en Rocky base): `ffmpeg-free`/`ffmpeg-free-devel` (y los `libav*-free` que expone con los nombres pkgconfig estándar `libavcodec`/`libavformat`/`libavutil`/`libswscale`), `highway`/`highway-devel`, `abseil-cpp`/`abseil-cpp-devel`, `libheif-devel`, `libjxl-devel`, `libseat`/`libseat-devel`, `lzfse`/`lzfse-devel`. Para que la instalación sea offline, estos paquetes binarios (los de *runtime*, no los `-devel`, que solo hacen falta al compilar) deben venir copiados dentro del repo propio de Cutefish-EL embebido en la ISO, no depender de que el sistema instalado tenga EPEL habilitado.
- `MacTahoe-gtk-theme` y `MacTahoe-icon-theme` son solo-fuente (`install.sh`), sin RPM ni distribución empaquetada, y por defecto instalan en rutas de usuario (`~/.themes`, `~/.local/share/icons`). Hace falta un `.spec` propio que ejecute (o reimplemente) esa lógica apuntando a rutas de sistema (`/usr/share/themes`, `/usr/share/icons`).
- El icon theme propio de Cutefish ("Cutefish", en `/usr/share/icons/Cutefish`, con `index.theme` real tipo freedesktop, `Inherits=hicolor,breeze`) debe convivir con MacTahoe, no reemplazarse a la fuerza — MacTahoe se activa como predeterminado vía el servicio de apariencia de Cutefish (`setIconTheme()`), dejando "Cutefish" disponible como alternativa/fallback.
- El terminal de Cutefish requiere un toolchain Zig 0.17.1 fijado y `libghostty-vt` — **no probado en el spike**; es un riesgo de empaquetado aparte, pendiente de su propia verificación.

## Hallazgos relevantes ya resueltos (no vuelven a discutirse)

- **Licencias de MacTahoe — sí se pueden redistribuir**: `MacTahoe-gtk-theme` es MIT (archivo `COPYING`), `MacTahoe-icon-theme` es GPL-3.0 (archivo `COPYING`). Ambas permiten empaquetar y redistribuir dentro de la ISO; GPL-3.0 exige mantener la licencia y el acceso a la fuente del icon theme (ya público en GitHub), nada que bloquee el plan.
- **Display/login manager — resuelto, no quedó un vacío**: el grupo "Minimal Install" de Rocky no trae gestor de sesión/login, y `cutefish-dm` (el propio de Cutefish) está en "no-objetivos" junto a los componentes pesados/irrelevantes, lo cual dejaba sin resolver cómo arranca la sesión. **Mi llamada**: usar **SDDM** (ya maduro, disponible en AppStream, usado por los spins KDE de Rocky/Fedora) configurado para lanzar `cutefish-wayland.desktop`, el `.desktop` de sesión que `cutefish-core` ya instala. `cutefish-dm` queda como mejora futura opcional (integración más fina con el look de Cutefish), no bloqueante para el primer corte.
- **`settings` y `xdg-desktop-portal-cutefish` — verificados, no solo asumidos**: se compilaron realmente en el contenedor del spike (ambos `exit 0`, sin dependencias nuevas: solo `libsystemd`, `libpipewire-0.3`, `wayland-client`, `gbm`, `libdrm`, `wayland-protocols`, ya cubiertos). Quedan confirmados para el primer corte igual que los 7 requeridos; solo `terminal` sigue condicionado (ver restricciones).
- **Firma del repo propio**: para no comprometer el modelo de confianza de paquetes de una base RHEL/Rocky, el repo de Cutefish-EL se firma con una clave GPG propia del proyecto, embebida en la ISO y pre-confiada por el kickstart (no `gpgcheck=0`). Así el sistema instalado puede seguir recibiendo actualizaciones de ese mismo repo sin romper las expectativas normales de `dnf`.
- **i18n del escritorio**: Cutefish ya mantiene catálogos `es.po` reales en sus repos (confirmado en el spike: `cutefish-toolkit` instaló `/usr/share/locale/es/LC_MESSAGES/...mo` sin trabajo adicional). El requisito de español e inglés en el escritorio está prácticamente resuelto por upstream; el trabajo pendiente es solo revisión/completitud de esas traducciones, no crearlas desde cero.
- **i18n del instalador**: Anaconda (el instalador de Rocky) ya soporta selección de idioma incluyendo español de forma nativa — no hace falta trabajo adicional ahí, solo verificar que el repo propio no rompa esa selección.
- **Theming de apps GTK**: Cutefish ya tiene un mecanismo nativo para esto (`ThemeManager::updateGtk3Config()` vía el servicio D-Bus `org.cutefish.Services.Appearance`), no hay que inventar la sincronización.

## Enfoques considerados

### Para la pregunta "¿esto es viable?" (ya resuelta)
- **A — spike primero** (elegido y ejecutado): verificar compilación real en un contenedor Rocky 10 antes de invertir en empaquetado/ISO. Resultado: viable, ver `Estado.md`.
- B — ir directo al pipeline completo. Descartado por mayor riesgo de bloqueo tardío.

### Para construir la ISO (decisión de esta etapa — mi recomendación, corregible)

1. **Remasterizar `minimal.iso` oficial con `xorriso`** (recomendado): partir de la ISO minimal ya firmada y validada de Rocky, añadirle dentro un directorio con nuestro propio repo (paquetes de Cutefish + temas + los runtimes de EPEL que necesitamos embebidos) y un kickstart/grupo de software propio ("Cutefish-EL Desktop") que Anaconda pueda instalar. Reutiliza todo el arranque UEFI/BIOS/Secure Boot ya correcto de Rocky; el trabajo se concentra en "construir los RPMs y sumarlos a un repo", que es exactamente lo que hace falta de todos modos. Menos elegante que una build desde cero, pero es la ruta más corta a una ISO instalable real y comprobable.
2. **`lorax`/`livemedia-creator` con kickstart y repos propios**: más parecido a cómo Rocky construye su propia ISO oficial; más control fino (branding del instalador, imágenes `product.img`/`updates.img`), pero mucho más tooling nuevo que aprender para un primer resultado. Buen candidato para una segunda iteración si el enfoque 1 resulta limitado.
3. **Compose completo con `pungi`**: lo que usa la ingeniería de release de Rocky/CentOS para construir point releases oficiales. Correcto pero muy por encima de lo que necesita un respin individual/comunitario.

**Mi llamada**: empezar por el enfoque 1 (remaster de `minimal.iso` + repo propio + kickstart), y pasar al 2 solo si hace falta más control del que el remaster permite.

### Para los paquetes que solo existen en EPEL (decisión de esta etapa — mi llamada)

Copiar/reempaquetar los RPMs de *runtime* necesarios (no los `-devel`, que son solo de build) dentro del repo propio de Cutefish-EL que viaja embebido en la ISO, en vez de declarar EPEL como repo activo en el sistema instalado. Así la instalación y el sistema resultante no dependen de red ni de habilitar EPEL. Si más adelante se decide soportar actualizaciones de esos paquetes vía EPEL real, es un cambio de configuración, no de arquitectura.

## Lo que decide el documento vs. lo que queda al que lo construya

Decidido aquí (no se vuelve a preguntar):
- Base Rocky 10.3 x86_64, arranque desde `minimal.iso` remasterizado.
- Alcance de paquetes Cutefish: los 7 componentes requeridos + `settings` y `xdg-desktop-portal-cutefish` (verificados por build real, no solo asumidos). `terminal` queda condicionado a una verificación de build aparte (por el toolchain Zig) antes de decidir si entra en el primer corte.
- Gestor de sesión/login: SDDM para el primer corte; `cutefish-dm` queda como mejora futura.
- EPEL solo como fuente de build; los runtimes necesarios se reempaquetan en el repo propio, firmado con clave GPG propia del proyecto.
- Iconos/GTK: MacTahoe como predeterminado vía los mecanismos nativos de Cutefish (licencias MIT/GPL-3.0 verificadas, redistribuibles); "Cutefish" (iconos) queda disponible como alternativa, no se borra.

Queda a quien lo construya (se decide durante la implementación, sin volver a esta conversación):
- Estructura exacta de los `.spec` por componente (convenciones de nombrado, versión, release).
- Verificar si `terminal` compila (Zig 0.17.1 + libghostty-vt) y decidir si entra en el primer corte.
- Cómo traducir la paleta de MacTahoe a los `ColorId`/`accentColor` del shell nativo (requiere leer `theme.h` y los valores de color reales de MacTahoe con más detalle).
- Enumeración exacta de paquetes de impresión más allá de `cups`/`hplip` (p. ej. `cups-filters`, `ghostscript`, herramientas de configuración).
- Branding mínimo de identidad de distro (nombre en `os-release`, título de GRUB) — sin logo/colores propios definidos todavía.
- Verificar que el remaster con `xorriso` no rompa la cadena de Secure Boot (shim/grub firmados, catálogo El Torito) que trae `minimal.iso`; si se rompe y no se puede preservar fácilmente, documentar "deshabilitar Secure Boot" como paso de instalación en vez de bloquear el primer corte por esto.
