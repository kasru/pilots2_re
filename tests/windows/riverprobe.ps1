# riverprobe.ps1 — найти «уровень с козлами» и снять таймлайн объектов.
#
#   & "$env:ProgramFiles\PowerShell\7\pwsh.exe" -NoProfile -File tests\windows\riverprobe.ps1
#   ... -Sec 30            сколько секунд висеть в каждом уровне (дефолт 25)
#   ... -Build none|bat|cmake   собрать exe перед прогоном (дефолт none: берётся out\x64)
#
# Что делает: с сейвом «все 9» заходит по очереди во все карточки альбома
# (центры — tests/LEVEL_MAP.md), в каждой висит -Sec секунд и возвращается
# книжкой (607,450). Exe запущен с -logobjects 200, т.е. движок сам печатает
# во журнал все объекты пула (канал порта, sdl_backend.c SdlDumpObjects).
#
# Зачем: по номеру карточки «уровень с рекой и козлами» не определить —
# нумерация LEVEL_MAP это порядок пула, а не порядок на стене. Опознаём по
# данным: «козлы» = слоты, которые в одном и том же уровне появляются и
# исчезают (короткая жизнь) и при этом двигаются. Харнесс печатает по уровню
# сводку (двигаются / рождаются-умирают) и пишет полный таймлайн в CSV.
#
# Сегментация сцен — по самому дампу, не по расписанию кликов: блок дампа,
# где на панели видны пять кнопок альбома (cy~448, cx ~ {47,174,297,424,552}),
# это альбом; серия не-альбомных блоков между двумя альбомными = один уровень,
# порядковый номер уровня = номер карточки, под которым мы в него кликнули.

param(
  [int]$Sec = 25,
  [string]$Build = 'none'
)

$ErrorActionPreference = 'Stop'
Add-Type 'using System; using System.Runtime.InteropServices;
public class RP {
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static IntPtr LP(int x,int y){ return (IntPtr)(((uint)y<<16)|((uint)x&0xFFFF)); }
}'

. "$PSScriptRoot\rundir.ps1"
$SRC = (Resolve-Path (Join-Path $PSScriptRoot '..\..\SRC')).Path

if ($Build -ne 'none') { [void](Build-GameExe -ExeName 'PILOTS2_RE_x64.EXE' -Build $Build) }

Get-Process PILOTS2_RE_x64 -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1

$RUN = New-GameRunDir -ExeName 'PILOTS2_RE_x64.EXE'
$LOG = Join-Path $RUN 'PILOTS2_RE_x64_debug.log'
Remove-Item $LOG -ErrorAction SilentlyContinue

# сейв «все 9»: берём из out\x64 (его делает unlock_levels из прошлого прогона),
# а потом всё равно прогоняем unlock_levels — идемпотентно и заодно проверяет,
# что файл в этом каталоге действительно той же схемы
$baseSave = Join-Path $SRC 'out\x64\PILOTS20.230'
$save = Join-Path $RUN 'PILOTS20.230'
Remove-Item $save -ErrorAction SilentlyContinue
if (Test-Path $baseSave) { Copy-Item $baseSave $save -Force }
& "$env:ProgramFiles\PowerShell\7\pwsh.exe" -NoProfile -File "$PSScriptRoot\unlock_levels.ps1" -In $save -Out $save -Count 9 | ForEach-Object { "  save: $_" }

$p = Start-Process -FilePath "$RUN\PILOTS2_RE_x64.EXE" -WorkingDirectory $RUN -ArgumentList '-logobjects','200' -PassThru
$h = [IntPtr]::Zero
for ($i=0; $i -lt 150 -and $h -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 200; $p.Refresh(); if ($p.MainWindowHandle -ne [IntPtr]::Zero) { $h = $p.MainWindowHandle } }
if ($h -ne [IntPtr]::Zero -and (Get-WindowClass $h) -eq '#32770') {
  Report-StartupFailure $p (Get-StartupDialog $p); Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; exit 1
}
if ($h -eq [IntPtr]::Zero) { Report-StartupFailure $p; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; exit 1 }
"window: $h"

function ClickL($lx,$ly) {
  [void][RP]::PostMessage($h,0x0200,[IntPtr]::Zero,[RP]::LP($lx,$ly))
  [void][RP]::PostMessage($h,0x0201,[IntPtr]1,[RP]::LP($lx,$ly))
  [void][RP]::PostMessage($h,0x0202,[IntPtr]::Zero,[RP]::LP($lx,$ly))
  Start-Sleep -Milliseconds 70
}

# парсер живого журнала: блоки по «ObjDump: t=.. end n=..»
function Get-DumpBlocks([string]$path) {
  $out = [System.Collections.Generic.List[object]]::new()
  $cur = [System.Collections.Generic.List[object]]::new()
  $rx = 'ObjDump: t=(\d+) f=(\d+) o=(\d+) c=(\d+) k=(\d+) fl=([0-9A-F]+) L=(\d+) x=(-?\d+) y=(-?\d+) cx=(-?\d+) cy=(-?\d+) w=(\d+) h=(\d+) fr=(\d+)/(\d+)'
  $rxNone = 'ObjDump: t=(\d+) f=(\d+) o=(\d+) c=(\d+) k=(\d+) fl=([0-9A-F]+) L=(\d+) sprite=none'
  foreach ($line in (Get-Content $path -ErrorAction SilentlyContinue)) {
    if ($line -notmatch 'ObjDump') { continue }
    if ($line -match 'end n=') {
      if ($cur.Count) { $out.Add(@($cur)) }   # копия списка: $cur пересоздаётся
      $cur = [System.Collections.Generic.List[object]]::new()
      continue
    }
    $m = [regex]::Match($line, $rx)
    if ($m.Success) {
      $cur.Add([pscustomobject]@{ t=[int64]$m.Groups[1].Value; f=[int64]$m.Groups[2].Value; o=[int]$m.Groups[3].Value
        c=[int]$m.Groups[4].Value; k=[int]$m.Groups[5].Value; fl=$m.Groups[6].Value; L=[int]$m.Groups[7].Value
        x=[int]$m.Groups[8].Value; y=[int]$m.Groups[9].Value; cx=[int]$m.Groups[10].Value; cy=[int]$m.Groups[11].Value
        w=[int]$m.Groups[12].Value; h=[int]$m.Groups[13].Value; fr=[int]$m.Groups[14].Value; fc=[int]$m.Groups[15].Value })
      continue
    }
    $m = [regex]::Match($line, $rxNone)
    if ($m.Success) {
      $cur.Add([pscustomobject]@{ t=[int64]$m.Groups[1].Value; f=[int64]$m.Groups[2].Value; o=[int]$m.Groups[3].Value
        c=[int]$m.Groups[4].Value; k=[int]$m.Groups[5].Value; fl=$m.Groups[6].Value; L=[int]$m.Groups[7].Value
        x=$null; y=$null; cx=$null; cy=$null; w=$null; h=$null; fr=$null; fc=$null })
    }
  }
  $out
}

# ждём альбома: три блока дампа подряд с пятью объектами на y~448 из пяти
# известных x кнопок. При сейве с прогрессом это ~6 с (LEVEL_MAP).
$ALB_X = @(47,174,297,424,552)
function AlbumBlock([object[]]$objs) {
  if (-not $objs) { return $false }
  $hits = 0
  foreach ($o in $objs) {
    if ([Math]::Abs($o.cy - 448) -le 8) {
      foreach ($ax in $ALB_X) { if ([Math]::Abs($o.cx - $ax) -le 10) { $hits++; break } }
    }
  }
  return $hits -ge 5
}
$deadline = (Get-Date).AddSeconds(40)
$stable = 0
while ((Get-Date) -lt $deadline -and $stable -lt 3) {
  Start-Sleep -Milliseconds 600
  $blocks = Get-DumpBlocks $LOG
  if ($blocks.Count -ge 3 -and (AlbumBlock $blocks[-1]) -and (AlbumBlock $blocks[-2]) -and (AlbumBlock $blocks[-3])) { $stable = 3 }
  elseif ($blocks.Count -ge 1 -and (AlbumBlock $blocks[-1])) { $stable++ } else { $stable = 0 }
}
if ($stable -lt 3) { "FAIL: альбом не дождались за 40 с"; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; exit 1 }
"album ok, обходим карточки по -Sec=$Sec секунд"

# карточки альбома — центры из tests/LEVEL_MAP.md (они из hit-test'а движка)
$CARDS = @(
  @{ n=1; x=90;  y=66  }, @{ n=2; x=281; y=65  }, @{ n=3; x=142; y=142 },
  @{ n=4; x=330; y=146 }, @{ n=5; x=542; y=141 }, @{ n=6; x=172; y=241 },
  @{ n=7; x=373; y=245 }, @{ n=8; x=569; y=263 }, @{ n=9; x=311; y=335 }
)

foreach ($card in $CARDS) {
  "-> карточка $($card.n) ($($card.x),$($card.y))"
  ClickL $card.x $card.y
  Start-Sleep -Seconds $Sec
  ClickL 607 450        # красная книжка: назад в альбом
  Start-Sleep -Seconds 5
}

Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

$keep = Join-Path $env:TEMP 'riverprobe.log'
Copy-Item $LOG $keep -Force
"журнал: $keep"

# ============================ разбор =========================================
$blocks = Get-DumpBlocks $keep
"блоков дампа: $($blocks.Count)"

# альбомный блок = пять кнопок альбома на своих местах
function IsAlbum($b) { AlbumBlock $b }

# метки: индекс блока -> сцена (A = альбом, k = карточка k), нумерация по
# порядку вхождения: 0-ая серия не-альбомных блоков МЕЖДУ альбомами = карточка 1;
# всё до первого альбома — префикс (двор/сейв-загрузка), метка '-'
$firstAlbum = -1
for ($bi=0; $bi -lt $blocks.Count; $bi++) { if (IsAlbum $blocks[$bi]) { $firstAlbum = $bi; break } }
$labels = @()
$cardSeen = 0
$inLevel = $false
for ($bi=0; $bi -lt $blocks.Count; $bi++) {
  if ($bi -lt $firstAlbum) { $labels += '-'; continue }
  $b = $blocks[$bi]
  if (IsAlbum $b) { $labels += 'A'; $inLevel = $false }
  else {
    if (-not $inLevel) { $cardSeen++; $inLevel = $true }
    if ($cardSeen -gt 9) { $labels += 'X' } else { $labels += [string]$cardSeen }
  }
}

# по каждой сцене: слот -> статистика (движение, жизнь, анимация)
# CSV пишется разом: построчный Add-Content на 25 000 строк гнал харнесс вдесятеро
$CSV = Join-Path $env:TEMP 'riverprobe_timeline.csv'
$csvLines = [System.Collections.Generic.List[string]]::new()
$csvLines.Add('card,block,t,f,o,c,k,cx,cy,fr')
for ($bi=0; $bi -lt $blocks.Count; $bi++) {
  foreach ($o in $blocks[$bi]) {
    $csvLines.Add("$($labels[$bi]),$bi,$($o.t),$($o.f),$($o.o),$($o.c),$($o.k),$($o.cx),$($o.cy),$($o.fr)")
  }
}
[System.IO.File]::WriteAllLines($CSV, $csvLines)
"таймлайн: $CSV ($($csvLines.Count) строк)"

"" 
"=== сводка по уровням (movers = см. > 3 px между соседними дампами; short-life = слот жил < 3 с) ==="
for ($k=1; $k -le 9; $k++) {
  $idx = @(); for ($bi=0; $bi -lt $labels.Count; $bi++) { if ($labels[$bi] -eq [string]$k) { $idx += $bi } }
  if (-not $idx) { "карточка ${k}: уровень не наблюдали (клик мимо или книжка унесла раньше)"; continue }
  $movers=@{}; $seen=@{}; $died=@{}; $anim=@{}; $n=0
  $prev = $null
  foreach ($bi in $idx) {
    $cur = @{}
    foreach ($o in $blocks[$bi]) { if ($null -ne $o.cx) { $cur[$o.o] = $o } }
    foreach ($o in $blocks[$bi]) { if ($null -ne $o.cx) { $seen[$o.o] = 1 + ($seen[$o.o] ?? 0) } }
    if ($prev) {
      foreach ($key in $cur.Keys) {
        if ($prev.ContainsKey($key)) {
          $d = [Math]::Abs($cur[$key].cx - $prev[$key].cx) + [Math]::Abs($cur[$key].cy - $prev[$key].cy)
          if ($d -gt 3) { $movers[$key] = 1 + ($movers[$key] ?? 0) }
          if ($cur[$key].fr -ne $prev[$key].fr) { $anim[$key] = 1 + ($anim[$key] ?? 0) }
        }
      }
      foreach ($key in $prev.Keys) { if (-not $cur.ContainsKey($key)) { $died[$key] = 1 + ($died[$key] ?? 0) } }
    }
    $prev = $cur
    if ($blocks[$bi].Count -gt $n) { $n = $blocks[$bi].Count }
  }
  $shortLife = @($died.Keys | Where-Object { $seen[$_] -le 15 })   # 15 дампов по 200 мс = 3 с
  $moving = @($movers.Keys)
  "карточка ${k}: блоков $($idx.Count), объектов max $n; двигаются: $($moving -join ',') | рождаются/умирают: $($died.Keys -join ',') | short-life: $($shortLife -join ',') | анимируются: $(($anim.Keys | Where-Object { $anim[$_] -gt 3 }) -join ',')"
}
