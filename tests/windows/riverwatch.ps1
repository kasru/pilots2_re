# riverwatch.ps1 — «учимся у живого игрока»: пишет КЛИКИ мыши и ДАМП объектов
# одновременно, одним временем, в один скретч-каталог.
#
#   & "$env:ProgramFiles\PowerShell\7\pwsh.exe" -NoProfile -File tests\windows\riverwatch.ps1
#   ... -Minutes 20          сколько смотреть (дефолт 20)
#   ... -DumpMs 100          интервал -logobjects (дефолт 100)
#   ... -Build none|bat|cmake   собрать exe перед прогоном (дефолт none: out\x64)
#
# Зачем: уровень 7 (переправа по «козлам») встал на консоли, и чтобы поймать
# затык и построить алгоритм, нужды (1) вход в этот уровень, (2) координаты и
# фазы «козлов» и (3) момент/точка, куда надо кликнуть. Ходить по альбому
# наугад нельзя — карточка рядом с ВЫХОДом уже уносила игру. Поэтому вход
# делает человек, а харнесс только СМОТРИТ:
#
#   * клики снимаются поллингом (GetAsyncKeyState + GetCursorPos) и пересчитываются
#     экран -> клиент -> логические 640x480; движок мышь во журнал не пишет,
#     так что это единственный канал, который видит НАСТОЯЩИЕ клики. Движок
#     трогается PostMessage'ом только в фазе повтора (rivercoach.ps1).
#   * объекты читаются каналом порта -logobjects (sdl_backend.c SdlDumpObjects):
#     тот же обход пула и тот же слот-кадр, что у хит-теста.
#   * сцена определяется по самому дампу: пять кнопок альбома на своих местах =
#     альбом; всё между альбомами = один уровень. Каждый клик помечается сценой,
#     в которой он случился, — так из прогона получается «как открыть уровень N».
#
# Артефакты (в %TEMP%): riverwatch.log (журнал), riverwatch_clicks.csv (клики),
# riverwatch_scenes.csv (границы сцен). Их читает rivercoach.ps1.

param(
  [int]$Minutes = 20,
  [int]$DumpMs = 100,
  [string]$Build = 'none'
)

$ErrorActionPreference = 'Stop'
# консоль у нас в OEM-кодировке, а строки — UTF-8: без этой строки живой вывод
# в файл харнесса приходит «????», и разобрать в нём ничего нельзя
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

Add-Type 'using System; using System.Runtime.InteropServices; using System.Text;
public class RW {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int left, top, right, bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int x, y; }
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ScreenToClient(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  public const int SW_RESTORE = 9;
}'

. "$PSScriptRoot\rundir.ps1"
$SRC = (Resolve-Path (Join-Path $PSScriptRoot '..\..\SRC')).Path

if ($Build -ne 'none') { [void](Build-GameExe -ExeName 'PILOTS2_RE_x64.EXE' -Build $Build) }

Get-Process PILOTS2_RE_x64 -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1

$RUN = New-GameRunDir -ExeName 'PILOTS2_RE_x64.EXE'
$LOG = Join-Path $RUN 'PILOTS2_RE_x64_debug.log'
Remove-Item $LOG -ErrorAction SilentlyContinue

# сейв «все 9 карточки», чтобы альбом был открыт сразу и любой уровень был доступен
$baseSave = Join-Path $SRC 'out\x64\PILOTS20.230'
$save = Join-Path $RUN 'PILOTS20.230'
Remove-Item $save -ErrorAction SilentlyContinue
if (Test-Path $baseSave) { Copy-Item $baseSave $save -Force }
& "$env:ProgramFiles\PowerShell\7\pwsh.exe" -NoProfile -File "$PSScriptRoot\unlock_levels.ps1" -In $save -Out $save -Count 9 |
  ForEach-Object { "  save: $_" }

$p = Start-Process -FilePath "$RUN\PILOTS2_RE_x64.EXE" -WorkingDirectory $RUN `
     -ArgumentList '-logobjects', $DumpMs -PassThru
$h = [IntPtr]::Zero
for ($i = 0; $i -lt 150 -and $h -eq [IntPtr]::Zero; $i++) {
  Start-Sleep -Milliseconds 200; $p.Refresh()
  if ($p.MainWindowHandle -ne [IntPtr]::Zero) { $h = $p.MainWindowHandle }
}
if ($h -ne [IntPtr]::Zero -and (Get-WindowClass $h) -eq '#32770') {
  Report-StartupFailure $p (Get-StartupDialog $p)
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; exit 1
}
if ($h -eq [IntPtr]::Zero) {
  Report-StartupFailure $p
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; exit 1
}
[void][RW]::SetProcessDPIAware()          # координаты курсора — физические, как у окна
[void][RW]::ShowWindow($h, [RW]::SW_RESTORE)
[void][RW]::BringWindowToTop($h)
[void][RW]::SetForegroundWindow($h)
"окно: $h"

$CLICKS = Join-Path $env:TEMP 'riverwatch_clicks.csv'
$SCENES = Join-Path $env:TEMP 'riverwatch_scenes.csv'
'scene,game_x,game_y,client_x,client_y,button,t_log_ms' | Set-Content $CLICKS -Encoding utf8
'scene,block,t_first,n_objects' | Set-Content $SCENES -Encoding utf8

""
"=== Игра открыта. КЛИКАЙТЕ САМИ: войдите в уровень 7 (река с козлами), переправляйтесь,"
"=== застряли — останьтесь в нём, харнесс пишет всё. Ctrl+C в этом окне — закончить.==="
""

# ---------------------------------------------------------------- журнал ----
$rxObj  = [regex]'ObjDump: t=(\d+) f=(\d+) o=(\d+) c=(\d+) k=(\d+) fl=([0-9A-F]+) L=(\d+) x=(-?\d+) y=(-?\d+) cx=(-?\d+) cy=(-?\d+) w=(\d+) h=(\d+) fr=(\d+)/(\d+)'
$rxNone = [regex]'ObjDump: t=(\d+) f=(\d+) o=(\d+) c=(\d+) k=(\d+) fl=([0-9A-F]+) L=(\d+) sprite=none'
$ALB_X  = @(47, 174, 297, 424, 552)

$script:fs = $null
$script:tail = ''
function Read-NewLogLines([string]$path) {
  if (-not $script:fs) {
    try { $script:fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite') }
    catch { return @() }
  }
  $avail = $script:fs.Length - $script:fs.Position
  if ($avail -le 0) { return @() }
  $buf = New-Object byte[] ([int]$avail)
  $got = $script:fs.Read($buf, 0, $buf.Length)
  $text = $script:tail + [System.Text.Encoding]::UTF8.GetString($buf, 0, $got)
  $parts = $text -split "`r`n|`n"
  $script:tail = $parts[-1]
  if ($parts.Count -le 1) { return @() }
  return $parts[0..($parts.Count - 2)]
}

function Is-Album($objs) {
  if (-not $objs -or $objs.Count -lt 5) { return $false }
  $hits = 0
  foreach ($o in $objs) {
    if ($null -eq $o.cy) { continue }
    if ([Math]::Abs($o.cy - 448) -gt 8) { continue }
    foreach ($ax in $ALB_X) { if ([Math]::Abs($o.cx - $ax) -le 10) { $hits++; break } }
  }
  $hits -ge 5
}

# ---------------------------------------------- состояние сцены и статистика --
# Сегментация по гистерезису: ДВА блока подряд с кнопками альбома = мы в альбоме,
# ДВА блока подряд без них = мы в уровне. Один блок — это переход (загрузка
# сцены, проигрывание заставки), и без гистерезиса каждый такой блок давал бы
# новый «уровень». Всё до первого альбома — boot: там 1-2 объекта (игра грузит
# ресурсы и ещё не построила сцену), и называть это уровнем смысла нет.
$scene = 'boot'            # boot | album | L1, L2, ... (порядок входов в уровни)
$levelSeq = 0
$inLevel = $false
$sawAlbum = $false
$albumRun = 0
$nonAlbumRun = 0
$blockIdx = 0
$blockStartT = 0
$curBlock = [System.Collections.Generic.List[object]]::new()
$prevBlock = @{}           # o -> объект предыдущего блока той же сцены
$moved = @{}               # o -> число блоков, в которых слот сдвинулся (скользяще)
$seen = @{}                # o -> сколько блоков сцены слот виден
$firstSeen = @{}; $lastSeen = @{}; $cls = @{}
$movedWindow = [System.Collections.Generic.List[object]]::new()   # блоки д/м movers
$statEvery = [Math]::Max(1, [int](2000 / $DumpMs))                 # сводка ~раз в 2 с
$blockInScene = 0

function Reset-LevelStats {
  $script:prevBlock = @{}; $script:moved = @{}; $script:seen = @{}
  $script:firstSeen = @{}; $script:lastSeen = @{}; $script:cls = @{}
  $script:movedWindow = [System.Collections.Generic.List[object]]::new()
  $script:blockInScene = 0
}

function Close-Block {
  if ($curBlock.Count -eq 0) { return }
  $script:blockIdx++
  $album = Is-Album $curBlock
  if ($album) { $script:albumRun++; $script:nonAlbumRun = 0 }
  else { $script:nonAlbumRun++; $script:albumRun = 0 }

  if (-not $sawAlbum) {
    # до первого альбома — загрузка/двор: не считаем ничего уровнем
    if ($albumRun -ge 2) {
      $script:sawAlbum = $true; $script:scene = 'album'; $script:inLevel = $false
      Reset-LevelStats
      ">>> ($((Get-Date).ToString('HH:mm:ss'))) АЛЬБОМ (блок $blockIdx, t=$blockStartT) — кликайте по карточкам, я пишу всё"
    } else { $script:scene = 'boot' }
  }
  elseif ($albumRun -ge 2) {
    if ($inLevel) { "<<< ($((Get-Date).ToString('HH:mm:ss'))) АЛЬБОМ (блок $blockIdx, t=$blockStartT)" }
    $script:scene = 'album'; $script:inLevel = $false; Reset-LevelStats
  }
  elseif ($nonAlbumRun -ge 2 -and -not $inLevel) {
    $script:levelSeq++; $script:inLevel = $true; Reset-LevelStats
    $script:scene = "L$levelSeq"
    ">>> ($((Get-Date).ToString('HH:mm:ss'))) УРОВЕНЬ #$levelSeq (блок $blockIdx, t=$blockStartT) — объектов: $($curBlock.Count)"
  }
  "$scene,$blockIdx,$blockStartT,$($curBlock.Count)" | Add-Content $SCENES

  # статистика уровня: движение между соседними дампами
  $cur = @{}
  foreach ($o in $curBlock) {
    if ($null -eq $o.cx) { continue }
    $cur[$o.o] = $o
    $seen[$o.o] = 1 + ($seen[$o.o] ?? 0)
    $cls[$o.o] = "c$($o.c)k$($o.k)"
    if (-not $firstSeen.ContainsKey($o.o)) { $firstSeen[$o.o] = $o }
    $lastSeen[$o.o] = $o
    if ($prevBlock.ContainsKey($o.o)) {
      $pv = $prevBlock[$o.o]
      $d = [Math]::Abs($o.cx - $pv.cx) + [Math]::Abs($o.cy - $pv.cy)
      if ($d -gt 3) { $moved[$o.o] = 1 + ($moved[$o.o] ?? 0) }
    }
  }
  # «мертвые» слоты: пропали из блока — кандидаты на «козёл» (всплыл/нырнул)
  $gone = @()
  foreach ($key in @($prevBlock.Keys)) { if (-not $cur.ContainsKey($key)) { $gone += $key } }
  $script:prevBlock = $cur
  $script:blockInScene++
  $entry = [pscustomobject]@{ block = $blockIdx; moved = @($cur.Keys | Where-Object { ($moved[$_] ?? 0) -gt 0 }); gone = $gone }
  $movedWindow.Add($entry)
  while ($movedWindow.Count -gt ([Math]::Max(2, [int](5000 / $DumpMs)))) { $movedWindow.RemoveAt(0) }

  if ($inLevel -and ($blockInScene % $statEvery) -eq 0) {
    $win = $movedWindow | ForEach-Object { $_.moved } | Where-Object { $_ } | Sort-Object -Unique
    $sinks = $movedWindow | ForEach-Object { $_.gone } | Where-Object { $_ } | Sort-Object -Unique
    $mv = ($win | ForEach-Object { "o$_$(if ($cls[$_]) { '(' + $cls[$_] + ')' })" }) -join ' '
    $sk = ($sinks | ForEach-Object { "o$_" }) -join ' '
    "    [L$levelSeq blk$blockIdx t=$blockStartT] живых $($cur.Count) | двигаются: $mv | пропали: $sk"
  }
}

# ------------------------------------------------------------- клики ---------
$prevL = $false; $prevR = $false
function Get-GamePoint([IntPtr]$hwnd) {
  $pt = New-Object RW+POINT
  if (-not [RW]::GetCursorPos([ref]$pt)) { return $null }
  $scr = New-Object RW+RECT
  if (-not [RW]::GetWindowRect($hwnd, [ref]$scr)) { return $null }
  $cx = $pt.x; $cy = $pt.y
  $cp = New-Object RW+POINT; $cp.x = $cx; $cp.y = $cy
  [void][RW]::ScreenToClient($hwnd, [ref]$cp)
  $cli = New-Object RW+RECT
  if (-not [RW]::GetClientRect($hwnd, [ref]$cli)) { return $null }
  $inside = ($cx -ge $scr.left -and $cx -lt $scr.right -and $cy -ge $scr.top -and $cy -lt $scr.bottom)
  $inClient = ($cp.x -ge 0 -and $cp.y -ge 0 -and $cp.x -lt $cli.right -and $cp.y -lt $cli.bottom)
  if (-not ($inside -and $inClient)) { return $null }
  # физ. клиент -> логические 640x480: окно DPI-unaware, DWM растягивает его на 1/scale
  $sx = if ($cli.right -gt 0) { 640.0 / $cli.right } else { 1.0 }
  $sy = if ($cli.bottom -gt 0) { 480.0 / $cli.bottom } else { 1.0 }
  [pscustomobject]@{
    gx = [int][Math]::Round($cp.x * $sx); gy = [int][Math]::Round($cp.y * $sy)
    cx = $cp.x; cy = $cp.y
  }
}

$started = Get-Date
$tLogRx = [regex]'t=(\d+)'
try {
  while (((Get-Date) - $started).TotalMinutes -lt $Minutes) {
    if ($p.HasExited) { "игра закрыта ($((Get-Date).ToString('HH:mm:ss'))) — завершаю разбор"; break }

    # --- журнал: разобрать новые блоки
    foreach ($line in (Read-NewLogLines $LOG)) {
      if ($line.IndexOf('ObjDump') -lt 0) { continue }
      if ($line.IndexOf('end n=') -ge 0) {
        $m = $tLogRx.Match($line); if ($m.Success) { $blockStartT = [int64]$m.Groups[1].Value }
        Close-Block
        $curBlock = [System.Collections.Generic.List[object]]::new()
        continue
      }
      $m = $rxObj.Match($line)
      if ($m.Success) {
        $curBlock.Add([pscustomobject]@{ o = [int]$m.Groups[3].Value; c = [int]$m.Groups[4].Value
            k = [int]$m.Groups[5].Value; L = [int]$m.Groups[7].Value
            cx = [int]$m.Groups[10].Value; cy = [int]$m.Groups[11].Value
            fr = [int]$m.Groups[14].Value; fc = [int]$m.Groups[15].Value })
        continue
      }
      $m = $rxNone.Match($line)
      if ($m.Success) {
        $curBlock.Add([pscustomobject]@{ o = [int]$m.Groups[3].Value; c = [int]$m.Groups[4].Value
            k = [int]$m.Groups[5].Value; L = [int]$m.Groups[7].Value
            cx = $null; cy = $null; fr = $null; fc = $null })
      }
    }

    # --- клики: ребро кнопки, только внутри окна игры
    $l = ([RW]::GetAsyncKeyState(0x01) -band 0x8000) -ne 0
    $r = ([RW]::GetAsyncKeyState(0x02) -band 0x8000) -ne 0
    if ($l -ne $prevL -or $r -ne $prevR) {
      $pt = Get-GamePoint $h
      if ($pt) {
        if ($l -and -not $prevL) {
          "$scene,$($pt.gx),$($pt.gy),$($pt.cx),$($pt.cy),L,$blockStartT" | Add-Content $CLICKS
          "[$scene] клик ЛКМ в ($($pt.gx),$($pt.gy))  [клиент $($pt.cx),$($pt.cy)]"
        }
        elseif ($r -and -not $prevR) {
          "$scene,$($pt.gx),$($pt.gy),$($pt.cx),$($pt.cy),R,$blockStartT" | Add-Content $CLICKS
          "[$scene] клик ПКМ в ($($pt.gx),$($pt.gy))  [клиент $($pt.cx),$($pt.cy)]"
        }
      }
      $prevL = $l; $prevR = $r
    }

    Start-Sleep -Milliseconds 12
  }
}
finally {
  if ($script:fs) { $script:fs.Dispose(); $script:fs = $null }
  if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Seconds 1
  Copy-Item $LOG (Join-Path $env:TEMP 'riverwatch.log') -Force -ErrorAction SilentlyContinue
  ""
  "журнал : $(Join-Path $env:TEMP 'riverwatch.log')"
  "клики : $CLICKS"
  "сцены : $SCENES"
  ""
  "=== выученные входы в уровни (клик в сцене album, после которого начался уровень) ==="
  $cl = Import-Csv $CLICKS
  $sc = Import-Csv $SCENES
  foreach ($g in ($sc | Group-Object scene)) {
    if ($g.Name -notlike 'L*') { continue }
    $enter = $g.Group[0]
    # ближайший клик ЛКМ в альбоме НЕ ПОЗЖЕ первого блока уровня
    $cand = $cl | Where-Object { $_.scene -eq 'album' -and $_.button -eq 'L' -and
                                [int64]$_.t_log_ms -le [int64]$enter.t_first -and
                                ([int64]$enter.t_first - [int64]$_.t_log_ms) -lt 60000 } |
            Select-Object -Last 1
    $card = if ($cand) { "($($cand.game_x),$($cand.game_y))" } else { '—' }
    "  $($g.Name): блоков $($g.Group.Count), вход из альбома кликом $card, объектов max $(($g.Group | Measure-Object -Property n_objects -Maximum).Maximum)"
  }
}
