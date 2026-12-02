# Hold Ctrl -> the port marks every object the engine's click hit test would accept;
# release -> nothing is drawn. Checks the marker count in the debug log.
#
# Why the log and not pixels: the album scene animates on its own (the photos sway), so
# "screenshot before vs after" always differs a little even with the overlay off. The
# count is the honest signal, and it is exact.
#
# Ctrl is a real keybd_event, not a PostMessage: the overlay reads the PHYSICAL key state
# through GetAsyncKeyState (the only keyboard call that answers the same way on Windows
# - real user32 - and on Linux - SDL_GetModState shim, win32_shim.c), and a posted
# WM_KEYDOWN never changes that state.
#
# This is the second game, so the v1 expectations are gone with v1's screens:
#  - the level-select screen is the PHOTO ALBUM, not a map, and it has no tenth card -
#    the count is (cards) + 5 panel buttons, and the card count comes from the save;
#  - a fresh boot plays the yard intro for ~15-25 s with ZERO interactive objects, then
#    advances to the album on its own. A save with progress skips to the album quickly.
#  So the run is two-stage: boot once so the engine writes its PILOTS20.230, patch that
#  file to all nine cards (unlock_levels.ps1), reboot - and only then the album is
#  deterministic: exactly 9 cards + 5 buttons = 14 markers.
#
#   & "$env:ProgramFiles\PowerShell\7\pwsh.exe" -NoProfile -File tests\windows\hotspots.ps1
#   ... -Arch x86
param([ValidateSet('x86','x64')][string]$Arch = 'x64',
      # 'none' (default) keeps this harness as it was - it runs whatever exe is
      # already in out\<arch> and never builds; 'bat'/'cmake' build first.
      [ValidateSet('none','bat','cmake')][string]$Build = 'none')

Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type 'using System; using System.Runtime.InteropServices;
public class HS {
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte sc, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  public static IntPtr LP(int x,int y){ return (IntPtr)(((uint)y<<16)|((uint)x&0xFFFF)); }
}'

$ExeName = if ($Arch -eq 'x64') { 'PILOTS2_RE_x64.EXE' } else { 'PILOTS2_RE.EXE' }
$VK_CONTROL = 0x11
$KEYEVENTF_KEYUP = 2
# The posted click must be scaled to the window's client: the game is DPI-unaware, and its
# physical client is 640x480 at 100% scaling and 800x600 at 125% (v1's measurements were
# taken at 125%; today's box runs 100%). A hardcoded 1.25 is therefore a machine constant,
# not a port property - $SCALE is measured from the live client rect (Client-Scale below).
# Card 1 of the album is at game (90,66) - tests/LEVEL_MAP.md.
$SCALE = 1.0
$shots = Join-Path $env:TEMP 'shots'
New-Item -ItemType Directory -Force -Path $shots | Out-Null

$fail = 0
function Check([string]$what, [bool]$ok, [string]$detail = '') {
  if ($ok) { "  ok   $what $detail" } else { "  FAIL $what $detail"; $script:fail++ }
}

. "$PSScriptRoot\rundir.ps1"
Get-Process PILOTS2_RE,PILOTS2_RE_x64 -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1

$exeDir = $null
if ($Build -ne 'none') {
  try { $exeDir = Build-GameExe -ExeName $ExeName -Config Debug -Build $Build }
  catch { "$($_.Exception.Message)"; exit 1 }
}
$RUN = New-GameRunDir -ExeName $ExeName -FromDir $exeDir
# DbgLogInit strips the exe extension: PILOTS2_RE_x64_debug.log / PILOTS2_RE_debug.log
$LOG = Join-Path $RUN (($ExeName -replace '\.EXE$','') + '_debug.log')
Remove-Item $LOG -ErrorAction SilentlyContinue

function Start-Game {
  $proc = Start-Process -FilePath (Join-Path $RUN $ExeName) -WorkingDirectory $RUN -PassThru
  $hwnd = [IntPtr]::Zero
  for ($i=0; $i -lt 150 -and $hwnd -eq [IntPtr]::Zero; $i++) {
    Start-Sleep -Milliseconds 200; $proc.Refresh()
    if ($proc.MainWindowHandle -ne [IntPtr]::Zero) { $hwnd = $proc.MainWindowHandle }
  }
  if ($hwnd -ne [IntPtr]::Zero -and (Get-WindowClass $hwnd) -eq '#32770') {
    Report-StartupFailure $proc (Get-StartupDialog $proc)
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    exit 1
  }
  if ($hwnd -eq [IntPtr]::Zero) {
    Report-StartupFailure $proc
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    exit 1
  }
  return @($proc, $hwnd)
}

"### stage 1: short boot so the engine writes PILOTS20.230 ###"
$t = Start-Game; $p = $t[0]; $h = $t[1]
"$ExeName window: $h"
Start-Sleep -Seconds 12
if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
Start-Sleep -Milliseconds 500
$save = Join-Path $RUN 'PILOTS20.230'
if (-not (Test-Path $save)) { "CRASHED/NO SAVE: the engine wrote no PILOTS20.230"; exit 1 }
& "$env:ProgramFiles\PowerShell\7\pwsh.exe" -NoProfile -File "$PSScriptRoot\unlock_levels.ps1" -In $save -Out $save -Count 9
if ($LASTEXITCODE -ne 0) { "unlock_levels.ps1 failed (exit $LASTEXITCODE)"; exit 1 }

"### stage 2: boot on the unlocked save ###"
Remove-Item $LOG -ErrorAction SilentlyContinue
$t = Start-Game; $p = $t[0]; $h = $t[1]
$scr = New-Object HS+RECT
[void][HS]::GetClientRect($h, [ref]$scr)
$SCALE = [double]$scr.Right / 640.0
"client $($scr.Right)x$($scr.Bottom) -> click scale $SCALE (game px -> client px)"

function Send-CtrlDown { [HS]::keybd_event($VK_CONTROL, 0, 0, [UIntPtr]::Zero) }
function Send-CtrlUp   { [HS]::keybd_event($VK_CONTROL, 0, $KEYEVENTF_KEYUP, [UIntPtr]::Zero) }
function ClickGame($gx,$gy) {
  $x = [int]($gx * $SCALE); $y = [int]($gy * $SCALE)
  [void][HS]::PostMessage($h,0x0200,[IntPtr]::Zero,[HS]::LP($x,$y))
  [void][HS]::PostMessage($h,0x0201,[IntPtr]1,[HS]::LP($x,$y))
  [void][HS]::PostMessage($h,0x0202,[IntPtr]::Zero,[HS]::LP($x,$y))
}
# PrintWindow + PW_RENDERFULLCONTENT: takes the window through DWM, so it does not
# depend on the z-order (SetForegroundWindow is refused for a background process).
function Snap($n) {
  $wr = New-Object HS+RECT
  [void][HS]::GetWindowRect($h, [ref]$wr)
  $ww = $wr.Right - $wr.Left; $hh = $wr.Bottom - $wr.Top
  if ($ww -le 0 -or $hh -le 0) { return }
  $bmp = New-Object System.Drawing.Bitmap $ww,$hh
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $hdc = $g.GetHdc(); [void][HS]::PrintWindow($h, $hdc, 0x2); $g.ReleaseHdc($hdc)
  $g.Dispose(); $bmp.Save((Join-Path $shots $n)); $bmp.Dispose()
}
function LastHotspotLine {
  Get-Content $LOG -ErrorAction SilentlyContinue |
    Select-String 'SdlUpdateHotspots: Ctrl (down|up), (\d+) interactive' |
    Select-Object -Last 1
}
function MarkerCount([string]$edge) {
  $m = LastHotspotLine
  if (-not $m) { return -1 }
  if ($m.Matches[0].Groups[1].Value -ne $edge) { return -1 }
  return [int]$m.Matches[0].Groups[2].Value
}
# Poll Ctrl-down until the count is non-zero: on a save that still plays something at
# boot the album appears late, and a fixed sleep would read an empty stack.
function WaitForObjects([int]$maxSeconds) {
  $deadline = (Get-Date).AddSeconds($maxSeconds)
  while ((Get-Date) -lt $deadline) {
    Send-CtrlDown; Start-Sleep -Milliseconds 1200
    $c = MarkerCount 'down'; Send-CtrlUp; Start-Sleep -Milliseconds 600
    if ($c -gt 0) { return $c }
  }
  return -1
}
function AssertOverlay([string]$where, [int]$expected) {
  Send-CtrlDown
  Start-Sleep -Milliseconds 1500
  $down = MarkerCount 'down'
  Snap ("hotspots_{0}_on.png" -f $where)
  Send-CtrlUp
  Start-Sleep -Milliseconds 1500
  $up = MarkerCount 'up'
  Snap ("hotspots_{0}_off.png" -f $where)
  Check "${where}: Ctrl down marks $expected object(s)" ($down -eq $expected) "(count=$down)"
  Check "${where}: Ctrl up clears them"               ($up -eq 0)  "(count=$up)"
}

"### overlay on the album (the level-select screen) ###"
$seen = WaitForObjects 40
Check 'album appears with objects' ($seen -gt 0) "(first count=$seen)"
# 9 photo cards (save unlocked to all nine) + 5 panel buttons (IGRA/MUZIKA/ZVUK/TEKST/VYHOD)
AssertOverlay 'album' 14

"### entering level 1 (photo card at game 90,66) ###"
ClickGame 90 66
Start-Sleep -Seconds 9
if ($p.HasExited) { "CRASHED entering level 1"; exit 1 }

"### overlay in level 1 ###"
# measured in this game: 7 scene objects + the panel (two portraits, two item slots,
# the red book that leads back to the album)
$seen = WaitForObjects 20
Check 'level appears with objects' ($seen -gt 0) "(first count=$seen)"
AssertOverlay 'level1' 12

"### exceptions ###"
$ex = Get-Content $LOG -ErrorAction SilentlyContinue | Select-String 'EXCEPTION: 0xC000|Access violation'
Check 'no exceptions' (-not $ex) ($(if ($ex) { $ex | Select-Object -First 2 | ForEach-Object { $_.Line } } else { '' }))
if ($ex) { $ex | Select-Object -First 4 | ForEach-Object { $_.Line -replace '^\[PILOTS2\] ','' } }

if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
Start-Sleep -Milliseconds 300
""
if ($fail -eq 0) { "PASS (screenshots in $shots)"; exit 0 }
"FAIL ($fail check(s)); screenshots in $shots"; exit 1
