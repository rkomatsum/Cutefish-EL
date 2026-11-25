# Diseño: Plan 2 — Tema por defecto, sesión SDDM, impresión, i18n y apps adicionales

Segundo de los 3 planes del proyecto Cutefish-EL (ver `Diseno-Cutefish-EL.md`). Depende del repo propio ya construido y firmado en el Plan 1 (`build/cutefish-el.repo`, 11 paquetes + 71 runtimes de EPEL vendorizados). Antes de este plan: instalar los 11 paquetes deja un sistema con los binarios presentes pero **sin sesión gráfica arrancable** (sin display manager, sin tema aplicado, sin fuente del sistema resuelta).

## Intención

Que una instalación limpia de Cutefish-EL arranque directo a una sesión de escritorio con el aspecto Tahoe aplicado por defecto (iconos, GTK, paleta nativa), con impresión funcional desde el primer arranque, y con español/inglés completos tanto en el instalador como en el escritorio.

## Hallazgos de esta investigación (ya resueltos, no se repiten)

- **Cutefish guarda su apariencia en `~/.config/cutefish/services.conf`** (clase `cutefish::base::Settings`, formato INI, grupo `[Appearance]`), construido vía `cutefishConfig("services")` → `$HOME/.config/cutefish/services.conf`. Es **por usuario**, sin capa de sistema ni cascada por `/etc/xdg`. Claves reales confirmadas en el código (`thememanager.cpp`): `Appearance/IconTheme` (default `"Cutefish"`), `Appearance/CursorTheme`, `Appearance/AccentColor` (entero), `Appearance/ContinuousCorners`, `Appearance/ReduceTransparency`, `Appearance/ColoredWindowControls`, `SystemFontName` (default `"Inter"`), `SystemFixedFontName` (default `"Noto Mono"`), `Appearance/FontAntialias`, `Appearance/FontHintStyle`.
- **Mecanismo correcto para valores por defecto en un sistema nuevo**: `/etc/skel/.config/cutefish/services.conf`, el mecanismo estándar de Linux — `useradd`/el primer usuario creado por el instalador copia `/etc/skel` a su `$HOME`. No existe otra vía de "override de sistema" en esta clase `Settings`.
- **SDDM solo está en EPEL** en Rocky 10.3 (`sddm-0.21.0-9.el10_1`, repo `epel`; no está en AppStream/BaseOS/CRB). Debe sumarse al cierre de vendorización de EPEL ya construido en el Plan 1 (Tarea 13), no puede asumirse presente en AppStream como se redactó informalmente en el Plan 1.
- **La fuente "Inter" (default de `SystemFontName`) no existe en ningún repo de Rocky 10.3/EPEL/CRB.** `google-noto-sans-fonts` sí existe en AppStream.
- **No hay panel de impresoras en `cutefish-settings`** (revisado el código fuente real: no existe `src/pages/printer*` ni equivalente). La configuración de impresoras queda a cargo del panel web propio de CUPS (`http://localhost:631`), ya incluido con el paquete `cups` — no hace falta ningún paquete de GUI adicional para esto.
- `cups`, `cups-filters`, `ghostscript`, `hplip` están todos en AppStream (no EPEL) — no se suman al cierre de vendorización.
- **Confirmado con el paquete real (`dnf install sddm` dentro del contenedor de build): SDDM en EPEL para EL10 sí soporta Wayland de verdad** — instala `/etc/sddm/wayland-session`, `/usr/bin/sddm-greeter-qt6` (Qt6, coherente con el resto de Cutefish), `/usr/libexec/sddm-helper-start-wayland`. El enfoque de "vendorización incremental" (copiar el RPM ya construido, no recompilar desde fuente) queda confirmado como viable.
- **El RPM de `sddm` no trae ningún preset de systemd** (`/usr/lib/systemd/system-preset/` vacío de referencias a sddm) — no se auto-habilita ni cambia el `default.target` por sí solo. Esto significa que **el Plan 2 debe hacerse responsable explícitamente** de `systemctl enable sddm.service` y `systemctl set-default graphical.target`, no se puede asumir que pasa solo al instalar el paquete.
- **Confirmado en el código real: `ThemeManager::updateGtk3Config()` corre sin condición al final del constructor** (`thememanager.cpp`, comentario propio: "GTK on Wayland takes these from gsettings, not settings.ini; sync them at login"). Se ejecuta en cada arranque de `cutefish-services`, es decir, en cada inicio de sesión — no hace falta ningún script de "primer login": basta con que `/etc/skel/.config/cutefish/services.conf` tenga los valores correctos para que la primera sesión de cualquier usuario nuevo sincronice GTK sola.
- **Confirmado en el manifiesto real de la Tarea 12: `/usr/share/icons/MacTahoe-light/index.theme` existe de verdad** como directorio propio con su propio `index.theme` (no es un nombre inventado por analogía) — `IconTheme=MacTahoe-light` es un valor válido y resoluble.
- **Sin navegador en el conjunto de paquetes (decisión, no pendiente)**: la instalación mínima explícitamente pedida no incluye ningún navegador, así que el panel web de CUPS (`localhost:631`) no es alcanzable por un usuario típico recién instalado. Mi llamada: esto es aceptable y coherente con la prioridad de huella mínima que ya se pidió — la configuración de impresoras sigue disponible por CLI (`lpadmin`, `lpoptions`, y las propias herramientas de HPLIP como `hp-setup`/`hp-probe`, que no dependen de un navegador). Si más adelante se decide instalar un navegador (uso normal de escritorio), el panel web queda disponible automáticamente sin ningún cambio de este lado.

## Ampliación de alcance (decidida tras aprobar el diseño inicial): navegador y lanzador Artcraft

El usuario pidió evaluar agregar navegadores y el lanzador Artcraft (`storytold/craft-launcher`) al paquete final. Investigación real:

- **Firefox**: ya está en AppStream de Rocky 10.3 (`firefox-153.7.0-1.el10_3`). Costo real: cero — es solo una línea más en la lista de paquetes que se instala (tarea del Plan 3/kickstart, no requiere trabajo de empaquetado aquí).
- **Chrome, Brave, Edge**: descartados. Cada uno exige agregar un repositorio de terceros propio (Google/Brave/Microsoft) con su propia clave de confianza, son binarios que esos proveedores no permiten redistribuir dentro de nuestro propio repo firmado, y requieren red en el momento de instalar/actualizar — rompe el objetivo de ISO 100% offline ya decidido. Decisión del usuario: solo Firefox.
- **Artcraft/craft-launcher**: investigado y verificado con el release real `v0.20.1` (commit `bbc4d524f32c7d126308950b1309403044a40ffa`, publicado 2026-11-25):
  - Asset real: `artcraft-launcher-0.20.1-linux-x86_64.rpm`, `https://github.com/storytold/craft-launcher/releases/download/v0.20.1/artcraft-launcher-0.20.1-linux-x86_64.rpm`, SHA-256 `ac2755d7751c425675dc30f570312e2173021469bfab89ab71673eb591bfdea2` (verificado localmente, coincide con el que reporta la API de GitHub). Trae también su propia firma detached `artcraft-launcher-0.20.1-linux-x86_64.rpm.asc` (EdDSA, no GPG tradicional).
  - Licencia: MIT OR Apache-2.0 — redistribuible sin problema (solo el nombre/logo "ArtCraft" son marca registrada, sin modificar, lo cual no afecta empaquetarlo tal cual).
  - **Confirmado con el paquete real, no solo con el README**: `rpm -qp --requires` exige `glibc >= 2.35` (Rocky 10.3 trae `glibc-2.39-147.el10_3`, de sobra) y las librerías `libxkbcommon(.x11)`, `libwayland-client`, `libX11(-xcb)`, `libxcb`, `libXcursor`, `libXi`, y `libvulkan.so.1` o `libEGL.so.1` — todas resolubles desde AppStream/CRB, **sin necesitar EPEL nuevo**.
  - **Confirmado con una instalación real dentro del contenedor del build**: `dnf install .../artcraft-launcher-0.20.1-linux-x86_64.rpm` completa sin errores en Rocky 10.3.
  - Es un binario pre-compilado de terceros, no algo que compilemos desde fuente — el patrón correcto es el mismo que la vendorización de EPEL de la Tarea 13 del Plan 1: descargar el release fijado, verificar su checksum, re-firmarlo con nuestra propia clave (`rpm --resign`), y sumarlo al repo propio — no un `.spec` que compile nada.
  - El lanzador en sí no descarga ni instala ninguna app de la suite durante su propia instalación — las apps Craft individuales se descargan por internet solo cuando el usuario decide instalar alguna, igual que cualquier gestor de paquetes. No rompe el objetivo de ISO instalable offline.

## Objetivos

- Sesión SDDM funcional lanzando `cutefish-wayland.desktop` (el `.desktop` de sesión que `cutefish-core` ya instala), con `sddm.service` habilitado y `graphical.target` como objetivo por defecto del sistema — ninguno de los dos pasa solo, hay que hacerlo explícito (típicamente en el kickstart del Plan 3, o como `%post` empaquetado aquí si se prefiere que viva en este plan).
- `/etc/skel/.config/cutefish/services.conf` con `IconTheme=MacTahoe-light` (coherente con la decisión ya tomada en el Plan 1 de usar la variante GTK **light**) y el resto de valores Tahoe-apropiados.
- GTK ya queda resuelto automáticamente: `ThemeManager::updateGtk3Config()` es nativo de Cutefish, no hay que tocarlo — solo que el valor de `IconTheme`/accent que fijemos por defecto dispare esa sincronización como ya hace para cualquier usuario.
- Paquetes de impresión: `cups cups-filters ghostscript hplip` (ya en AppStream, ningún vendorizado nuevo necesario).
- `sddm` sumado al cierre EPEL vendorizado (repetir el BFS de la Tarea 13 con `sddm` como semilla adicional, o una vendorización incremental).
- Resolver el hueco de la fuente `Inter` sin agregar un paquete de fuente nuevo.
- Verificar (no inventar) que la traducción es/en del escritorio ya está completa (el Plan 1 ya confirmó que los `.mo` de `es` se instalan solos vía los specs existentes).
- Empaquetar `artcraft-launcher` (vendorización del release `v0.20.1` ya verificado, re-firmado con nuestra clave, sumado al repo propio).
- Dejar anotado que `firefox` se agrega a la lista final de paquetes (sin trabajo de empaquetado — ya está en AppStream).

## No-objetivos

- `cutefish-dm` (el display manager propio de Cutefish): sigue diferido, SDDM es la elección para este plan, ya decidida en el Plan 1.
- Panel de impresoras con GUI: no existe en Cutefish y no se va a construir uno — CUPS web admin es suficiente para el alcance de este proyecto.
- Branding de instalador/Anaconda: eso es parte del Plan 3 (remaster de ISO), no de este.

## Mis llamadas (decisiones técnicas, corregibles)

- **Fuente del sistema: cambiar `SystemFontName` de `Inter` a `Noto Sans`** en el `services.conf` por defecto, en vez de empaquetar la fuente Inter nosotros mismos. Razón: evita una tarea de empaquetado de fuente nueva por un beneficio estético marginal; Noto Sans ya está en AppStream, es legible y de amplia cobertura Unicode (importante para que es/en y cualquier otro idioma que un usuario active se vean bien). Si más adelante se decide que el look Tahoe exige Inter específicamente, es un cambio de una sola línea en `services.conf` + un spec nuevo, no un rediseño.
- **Nombre literal del tema de iconos por defecto: `MacTahoe-light`** (no `MacTahoe` base), coherente con la variante GTK light ya elegida en el Plan 1 para mantener coherencia visual.
- **`AccentColor` y el resto de la paleta nativa (`ColorId`) de Cutefish**: pendiente de fijar un valor concreto — requiere leer el enum real de acentos de Cutefish (`theme.h`/`ColorId`) durante la fase de plan, no adivinarlo aquí. Se deja explícitamente para el builder.
- **Vendorización incremental de `sddm`**: en vez de re-ejecutar la Tarea 13 completa desde cero, se construye un paso incremental que reutiliza `vendor-epel-runtime.sh` con `sddm` agregado a la lista de semillas, re-firmando y re-indexando el repo existente (no se reconstruyen los 11 paquetes ya hechos).

## Qué queda al que construya

- El valor exacto de `AccentColor` (y cualquier otro `ColorId` nativo) que mejor imite la paleta Tahoe — leer el código fuente real antes de fijarlo.
- Si `SDDM` necesita algún tema/plugin QML propio para no mostrarse con el aspecto por defecto de SDDM (fuera del alcance mínimo: un login funcional basta para este plan; un greeter con la estética Tahoe es una mejora futura, no bloqueante).
- Enumeración exacta de qué otros paquetes PipeWire/Mesa/etc. ya resueltos en el Plan 1 cubren lo que SDDM necesita en tiempo de ejecución (Xorg no es necesario, SDDM puede arrancar sesiones Wayland directamente vía systemd).
- Si el `systemctl enable sddm.service` + `systemctl set-default graphical.target` se empaqueta como `%post` de un paquete de este plan (p. ej. un pequeño `cutefish-el-defaults`) o se deja explícitamente para el kickstart del Plan 3 — ambas son válidas, es una decisión de encaje entre planes, no de producto.
