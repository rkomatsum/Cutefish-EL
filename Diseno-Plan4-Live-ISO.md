# Diseño — Plan 4: ISO Live basada en Rocky 10 Workstation

## Intención y por qué

Los Planes 1-3 construyeron Cutefish-EL sobre el ISO *Minimal* de Rocky
Linux 10.3, remasterizado con kickstarts propios que arrancan directo a
Anaconda. Esa arquitectura tuvo dos fallos reales de "modo gráfico" en el
instalador, ambos con la misma causa de fondo: Anaconda, en una ISO
Minimal, tiene que levantar su **propio** compositor Wayland
(`gnome-kiosk`/mutter) desde cero dentro de un entorno de arranque
angosto, y ese camino es frágil:

1. En QEMU sin dispositivo de video (`-vga none`), Anaconda se queda
   esperando una pregunta interactiva de RDP-vs-texto indefinidamente,
   incluso en una instalación que debía ser 100% desatendida.
2. En hardware físico real con GPU Intel, el driver `i915` del kernel
   del propio `install.img` de Rocky falla al cargar (símbolos
   `drm_dp_tunnel_*` no resueltos a tiempo), así que Anaconda cae a modo
   texto — un defecto del runtime de instalación de Rocky/Lorax, fuera
   de nuestro control (documentado en `Estado.md`, 2026-11-28).

El usuario propuso una salida distinta: partir de la ISO **Live** de
Rocky 10 Workstation (`Rocky-10-Workstation-x86_64-latest.iso`, ya
colocada en `${CUTEFISH_EL_ISO_WORK}`). En una ISO Live, el usuario
arranca directo a un escritorio **ya funcionando**, con su compositor ya
levantado por el camino estándar de arranque del sistema (el mismo que
usan a diario millones de instalaciones de Fedora/RHEL Workstation) —
Anaconda (`liveinst`) corre como una aplicación más DENTRO de esa sesión
ya activa, sin tener que levantar nada gráfico por su cuenta. Esto evita
de raíz la clase de bug que nos golpeó dos veces.

## Qué se investigó para este diseño (no especulación)

Se extrajo `LiveOS/squashfs.img` del ISO Workstation (4.2 GB
descomprimido, 1303 paquetes) y se inspeccionó directamente:

- **33 paquetes `gnome-*`** instalados (gnome-shell, gnome-control-center,
  gnome-session, gnome-initial-setup, gnome-software, etc.) más
  `gdm-47.0` como gestor de sesión (`display-manager.service` →
  `gdm.service`).
- El lanzador "Instalar en el disco duro" vive en
  `/usr/share/applications/liveinst.desktop` +
  `/etc/xdg/autostart/liveinst-setup.desktop`, provisto por el paquete
  `anaconda-live` (no por GNOME) — sobrevive intacto al quitar GNOME.
- El arranque en vivo lo orquesta `livesys.service` →
  `/usr/libexec/livesys/livesys-main`, que lee
  `livesys_session="gnome"` de `/etc/sysconfig/livesys` y a partir de
  ahí ejecuta `/usr/libexec/livesys/sessions.d/livesys-gnome`. Ese
  script concreto:
  - fija el autologin de GDM a la cuenta `liveuser`;
  - hace visible el icono de `liveinst` en el shell de GNOME;
  - suprime los *spokes* de Anaconda (Network/Password/User) que GNOME
    ya resolvió por su cuenta vía `gnome-initial-setup`;
  - añade una regla de polkit para que `liveuser` pueda lanzar
    `liveinst` sin re-autenticarse.
- El ISO Workstation **no trae un repo yum embebido** (a diferencia del
  Minimal, que sí traía BaseOS/AppStream en el propio ISO) — es solo el
  squashfs + el bootloader. El intercambio de paquetes se hace en la
  máquina de build (con red), no en el ISO resultante para el usuario
  final, que sigue siendo 100% offline una vez generado.
- El repo firmado de CutefishEL + el cierre de dependencias AppStream/CRB
  + el RPM de Google Chrome, los tres ya vendorizados y verificados en
  los Planes 1-3, son reutilizables **sin cambios**.

## Objetivos

- Reemplazar por completo el pipeline del Plan 3 (`generate-kickstarts.sh`,
  las 4 entradas de GRUB Automática/Interactiva ± Chrome) por un único
  ISO Live derivado de Rocky 10 Workstation.
- El escritorio que arranca en vivo, y el que queda tras instalar, es
  Cutefish — no GNOME. Cero rastro de GNOME Shell/GDM en el resultado
  final.
- Instalación siempre interactiva desde el escritorio en vivo (clic en
  "Instalar"), con el flujo estándar de Anaconda: crea una cuenta de
  usuario real (root deshabilitado por defecto, comportamiento normal
  de Anaconda) — se abandona el diseño anterior de `rootpw` sin cuenta
  de usuario.
- Google Chrome viene instalado por defecto, sin pasos extra para el
  usuario.
- El resultado sigue siendo instalable 100% offline desde USB o DVD,
  igual que antes.

## No-objetivos

- No se mantiene ninguna vía de instalación desatendida/por kickstart
  en este plan (el usuario la descartó explícitamente a favor de
  "siempre interactivo desde el escritorio live").
- No se mantiene el pipeline del Minimal ISO en paralelo — queda como
  historial en git, no se vuelve a generar.
- No se re-abre ninguna decisión ya tomada en Planes 1-2 sobre el
  propio software de Cutefish (toolkit/framework/compositor/etc.) ni
  sobre el tema MacTahoe.

## Anti-objetivos

- Que el resultado tenga rastros de GNOME conviviendo con Cutefish
  (iconos, temas, servicios, o el propio GDM arrancando antes de pasar
  a Cutefish) — debe ser un reemplazo limpio, no una superposición.
- Que el intercambio de paquetes (quitar GNOME, poner Cutefish) se
  resuelva "a ojo": las dependencias huérfanas se verifican con
  `dnf repoquery --whatrequires` antes de dar por buena la lista de
  paquetes a quitar, no se asume.

## Restricciones

- Reutilizar tal cual el repo CutefishEL firmado y el manifiesto
  `build/manifests/cutefish-el-packages.txt` de los Planes 1-3 como
  base de "paquetes a garantizar instalados" — no se reconstruyen specs
  RPM ni se re-vendoriza EPEL/CRB/Chrome en este plan.
- El intercambio de paquetes (quitar los 33 `gnome-*` + `gdm`, instalar
  el set de Cutefish) se hace vía `dnf --installroot` dentro de la
  propia máquina de build (con acceso a red: BaseOS/AppStream/CRB/EPEL
  reales + nuestro repo propio), sobre el árbol ya extraído del
  `squashfs.img`, **no** tratando de reusar un repo que vendría dentro
  del ISO Workstation (no existe tal repo embebido en esta ISO).
- El arranque en vivo debe mostrar Cutefish, no GNOME: se adapta
  `/etc/sysconfig/livesys` (`livesys_session="cutefish"`) y se escribe
  un script propio `livesys-cutefish` (basado en `livesys-gnome`, sin
  las partes específicas de `gnome-initial-setup`/favoritos del shell)
  que fija el autologin de SDDM a la sesión Wayland de Cutefish
  (`/usr/share/wayland-sessions/cutefish-wayland.desktop`, ya instalada
  por `cutefish-core` desde el Plan 1) en vez de la de GNOME.
- Dado que ahora Anaconda corre los *spokes* normales (no se suprimen
  Network/Password/User como hacía `livesys-gnome` para GNOME), el
  usuario sí ve y completa las pantallas estándar de creación de cuenta
  — esto es exactamente lo que se pidió, no hace falta trabajo extra
  para habilitarlo, solo NO copiar esa supresión al nuevo script.
- `images/` y el resto del árbol de arranque (grub, shim, EFI) del ISO
  Workstation se tratan igual que en el Plan 3: no se tocan salvo lo
  estrictamente necesario para el *branding* (nombre del volumen,
  textos de marca), y cualquier edición a un archivo de arranque
  crítico se verifica por checksum antes/después, siguiendo el mismo
  patrón ya probado en `build-iso.sh`.
- El ISO Workstation se pinea por nombre de archivo exacto + SHA-256,
  igual que el Minimal del Plan 3 (nunca `-latest.iso` suelto). Ya se
  confirmó que su kernel (`6.12.0-264.16.1.el10_3.x86_64`) coincide
  exactamente con el del Minimal ya pineado — mismo compose de Rocky
  10.3, compatible con el repo ya construido.
- El arranque en vivo depende literalmente de la etiqueta de volumen
  (`root=live:CDLABEL=Rocky-10-3-Workstation rd.live.image` en las tres
  entradas de `boot/grub2/grub.cfg`). **Decidido**: el volumen de la
  ISO resultante se llama `Rocky-10-3-Cutefish-Edition`, y ese mismo
  valor debe reflejarse en el `CDLABEL=...` de las tres entradas de
  `boot/grub2/grub.cfg` — verificado por una prueba explícita, igual
  que el resto de los valores que deben coincidir en dos lugares en
  este proyecto. A diferencia del Minimal del Plan 3, en este ISO Live
  `/EFI/BOOT/grub.cfg` y `/EFI/rocky/grub.cfg` son ambos un *stub* de
  111 bytes (`configfile ($root)/boot/grub2/grub.cfg`) — no hay una
  segunda copia independiente de la configuración de arranque que
  mantener sincronizada, solo ese único archivo real.
- El Google Chrome vendorizado se agrega al `%packages`/lista de
  instalación igual que el resto del set de Cutefish — sin bifurcación
  de variantes, ya que no hay más menú de GRUB que ofrezca elegirlo.

## Enfoques considerados

- **A — Editar el squashfs del ISO Workstation** (elegido): extraer
  `LiveOS/squashfs.img`, hacer `dnf --installroot` sobre ese árbol para
  quitar GNOME/gdm e instalar el set de Cutefish + MacTahoe + SDDM +
  Chrome desde nuestro repo ya construido, adaptar `livesys`/GDM
  autologin para la sesión de Cutefish, volver a empaquetar con
  `mksquashfs`, y remasterizar el ISO con `xorriso` igual que en el
  Plan 3 (mismo patrón, archivo distinto). Reutiliza el 100% del
  trabajo de empaquetado de los Planes 1-2.
- **B — Reconstruir con `livemedia-creator`/lorax y un kickstart propio
  del live rootfs** (descartado por el usuario): más "limpio" en
  teoría, pero exige recrear partes de la receta de construcción del
  live que Rocky no publica dentro del propio ISO — mucho más trabajo
  sin un beneficio claro dado que la vía A ya reutiliza todo lo que
  tenemos.

## Qué queda para el plan de implementación

- Lista exacta de paquetes a desinstalar: los 33 `gnome-*` detectados +
  `gdm`, verificando con `dnf repoquery --installroot --whatrequires`
  que no se arrastra ninguna dependencia compartida que Cutefish SÍ
  necesite (NetworkManager, pipewire, polkit, etc. deben sobrevivir).
- Adaptación concreta de `livesys-gnome` → `livesys-cutefish` (archivo
  por archivo: qué partes se copian, cuáles se descartan, cómo se fija
  la sesión de autologin para Cutefish vía la configuración propia de
  SDDM (`/etc/sddm.conf.d/*.conf`, sección `[Autologin]`).
- Dónde queda visible el icono de "Instalar en el disco duro" dentro de
  Cutefish (su propio lanzador, Artcraft Launcher del Plan 2, en vez de
  la integración específica de GNOME Shell que traía `livesys-gnome`).
- Tamaño final esperado del `squashfs.img` resultante tras el
  intercambio (partir de 4.2 GB con GNOME; medir, no asumir).
- Pruebas de arranque reales (QEMU BIOS/UEFI +, si es posible, repetir
  en el hardware físico del usuario) confirmando que el escritorio live
  arranca a Cutefish y que `liveinst` instala correctamente con cuenta
  de usuario real, branding correcto, y Chrome presente.

## Revisión posterior (builder check) — hallazgos y su resolución

Un subagente revisó este documento como lo haría quien tuviera que
planificarlo sin poder preguntar nada más. Encontró 4 puntos reales; los
cuatro se investigaron directamente (código fuente de Anaconda dentro
del propio `squashfs.img`, no suposición) y quedan resueltos aquí:

1. **Contradicción GDM/SDDM**: una versión anterior de este documento
   decía en un punto que `livesys-cutefish` reconfigura el autologin de
   *GDM*, y en otro que `gdm` se desinstala. Es un error de redacción —
   la intención correcta, ya corregida arriba, es que **SDDM** (el que
   ya construimos y tematizamos en el Plan 2) es el único gestor de
   sesión, tanto en vivo como instalado; `gdm` se desinstala sin
   excepción y `livesys-cutefish` configura el autologin de **SDDM**
   (vía su propio mecanismo, p. ej. `/etc/sddm.conf.d/*.conf` con
   `[Autologin] User=liveuser Session=cutefish-wayland.desktop`), no el
   de GDM.
2. **¿Qué pasa con `liveuser`/autologin al instalar?** — investigado en
   el propio código de Anaconda
   (`pyanaconda/modules/payloads/source/live_os/initialization.py`,
   clase `SetUpLiveOSSourceTask`): Anaconda monta el dispositivo
   squashfs **de solo lectura** aparte (`/dev/mapper/live-base` o
   `/run/rootfsbase`) y copia desde ahí — su propio comentario dice
   literalmente *"copy from it instead of the overlay at /"*. Es decir:
   todo lo que `livesys-cutefish` hace en tiempo de arranque (crear la
   cuenta `liveuser`, escribir el autologin) vive solo en la capa
   superpuesta (*overlay*) en RAM de la sesión en vivo y **nunca se
   copia** al sistema instalado — exactamente el mismo mecanismo que ya
   protege hoy a GNOME de dejar ese rastro. La lista de exclusión fija
   que usa el propio `rsync` de Anaconda
   (`/dev`,`/proc`,`/tmp/*`,`/sys`,`/run`,`/boot/*rescue*`,
   `/boot/loader/`,`/boot/efi/loader/`,`/etc/machine-id`,
   `/etc/machine-info`) es, por tanto, secundaria: lo que de verdad nos
   protege es que esas ediciones nunca tocan el squashfs de origen.
   Conclusión para el plan: basta con que todo lo que debe sobrevivir
   al sistema instalado (el intercambio GNOME→Cutefish, SDDM habilitado,
   el branding) se hornee en el squashfs como archivos estáticos antes
   de volver a empaquetarlo — no hace falta ninguna limpieza post-rsync
   adicional de nuestra parte.
3. **Confirmación de versión del ISO Workstation**: se extrajo
   `/usr/lib/modules/` del `squashfs.img` y su kernel es
   `6.12.0-264.16.1.el10_3.x86_64` — **idéntico, carácter por
   carácter**, al kernel que ya pineamos para el Minimal ISO en el Plan
   3 (misma fecha de compose, 13 de noviembre). Confirma que es el
   mismo build de Rocky 10.3, compatible con el repo CutefishEL/EPEL-CRB
   ya construido. El plan de implementación debe, igual que en el Plan
   3, pinnear el ISO Workstation exacto por nombre de archivo + SHA-256
   (no quedarse con el nombre `-latest.iso`).
4. **La etiqueta de volumen SÍ es crítica para el arranque en vivo**:
   `boot/grub2/grub.cfg` del ISO Workstation usa literalmente
   `root=live:CDLABEL=Rocky-10-3-Workstation rd.live.image` en las tres
   entradas de arranque. Si el *branding* cambia el ID de volumen de la
   ISO remasterizada, hay que reflejar el mismo valor en el
   `CDLABEL=...` de cada entrada de GRUB — si no, el arranque en vivo no
   encuentra su `squashfs.img` y falla. Mismo tipo de riesgo
   ("un valor debe coincidir en dos lugares") que ya mordió al Plan 3
   con `inst.stage2=hd:LABEL=...`; el plan de implementación debe
   tratarlo como Global Constraint explícito, con una prueba que
   verifique ambos valores iguales antes de dar la tarea por cerrada.
