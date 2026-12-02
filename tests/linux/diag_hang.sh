#!/bin/sh
# Shutdown-path test: SIGUSR1 -> graceful quit via WinMain's cleanup; if the
# process is still alive 10 s later it hangs in cleanup - catch that with
# SIGSEGV so the game's own debug handler prints a backtrace of the stuck
# point (debug build only: the release filter is a no-op).
#
# Native, like diag_video.sh: the v1 script wrapped this in the pilots-build
# container (i386 runtime only) - the native build64 needs no container.
# Xvfb for video, dummy audio: neither has anything to do with the shutdown
# path, they only let the game boot.
cd "$(dirname "$0")/../.." || exit 1
BUILDDIR=${PILOTS_BUILDDIR:-build64}
BIN=PILOTS2_RE
[ -x "$BUILDDIR/PILOTS2_RE_x64" ] && BIN=PILOTS2_RE_x64
[ -x "$BUILDDIR/$BIN" ] || { echo "no $BUILDDIR/PILOTS2_RE{,_x64} - build it first"; exit 1; }
LOG=$(pwd)/$BUILDDIR/${BIN}_debug.log
DISP=${PILOTS_DHDISPLAY:-:95}
SW=1024; SH=768

pgrep -f "Xvfb $DISP" >/dev/null 2>&1 || {
  Xvfb "$DISP" -screen 0 "${SW}x${SH}x24" >/dev/null 2>&1 &
  sleep 2
}
export DISPLAY=$DISP
export SDL_AUDIODRIVER=dummy

pkill -9 PILOTS2_RE 2>/dev/null
sleep 1
: > "$LOG"

ln -sfn "$(pwd)/SRC/PILOTS2.EXE"  "$BUILDDIR/PILOTS2.EXE"
ln -sfn "$(pwd)/SRC/MOVIES2"      "$BUILDDIR/MOVIES2"
cd "$BUILDDIR" || exit 1
"./$BIN" >/tmp/pilots_dh.out 2>&1 &
P=$!
cd - >/dev/null

sleep 15
if ! kill -0 "$P" 2>/dev/null; then
  echo "FAIL: the game died before the test could ask it to quit"
  tail -n 8 /tmp/pilots_dh.out | sed 's/^/    /'
  exit 1
fi
echo "t=15s pid=$P - sending SIGUSR1"
kill -USR1 "$P"
sleep 10
if kill -0 "$P" 2>/dev/null; then
  echo "HANG IN SHUTDOWN - SIGSEGV backtrace:"
  kill -SEGV "$P"
  sleep 2
  tail -35 "$LOG"
  wait "$P" 2>/dev/null
  exit 1
fi
wait "$P" 2>/dev/null; code=$?
echo "clean exit code=$code"
echo ---- LOG TAIL ----
tail -25 "$LOG"
exit 0
