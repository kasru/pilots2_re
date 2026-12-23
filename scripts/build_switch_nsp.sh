#!/bin/sh
# Build the Switch ELF and package an installed application on Apple Silicon.
set -eu
fail() { echo "$*" >&2; exit 1; }
[ "$#" -eq 1 ] || fail "Запуск: sh scripts/build_switch_nsp.sh <каталог с PILOTS2.EXE>"
data=$(CDPATH= cd "$1" && pwd)
root=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
kit="$root/third_party/nsp-kit"
build="$root/build-switch-nsp"
archive=NSP-Kit-macOS-arm64.zip
export DEVKITPRO="${DEVKITPRO:-/opt/devkitpro}"

[ "$(uname -sm)" = "Darwin arm64" ] || fail "Для упаковки нужна macOS на Apple Silicon"
[ -s "$data/PILOTS2.EXE" ] || fail "Нет файла $data/PILOTS2.EXE"
[ -s "$kit/build.sh" ] && [ -s "$root/third_party/libADLMIDI/src/adlmidi.cpp" ] ||
    fail "Загрузите зависимости: git submodule update --init --recursive"
[ -s "${NSP_KEYS:-$HOME/.switch/prod.keys}" ] || fail "Не найден prod.keys (NSP_KEYS)"
[ -f "$DEVKITPRO/cmake/Switch.cmake" ] || fail "Не найден devkitPro: $DEVKITPRO"

cmake -S "$root" -B "$build" -DPLATFORM_SWITCH=ON -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_TOOLCHAIN_FILE="$DEVKITPRO/cmake/Switch.cmake"
cmake --build "$build" --target PILOTS2_RE --parallel

work=$(mktemp -d "$build/.package.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
input="$work/input"
mkdir -p "$input/romfs"
cp "$build/PILOTS2_RE.elf" "$input/app.elf"
cp "$root/assets/switch-app.json" "$input/app.json"
sips -s format jpeg "$root/assets/store_icon.png" --out "$input/icon.jpg"
cp "$data/PILOTS2.EXE" "$input/romfs/"
for movie in "$data"/MOVIES2/*.[Aa][Vv][Ii] "$data"/MOVIES2/*.[Bb][Mm][Pp]; do
    [ -f "$movie" ] || continue
    mkdir -p "$input/romfs/MOVIES2"
    cp "$movie" "$input/romfs/MOVIES2/"
done

# Only the runtime comes from the archive. Use the script pinned by Git.
(cd "$kit" && grep -F "  $archive" SHA256SUMS | shasum -a 256 -c -)
unzip -q "$kit/$archive" 'NSP-Kit/runtime/*' -d "$work"
cp "$kit/build.sh" "$work/NSP-Kit/"
id=$(plutil -extract program_id raw "$input/app.json")
version=$(awk -F '"' '/^#define PILOTS_VERSION / {print $2}' "$root/SRC/version.h")
APP_TITLE="Братья Пилоты: Дело о серийном маньяке" APP_AUTHOR="Pilots RE" \
    APP_VERSION="$version" sh "$work/NSP-Kit/build.sh" "$input" >/dev/null
mv "$work/NSP-Kit/${id#0x}.nsp" "$build/PILOTS2_RE.nsp"
echo "Готово: $build/PILOTS2_RE.nsp"
