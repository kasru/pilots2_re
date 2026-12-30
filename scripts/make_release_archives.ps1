# Собирает архивы релиза из уже собранных бинарников. Всё делает 7-Zip.
#
#   pwsh scripts/make_release_archives.ps1 -Dist <каталог с бинарниками> [-Out <куда>]
#
# Архив — это и есть дистрибутив: внутрь кладутся бинарники, необходимые для
# запуска, README.md и LICENSE, больше ничего. Раскладка в -Dist:
#
#   x64/PILOTS2_RE_x64.EXE, SDL2.dll     windows_amd64
#   x86/PILOTS2_RE.EXE, SDL2.dll         windows_386
#   linux/PILOTS2_RE                     linux_amd64
#   switch/PILOTS2_RE.nro                nintendo_switch
#
# Четыре платформы этого проекта: Windows x86 и x64, Linux x86_64, Nintendo
# Switch. 32-битного Linux и macOS здесь нет вовсе — у v1 они были, у второй
# игры их не собирают (движок держит адреса в 32-битном int, но 32-разрядная
# сборка нужна только там, где её и правда собирают: Windows x86).
#
# Форматы: .zip там, где tar не нужен (Windows, Switch — их распаковывают в
# проводнике), .tar.gz на Linux. Версия берётся из SRC/version.h — того же
# файла, что читают rc.exe (VERSIONINFO) и CMake (NACP), так что имя архива не
# разойдётся с содержимым.
#
# Два решения, ради которых устроено именно так:
#
#   - zip создаётся с -mx=0 (Stored, method 0). Такой архив читается в браузере
#     без inflate: страница установщика (pilots2-installer) распаковывает его
#     обычным срезом байтов, а дефлейт от .exe/.dll почти не выигрывает —
#     проверено на v1, method = 0.
#   - tar.gz получается через промежуточный .tar (7z не умеет tar.gz одним
#     шагом). Права в нём 0777: 7-Zip на Windows не знает unix-прав файла и
#     пишет все биты, зато бит запуска у бинарника есть всегда. Читатель
#     архива нормализует права по имени файла (lib/archive.js там), так что
#     README в итоговом пакете не становится исполняемым, а бинарники —
#     0755, а не 0777.

param(
    [Parameter(Mandatory = $true)][string]$Dist,
    [string]$Out = '',
    [string]$SevenZip = 'C:\Program Files (x86)\7-Zip\7z.exe'
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent

if (-not (Test-Path $SevenZip)) { throw "нет 7-Zip: $SevenZip" }
if ($Out -eq '') { $Out = "$Dist-archives" }

# Версия — из SRC/version.h, единого источника (см. этот файл).
$verLine = Get-Content (Join-Path $repo 'SRC\version.h') | Where-Object { $_ -match '^#define PILOTS_VERSION\s+"' } | Select-Object -First 1
$version = if ($verLine) { ($verLine -replace '^#define PILOTS_VERSION\s+"([^"]+)".*', '$1') } else { '' }
if (-not $version) { throw 'не удалось прочитать PILOTS_VERSION из SRC/version.h' }

$readme = Join-Path $repo 'README.md'
$license = Join-Path $repo 'LICENSE'
if (-not (Test-Path $readme)) { throw "нет $readme" }
if (-not (Test-Path $license)) { throw "нет $license" }

$platforms = @(
    @{ name = 'windows_amd64';   from = 'x64';     format = 'zip';   files = @('PILOTS2_RE_x64.EXE', 'SDL2.dll') }
    @{ name = 'windows_386';     from = 'x86';     format = 'zip';   files = @('PILOTS2_RE.EXE', 'SDL2.dll') }
    @{ name = 'linux_amd64';     from = 'linux';   format = 'targz'; files = @('PILOTS2_RE') }
    @{ name = 'nintendo_switch'; from = 'switch';  format = 'zip';   files = @('PILOTS2_RE.nro') }
)

New-Item -ItemType Directory -Path $Out -Force | Out-Null
$made = @()

foreach ($p in $platforms) {
    $src = Join-Path $Dist $p.from
    if (-not (Test-Path $src)) { throw "нет каталога $src" }

    $stage = Join-Path ([IO.Path]::GetTempPath()) ("pilots2-arch-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    try {
        foreach ($f in $p.files) {
            $from = Join-Path $src $f
            if (-not (Test-Path $from)) { throw "нет файла $from" }
            Copy-Item $from (Join-Path $stage $f) -Force
        }
        # README и LICENSE едут в каждый архив: игрок начинает с распаковки,
        # инструкция обязана приехать вместе с бинарниками.
        Copy-Item $readme (Join-Path $stage 'README.md') -Force
        Copy-Item $license (Join-Path $stage 'LICENSE') -Force

        $ext = if ($p.format -eq 'zip') { 'zip' } else { 'tar.gz' }
        $outFile = Join-Path $Out "pilots2-re_$($version)_$($p.name).$ext"
        Remove-Item $outFile -Force -ErrorAction SilentlyContinue
        $inner = @($p.files) + @('README.md', 'LICENSE')

        Push-Location $stage
        try {
            if ($p.format -eq 'zip') {
                # -mx=0: Stored, method 0 — иначе браузеру понадобится inflate
                & $SevenZip a -tzip -mx=0 $outFile @inner | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "7z (zip) вернул $LASTEXITCODE" }
            } else {
                $tmpTar = Join-Path $stage 'inner.tar'
                & $SevenZip a -ttar $tmpTar @inner | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "7z (tar) вернул $LASTEXITCODE" }
                & $SevenZip a -tgzip $outFile $tmpTar | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "7z (gzip) вернул $LASTEXITCODE" }
                Remove-Item $tmpTar -Force
            }
        } finally {
            Pop-Location
        }

        $item = Get-Item $outFile
        $hash = (Get-FileHash $outFile -Algorithm SHA256).Hash.ToLower()
        $made += [pscustomobject]@{ Name = $item.Name; Size = $item.Length; Sha256 = $hash }
        "{0,-36} {1,10} Б  {2}" -f $item.Name, $item.Length, $hash
    } finally {
        Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

"`nсобрано $($made.Count) архивов в $Out"
$made | ConvertTo-Json | Set-Content (Join-Path $Out 'archives.json') -Encoding utf8
