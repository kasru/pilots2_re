#!/bin/sh
# Build the self-contained Linux x86_64 binary the release ships.
#
# Usage:
#   sh scripts/build_linux_static_podman.sh              release -> build-static/PILOTS2_RE
#   sh scripts/build_linux_static_podman.sh debug        + debug log -> build-static-dbg/
#   sh scripts/build_linux_static_podman.sh image        rebuild the toolchain image only
#   sh scripts/build_linux_static_podman.sh clean        remove both build dirs
#
# WHY A CONTAINER: the build needs a Linux x86_64 toolchain plus the static
# SDL2 and ffmpeg archives, and both are produced by Containerfile.static - a
# distro libSDL2.a/libavcodec.a is exactly what that file exists to avoid (see
# the comments there: glibc floor, decoder table, GPL).
#
# WHAT THE RESULT DEPENDS ON: only glibc and the desktop libraries SDL2 itself
# uses (X11/Wayland, ALSA/PulseAudio) - no libSDL2-2.0.so.0, no libav*.so and
# no libstdc++ (libADLMIDI is C++, hence PILOTS2_STATIC_RUNTIME). glibc is
# dynamic on purpose: SDL2 dlopen()s its video/audio drivers at runtime, and a
# statically linked glibc cannot do that. The script checks the result with ldd
# and fails if any of those libraries leaked back in.
#
# The glibc floor is 2.31 (Debian 11, Ubuntu 20.04) and it is a property of the
# image, not of the code: the binary can only run where glibc is at least as new
# as the one it was linked against. So the script measures the highest versioned
# symbol the result asks for and fails if it went above 2.31 - a silent raise of
# that floor is exactly the bug the bullseye base exists to prevent.
#
# The build dirs are separate per flavour for the same reason build64 and
# build64-rel are: both produce a file called PILOTS2_RE and a debug binary must
# never be mistaken for the release one. The release file is stripped (a static
# link of SDL2 and libav* carries their symbol tables, which double the download
# for nothing); the debug one is not.
#
# If you rebuilt the IMAGE (different base, different glibc), run `clean` first:
# CMake cannot see a toolchain change and will happily relink objects the old
# image compiled - the result then carries the OLD image's glibc floor, which is
# exactly the bug this script's floor check exists to catch (measured on v1: a
# bullseye rebuild on top of bookworm objects came out needing GLIBC_2.36).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

IMAGE=${PILOTS2_STATIC_IMAGE:-pilots2-static}

build_image() {
    podman build -f Containerfile.static -t "$IMAGE" "$ROOT"
}

require_podman() {
    command -v podman >/dev/null 2>&1 || {
        echo "error: podman not found - the static Linux build runs in the image" >&2
        echo "       from Containerfile.static (podman build -f Containerfile.static -t $IMAGE .)" >&2
        exit 1
    }
    podman image exists "$IMAGE" 2>/dev/null || build_image
}

build() {
    builddir=$1
    buildtype=$2
    stripit=$3
    podman run --rm -v "$ROOT:/w" -w /w "$IMAGE" sh -c "
        set -e
        cmake -S . -B '$builddir' \
            -DCMAKE_BUILD_TYPE=$buildtype \
            -DPILOTS2_STATIC_SDL2=ON \
            -DPILOTS2_STATIC_AV=ON \
            -DPILOTS2_STATIC_RUNTIME=ON \
        && cmake --build '$builddir' -j\$(nproc)
        echo '--- ldd:'
        ldd '$builddir/PILOTS2_RE' || true
        if ldd '$builddir/PILOTS2_RE' | grep -Eq 'lib(SDL2|avcodec|avformat|avutil|swscale|swresample|stdc\+\+|gcc_s)\.so'; then
            echo 'error: the binary still links SDL2/ffmpeg/libstdc++ dynamically' >&2
            exit 1
        fi
        echo '--- glibc floor:'
        objdump -T '$builddir/PILOTS2_RE' | grep -o 'GLIBC_[0-9.]*' | sort -Vu | tail -1
        too_new=\$(objdump -T '$builddir/PILOTS2_RE' | grep -o 'GLIBC_[0-9.]*' \
            | sed 's/^GLIBC_//' | sort -Vu \
            | awk -F. '\$1 > 2 || (\$1 == 2 && \$2 > 31)')
        # Внимание на кавычки: весь этот текст лежит внутри строки sh -c,
        # поэтому двойные кавычки здесь должны быть экранированы: неэкранированная
        # обрывает саму строку у outer-shell, inner sh получает обрезанный
        # скрипт и падает на 'end of file unexpected (expecting fi)', а strip
        # ниже просто не выполняется. Кавычки нельзя и в комментариях: они
        # закрывают строку ровно так же.
        if [ -n \"\$too_new\" ]; then
            echo \"error: needs glibc above 2.31: \$too_new\" >&2
            echo \"       the release promises Debian 11 / Ubuntu 20.04 - see Containerfile.static\" >&2
            exit 1
        fi
        # The release asset is stripped; the debug flavour keeps every symbol so
        # a crash dump can still name them. _DEBUG itself follows the config
        # (CMakeLists.txt defines it for $<CONFIG:Debug> only).
        if [ '$stripit' = yes ]; then
            strip --strip-all '$builddir/PILOTS2_RE'
        fi
        ls -l '$builddir/PILOTS2_RE'
    "
    echo "built: $ROOT/$builddir/PILOTS2_RE"
}

require_podman || exit 1

case ${1:-build} in
    build)
        build build-static Release yes
        ;;
    debug)
        build build-static-dbg Debug no
        ;;
    image)
        build_image
        ;;
    clean)
        rm -rf "$ROOT/build-static" "$ROOT/build-static-dbg"
        echo "removed build-static/ and build-static-dbg/"
        ;;
    *)
        echo "usage: $0 [build|debug|image|clean]" >&2
        exit 1
        ;;
esac
