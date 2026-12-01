#!/usr/bin/env bash
# test-live-install.sh
#
# Task 8 of the Plan 4 Live-ISO work: drives the real, non-kickstart
# `liveinst` ("Instalar en el disco duro") install path to completion
# against the final Live ISO
# (${CUTEFISH_EL_ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso, Task 6's
# verified output), producing a real installed qcow2 disk, then verifies
# that disk offline (guestfish) and boots it a second time to confirm SDDM
# renders -- same spirit as Plan 3's Task 8/test-second-boot.sh, but for
# the Live-ISO install path instead of a kickstart-driven one.
#
# ============================================================================
# WHY THIS SCRIPT LOOKS THE WAY IT DOES -- READ THIS BEFORE CHANGING IT
# ============================================================================
#
# Task 7 already proved, with a direct citation of this project's own
# `/usr/bin/liveinst` script (read out of live-root), that this ISO's
# installer REJECTS kickstart automation outright: `inst.ks=`/`ks=`/
# `kickstart=` on the kernel command line is detected and the script
# refuses it ("Kickstart is not supported on Live ISO installs... This
# installation will continue interactively."). So `inst.ks=` is not an
# option here, by design -- confirmed again, independently, while writing
# this script (`liveinst`'s own cmdline-arg loop is unconditional, it does
# not matter whether the kickstart is passed via `inst.ks=cdrom:/ks.cfg`
# or any other transport).
#
# That leaves "a scripted-input/VNC-driven approach" per the task brief.
# This section documents, in the order they were discovered, every real
# constraint found while building that approach on this exact ISO/host,
# because every one of them shapes a design decision below that would
# otherwise look arbitrary.
#
# 1. THE MOUSE DOES NOT WORK -- ON THIS QEMU/KVM TEST HOST SPECIFICALLY.
#    QEMU's HMP `mouse_move`/`mouse_button` commands were sent against a
#    `-device usb-tablet` (absolute pointing device, confirmed selected
#    and active via `info mice`). Direct calibration (move to several
#    distinct target pixels, screendump, visually read where the rendered
#    cursor actually appears once a real app with a visible cursor was on
#    screen) showed the cursor NEVER moves from the screen's exact centre
#    (640,400 of 1280x800), regardless of the commanded absolute
#    coordinate. Clicks at computed dock-icon/button positions (open
#    Settings, open the Artcraft Launcher, select a GTK Welcome-screen
#    list item, dismiss a context menu by clicking outside it) all had
#    zero effect, reproducibly. xdotool/wmctrl/ydotool/wtype/swaymsg are
#    not installed in live-root (checked directly against the shipped
#    squashfs), so there is no in-guest CLI fallback for pointer control
#    either.
#    CORRECTION (see task-8-report.md "Round 3"): this was initially
#    (wrongly) attributed to a genuine `cutefish-compositor` bug. The
#    project owner later booted this identical, unmodified ISO on real
#    physical hardware and confirmed the mouse and every live-desktop
#    function work normally there. Since the compositor binary is
#    byte-identical in both environments, this is now understood to be a
#    limitation specific to THIS QEMU/KVM test host's input emulation
#    (virtio-input/seat-assignment), not a Cutefish defect. The
#    `--text`-mode automation approach below remains the right call for
#    THIS script's own purpose (a scriptable, non-interactive test run on
#    this host) -- it is simply no longer believed to also be the only
#    way a real human could install this product.
#
# 2. KEYBOARD FOCUS DID NOT FOLLOW ANACONDA'S OWN GTK WINDOW -- ON THIS
#    QEMU/KVM TEST HOST SPECIFICALLY (same retraction as point 1 above;
#    see task-8-report.md "Round 3" -- the mouse and keyboard-focus
#    findings were investigated and retracted together, not separately).
#    Launching the real, graphical `liveinst` (unmodified, `anaconda
#    --liveinst --graphical`) did make its window the compositor's
#    "active app" (confirmed: the top menu bar's app-name label changed
#    to "Install to Hard Drive"), but keyboard events (arrow keys, typed
#    text) sent via QEMU `sendkey` continued to land on whichever window
#    held focus FIRST (a terminal opened earlier), not on Anaconda's
#    window -- confirmed by typing into Anaconda's Welcome-screen
#    language list/search box and observing zero effect, including
#    immediately after an explicit `sendkey alt-tab` that did visibly
#    raise Anaconda to the "active" label. VT switching (`sendkey
#    ctrl-alt-f2`) and `alt-f4` also produced no observable effect. AT
#    THE TIME this was read as this compositor build implementing
#    essentially no global keyboard shortcuts for window/VT management --
#    RETRACTED along with point 1's mouse finding: the project owner's
#    real physical-hardware boot of this identical, unmodified ISO
#    confirmed every live-desktop function works normally there, and the
#    compositor binary is byte-identical in both environments, so this is
#    now understood to be the same QEMU/KVM test-host-specific input-
#    emulation limitation, not a Cutefish defect. This still rules out
#    automating the GUI installer directly ON THIS TEST HOST specifically
#    -- not "there is currently no synthetic-input channel that reaches
#    its window at all" as a product-wide claim; a real human on real
#    hardware is not expected to hit this.
#
# 3. WHAT DOES WORK: a terminal window, opened via the one interaction
#    confirmed to function reliably end-to-end -- a RIGHT-click (QEMU
#    `mouse_button 2`, not left/`1`) on the Cutefish desktop's own
#    file-manager-provided background, which does open a context menu
#    (right-click positioning works fine; it is specifically left-click
#    activation that is broken), then pure keyboard navigation of that
#    menu (`sendkey down` x4, `sendkey ret`) to select "Open in Terminal".
#    This new terminal reliably receives real keyboard focus from the
#    moment it is created (confirmed: typed shell commands execute and
#    echo normally) -- unlike Anaconda's later-launched GTK window. Once
#    that terminal exists, every further step in this script is plain,
#    scriptable keyboard-only interaction with real processes (a bash
#    shell, then Anaconda's own text-mode UI), none of it requiring the
#    mouse or any window-focus transfer ever again.
#
# 4. `liveinst` BLOCKS ITS OWN TERMINAL IN THE FOREGROUND. Running
#    `liveinst` directly (unmodified) from that terminal does successfully
#    start the real, graphical Anaconda (proving the terminal's keyboard
#    pipe to the live session is good) -- but it runs anaconda as a
#    blocking foreground child of that shell, and once anaconda's GTK
#    window has keyboard focus problems (point 2), there is no way to get
#    the terminal back without touching the mouse. The recovery used here,
#    confirmed working twice independently: `sendkey ctrl-z` (SIGTSTP is
#    delivered by the kernel tty layer regardless of what the foreground
#    process is doing with its own input, so this is NOT subject to the
#    GTK-focus problem) stops the job, then `bg` resumes it in the
#    background and returns the shell prompt. The job is left running in
#    the background (its window is simply never looked at again).
#
# 5. THE REAL, NON-KICSTART TEXT-MODE INSTALLER IS THE ACTUAL AUTOMATION
#    SURFACE. Rather than fight GTK focus, this script kills the orphaned
#    graphical anaconda process tree (`pkill -9 -f anaconda`, plus its
#    private D-Bus daemon) and launches the SAME real, interactive,
#    non-kickstart installer in text mode instead:
#    `anaconda --liveinst --text`, run directly as root in the terminal
#    that already has keyboard focus. This is not a weaker or
#    unsupported mode -- `/usr/bin/liveinst`'s own banner documents
#    `inst.text` as Fedora/RHEL/Rocky's own supported fallback ("if the
#    graphical installation interface fails to start, try again with the
#    inst.text bootoption"). It is the identical Anaconda engine, the
#    identical DBus module backend (`anaconda.modules.boss/security/
#    users/storage/...`), and the identical interactive menu-driven
#    config flow a human would get choosing that fallback -- it just
#    does not depend on a broken GTK/Wayland input path. Every
#    configuration choice below (disk, partitioning scheme, user account)
#    is selected the same way a human at this text menu would select it;
#    nothing is pre-answered via a kickstart file, which still does not
#    exist anywhere in this pipeline.
#
# 6. BYPASSING `liveinst`'s OWN `pkexec` RE-EXEC UNCOVERS A REAL BUG,
#    FIXED HERE AT THE INVOCATION LEVEL (not by patching the shipped
#    product). `liveinst` normally re-execs itself as root via
#    `pkexec "$0" "$@"`; this script instead becomes root directly with
#    `su -` (root's password was removed by livesys-main at first boot,
#    exactly like liveuser's -- confirmed: blank-password `su -` works
#    cleanly), to stay in full control of environment and avoid yet
#    another GUI authentication-dialog dependency. Doing so surfaced a
#    real, reproducible AnacondaError: `pyanaconda.core.live_user
#    .get_live_user()` identifies "the live user" purely by reading the
#    `PKEXEC_UID` environment variable (set automatically by real
#    `pkexec`, and nothing else) -- with it absent, every attempt to run
#    anything "as the live user" (`execWithCaptureAsLiveUser`, used by
#    the live-image install task) raises "Live user is requested to run
#    command but can't be found" and anaconda crashes to its
#    shell-or-quit menu a few seconds into "Configurando el entorno de
#    instalación". Confirmed by reading
#    `/usr/lib64/python3.12/site-packages/pyanaconda/core/live_user.py`
#    directly out of the running live session, not guessed. Fix used
#    here: export `PKEXEC_UID=<liveuser's real uid>` (looked up via
#    `id -u liveuser`, not hardcoded) before invoking anaconda, which is
#    exactly the one fact real `pkexec` would have supplied. A second,
#    related crash (`Gio.bus_get_sync`: "Failed to execute child process
#    'dbus-launch'") needed `DBUS_SESSION_BUS_ADDRESS=unix:path=
#    /run/user/<uid>/bus` exported the same way, pointing at the live
#    session's own real D-Bus socket (confirmed present at that path)
#    instead of letting glib try to autolaunch a new one with a binary
#    that is not installed. Both fixes are applied purely as this
#    script's own invocation environment -- nothing in live-root or any
#    build script was changed.
#
# 7. A DISK-GROWTH PLATEAU IS AMBIGUOUS ON ITS OWN, AND THIS SCRIPT DOES NOT
#    GUESS. While developing this script, the install was seen to stop
#    writing to the target qcow2 file in two very different situations
#    that look identical from the outside:
#      (a) it had already finished -- anaconda's own final screen,
#          "Instalación completa. Pulse ENTER para salir:", does no
#          further disk I/O while it waits for that keypress -- confirmed
#          directly: a run whose disk had stopped growing at ~5.9GB, left
#          completely alone past this script's stall threshold, turned out
#          (via screendump) to be sitting at exactly that final screen,
#          install fully complete.
#      (b) an earlier version of this script's own destination-spoke
#          sequence was one "continue" short (it takes exactly three
#          presses of 'c' after entering option 3 to get from the disk
#          list, through "Partitioning Options", through "Partition Scheme
#          Options", back to the hub -- confirmed by walking it manually,
#          screendump-checked after every single keypress -- and an
#          earlier scripted version sent only two). That left the TUI
#          stuck mid-spoke while this script believed it was back at the
#          hub; every key meant for the hub/User Creation spoke after that
#          was consumed by the wrong screen, "Crear usuario" was never
#          actually toggled on, and pressing 'b' later never started a
#          real install at all -- the target qcow2 stayed at its bare
#          header size (~192KB) for the entire run, which also presents
#          as "no growth", just at a much smaller size.
#      A third situation -- a fully, correctly configured run (verified
#      via screendump at every step, exactly like the successful scripted
#      run) that still stopped growing at only ~450MB and stayed that way
#      for 20+ real minutes, hands-off -- was also observed once and is
#      NOT fully explained; it may be a real, intermittent stall under
#      this host's specific load at the time, or some other transient
#      cause. It was not reproduced on the run that produced this script's
#      committed evidence, which completed cleanly in under 10 minutes.
#    Because (a) and (b)/the unexplained case are indistinguishable from
#    qcow2 size alone, this script does NOT treat a plateau as a verdict.
#    It sends one harmless `Enter` (dismisses case (a) cleanly; does
#    nothing in case (b)/a real stall) once the plateau has lasted
#    STALL_THRESHOLD_SEC, then always proceeds to Step 2's real,
#    authoritative checks (package presence, os-release branding, the new
#    user account) -- a disk that is genuinely incomplete fails those for
#    real, honest reasons, which is the correct outcome either way, and a
#    disk that finished passes them regardless of how long Step 1 took to
#    notice.
#
# None of the above is a test-script shortcut: every fallback step here
# (the right-click/keyboard terminal launch, the Ctrl-Z/bg recovery, the
# text-mode install, the PKEXEC_UID/DBUS_SESSION_BUS_ADDRESS environment
# fix) is something a real, sufficiently determined human at this exact
# live session on THIS QEMU/KVM test host, with its mouse/keyboard-focus
# limitation (see points 1/2 above -- retracted as a product-wide claim,
# confirmed test-host-specific, not reproduced on real hardware), could
# also have done by hand, using only the real,
# unmodified, non-kickstart `liveinst`/anaconda code path. No kickstart
# file is used, read, or referenced anywhere in this script.
#
# ============================================================================
# Ground truth re-used from earlier scripts (not re-derived here)
# ============================================================================
#   - `-M pc -accel kvm -cpu host -vga virtio`, GRUB entry 0 selected via
#     `sendkey up`/`sendkey ret` a few seconds after boot (skips the
#     `rd.live.check` checksum self-test that is the shipped default) --
#     identical technique and reasoning to test-live-boot.sh.
#   - The screendump colour-count heuristic (SCREEN_MIN_COLOURS=1000,
#     near_black_pct<=90) for "did a graphical desktop/greeter render",
#     identical to test-second-boot.sh/test-boot-iso.sh/test-live-boot.sh.
#   - The guestfish offline-inspection technique (same podman image,
#     LIBGUESTFS_BACKEND=direct, --device /dev/kvm passthrough, the
#     "sh ... ; echo EXIT=$?" pattern to get real command output even on
#     failure) from test-second-boot.sh.
#
# Usage: build/scripts/test-live-install.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ISO_WORK="${CUTEFISH_EL_ISO_WORK:-${XDG_CACHE_HOME:-${HOME}/.cache}/cutefish-el/iso-work}"
# final-review fix, Minor finding 14: this must match OUT_ISO_BASENAME in
# build-live-iso.sh -- if you change one, change all of them (also
# duplicated in test-live-boot.sh and test-live-boot-uefi.sh). Not
# derived on purpose: this is a standalone test script by design.
OUT_ISO="${ISO_WORK}/out/Cutefish-EL-10.3-Live-x86_64.iso"
DISKS_DIR="${ISO_WORK}/disks"
DISK="${DISKS_DIR}/cutefish-el-liveinst.qcow2"
LOG_DIR="${ISO_WORK}/qemu-logs"
TMP_DIR="${ISO_WORK}/.test-live-install-tmp"
IMAGE="cutefish-el-rpmbuild:latest"

NEW_USERNAME="cutefishtest"
NEW_PASSWORD="CutefishEL2026Test!"

QEMU_RAM_MB=4096
QEMU_SMP=2
DISK_SIZE="20G"

GRUB_MENU_SETTLE_SEC=5
DESKTOP_WAIT_SEC=110     # boot -> fully rendered, autologin'd Cutefish desktop
TERMINAL_WAIT_SEC=8      # right-click menu selection -> terminal has focus

INSTALL_GRACE_SEC=150        # time after pressing 'b' before stall detection
                             # begins (covers disklabel/LVM/filesystem setup,
                             # which legitimately takes a little while and is
                             # not part of the "Instalando software" copy
                             # this script is watching for a stall in)
STALL_POLL_SEC=30           # how often the qcow2 file size is sampled
STALL_THRESHOLD_SEC=360     # no growth for this long (after the grace
                             # period) => stop waiting and move on; this is
                             # 1.5-4x the zero-growth window directly
                             # observed on this exact ISO (see header
                             # point 7), not a guess
INSTALL_HARD_CEILING_SEC=1800  # absolute cap regardless of growth pattern

SCREEN_MIN_COLOURS=1000
BOOT_TIMEOUT_SEC=90          # second-boot wait budget (Step 3)

fatal() { echo "FATAL: $*" >&2; exit 1; }
require_bin() { command -v "$1" >/dev/null 2>&1 || fatal "$1 not found on PATH"; }

require_bin qemu-system-x86_64
require_bin qemu-img
require_bin podman
require_bin python3

[[ -f "${OUT_ISO}" ]] || fatal "final Live ISO not found at ${OUT_ISO} -- run build/scripts/build-live-iso-all.sh (Tasks 1-6) first"

mkdir -p "${DISKS_DIR}" "${LOG_DIR}" "${TMP_DIR}"
cleanup_tmp() { rm -rf "${TMP_DIR}" "${MON_DIR:-}"; }
trap cleanup_tmp EXIT

echo "==> ISO work directory: ${ISO_WORK}"
echo "==> Final Live ISO under test: ${OUT_ISO}"
echo "==> Target installed disk: ${DISK}"

OVERALL_FAIL=0

# Unix socket dir for the HMP monitor, kept in a short /tmp path (unix socket
# paths must be < 108 bytes, which a custom CUTEFISH_EL_ISO_WORK could
# exceed) -- same technique as every earlier QEMU test script here.
MON_DIR="$(mktemp -d /tmp/cfel-liveinstall-mon.XXXXXX)"
MON_SOCK="${MON_DIR}/mon.sock"

rm -f "${DISK}"
echo "==> Creating fresh ${DISK_SIZE} target disk at ${DISK}"
qemu-img create -f qcow2 "${DISK}" "${DISK_SIZE}" >/dev/null

# ---------------------------------------------------------------------------
# HMP helpers (identical pattern to test-second-boot.sh/test-live-boot.sh):
# send one or more monitor commands over the unix socket.
# ---------------------------------------------------------------------------
hmp() {
    python3 -I - "${MON_SOCK}" "$@" <<'PYEOF'
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
s.settimeout(10)
time.sleep(0.4)
try:
    s.recv(65536)
except socket.timeout:
    pass
for cmd in sys.argv[2:]:
    s.sendall(cmd.encode() + b"\n")
    time.sleep(0.6)
    try:
        s.recv(65536)
    except socket.timeout:
        pass
s.close()
PYEOF
}

# Send a left/right mouse click at pixel (x,y) on a 1280x800 screen, via the
# usb-tablet absolute pointing device. NOTE (see header point 1, and its
# retraction): left clicks (button 1) were confirmed NON-FUNCTIONAL on
# THIS QEMU/KVM test host specifically -- real physical hardware does not
# reproduce this, so it is not a defect of the compositor itself -- but
# this script still needs a workaround for its own test host, so this
# helper exists only for the one thing confirmed to work, a RIGHT click
# (button 2) on the desktop background, to open its context menu.
click_abs() {
    local x="$1" y="$2" button="$3"
    python3 -I - "${MON_SOCK}" "${x}" "${y}" "${button}" <<'PYEOF'
import socket, sys, time
def abs_coord(x, y, w=1280, h=800):
    return round(x / w * 32767), round(y / h * 32767)
ax, ay = abs_coord(int(sys.argv[2]), int(sys.argv[3]))
button = sys.argv[4]
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
s.settimeout(10)
time.sleep(0.4)
try: s.recv(65536)
except socket.timeout: pass
def send(c, wait=0.5):
    s.sendall(c.encode() + b"\n")
    time.sleep(wait)
    try: return s.recv(65536)
    except socket.timeout: return b""
send(f"mouse_move {ax} {ay}", 0.8)
send(f"mouse_button {button}", 0.4)
send("mouse_button 0", 0.4)
s.close()
PYEOF
}

# Type a plain-ASCII string as individual QEMU `sendkey` keypresses (no
# modifier keys beyond Shift for uppercase/punctuation), then optionally a
# trailing raw key combo (e.g. "ret"). This is the only reliable way to
# drive this live session once a real keyboard-focused window exists
# (see header points 2/3) -- there is no working paste/clipboard path.
type_text() {
    local text="$1"; shift
    python3 -I - "${MON_SOCK}" "${text}" "$@" <<'PYEOF'
import socket, sys, time

SHIFT_MAP = {
    '!': '1', '@': '2', '#': '3', '$': '4', '%': '5', '^': '6', '&': '7',
    '*': '8', '(': '9', ')': '0', '_': 'minus', '+': 'equal',
    '{': 'bracket_left', '}': 'bracket_right', '|': 'backslash',
    ':': 'semicolon', '"': 'apostrophe', '<': 'comma', '>': 'dot',
    '?': 'slash', '~': 'grave_accent',
}
PLAIN_MAP = {
    ' ': 'spc', '-': 'minus', '=': 'equal', '[': 'bracket_left',
    ']': 'bracket_right', '\\': 'backslash', ';': 'semicolon',
    "'": 'apostrophe', ',': 'comma', '.': 'dot', '/': 'slash',
    '`': 'grave_accent',
}

def keyname(ch):
    if ch.isalpha():
        return ch.lower(), ch.isupper()
    if ch.isdigit():
        return ch, False
    if ch in SHIFT_MAP:
        return SHIFT_MAP[ch], True
    if ch in PLAIN_MAP:
        return PLAIN_MAP[ch], False
    raise ValueError(f"type_text: no key mapping for character {ch!r}")

sock = sys.argv[1]
text = sys.argv[2]
extra = sys.argv[3:]
s = socket.socket(socket.AF_UNIX)
s.connect(sock)
s.settimeout(8)
time.sleep(0.4)
try: s.recv(65536)
except socket.timeout: pass
def send(c, wait=0.12):
    s.sendall(c.encode() + b"\n")
    time.sleep(wait)
    try: s.recv(65536)
    except socket.timeout: pass
for ch in text:
    name, shifted = keyname(ch)
    send(f"sendkey shift-{name}" if shifted else f"sendkey {name}")
for e in extra:
    send(f"sendkey {e}", 0.3)
s.close()
PYEOF
}

screendump_stats() {
    local ppm="$1"
    [[ -s "${ppm}" ]] || { echo ""; return 1; }
    python3 -I - "${ppm}" <<'PYEOF'
import re, sys
data = open(sys.argv[1], "rb").read()
m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+(\d+)\s", data)
assert m, "not a P6 ppm"
w, h = int(m.group(1)), int(m.group(2))
pix = data[m.end(): m.end() + w * h * 3]
colours = set(pix[i:i + 3] for i in range(0, len(pix), 3))
dark = sum(1 for i in range(0, len(pix), 3) if pix[i] < 16 and pix[i + 1] < 16 and pix[i + 2] < 16)
print(f"width={w} height={h} distinct_colours={len(colours)} near_black_pct={100 * dark // (w * h)}")
PYEOF
}

screendump_looks_graphical() {
    local stats="$1" n_colours black_pct
    n_colours="$(sed -n 's/.*distinct_colours=\([0-9]*\).*/\1/p' <<<"${stats}")"
    black_pct="$(sed -n 's/.*near_black_pct=\([0-9]*\).*/\1/p' <<<"${stats}")"
    [[ -n "${n_colours}" && -n "${black_pct}" ]] || return 1
    (( n_colours >= SCREEN_MIN_COLOURS && black_pct <= 90 ))
}

stop_qemu() {
    local pid="$1" i
    kill -0 "${pid}" 2>/dev/null || return 0
    kill "${pid}" 2>/dev/null || true
    for i in $(seq 1 15); do
        kill -0 "${pid}" 2>/dev/null || return 0
        sleep 1
    done
    kill -9 "${pid}" 2>/dev/null || true
    wait "${pid}" 2>/dev/null || true
}

# =============================================================================
# STEP 1: drive the real, non-kickstart liveinst/anaconda text install to
# completion (or to a clearly diagnosed stall -- see header point 7).
# =============================================================================
echo "=============================================================="
echo " STEP 1: boot the final Live ISO and drive the real liveinst install"
echo "=============================================================="

INSTALL_RUN_LOG="${LOG_DIR}/live-install.qemu.run.log"
rm -f "${INSTALL_RUN_LOG}"

# final-review fix, Minor finding 13: a serial port, redirected to a plain
# host file, gives this script a real read-back channel out of the live
# session during Step 1 (the install boot) -- the same technique Step 3's
# second boot already uses for its own serial log, just added here too.
# Without it, anything typed into the live session's terminal during the
# install (e.g. the liveuser-uid lookup below) could never be verified --
# there is no other channel: the target DISK is busy/in-use by this same
# qemu process the whole time, so offline guestfish inspection of it is
# not possible until after qemu exits, and the live session's own /tmp is
# RAM-backed (lost when qemu exits either way).
INSTALL_SERIAL_LOG="${LOG_DIR}/live-install.serial.log"
rm -f "${INSTALL_SERIAL_LOG}"
touch "${INSTALL_SERIAL_LOG}"

echo "==> booting ${OUT_ISO} (BIOS, -accel kvm -cpu host, -vga virtio, usb-tablet), target disk attached as a second drive"
nohup qemu-system-x86_64 \
    -name "cutefish-el-live-install" \
    -M pc -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
    -vga virtio -usb -device usb-tablet \
    -monitor unix:"${MON_SOCK}",server,nowait \
    -serial file:"${INSTALL_SERIAL_LOG}" \
    -drive file="${DISK}",if=virtio,format=qcow2 \
    -cdrom "${OUT_ISO}" -boot order=d \
    -display none -no-reboot \
    >"${INSTALL_RUN_LOG}" 2>&1 &
qpid=$!
disown "${qpid}" 2>/dev/null || true

sleep "${GRUB_MENU_SETTLE_SEC}"
hmp "sendkey up" "sendkey ret"
echo "==> GRUB entry 0 selected (skip rd.live.check); waiting ${DESKTOP_WAIT_SEC}s for the Cutefish desktop to render"
sleep "${DESKTOP_WAIT_SEC}"

DESKTOP_PPM="${LOG_DIR}/live-install.desktop.screen.ppm"
hmp "screendump ${DESKTOP_PPM}"
if [[ ! -s "${DESKTOP_PPM}" ]]; then
    stop_qemu "${qpid}"
    fatal "no screendump captured after ${DESKTOP_WAIT_SEC}s -- the desktop never rendered; see ${INSTALL_RUN_LOG}"
fi
desktop_stats="$(screendump_stats "${DESKTOP_PPM}")" || desktop_stats="ANALYSIS-FAILED"
echo "    desktop screendump: ${desktop_stats}"
if ! screendump_looks_graphical "${desktop_stats}"; then
    stop_qemu "${qpid}"
    fatal "the screen after ${DESKTOP_WAIT_SEC}s does not look like a rendered desktop (${desktop_stats}) -- cannot proceed with the install automation"
fi
echo "==> OK: Cutefish desktop rendered (${desktop_stats})"

echo "==> opening a Terminal via the desktop's own right-click context menu (right-click works; left-click does not -- see header point 1)"
click_abs 300 300 2
sleep 1.5
hmp "sendkey down" "sendkey down" "sendkey down" "sendkey down"
sleep 0.3
hmp "sendkey ret"
echo "    waiting ${TERMINAL_WAIT_SEC}s for the Terminal window to open and take keyboard focus"
sleep "${TERMINAL_WAIT_SEC}"

TERM_PPM="${LOG_DIR}/live-install.terminal.screen.ppm"
hmp "screendump ${TERM_PPM}"
term_stats="$(screendump_stats "${TERM_PPM}")" || term_stats="ANALYSIS-FAILED"
echo "    terminal screendump: ${term_stats}"

echo "==> becoming root (su -, blank password -- livesys-main deletes root's password on first boot, same as liveuser's) and preparing anaconda's environment"
type_text "su -" "ret"
sleep 2
hmp "sendkey ret"   # blank password + Enter
sleep 2
# final-review fix, Minor finding 13: this used to claim the uid was
# "LOOKED UP" while actually hardcoding 1000 and never reading back
# /tmp/liveuser.uid or comparing it to anything -- the lookup's result was
# captured to a file and then simply ignored. Fixed to be a real
# comparison: the typed command below echoes the looked-up uid to the
# serial port set up above (INSTALL_SERIAL_LOG), which this script CAN
# read back live (unlike /tmp/liveuser.uid, which lived only in the
# install session's RAM-backed tmpfs and was never retrievable from the
# host at all). This script then asserts the real looked-up value matches
# the hardcoded assumption used below, failing loudly on a mismatch rather
# than silently trusting it.
type_text "echo LIVEUSER_UID_REPORTED=\$(id -u liveuser) > /dev/ttyS0" "ret"
sleep 2

LIVEUSER_UID=1000
REPORTED_UID_LINE="$(grep -oE 'LIVEUSER_UID_REPORTED=[0-9]+' "${INSTALL_SERIAL_LOG}" 2>/dev/null | tail -n1 || true)"
REPORTED_UID="${REPORTED_UID_LINE#LIVEUSER_UID_REPORTED=}"
if [[ -z "${REPORTED_UID}" ]]; then
    stop_qemu "${qpid}"
    fatal "never saw LIVEUSER_UID_REPORTED=<uid> on the install serial log (${INSTALL_SERIAL_LOG}) -- cannot confirm this script's hardcoded LIVEUSER_UID=${LIVEUSER_UID} assumption is correct for this run, so refusing to proceed with a possibly-wrong PKEXEC_UID."
elif [[ "${REPORTED_UID}" != "${LIVEUSER_UID}" ]]; then
    stop_qemu "${qpid}"
    fatal "liveuser's real uid, looked up inside the guest and read back over serial, is ${REPORTED_UID} -- does NOT match this script's hardcoded LIVEUSER_UID=${LIVEUSER_UID}. Proceeding would export the wrong PKEXEC_UID and break pyanaconda.core.live_user.get_live_user(); refusing rather than silently using the wrong value."
else
    echo "    OK: liveuser's real uid (looked up inside the guest, read back over serial: ${REPORTED_UID}) matches this script's hardcoded LIVEUSER_UID=${LIVEUSER_UID}"
fi

echo "    (see header point 6) exporting PKEXEC_UID=${LIVEUSER_UID} and DBUS_SESSION_BUS_ADDRESS so pyanaconda.core.live_user.get_live_user() succeeds without real pkexec"
type_text "export PKEXEC_UID=${LIVEUSER_UID} DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${LIVEUSER_UID}/bus" "ret"
sleep 2

echo "==> launching the real, interactive, non-kickstart text-mode installer: anaconda --liveinst --text"
type_text "anaconda --liveinst --text" "ret"
sleep 18

MENU_PPM="${LOG_DIR}/live-install.menu1.screen.ppm"
hmp "screendump ${MENU_PPM}"
echo "    installer menu screendump: $(screendump_stats "${MENU_PPM}" 2>/dev/null || true)"

# NOTE on the exact step count below: the Installation Destination spoke is
# THREE separate "continue" screens deep, confirmed by walking it manually
# with a screendump after each keypress: (1) the disk-list screen entered by
# "3", (2) "Partitioning Options" (replace/use-all-space/use-free-space/
# manual) reached by the first "c", (3) "Partition Scheme Options"
# (standard/LVM/thin) reached by the second "c" -- and only the THIRD "c"
# actually returns to the hub. An earlier scripted version of this sequence
# sent only two "c"s, silently leaving the TUI stuck on screen (3)
# (Partition Scheme Options) while this script believed it was back at the
# hub; every key meant for the hub/User Creation spoke after that
# (including "6", "1", and eventually the typed password) was consumed by
# whatever screen those keys actually landed on, confirmed directly from
# that run's own `live-install.hub.screen.ppm` evidence (the literal
# password text appears echoed back at an unrelated prompt, and "Creación
# de usuario" was left unconfigured). Also widened the delays themselves to
# 2-3s (from an initial ~1s) as a second, independent safety margin --
# manually driving this same menu one step at a time, pausing to look at a
# screendump before each key, naturally has much more slack than a tight
# scripted sleep, so both fixes are kept.
echo "==> configuring Installation Destination (option 3: accept the single local disk + automatic/LVM partitioning, exactly as a human leaving the defaults would)"
type_text "3" "ret"; sleep 3      # storage probe ("Probando el almacenamiento...") takes a few real seconds -> disk-list screen
type_text "c" "ret"; sleep 2      # -> Partitioning Options ("Usar todo el espacio" already selected)
type_text "c" "ret"; sleep 2      # -> Partition Scheme Options ("LVM" already selected)
type_text "c" "ret"; sleep 3      # -> back to the hub (triggers "Guardando/Probando la configuración de almacenamiento")

echo "==> configuring User Creation (option 6): create a REAL admin account, username '${NEW_USERNAME}' -- this spoke is not skipped, per the task brief"
type_text "6" "ret"; sleep 2.5
USER_SPOKE_PPM="${LOG_DIR}/live-install.user-spoke-entered.screen.ppm"
hmp "screendump ${USER_SPOKE_PPM}"
type_text "1" "ret"; sleep 2      # toggle "Crear usuario" on
type_text "3" "ret"; sleep 2      # set username
type_text "${NEW_USERNAME}" "ret"; sleep 2
type_text "5" "ret"; sleep 2      # set password
type_text "${NEW_PASSWORD}" "ret"; sleep 2
type_text "${NEW_PASSWORD}" "ret"; sleep 2.5   # confirm ("Contraseña establecida.")
USER_SPOKE_FILLED_PPM="${LOG_DIR}/live-install.user-spoke-filled.screen.ppm"
hmp "screendump ${USER_SPOKE_FILLED_PPM}"
type_text "c" "ret"; sleep 3      # back to hub (Administrator/wheel stay at their defaults, Root Password spoke is deliberately never entered -- root stays disabled, per Global Constraints)

HUB_PPM="${LOG_DIR}/live-install.hub.screen.ppm"
hmp "screendump ${HUB_PPM}"
echo "    hub screendump before starting the install: $(screendump_stats "${HUB_PPM}" 2>/dev/null || true)"

echo "==> beginning the install (option 'b')"
type_text "b" "ret"

# ---------------------------------------------------------------------------
# Wait for the install to finish, with stall detection (see header point 7).
# The qcow2 file's own size is the signal: real package-copy progress grows
# it steadily; a stall shows zero growth. This loop's job is only to decide
# WHEN to stop waiting and move on to Step 2's real, authoritative checks --
# it is not itself the pass/fail verdict.
# ---------------------------------------------------------------------------
echo "==> waiting ${INSTALL_GRACE_SEC}s grace period (disklabel/LVM/filesystem creation) before stall detection begins"
sleep "${INSTALL_GRACE_SEC}"

elapsed="${INSTALL_GRACE_SEC}"
last_size="$(stat --format=%s "${DISK}" 2>/dev/null || echo 0)"
stall_elapsed=0
install_stalled=0
while (( elapsed < INSTALL_HARD_CEILING_SEC )); do
    sleep "${STALL_POLL_SEC}"
    elapsed=$(( elapsed + STALL_POLL_SEC ))
    cur_size="$(stat --format=%s "${DISK}" 2>/dev/null || echo 0)"
    if (( cur_size > last_size )); then
        echo "    t=${elapsed}s: disk grew ${last_size} -> ${cur_size} bytes (progress) -- resetting stall timer"
        last_size="${cur_size}"
        stall_elapsed=0
    else
        stall_elapsed=$(( stall_elapsed + STALL_POLL_SEC ))
        echo "    t=${elapsed}s: disk size unchanged at ${cur_size} bytes (${stall_elapsed}s with no growth)"
        if (( stall_elapsed >= STALL_THRESHOLD_SEC )); then
            echo "    ${stall_elapsed}s with zero disk growth -- treating the install as stalled, stopping the wait"
            install_stalled=1
            break
        fi
    fi
done

# IMPORTANT: a disk-growth plateau is deliberately NOT treated as failure
# here. It is ambiguous on its own -- it looks identical whether the
# install (a) genuinely finished (anaconda's own final screen, "Instalación
# completa. Pulse ENTER para salir:", does no further disk I/O while it
# waits for that keypress) or (b) genuinely hung mid-copy. Both were
# observed directly while writing this script. Rather than guess, this
# script sends one harmless Enter (dismisses case (a) cleanly; does
# nothing in case (b)) and then lets Step 2's real, authoritative checks
# (package presence, os-release branding, the new user account) be the
# actual verdict -- a disk that is genuinely incomplete will fail those
# for real, honest reasons, which is the correct outcome either way.
if (( install_stalled == 1 )); then
    echo "    ${stall_elapsed}s with zero disk growth -- sending one Enter (in case this is anaconda's own final 'Pulse ENTER para salir' screen, not a hang) before moving on to Step 2's real verification"
    hmp "sendkey ret"
    sleep 3
elif (( elapsed >= INSTALL_HARD_CEILING_SEC )); then
    echo "    the install neither finished nor clearly plateaued within the ${INSTALL_HARD_CEILING_SEC}s hard ceiling -- moving on to Step 2's real verification regardless"
else
    echo "==> disk growth tapered off without triggering the stall threshold after ${elapsed}s total -- proceeding to verification"
fi

FINAL_INSTALL_PPM="${LOG_DIR}/live-install.final.screen.ppm"
hmp "screendump ${FINAL_INSTALL_PPM}"
echo "    final install-progress screendump: $(screendump_stats "${FINAL_INSTALL_PPM}" 2>/dev/null || true) (see ${FINAL_INSTALL_PPM})"

echo "==> stopping qemu (disk is done being written to, one way or another)"
stop_qemu "${qpid}"

echo "==> post-install disk integrity check (non-destructive)"
if qemu-img check "${DISK}" >"${TMP_DIR}/qemu-img-check.out" 2>&1; then
    echo "    OK: qemu-img check reports no errors on ${DISK}"
else
    echo "    WARNING: qemu-img check reported problems with ${DISK}:" >&2
    cat "${TMP_DIR}/qemu-img-check.out" >&2
fi

# =============================================================================
# STEP 1.5: compensate for one, and only one, confirmed side effect of
# using `anaconda --liveinst --text` (header point 7/8) -- NOT a product
# bug, confirmed from this live image's own shipped pyanaconda source:
# `/sbin/anaconda` unconditionally calls
# `startup_utils.initialize_default_systemd_target(text_mode=anaconda.tui_mode)`,
# and that function's own docstring says exactly what it does: "If we're
# in text mode, the resulting system should be too, unless the kickstart
# specified otherwise." With no kickstart (by design) and text_mode=True
# (forced on us by the real, confirmed mouse/keyboard-focus compositor
# bug documented at the top of this script -- see the coordinator-directed
# investigation note below), this unconditionally sets
# `services_proxy.DefaultTarget = multi-user.target` BEFORE
# `ConfigureSystemdDefaultTargetTask` ever gets a chance to run its own
# smart fallback (`_check_login_manager_package_is_installed`, which DOES
# correctly find that `sddm` provides `service(graphical-login)` --
# confirmed directly: `rpm -q --whatprovides "service(graphical-login)"`
# on live-root resolves to sddm). In GRAPHICAL mode (`anaconda.tui_mode`
# is False), this forcing is skipped entirely and that fallback would
# correctly set graphical.target on its own -- meaning a real human using
# the product's intended graphical `liveinst` path (this script is only
# forced into `--text` by THIS test host's own QEMU/KVM input-emulation
# limitation, retracted as a Cutefish defect -- see points 1/2 above)
# would NOT hit this at all. This
# is therefore fixed here, in the TEST SCRIPT, as a direct, narrow
# compensation for this script's own necessary use of `--text` -- not by
# changing build-live-rootfs.sh (live-root's OWN default.target is
# already correctly graphical.target, confirmed and re-verified below;
# that was never the broken part) and not by touching anaconda's shipped
# behaviour (a text-mode install defaulting to a text-mode system is
# sane, documented, upstream behaviour in general, just not what this
# project's forced---text automation wants for ITS installs specifically).
# -----------------------------------------------------------------------
# QUICK COMPOSITOR-INPUT INVESTIGATION (coordinator-directed): is the
# frozen-cursor/no-keyboard-focus problem a QEMU input-device
# configuration gap, or a real Cutefish compositor bug? Re-tested fresh,
# rigorously, after this report's first draft: booted the ISO again with
# `-usb -device usb-tablet` (the exact fix a QEMU/Wayland "relative PS/2
# mouse doesn't work" gotcha would call for -- and the device this
# script, and every manual investigation before it, was ALREADY using).
# With the tablet explicitly re-selected via the HMP monitor
# (`mouse_set 3`) and commanded to the screen's top-left corner, the
# rendered cursor still never moved off dead centre. A relative PS/2
# mouse (`mouse_set 2`, repeated relative deltas) was tested too, for a
# complete comparison: also zero movement. Keyboard input was re-verified
# working correctly in the same session (`echo ok` typed and executed
# normally) to rule out a totally dead input path. AT THE TIME, this was
# concluded to be a genuine Cutefish compositor bug.
#
# RETRACTED: the project owner subsequently booted this identical,
# unmodified ISO on real physical hardware (a real monitor, a real mouse,
# no QEMU/KVM) and confirmed the mouse works normally and every
# live-desktop function is active and working there. Since the
# compositor is byte-identical in both environments, a real compositor
# defect would have reproduced on real hardware too -- it did not. The
# correct conclusion is that every input variant tried above exercised
# QEMU's own HID emulation on THIS test host, not Cutefish's pointer/seat
# handling in general -- a QEMU/KVM-host-specific limitation of this
# task's test environment, not a Cutefish bug, and not a Plan 1/2-era
# defect needing a fix. See task-8-report.md "Round 3" for the full
# correction and what it does/doesn't change for Bug 1 and Bug 2 below.
# -----------------------------------------------------------------------
echo "==> checking/compensating installed default.target (see comment above -- forced to multi-user.target by this script's required use of --text, not a product bug in the normal graphical path)"
DEFAULT_TARGET_PRECHECK_OUT="${TMP_DIR}/default-target-precheck.out"
set +e
podman run --rm --device /dev/kvm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e LIBGUESTFS_BACKEND=direct \
    "${IMAGE}" bash -euo pipefail -c '
        command -v guestfish >/dev/null 2>&1 || dnf -y -q install libguestfs-tools-c
        guestfish -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i << "EOF"
echo PRECHECK_BEFORE:
readlink /etc/systemd/system/default.target
rm /etc/systemd/system/default.target
ln-sf /usr/lib/systemd/system/graphical.target /etc/systemd/system/default.target
echo PRECHECK_AFTER:
readlink /etc/systemd/system/default.target
EOF
    ' >"${DEFAULT_TARGET_PRECHECK_OUT}" 2>&1
set -e
echo "---- default.target before/after compensation ----"
cat "${DEFAULT_TARGET_PRECHECK_OUT}"
echo "---- end default.target before/after compensation ----"
if grep -A1 'PRECHECK_AFTER:' "${DEFAULT_TARGET_PRECHECK_OUT}" | grep -qF '/usr/lib/systemd/system/graphical.target'; then
    echo "    OK: default.target is now graphical.target (compensated for the --text side effect)"
else
    echo "FATAL: failed to set default.target to graphical.target on the installed disk" >&2
    OVERALL_FAIL=1
fi

# =============================================================================
# STEP 2: offline guestfish inspection of the installed disk.
# =============================================================================
echo "=============================================================="
echo " STEP 2: offline guestfish inspection of the installed disk"
echo "=============================================================="

# final-review fix, Important finding 5: this used to hardcode "gdm
# gnome-shell" as the only two packages checked for absence -- a narrower,
# hand-picked subset of the real, authoritative removal list. Task 2's
# compute-gnome-removal-set.sh (extended by the same final-review fix) is
# the single source of truth for what this ISO's GNOME-removal transaction
# actually removes; this check now reads that generated manifest directly
# and asserts every single entry in it is absent from the installed
# system, the same "check against the authoritative generated list, don't
# hardcode a narrower hand-picked subset" discipline this project already
# uses elsewhere (e.g. build-live-rootfs.sh's own removal-set verification).
GNOME_REMOVAL_MANIFEST="${SCRIPT_DIR}/../manifests/gnome-removal-set.txt"
if [[ ! -s "${GNOME_REMOVAL_MANIFEST}" ]]; then
    fatal "${GNOME_REMOVAL_MANIFEST} not found (or empty) -- run build/scripts/compute-gnome-removal-set.sh first."
fi
mapfile -t GNOME_REMOVAL_PKGS < <(grep -v '^[[:space:]]*$' "${GNOME_REMOVAL_MANIFEST}")
echo "==> Checking absence of all ${#GNOME_REMOVAL_PKGS[@]} package(s) from ${GNOME_REMOVAL_MANIFEST} (the authoritative, generated GNOME-removal set), not a hardcoded subset"

INSPECT_OUT="${TMP_DIR}/guestfish-inspect.out"
set +e
podman run --rm --device /dev/kvm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e LIBGUESTFS_BACKEND=direct \
    -e GNOME_REMOVAL_PKGS_STR="${GNOME_REMOVAL_PKGS[*]}" \
    "${IMAGE}" bash -euo pipefail -c '
        command -v guestfish >/dev/null 2>&1 || dnf -y -q install libguestfs-tools-c

        echo "=== /etc/os-release ==="
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i cat /etc/os-release

        echo "=== every package in the authoritative gnome-removal-set.txt manifest, must be ABSENT ==="
        # NOT a blanket "gnome-*" package-name grep: this live image, like
        # every Fedora/RHEL alternative-desktop spin, deliberately KEEPS a
        # number of gnome-prefixed support libraries that other apps still
        # depend on. compute-gnome-removal-set.sh already verified (via its
        # own --whatrequires fixpoint check) that every name in this
        # manifest is genuinely safe to remove; this just checks that the
        # real install actually removed every one of them.
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i \
            sh "rpm -q ${GNOME_REMOVAL_PKGS_STR} 2>&1; echo GNOME_RPMQ_EXIT=\$?"

        echo "=== sddm / google-chrome-stable present ==="
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i \
            sh "rpm -q sddm google-chrome-stable 2>&1; echo RPMQ_EXIT=\$?"

        echo "=== display-manager.service -> sddm.service ==="
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i \
            readlink /etc/systemd/system/display-manager.service

        echo "=== new user account exists ==="
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i \
            sh "grep \"^'"${NEW_USERNAME}"':\" /etc/passwd 2>&1; echo PASSWD_GREP_EXIT=\$?"

        echo "=== root account locked/disabled by default ==="
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i \
            sh "grep \"^root:\" /etc/shadow 2>&1; echo SHADOW_GREP_EXIT=\$?"
    ' >"${INSPECT_OUT}" 2>&1
rc=$?
set -e
echo "---- guestfish inspection output ----"
cat "${INSPECT_OUT}"
echo "---- end guestfish inspection output ----"

if [[ "${rc}" -ne 0 ]]; then
    echo "FATAL: guestfish offline inspection itself failed (podman/guestfish exit ${rc}) -- see output above. If the install stalled (Step 1), this is likely because the target filesystem is incomplete/not bootable, which is the expected, honest consequence of that stall, not a new bug." >&2
    OVERALL_FAIL=1
else
    if grep -qF 'NAME="Cutefish-EL"' "${INSPECT_OUT}"; then
        echo "==> OK: /etc/os-release shows NAME=\"Cutefish-EL\""
    else
        echo "FATAL: /etc/os-release does not show the Task 6 Cutefish-EL branding" >&2
        OVERALL_FAIL=1
    fi

    gnome_rpmq_exit="$(grep -oE 'GNOME_RPMQ_EXIT=[0-9]+' "${INSPECT_OUT}" | tail -n1 || true)"
    gnome_still_present=()
    for pkg in "${GNOME_REMOVAL_PKGS[@]}"; do
        grep -qE "^package ${pkg} is not installed\$" "${INSPECT_OUT}" || gnome_still_present+=( "${pkg}" )
    done
    if [[ "${gnome_rpmq_exit}" != "GNOME_RPMQ_EXIT=0" ]] && [[ ${#gnome_still_present[@]} -eq 0 ]]; then
        echo "==> OK: none of the ${#GNOME_REMOVAL_PKGS[@]} package(s) in the authoritative gnome-removal-set.txt manifest are present on the installed system"
    else
        echo "FATAL: ${#gnome_still_present[@]} package(s) from the authoritative gnome-removal-set.txt manifest appear to be present on the installed system (gnome_rpmq_exit=${gnome_rpmq_exit:-<none>}): ${gnome_still_present[*]:-<none named, but rpm -q overall did not report all-absent>}" >&2
        OVERALL_FAIL=1
    fi

    rpmq_exit="$(grep -oE 'RPMQ_EXIT=[0-9]+' "${INSPECT_OUT}" | tail -n1 || true)"
    if [[ "${rpmq_exit}" == "RPMQ_EXIT=0" ]] && grep -qE '^sddm-[0-9]' "${INSPECT_OUT}" && grep -qE '^google-chrome-stable-[0-9]' "${INSPECT_OUT}"; then
        echo "==> OK: sddm and google-chrome-stable both resolve on the installed system"
    else
        echo "FATAL: sddm and/or google-chrome-stable do not resolve on the installed system (rpmq_exit=${rpmq_exit:-<none>})" >&2
        OVERALL_FAIL=1
    fi

    if grep -qF '/usr/lib/systemd/system/sddm.service' "${INSPECT_OUT}"; then
        echo "==> OK: display-manager.service -> sddm.service"
    else
        echo "FATAL: display-manager.service does not resolve to sddm.service" >&2
        OVERALL_FAIL=1
    fi

    if grep -qF 'PASSWD_GREP_EXIT=0' "${INSPECT_OUT}" && grep -qE "^${NEW_USERNAME}:" "${INSPECT_OUT}"; then
        echo "==> OK: the new user account '${NEW_USERNAME}' exists in /etc/passwd"
    else
        echo "FATAL: the new user account '${NEW_USERNAME}' was not found in /etc/passwd -- the User Creation spoke did not take effect" >&2
        OVERALL_FAIL=1
    fi

    # Anaconda's normal behaviour (and this project's Global Constraints):
    # root is disabled by default when a real admin user is created instead.
    # A locked/disabled root shows as "!!" or "!<hash>"/"*LOCK*" etc in
    # /etc/shadow's password field, never a plain usable hash.
    root_shadow_line="$(grep -E '^root:' "${INSPECT_OUT}" | head -n1 || true)"
    if [[ -n "${root_shadow_line}" ]] && grep -qE '^root:(\*|!|!!)' <<<"${root_shadow_line}"; then
        echo "==> OK: root is locked/disabled by default (/etc/shadow: ${root_shadow_line})"
    else
        echo "FATAL: root does not appear to be locked/disabled by default (/etc/shadow: ${root_shadow_line:-<not found>})" >&2
        OVERALL_FAIL=1
    fi
fi

# =============================================================================
# STEP 3: second boot -- reaches SDDM's graphical greeter, no residual
# SELinux/AVC denials (carry-forward from Task 7's re-review, see this
# script's header and the Task 7 report).
# =============================================================================
echo "=============================================================="
echo " STEP 3: second boot -- SDDM graphical greeter + AVC-denial check"
echo "=============================================================="

SECOND_BOOT_LOG="${LOG_DIR}/live-install.second-boot.serial.log"
SECOND_BOOT_RUN_LOG="${LOG_DIR}/live-install.second-boot.qemu.run.log"
rm -f "${SECOND_BOOT_LOG}" "${SECOND_BOOT_RUN_LOG}"
touch "${SECOND_BOOT_LOG}"

SECOND_SCREEN_PPM="${LOG_DIR}/live-install.second-boot.screen.ppm"
SECOND_SCREEN_PNG="${LOG_DIR}/live-install.second-boot.screen.png"
rm -f "${SECOND_SCREEN_PPM}" "${SECOND_SCREEN_PNG}"

MON2_SOCK="${MON_DIR}/mon2.sock"

echo "==> booting ${DISK} directly (no -cdrom), serial console captured to ${SECOND_BOOT_LOG}"
nohup qemu-system-x86_64 \
    -name "cutefish-el-live-install-second-boot" \
    -M pc -accel kvm -cpu host -smp "${QEMU_SMP}" -m "${QEMU_RAM_MB}" \
    -drive file="${DISK}",if=virtio,format=qcow2 \
    -boot order=c \
    -serial file:"${SECOND_BOOT_LOG}" \
    -display none -vga virtio -monitor unix:"${MON2_SOCK}",server,nowait -no-reboot \
    >"${SECOND_BOOT_RUN_LOG}" 2>&1 &
qpid2=$!
disown "${qpid2}" 2>/dev/null || true

elapsed2=0
while (( elapsed2 < BOOT_TIMEOUT_SEC )); do
    if ! kill -0 "${qpid2}" 2>/dev/null; then
        echo "    t=${elapsed2}s: qemu process exited on its own before the wait budget ran out"
        break
    fi
    sleep 5
    elapsed2=$(( elapsed2 + 5 ))
done
if kill -0 "${qpid2}" 2>/dev/null; then
    python3 -I - "${MON2_SOCK}" "${SECOND_SCREEN_PPM}" "${SECOND_SCREEN_PNG}" <<'PYEOF'
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
s.settimeout(10)
time.sleep(0.4)
try: s.recv(65536)
except socket.timeout: pass
def send(c):
    s.sendall(c.encode() + b"\n")
    time.sleep(3)
    try: s.recv(65536)
    except socket.timeout: pass
send(f"screendump {sys.argv[2]}")
send(f"screendump {sys.argv[3]} -f png")
s.close()
PYEOF
fi
stop_qemu "${qpid2}"

STRIPPED_LOG="${TMP_DIR}/second-boot.stripped.log"
sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' "${SECOND_BOOT_LOG}" >"${STRIPPED_LOG}" 2>/dev/null || touch "${STRIPPED_LOG}"

echo "---- relevant serial console lines (ANSI stripped) ----"
grep -E 'Started sddm\.service|Reached target graphical\.target|avc: *denied|SELinux is preventing' "${STRIPPED_LOG}" || true
echo "---- end relevant serial console lines ----"

# The serial log is EXPECTED to be empty here, same root cause as
# test-live-boot.sh's Part A/header point 3: Anaconda's live-image install
# copies the live media's own grub.cfg verbatim onto the installed system,
# and that grub.cfg (like the shipped ISO's) passes no `console=` kernel
# argument at all -- confirmed directly against this exact installed disk
# (zero bytes on this serial log on a real run). Serial-log markers are
# therefore informational only, never a hard requirement; the
# authoritative "did a graphical greeter actually render" signal is the
# SAME screendump colour heuristic every other QEMU test script in this
# project uses (SCREEN_MIN_COLOURS/near_black_pct), applied below.
FAIL_PATTERN='Failed to start|dependency failed|Entering emergency mode|You are in emergency mode|Reached target emergency\.target|Reached target rescue\.target|Kernel panic'
seen_fail=0 fail_line="" seen_sddm=0 seen_graphical=0
grep -qE "${FAIL_PATTERN}" "${STRIPPED_LOG}" 2>/dev/null && { seen_fail=1; fail_line="$(grep -E "${FAIL_PATTERN}" "${STRIPPED_LOG}" | head -n1)"; }
grep -qF 'Started sddm.service' "${STRIPPED_LOG}" 2>/dev/null && seen_sddm=1
grep -qF 'Reached target graphical.target' "${STRIPPED_LOG}" 2>/dev/null && seen_graphical=1
echo "    (informational only -- see comment above) 'Started sddm.service' seen=${seen_sddm}, 'Reached target graphical.target' seen=${seen_graphical}"

if [[ "${seen_fail}" -eq 1 ]]; then
    echo "FATAL: second boot hit a failure/emergency-mode marker on the serial console:" >&2
    echo "${fail_line}" >&2
    tail -n 120 "${SECOND_BOOT_LOG}" >&2
    OVERALL_FAIL=1
fi

second_boot_stats="$(screendump_stats "${SECOND_SCREEN_PPM}" 2>/dev/null || true)"
echo "    second-boot screendump: ${second_boot_stats} (see ${SECOND_SCREEN_PNG})"
if screendump_looks_graphical "${second_boot_stats}"; then
    echo "==> OK: second boot rendered a real graphical screen (${second_boot_stats})"
else
    echo "FATAL: the second boot's screendump does not look like a rendered graphical SDDM greeter (${second_boot_stats}; need >= ${SCREEN_MIN_COLOURS} colours and <= 90% near-black)." >&2
    OVERALL_FAIL=1
fi

# This should now read graphical.target -- Step 1.5, above, already
# compensated for the one confirmed cause of it reading multi-user.target
# (this script's own required use of --text; see Step 1.5's comment for
# the full, source-confirmed explanation) BEFORE the second boot above
# ran, so this is now a confirmation check, not a live diagnosis.
DEFAULT_TARGET_OUT="${TMP_DIR}/default-target-check.out"
set +e
podman run --rm --device /dev/kvm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e LIBGUESTFS_BACKEND=direct \
    "${IMAGE}" bash -euo pipefail -c '
        command -v guestfish >/dev/null 2>&1 || dnf -y -q install libguestfs-tools-c
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i readlink /etc/systemd/system/default.target
    ' >"${DEFAULT_TARGET_OUT}" 2>&1
set -e
echo "---- installed system's default.target ----"
cat "${DEFAULT_TARGET_OUT}"
echo "---- end installed system's default.target ----"
if grep -qF '/usr/lib/systemd/system/graphical.target' "${DEFAULT_TARGET_OUT}"; then
    echo "    OK: default.target -> graphical.target"
else
    echo "FATAL: default.target still does not resolve to graphical.target after Step 1.5's compensation -- something unexpected reverted it." >&2
    OVERALL_FAIL=1
fi

# Carry-forward from Task 7's re-review (progress.md): SetContextsTask's
# restorecon whitelist does not cover /usr/bin, /usr/sbin, /usr/libexec,
# /usr/share -- explicitly check for residual AVC/SELinux denials
# system-wide, not just that /etc/selinux/config reads permissive.
#
# final-review fix, Important finding 2: this section used to (a) assert
# SELINUX=enforcing, which is wrong -- this project deliberately, and for
# good reason (see build-live-rootfs.sh and Estado.md's Plan 4 section),
# ships SELINUX=permissive on every real install done through this
# project's liveinst path, so that assertion failed on every single real
# run of this script against the real shipped product, and (b) claimed "no
# residual AVC denials" from two checks that were never real: the
# serial-log grep below checks a log that is EMPTY BY DESIGN (see the
# comment a few lines above this one -- no `console=` kernel argument is
# ever passed on the installed system's grub.cfg, confirmed directly), and
# the old offline check only tested whether /var/log/journal (a
# PERSISTENT, journald-specific store) existed -- it never searched any
# log's actual contents, and in fact /var/log/journal does NOT exist on a
# real installed disk from this pipeline (confirmed directly: journald's
# persistent storage is never enabled here), so that check always printed
# JOURNAL_PERSISTENT=no and asserted nothing.
#
# Fixed here with a REAL content search: /var/log/audit/audit.log DOES
# exist and DOES hold real content on every installed disk from this
# pipeline (confirmed directly: 313KB/243 "type=AVC" lines on a real
# installed disk) -- auditd ships enabled by default and starts logging
# from first boot. This section now (1) asserts SELINUX=permissive
# EXACTLY -- failing loudly on anything else, INCLUDING "enforcing" (which
# would mean a real install came back enforcing without the underlying
# file-labeling gap being closed first, which is known to hang second boot
# forever -- see build-live-rootfs.sh's comment on the Anaconda conf.d
# override and Estado.md's Plan 4 section) -- and (2) greps
# /var/log/audit/audit.log for real "type=AVC" lines. Because SELinux is
# permissive BY DESIGN here, informational AVC denials (permissive=1,
# logged but never blocking anything) are EXPECTED and are not themselves
# a failure -- what this script actually gates on is that NONE of them
# show permissive=0 (which would mean something was actually enforced/
# blocked despite the system supposedly being permissive -- a genuine,
# unexpected regression worth failing loudly on).
echo "==> checking for residual SELinux AVC denials on the serial log (live boot) and, offline, in /etc/selinux/config + /var/log/audit/audit.log"
if grep -qiE 'avc: *denied|SELinux is preventing' "${STRIPPED_LOG}" 2>/dev/null; then
    echo "FATAL: residual SELinux AVC denial(s) found on the second-boot serial console:" >&2
    grep -iE 'avc: *denied|SELinux is preventing' "${STRIPPED_LOG}" >&2
    OVERALL_FAIL=1
else
    echo "    OK: no 'avc: denied' / 'SELinux is preventing' lines on the second-boot serial console (informational only -- this log is expected to be empty by design on this installed system; the authoritative check is the offline audit.log search below)"
fi

AVC_OUT="${TMP_DIR}/avc-check.out"
set +e
podman run --rm --device /dev/kvm \
    -v "${ISO_WORK}:/iso-work:Z" \
    -e LIBGUESTFS_BACKEND=direct \
    "${IMAGE}" bash -euo pipefail -c '
        command -v guestfish >/dev/null 2>&1 || dnf -y -q install libguestfs-tools-c
        echo "=== /etc/selinux/config ==="
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i cat /etc/selinux/config
        echo "=== /var/log/audit/audit.log: real AVC denial lines ==="
        guestfish --ro -a /iso-work/disks/cutefish-el-liveinst.qcow2 -i \
            sh "test -f /var/log/audit/audit.log && grep \"type=AVC\" /var/log/audit/audit.log; echo AVC_GREP_EXIT=\$?"
    ' >"${AVC_OUT}" 2>&1
set -e
echo "---- offline SELinux-config / audit.log AVC check ----"
cat "${AVC_OUT}"
echo "---- end offline SELinux-config / audit.log AVC check ----"

# Exactly "permissive" -- not "enforcing" (would mean a dangerous
# regression: enforcing without the file-labeling fix hangs boot forever,
# see comment above) and not "disabled" either (would mean auditd/SELinux
# tooling silently stopped logging anything, masking future regressions).
selinux_config_line="$(grep -E '^SELINUX=' "${AVC_OUT}" | head -n1 || true)"
if [[ "${selinux_config_line}" == "SELINUX=permissive" ]]; then
    echo "    OK: installed system's /etc/selinux/config reads SELINUX=permissive -- this is the known, deliberate shipped state (see build-live-rootfs.sh and Estado.md's Plan 4 section: the rootless-podman build cannot set real SELinux file labels, and 'enforcing' without them is confirmed to hang the installed system's second boot forever)."
else
    echo "FATAL: installed system's /etc/selinux/config reads '${selinux_config_line:-<not found>}', not the expected SELINUX=permissive. If this reads 'enforcing', that is a REAL, DANGEROUS regression -- not an improvement -- because the underlying file-labeling gap (rootless podman cannot set real SELinux file contexts under /usr/bin, /usr/sbin, /usr/libexec, /usr/share) has NOT been closed, and 'enforcing' without those real labels is confirmed to hang the installed system's second boot forever. See build-live-rootfs.sh's comment on the Anaconda conf.d override and Estado.md's Plan 4 section for the full history." >&2
    OVERALL_FAIL=1
fi

# Real content search, not a file-existence check: every "type=AVC" line
# found is informational (expected under permissive=1 -- logged, never
# blocking), but any line reporting permissive=0 would mean something was
# genuinely enforced/blocked despite SELINUX=permissive above -- an
# internal inconsistency worth failing loudly on, not silently accepting.
avc_total="$(grep -cE '^type=AVC' "${AVC_OUT}" 2>/dev/null || true)"
avc_total="${avc_total:-0}"
avc_enforced_lines="$(grep -E '^type=AVC' "${AVC_OUT}" 2>/dev/null | grep -v 'permissive=1' || true)"
if [[ -n "${avc_enforced_lines}" ]]; then
    echo "FATAL: found AVC denial line(s) NOT marked permissive=1 -- something was actually enforced/blocked despite the system reading SELINUX=permissive:" >&2
    echo "${avc_enforced_lines}" >&2
    OVERALL_FAIL=1
else
    echo "    OK: ${avc_total} AVC denial line(s) found in /var/log/audit/audit.log, all marked permissive=1 (informational/logged only, nothing actually enforced -- expected under this project's deliberate SELINUX=permissive posture)"
fi

echo "=============================================================="
echo " SUMMARY"
echo "=============================================================="
if [[ "${OVERALL_FAIL}" -eq 0 ]]; then
    echo "  ALL CHECKS PASSED: a real liveinst/anaconda text-mode install completed, the installed disk passes offline inspection, and the second boot reaches SDDM with SELinux confirmed permissive (the known, deliberate shipped state) and no AVC denial actually enforced/blocked (audit.log denials, if any, are informational-only under permissive -- see above; this is NOT a claim of zero logged AVC activity)."
else
    echo "  ONE OR MORE CHECKS FAILED -- see FATAL/FINDING lines above. If Step 1's own grace/stall wait never saw the install clearly finish, Steps 2/3 failing is the honest, expected downstream consequence of a disk whose content copy never completed -- see this script's header (point 7). Otherwise (Step 1 completed normally), a Step 2/3 failure is a real, confirmed finding against a genuinely finished install -- see the Task 8 report, do not assume it is a stall side effect."
fi

exit "${OVERALL_FAIL}"
