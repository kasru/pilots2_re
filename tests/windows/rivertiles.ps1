# rivertiles.ps1 — снять КАРТУ ТАЙЛОВ и состав объектов 7-го уровня без человека.
#
#   & "$env:ProgramFiles\PowerShell\7\pwsh.exe" -NoProfile -File tests\windows\rivertiles.ps1
#   ... -CardX 406 -CardY 242      клик входа в уровень (выучен riverwatch'ом)
#   ... -Sec 30                    сколько висеть в уровне
#   ... -Build none|bat|cmake      собрать exe перед прогоном (дефолт none: out\x64)
#
# Вход взят из живого прогона riverwatch: клик альбома (406,242) открывает уровень
# с рекой и козлами (tests/LEVEL_MAP.md даёт для карточки 7 (373,245) — это центр
# рамки, а попадание по маске карточки срабатывает на (406,242); здесь именно он).
#
# Exe запускается с -logobjects 100 -logtiles 200: движок сам печатает пул объектов
# и карту тайлов (канала порта, sdl_backend.c SdlDumpObjects/SdlDumpTiles). Карта
# печатается на изменении, поэтому в журнале её строки редкие — и ровно в момент,
# когда кто-то «подвинул землю» под собой.
#
# На выходе: %TEMP%\rivertiles.log (журнал целиком) + %TEMP%\rivertiles_map.txt
# (первая карта уровня, как её видит движок, и состав объектов в первом блоке).

param(
  [int]$CardX = 406,
  [int]$CardY = 242,
  [int]$Sec = 30,
  [string]$Build = 'none'
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
Add-Type 'using System; using System.Runtime.InteropServices;
public class RT {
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

$baseSave = Join-Path $SRC 'out\x64\PILOTS20.230'
$save = Join-Path $RUN 'PILOTS20.230'
Remove-Item $save -ErrorAction SilentlyContinue
if (Test-Path $baseSave) { Copy-Item $baseSave $save -Force }
& "$env:ProgramFiles\PowerShell\7\pwsh.exe" -NoProfile -File "$PSScriptRoot\unlock_levels.ps1" -In $save -Out $save -Count 9 | Out-Null

$p = Start-Process -FilePath "$RUN\PILOTS2_RE_x64.EXE" -WorkingDirectory $RUN `
     -ArgumentList '-logobjects','100','-logtiles','200' -PassThru
$h = [IntPtr]::Zero
for ($i = 0; $i -lt 150 -and $h -eq [IntPtr]::Zero; $i++) {
  Start-Sleep -Milliseconds 200; $p.Refresh()
  if ($p.MainWindowHandle -ne [IntPtr]::Zero) { $h = $p.MainWindowHandle }
}
if ($h -ne [IntPtr]::Zero -and (Get-WindowClass $h) -eq '#32770') {
  Report-StartupFailure $p (Get-StartupDialog $p)
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; exit 1
}
if ($h -eq [IntPtr]::Zero) { Report-StartupFailure $p; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; exit 1 }
"окно: $h"

function ClickL($lx,$ly) {
  [void][RT]::PostMessage($h,0x0200,[IntPtr]::Zero,[RT]::LP($lx,$ly))
  [void][RT]::PostMessage($h,0x0201,[IntPtr]1,[RT]::LP($lx,$ly))
  [void][RT]::PostMessage($h,0x0202,[IntPtr]::Zero,[RT]::LP($lx,$ly))
  Start-Sleep -Milliseconds 70
}

# ждём альбома: пять кнопок альбома на y~448 в трёх блоках дампа подряд
$ALB_X = @(47,174,297,424,552)
function AlbumBlock($objs) {
  if (-not $objs -or $objs.Count -lt 5) { return $false }
  $hits = 0
  foreach ($o in $objs) {
    if ($null -eq $o.cy -or [Math]::Abs($o.cy - 448) -gt 8) { continue }
    foreach ($ax in $ALB_X) { if ([Math]::Abs($o.cx - $ax) -le 10) { $hits++; break } }
  }
  $hits -ge 5
}

$rxObj = [regex]'ObjDump: t=(\d+) f=(\d+) o=(\d+) c=(\d+) k=(\d+) fl=([0-9A-F]+) L=(\d+) x=(-?\d+) y=(-?\d+) cx=(-?\d+) cy=(-?\d+) w=(\d+) h=(\d+) fr=(\d+)/(\d+) T=(\d+),(\d+) u=([0-9A-F]+)'
$rxNs  = [regex]'ObjDump: t=(\d+) f=(\d+) o=(\d+) c=(\d+) k=(\d+) fl=([0-9A-F]+) L=(\d+) sprite=none T=(\d+),(\d+) u=([0-9A-F]+)'
$rxEnd = [regex]'ObjDump: t=(\d+) end n=(\d+)'

$script:tail = ''
$script:fs = $null
function Read-NewLogLines([string]$path) {
  if (-not $script:fs) { try { $script:fs = [System.IO.File]::Open($path,'Open','Read','ReadWrite') } catch { return @() } }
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

$albumRun = 0
$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $deadline -and $albumRun -lt 3) {
  Start-Sleep -Milliseconds 500
  # блоки перечитываются целиком (на этом этапе журнал мал): блок = строки ObjDump
  # до строки «end n=»; «альбомный» блок — пять кнопок альбома на y~448
  $blocks = [System.Collections.Generic.List[object]]::new()
  $cur = $null
  foreach ($line in (Get-Content $LOG -ErrorAction SilentlyContinue | Select-Object -Last 4000)) {
    if ($line.IndexOf('ObjDump') -lt 0) { continue }
    $m = $rxEnd.Match($line)
    if ($m.Success) { if ($cur) { $blocks.Add($cur) }; $cur = $null; continue }
    if ($null -eq $cur) { $cur = [System.Collections.Generic.List[object]]::new() }
    $m = $rxObj.Match($line)
    if ($m.Success) { $cur.Add([pscustomobject]@{ cx=[int]$m.Groups[10].Value; cy=[int]$m.Groups[11].Value }); continue }
    $m = $rxNs.Match($line)
    if ($m.Success) { $cur.Add([pscustomobject]@{ cx=$null; cy=$null }) }
  }
  $albumRun = 0
  foreach ($b in @($blocks | Select-Object -Last 3)) { if (AlbumBlock $b) { $albumRun++ } }
}
if ($albumRun -lt 3) { "FAIL: альбом не дождались за 60 с"; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; exit 1 }
"альбом ok -> клик ($CardX,$CardY)"

ClickL $CardX $CardY
"вишу в уровне $Sec с"
Start-Sleep -Seconds $Sec
ClickL 607 450            # красная книжка: назад в альбом, чтобы уровень корректно закрылся
Start-Sleep -Seconds 3
Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
if ($script:fs) { $script:fs.Dispose() }
Start-Sleep -Seconds 1

$keep = Join-Path $env:TEMP 'rivertiles.log'
Copy-Item $LOG $keep -Force
"журнал: $keep"

# ============================ разбор ==========================================
# Уровень = первая серия блоков БЕЗ кнопок альбома, идущая ПОСЛЕ альбома (с
# гистерезисом 2 блока: одиночный блок — это переход/загрузка). Всё до первого
# альбома — префикс (двор, загрузка), где тоже нет кнопок, но уровнем не является.
$lines = [System.IO.File]::ReadAllLines($keep)
$albumT = @()      # t блоков, распознанных как альбом
$objsAt = @{}      # t -> массив объектов блока
$curObjs = [System.Collections.Generic.List[object]]::new()
foreach ($line in $lines) {
  if ($line.IndexOf('ObjDump') -lt 0) { continue }
  $m = $rxEnd.Match($line)
  if ($m.Success) {
    $t = [int64]$m.Groups[1].Value
    $objsAt[$t] = $curObjs
    $hits = 0
    foreach ($o in $curObjs) {
      if ($null -eq $o.cy -or [Math]::Abs($o.cy - 448) -gt 8) { continue }
      foreach ($ax in $ALB_X) { if ([Math]::Abs($o.cx - $ax) -le 10) { $hits++; break } }
    }
    if ($hits -ge 5) { $albumT += $t }
    $curObjs = [System.Collections.Generic.List[object]]::new()
    continue
  }
  $m = $rxObj.Match($line)
  if ($m.Success) {
    $curObjs.Add([pscustomobject]@{ o=[int]$m.Groups[3].Value; c=[int]$m.Groups[4].Value; k=[int]$m.Groups[5].Value
      fl=$m.Groups[6].Value; L=[int]$m.Groups[7].Value; x=[int]$m.Groups[8].Value; y=[int]$m.Groups[9].Value
      cx=[int]$m.Groups[10].Value; cy=[int]$m.Groups[11].Value; w=[int]$m.Groups[12].Value; h=[int]$m.Groups[13].Value
      fr=[int]$m.Groups[14].Value; fc=[int]$m.Groups[15].Value; tx=[int]$m.Groups[16].Value; ty=[int]$m.Groups[17].Value
      u=$m.Groups[18].Value })
    continue
  }
  $m = $rxNs.Match($line)
  if ($m.Success) {
    $curObjs.Add([pscustomobject]@{ o=[int]$m.Groups[3].Value; c=[int]$m.Groups[4].Value; k=[int]$m.Groups[5].Value
      fl=$m.Groups[6].Value; L=[int]$m.Groups[7].Value; x=$null; y=$null; cx=$null; cy=$null; w=$null; h=$null
      fr=$null; fc=$null; tx=[int]$m.Groups[8].Value; ty=[int]$m.Groups[9].Value; u=$m.Groups[10].Value })
  }
}
$ts = @($objsAt.Keys | Sort-Object)
$firstAlbum = -1
for ($i = 0; $i -lt $ts.Count - 1; $i++) { if ($albumT -contains $ts[$i] -and $albumT -contains $ts[$i+1]) { $firstAlbum = $i; break } }
if ($firstAlbum -lt 0) { "FAIL: альбом в журнале не найден"; exit 1 }
$inLevelT = -1
for ($i = $firstAlbum; $i -lt $ts.Count - 1; $i++) {
  if (($albumT -notcontains $ts[$i]) -and ($albumT -notcontains $ts[$i+1])) { $inLevelT = $ts[$i]; break }
}
if ($inLevelT -lt 0) { "FAIL: блок уровня не найден"; exit 1 }
"первый блок уровня: t=$inLevelT (альбом с блока t=$($ts[$firstAlbum]))"

$out = [System.Collections.Generic.List[string]]::new()
$out.Add("=== объекты первого блока уровня (t=$inLevelT) ===")
foreach ($o in $objsAt[$inLevelT]) {
  $out.Add(("  o{0,-3} c{1,-3} k{2} fl={3} L{4} экран({5},{6}) размер {7}x{8} fr={9}/{10} тайл({11},{12}) под_ним u={13}" -f `
      $o.o, $o.c, $o.k, $o.fl, $o.L, $o.cx, $o.cy, $o.w, $o.h, $o.fr, $o.fc, $o.tx, $o.ty, $o.u))
}
$out.Add("")
$out.Add("=== карты тайлов УРОВНЯ (каждая — момент изменения карты) ===")
$maps = [System.Collections.Generic.List[string]]::new()
$curMap = [System.Collections.Generic.List[string]]::new()
$mapList = [System.Collections.Generic.List[object]]::new()
$rxMapT = [regex]'TileMap: t=(\d+)'
foreach ($line in $lines) {
  if ($line.IndexOf('TileMap:') -lt 0) { continue }
  $t = [int64]($rxMapT.Match($line).Groups[1].Value)
  $curMap.Add($line)
  if ($line.IndexOf(' end ') -ge 0) {
    $mapList.Add([pscustomobject]@{ t = $t; rows = $curMap })
    $curMap = [System.Collections.Generic.List[string]]::new()
  }
}
$lvMaps = @($mapList | Where-Object { $_.t -ge $inLevelT })
$out.Add("карт всего: $($mapList.Count), из них на уровне: $($lvMaps.Count)")
$legend = @{}
foreach ($mp in $lvMaps) {
  foreach ($l in $mp.rows) {
    foreach ($cell in ([regex]::Matches($l, ' [0-9A-F]{2} '))) { $legend[$cell.Value.Trim()] = 1 + ($legend[$cell.Value.Trim()] ?? 0) }
  }
}
$out.Add("классы, лежащие в тайлах уровня: " + (($legend.GetEnumerator() | Sort-Object Name) | ForEach-Object { "$($_.Name):$($_.Value)" }) -join '  ')
$show = 0
foreach ($mp in $lvMaps) {
  if ($show -ge 4) { break }
  $show++
  $out.Add("")
  foreach ($l in $mp.rows) { $out.Add($l) }
}
$dst = Join-Path $env:TEMP 'rivertiles_map.txt'
[System.IO.File]::WriteAllLines($dst, $out)
"карта и состав: $dst"
$out | Select-Object -First 45
if ($show -eq 0) { "ВНИМАНИЕ: на уровне карта ни разу не изменилась — значит тайлы кладёт/снимает не он" }
