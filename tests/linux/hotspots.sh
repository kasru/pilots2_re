#!/bin/sh
# Hold Ctrl -> the port marks every object the engine's click hit test would accept;
# release -> nothing is drawn. Windows counterpart: tests/windows/hotspots.ps1, and
# the two agree on the numbers: 14 marked objects on the album (the photo-card level
# select), 12 inside level 1.
#
# Ctrl reaches the overlay through GetAsyncKeyState, which on Linux is the
# SDL_GetModState shim (win32_shim.c) - so what has to be delivered is a real X key
# event, i.e. XTEST. Focus matters here: there is no window manager under Xvfb, so
# focus follows the pointer and the pointer has to sit inside the game window before
# any key is sent.
#
# The counts are only deterministic on an UNLOCKED save: a fresh boot shows the yard
# intro for 15-25 s and then the album with 6 photo cards (the rest are not unlocked
# yet), and an unlocked one shows 14. So the run is two-stage exactly as the Windows
# harness: boot once with no save, let the engine create PILOTS20.230, set the number
# of open levels to 9 in the XOR-encrypted custom region (5 dwords at +84, key
# g_SaveXorKey, phase found by brute force over the 32 rotations, sanity: dword[0]
# is 1), reboot.
#
#   sh tests/linux/hotspots.sh
# Needs: a built $BUILDDIR/PILOTS2_RE, SRC/ with the original game data and
# tests/linux/x11ctl.py as the X driver.
case "$0" in
  */*) cd "$(dirname "$0")/../.." || exit 1 ;;
esac
# Same reasoning as fullscreen.sh: the host has no i386 runtime, so the default is
# the native 64-bit build; PILOTS_BUILDDIR overrides it for a binary that runs here.
BUILDDIR=${PILOTS_BUILDDIR:-build64}
# 64-bit build -> PILOTS2_RE_x64, 32-bit one -> plain PILOTS2_RE.
BIN=PILOTS2_RE
[ -x "$BUILDDIR/PILOTS2_RE_x64" ] && BIN=PILOTS2_RE_x64
DISP=${PILOTS_HSDISPLAY:-:97}
SW=1024; SH=768
LOG=$(pwd)/$BUILDDIR/${BIN}_debug.log
X="python3 tests/linux/x11ctl.py"
# Where the save lands. Host_BuildSavePath upper-cases the image path (the Win9x
# assumption: case does not matter), so on a case-sensitive filesystem the save next
# to the image cannot be created and host.c's own fallback takes over: GetTempPathA
# + the same name (measured: the open of \HOME\...\BUILD64\PILOTS20.230 answers fd=-1,
# the open of /tmp\\PILOTS20.230 answers a real fd). That fallback is why the fixture
# lives in /tmp here, next to the image on Windows.
SAVE=${TMPDIR:-/tmp}/PILOTS20.230

[ -x "$BUILDDIR/$BIN" ] || { echo "no $BUILDDIR/PILOTS2_RE{,_x64} - build it first"; exit 1; }

pgrep -f "Xvfb $DISP" >/dev/null 2>&1 || {
  Xvfb "$DISP" -screen 0 "${SW}x${SH}x24" >/dev/null 2>&1 &
  sleep 2
}
export DISPLAY=$DISP
echo "== display $DISP ${SW}x${SH} ($BUILDDIR)"

pkill -9 PILOTS2_RE 2>/dev/null
sleep 1
: > "$LOG"

FAILED=""
check() {  # check <shell status: 0 = ok> <name>
  if [ "$1" = 0 ]; then printf '%-52s PASS\n' "$2"
  else printf '%-52s FAIL\n' "$2"; FAILED="$FAILED|$2"; fi
}
have() { grep -q -F -- "$1" "$LOG" 2>/dev/null; }   # -F: patterns start with '-'
wait_log() {                                       # wait_log <pattern> <seconds>
  n=$(( $2 * 5 ))
  while [ "$n" -gt 0 ]; do
    have "$1" && return 0
    sleep 0.2; n=$((n - 1))
  done
  return 1
}
# Stale-id guard, same as fullscreen.sh: XQueryTree can hand back a window that dies
# a moment later, and a dead id turns every call into "BadWindow".
acquire() {                                         # acquire <seconds> -> 0 if ID is live
  n=$(( $1 * 5 )); old=$ID
  while [ "$n" -gt 0 ]; do
    id=$($X tree 2>/dev/null | awk 'tolower($0) ~ /pilots/ {print $1; exit}')
    if [ -n "$id" ] && [ -n "$($X geom "$id" 2>/dev/null)" ]; then
      ID=$id
      return 0
    fi
    sleep 0.2; n=$((n - 1))
  done
  ID=$old
  return 1
}
key() { $X xtest-key "$1" "$2" >/dev/null; }        # key <Control_L> <down|up>
# Marker count of the most recent edge, or "" when that edge is not the last one logged.
# Reading the log and not the pixels: the scene animates by itself, so two idle frames
# always differ a little even with the overlay off.
last_n() {                                          # last_n down|up -> number or ""
  grep -F "Ctrl $1, " "$LOG" 2>/dev/null | tail -n1 |
    sed -n "s/.*Ctrl $1, \([0-9][0-9]*\) interactive.*/\1/p"
}
# Poll Ctrl-held counts until the expected one appears: after a boot the yard intro is
# up first (0 objects) and the game moves to the album by itself after 15-25 s, so a
# single reading would race that. Each poll is one real Ctrl edge - the overlay only
# redraws on an edge, so re-reading without releasing would keep answering the old one.
count_until() {                                     # count_until <expected> <seconds>
  n=$(( $2 * 2 ))
  N=""
  while [ "$n" -gt 0 ]; do
    key Control_L down; sleep 1
    N=$(last_n down)
    key Control_L up; sleep 1
    [ "$N" = "$1" ] && return 0
    n=$((n - 1))
  done
  return 1
}
overlay() {                                         # overlay <label> <expected count>
  key Control_L down
  sleep 1
  wait_log "Ctrl down, " 5
  N=$(last_n down)
  [ "${N:-}" = "$2" ]; check $? "$1: Ctrl down marks $2 object(s) (count=${N:-none})"
  key Control_L up
  sleep 1
  wait_log "Ctrl up, 0 interactive" 5; check $? "$1: Ctrl up logged"
  N=$(last_n up)
  [ "${N:-}" = "0" ]; check $? "$1: Ctrl up clears them (count=${N:-none})"
}

REPO=$(pwd)
# The data goes next to the image (Host_ResolveGameFilePath), and build64 holds the
# symlink to SRC/PILOTS2.EXE that every linux harness uses; the CWD is only where the
# process is started from, exactly like the datapath.sh cases.
RUN=/tmp/pilots2_hotspots_rundir
rm -rf "$RUN"; mkdir -p "$RUN"
cd "$RUN" || exit 1

echo "== stage 1: boot without a save, let the engine create PILOTS20.230"
rm -f "$REPO/$SAVE"
"$REPO/$BUILDDIR/$BIN" >/tmp/pilots2_hs.out 2>&1 &
P=$!
cd "$REPO"
if ! acquire 45; then
  echo "FAIL: no live game window within 45s"
  [ -s /tmp/pilots2_hs.out ] && {
    echo "  the game said:"
    tail -n 5 /tmp/pilots2_hs.out | sed 's/^/    /'
  }
  kill -9 "$P" 2>/dev/null
  exit 1
fi
wait_log "ENTER: GameMainLoop" 40; check $? "stage 1 reached its main loop"
# The .230 is flushed when the engine closes the save, i.e. on a clean exit: SIGUSR1
# is the port's own quit request (the pumps answer it), kill -9 would take the fresh
# save down with the process.
n=$((90 * 2))
while [ "$n" -gt 0 ] && [ ! -f "$SAVE" ]; do sleep 0.5; n=$((n - 1)); done
if [ ! -f "$SAVE" ]; then
  kill -USR1 "$P" 2>/dev/null
  n=$((20 * 2))
  while [ "$n" -gt 0 ] && [ ! -f "$SAVE" ]; do sleep 0.5; n=$((n - 1)); done
fi
[ -f "$SAVE" ]; check $? "the engine created $SAVE"
kill -USR1 "$P" 2>/dev/null; sleep 2; kill -9 "$P" 2>/dev/null; wait "$P" 2>/dev/null
pkill -9 PILOTS2_RE 2>/dev/null
sleep 1

echo "== stage 2: open all 9 levels in the save"
python3 - "$SAVE" <<'PYEOF' || { echo "FAIL: could not patch the save"; exit 1; }
import struct, sys
KEY = [0xA7,0x15,0xF0,0x56,0xF3,0xFA,0x84,0x2C,0xFD,0x81,0x38,0xAC,0x73,0xD2,0x22,0x47,
       0xA0,0x12,0xB8,0x19,0x20,0x6A,0x26,0x7C,0x32,0x57,0xDD,0xB2,0x38,0xA7,0x95,0x7A]
AT, LEN = 84, 20          # 8-byte header + 76-byte GM_SETTINGS, then the custom blob
path = sys.argv[1]
blob = bytearray(open(path, 'rb').read())
if len(blob) != AT + LEN:
    sys.exit("unexpected save size %d" % len(blob))
for phase in range(32):   # the key is applied mod 32 from an offset the game picks
    reg = bytes(blob[AT+i] ^ KEY[(phase+i+1) & 31] for i in range(LEN))
    d = list(struct.unpack('<5i', reg))
    if all(0 <= x < 1000 for x in d):
        break
else:
    sys.exit("no key phase decrypts the region into five small dwords")
if d[0] != 1:
    sys.exit("region decrypts at phase %d but dword[0] is %d, not 1" % (phase, d[0]))
d[1] = 8                  # dword[1] = levels-open minus one; 9 levels exist
plain = struct.pack('<5i', *d)
for i in range(LEN):
    blob[AT+i] = plain[i] ^ KEY[(phase+i+1) & 31]
open(path, 'wb').write(bytes(blob))
print("   save patched: phase %d, levels open 9 (was %d)" % (phase, d[1]+0))
PYEOF

: > "$LOG"
cd "$RUN" || exit 1
"$REPO/$BUILDDIR/$BIN" >/tmp/pilots2_hs.out 2>&1 &
P=$!
cd "$REPO"
acquire 45; check $? "stage 2 window is live"
$X warp "$ID" 5 5 >/dev/null
wait_log "ENTER: GameMainLoop" 40; check $? "game reached its main loop"

echo "== 1. overlay on the album (the level-select screen)"
# With MOVIES2 next to the exe an intro movie plays first; the album follows the yard
# intro on its own. count_until polls until the 14 of the unlocked album shows up.
count_until 14 120; check $? "the unlocked album appeared with 14 objects (last=${N:-none})"
overlay album 14

echo "== 2. entering level 1 (photo card at game 90,66)"
acquire 10
# The pointer must sit on the target BEFORE the click: a synthetic click
# (XSendEvent) does not move the pointer, and SDL derives the button event's
# position from its own cursor state - updated by motion events only; the
# engine picks the click's target by the cursor.
$X warp "$ID" 90 66 >/dev/null
$X fake-click "$ID" 90 66 >/dev/null    # windowed is the identity: window px == game px
sleep 8
if ! kill -0 "$P" 2>/dev/null; then
  echo "FAIL: the game died entering level 1"
  exit 1
fi

echo "== 3. overlay in level 1"
acquire 10
count_until 12 60; check $? "level 1 appeared with 12 objects (last=${N:-none})"
overlay scene1 12

echo "== 4. shutdown"
kill -USR1 "$P" 2>/dev/null; sleep 3; kill -9 "$P" 2>/dev/null; wait "$P" 2>/dev/null
n=$(grep -cE 'EXCEPTION|SIGSEGV' "$LOG" 2>/dev/null)
[ "${n:-0}" -eq 0 ]; check $? "no exception in the log"
echo "   counts: album/level1 down-edges: $(grep -F 'Ctrl down, ' "$LOG" | sed -n 's/.*Ctrl down, \([0-9]*\) interactive.*/\1/p' | tr '\n' ' ')"

if [ -n "$FAILED" ]; then echo "FAILED:${FAILED}"; exit 1; fi
echo "PASSED"
exit 0
