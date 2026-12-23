param(
    [Parameter(Mandatory, Position=0)][string]$Data,
    [string]$Elf,
    [string]$Keys = $(if ($env:NSP_KEYS) { $env:NSP_KEYS } else { "$HOME\.switch\prod.keys" })
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$kit = Join-Path $root 'third_party\nsp-kit'
$build = Join-Path $root 'build-switch-nsp-win'
$Data = (Resolve-Path -LiteralPath $Data).ProviderPath
$Keys = (Resolve-Path -LiteralPath $Keys).ProviderPath
if (!(Test-Path -LiteralPath "$Data\PILOTS2.EXE" -PathType Leaf)) { throw "Нет $Data\PILOTS2.EXE" }
$archive = 'NSP-Kit-Windows-x64.zip'
if (!(Test-Path -LiteralPath "$kit\$archive")) { throw 'git submodule update --init --recursive' }
$hash = (Get-FileHash -LiteralPath "$kit\$archive" -Algorithm SHA256).Hash
if ((Get-Content -LiteralPath "$kit\SHA256SUMS") -notcontains "$hash  $archive") {
    throw "Неверная контрольная сумма $archive"
}

if (!$Elf) {
    # devkitPro registers /opt/devkitpro as an MSYS2 mount on Windows.
    $sdk = if ($env:DEVKITPRO) { $env:DEVKITPRO } else { 'C:\devkitPro' }
    if ($sdk.StartsWith('/')) { $sdk = cygpath.exe -w $sdk }
    if (!(Test-Path -LiteralPath "$sdk\cmake\Switch.cmake")) { throw 'Нужен devkitPro или -Elf <путь к PILOTS2_RE.elf>' }
    $bin = "$sdk\msys2\usr\bin"
    $srcDir = & "$bin\cygpath.exe" -u $root
    $buildDir = & "$bin\cygpath.exe" -u $build
    & "$bin\cmake.exe" -S $srcDir -B $buildDir -G Ninja '-DPLATFORM_SWITCH=ON' '-DCMAKE_BUILD_TYPE=Release' '-DCMAKE_TOOLCHAIN_FILE=/opt/devkitpro/cmake/Switch.cmake'
    if ($LASTEXITCODE) { throw 'Ошибка конфигурации CMake' }
    & "$bin\cmake.exe" --build $buildDir --target PILOTS2_RE --parallel 4
    if ($LASTEXITCODE) { throw 'Ошибка сборки ELF' }
    $Elf = "$build\PILOTS2_RE.elf"
}
$Elf = (Resolve-Path -LiteralPath $Elf).ProviderPath
$version = (Select-String -LiteralPath "$root\SRC\version.h" -Pattern '^#define\s+PILOTS_VERSION\s+"([^"]+)"').Matches[0].Groups[1].Value
# Run Windows tools on a local drive even when the checkout is a Parallels share.
$work = Join-Path $env:TEMP "pilots2-nsp-$([guid]::NewGuid())"
try {
    $project = "$work\input"
    New-Item -ItemType Directory -Path "$project\romfs\MOVIES2" -Force | Out-Null
    Expand-Archive -LiteralPath "$kit\$archive" -DestinationPath $work
    Copy-Item -LiteralPath "$kit\build.ps1" -Destination "$work\NSP-Kit\build.ps1" -Force
    Copy-Item -LiteralPath $Elf -Destination "$project\app.elf"
    Copy-Item -LiteralPath "$root\assets\switch-app.json" -Destination "$project\app.json"
    Copy-Item -LiteralPath "$Data\PILOTS2.EXE" -Destination "$project\romfs\PILOTS2.EXE"
    if (Test-Path -LiteralPath "$Data\MOVIES2" -PathType Container) {
        Get-ChildItem -LiteralPath "$Data\MOVIES2" -File |
            Where-Object { $_.Extension -in '.avi', '.bmp' } |
            Copy-Item -Destination "$project\romfs\MOVIES2"
    }
    Add-Type -AssemblyName System.Drawing
    $icon = [System.Drawing.Image]::FromFile("$root\assets\store_icon.png")
    try { $icon.Save("$project\icon.jpg", [System.Drawing.Imaging.ImageFormat]::Jpeg) }
    finally { $icon.Dispose() }
    & "$work\NSP-Kit\build.ps1" -Project $project -Keys $Keys -Version $version `
        -Title 'Братья Пилоты: Дело о серийном маньяке' -Author 'Pilots RE'
    $id = (Get-Content -Raw -LiteralPath "$project\app.json" | ConvertFrom-Json).program_id.Substring(2)
    New-Item -ItemType Directory -Path $build -Force | Out-Null
    Copy-Item -LiteralPath "$work\NSP-Kit\$id.nsp" -Destination "$build\PILOTS2_RE.nsp" -Force
    Write-Host "OK: $build\PILOTS2_RE.nsp"
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
