# Unlock the photo cards of the album by patching PILOTS20.230.
#
#   pwsh -NoProfile -File tests\windows\unlock_levels.ps1                     # все 9 уровней
#   pwsh -NoProfile -File tests\windows\unlock_levels.ps1 -Count 4
#   pwsh -NoProfile -File tests\windows\unlock_levels.ps1 -In <dir>\PILOTS20.230 -Out <file>
#
# Файл по умолчанию ищется сначала в SRC\, потом в скретч-каталоге харнессов
# (%TEMP%\pilots2_rundir); где его нет — скрипт так и говорит, а не создаёт новый.
#
# Игра содержит 9 уровней: -Count ограничен 9 и большее значение отвергается. Измерено,
# а не принято на веру: значение 8 рисует ровно 9 фотографий, оверлей Ctrl на альбоме
# считает те же 9 плюс 5 кнопок меню, а при значении 9 альбом не рисует ни одной
# фотографии — собственный цикл скрипта по списку карточек уходит за конец.
#
# PILOTS20.230 — файл настроек/прогресса движка (fileio.c OpenSaveFile, слот 0,
# расширение «230»): 8 байт магии g_SaveMagic1, 76 байт (GM_SETTINGS) состояния движка
# (начинается с имени расширения, "230"), затем шифрованный регион переменных скрипта
# (save.c GmSave_WriteVars) — XOR по g_SaveXorKey (data.c), индекс ключа
# (смещение региона + i + 1) & 0x1F. Та же схема, что и в первой игре, другие только
# длина состояния и смещение региона.
#
# Этот игра регистрирует ОДИН регион длиной 20 байт; его фаза ключа снимается на лету
# (перебором всех 32 — подходит ровно одна, в которой 20 байт расшифровываются в пять
# целых без мусора), так что констаной смещение здесь не зашито. Расшифрованный регион:
#
#   +0  dword  1                       (здесь не трогается)
#   +4  dword  levelsOpen - 1          <-- ВОТ ЗДЕСЬ: 0 = одна карточка, 3 = четыре, 8 = все девять
#   +8  dword  0
#   +12 dword  0
#   +16 dword  1                       (здесь не трогается)
#
# Движок читает файл при старте и записывает те же значения обратно, так что патч
# держится, пока его не изменит сам скрипт игры (прохождение уровня поднимает значение
# само). Центры карточек и путь к альбому — tests/LEVEL_MAP.md.
param(
  [int]$Count = 9,
  # NOT -Input: $Input is a PowerShell automatic variable and a parameter of that
  # name silently keeps the default, so -Input <file> would quietly patch the wrong file.
  [Alias('Input')][string]$In = '',
  [Alias('Output')][string]$Out = ''
)

$ErrorActionPreference = 'Stop'
$MAX_LEVELS = 9   # измерено: девятой карточкой всё и кончается, десятой не бывает
if ($Count -lt 1 -or $Count -gt $MAX_LEVELS) {
  throw "Count must be 1..$MAX_LEVELS (the game has $MAX_LEVELS levels), got $Count"
}
$REPO = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$SRC = Join-Path $REPO 'SRC'
if (-not $In) {
  # ищем существующий файл: SRC — каталог с игрой, скретч-каталог — куда харнесс кладёт exe
  $In = Join-Path $SRC 'PILOTS20.230'
  if (-not (Test-Path $In)) {
    $scratch = Join-Path $env:TEMP 'pilots2_rundir\PILOTS20.230'
    if (Test-Path $scratch) { $In = $scratch }
  }
}
if (-not $Out) { $Out = $In }

# g_SaveXorKey (data.c), первые 32 байта — XorCryptData маскирует индекс 0x1F
$KEY = @(0xA7,0x15,0xF0,0x56,0xF3,0xFA,0x84,0x2C,0xFD,0x81,0x38,0xAC,0x73,0xD2,0x22,0x47,
         0xA0,0x12,0xB8,0x19,0x20,0x6A,0x26,0x7C,0x32,0x57,0xDD,0xB2,0x38,0xA7,0x95,0x7A)
$REGION_LEN = 20      # один регион, который регистрирует скрипт этого игры
$CUSTOM_AT  = 84      # 8 магии + 76 байт GM_SETTINGS

if (-not (Test-Path $In)) { throw "no PILOTS20.230 found (looked in SRC and the scratch run dir) - pass -In <file>" }
$blob = [IO.File]::ReadAllBytes($In)
if ($blob.Length -ne $CUSTOM_AT + $REGION_LEN) {
  throw ("unexpected size {0}, expected {1} - this save layout is not the known one" -f $blob.Length, ($CUSTOM_AT + $REGION_LEN))
}

# Фаза ключа ищется, а не предполагается: из 32 подходящих переборов годен ровно один,
# в котором все пять dword региона — малые неотрицательные числа. Скрывает ошибку,
# если раскладка файла когда-нибудь поедет, а не шифрует в мусор молча.
$regionOff = -1
$plain = $null
for ($p = 0; $p -lt 32 -and $regionOff -lt 0; $p++) {
  $cand = New-Object byte[] $REGION_LEN
  for ($i = 0; $i -lt $REGION_LEN; $i++) {
    $cand[$i] = $blob[$CUSTOM_AT + $i] -bxor $KEY[($p + $i + 1) -band 0x1F]
  }
  $d = 0..4 | ForEach-Object { [BitConverter]::ToInt32($cand, $_ * 4) }
  if (($d | Where-Object { $_ -ge 0 -and $_ -lt 1000 }).Count -eq 5) { $regionOff = $p; $plain = $cand }
}
if ($regionOff -lt 0) { throw 'no key phase decrypts the region into five small dwords' }
$d = 0..4 | ForEach-Object { [BitConverter]::ToInt32($plain, $_ * 4) }
if ($d[0] -ne 1) {
  throw ("the region decrypts at phase {0} but its first dword is {1}, not 1 - not the known layout" -f $regionOff, $d[0])
}

$open = $d[1]
[BitConverter]::GetBytes([int]($Count - 1)).CopyTo($plain, 4)
for ($i = 0; $i -lt $REGION_LEN; $i++) {
  $blob[$CUSTOM_AT + $i] = $plain[$i] -bxor $KEY[($regionOff + $i + 1) -band 0x1F]
}
[IO.File]::WriteAllBytes($Out, $blob)

"read  : {0}" -f $In
"region: {0} bytes at +{1}, key phase {2} (mod 32)" -f $REGION_LEN, $CUSTOM_AT, $regionOff
"before: dwords = {0} -> {1} card(s)" -f ($d -join ', '), ($open + 1)
"after : open field={0} -> {1} card(s)" -f ($Count - 1), $Count
"write : {0}" -f $Out
"note  : the file goes next to the exe (the engine reads its data by the image, not by"
"        the CWD); on a save with progress the game boots straight onto the album, on a"
"        fresh one it plays the yard intro ~15-25 s and reaches the album by itself."
"        Card centres: tests/LEVEL_MAP.md."
