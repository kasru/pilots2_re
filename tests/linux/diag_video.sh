#!/bin/sh
# Smoke test: play intro+start movies through the ffmpeg MCI, then a clean quit
# (SIGUSR1 test hook). Expects SRC/MOVIES2/{INTRO,START}.AVI - the names the
# original CD ships; the engine asks for ".\movies2\intro.AVI" (its own data
# section says lowercase) and the shim resolves that case like Win9x did, so a
# verbatim copy of the original resources works on a case-sensitive FS.
#
# The waits are measured, not guessed: ffprobe reads the real durations off the
# files (measured on v2's MOVIES2: INTRO 33s, START 27s) and the script waits
# that long plus boot and slack - a fixed nap only ever proved the first frames.
#
# Runs native on the host (the v1 script wrapped the same test in the
# pilots-build container, which existed only for the i386 runtime this host
# does not have; the native build64 needs no container). Video on a private
# Xvfb, audio dummy: the dummy audio callback still paces, and no speaker is
# asked for.
cd "$(dirname "$0")/../.." || exit 1
BUILDDIR=${PILOTS_BUILDDIR:-build64}
BIN=PILOTS2_RE
[ -x "$BUILDDIR/PILOTS2_RE_x64" ] && BIN=PILOTS2_RE_x64
[ -x "$BUILDDIR/$BIN" ] || { echo "no $BUILDDIR/PILOTS2_RE{,_x64} - build it first"; exit 1; }
LOG=$(pwd)/$BUILDDIR/${BIN}_debug.log
DISP=${PILOTS_DVDISPLAY:-:95}
SW=1024; SH=768

dur() {  # whole seconds of an AVI, default if ffprobe/file is missing
  d=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "SRC/MOVIES2/$1" 2>/dev/null | cut -d. -f1)
  echo "${d:-$2}"
}
INTRO_DUR=$(dur INTRO.AVI 33)
START_DUR=$(dur START.AVI 27)
WAIT1=$((INTRO_DUR + 25))              # boot (+ its own reads) + intro + slack
WAIT2=$((INTRO_DUR + START_DUR + 55))  # ... + start + slack
echo "INTRO=${INTRO_DUR}s START=${START_DUR}s -> wait1=${WAIT1}s wait2=${WAIT2}s"

pgrep -f "Xvfb $DISP" >/dev/null 2>&1 || {
  Xvfb "$DISP" -screen 0 "${SW}x${SH}x24" >/dev/null 2>&1 &
  sleep 2
}
export DISPLAY=$DISP
export SDL_AUDIODRIVER=dummy

pkill -9 PILOTS2_RE 2>/dev/null
sleep 1
: > "$LOG"

# Data next to the image (the engine asks for PILOTS2.EXE beside itself).
ln -sfn "$(pwd)/SRC/PILOTS2.EXE"  "$BUILDDIR/PILOTS2.EXE"
ln -sfn "$(pwd)/SRC/MOVIES2"      "$BUILDDIR/MOVIES2"
cd "$BUILDDIR" || exit 1
"./$BIN" >/tmp/pilots_dv.out 2>&1 &
P=$!
cd - >/dev/null

sleep "$WAIT1"
echo "---- after ${WAIT1}s (expect 1 finished movie, 1 notify) ----"
echo "finished=$(grep -a -c 'playback finished' "$LOG") notifies=$(grep -a -c 'posting MM_MCINOTIFY' "$LOG")"

sleep $((WAIT2 - WAIT1))
if ! kill -0 "$P" 2>/dev/null; then
  echo "FAIL: the game died before the second movie's wait was over"
  tail -n 8 /tmp/pilots_dv.out | sed 's/^/    /'
  exit 1
fi
echo "t=${WAIT2}s pid=$P - SIGUSR1 for a clean quit"
kill -USR1 "$P"
sleep 5
if kill -0 "$P" 2>/dev/null; then alive=true; else alive=false; fi
wait "$P" 2>/dev/null; code=$?
echo "running=$alive exitcode=$code"

echo "---- CASE RESOLUTION (original resources, engine asks lowercase) ----"
grep -a "MCI_OPEN" "$LOG"
echo "---- VIDEO MARKERS ----"
grep -a -E 'PlayAvi: start|playback finished|posting MM_MCINOTIFY|LoadVideoBitmap: FileName' "$LOG"
echo "---- STDERR (crash backtrace would be here) ----"
grep -E 'FATAL|stack trace' /tmp/pilots_dv.out || echo "(no crash)"

echo "---- VERDICT ----"
ok=1
[ "$(grep -a -c 'playback finished' "$LOG")" = 2 ] || { echo "FAIL: expected 2 finished movies"; ok=0; }
[ "$(grep -a -c 'posting MM_MCINOTIFY' "$LOG")" = 2 ] || { echo "FAIL: expected 2 notifies"; ok=0; }
grep -a -q 'MCI_OPEN' "$LOG" || { echo "FAIL: no MCI_OPEN"; ok=0; }
grep -a -q 'MCI_OPEN .* -> .*/MOVIES2/INTRO.AVI' "$LOG" || { echo "FAIL: original MOVIES2/INTRO.AVI not resolved"; ok=0; }
grep -a -q FATAL "$LOG" && { echo "FAIL: crash"; ok=0; }
[ "$alive" = "false" ] || { echo "FAIL: no clean exit (still alive 5 s after SIGUSR1)"; ok=0; }
[ $ok = 1 ] && echo "PASS: original resources, both movies played, notified, clean exit"
kill -9 "$P" 2>/dev/null
exit $((1 - ok))
