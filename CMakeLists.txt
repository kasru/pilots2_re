# Build for the «Братья Пилоты 2» reconstruction (port line): Windows, Linux and
# the Nintendo Switch, one file.
# SRC/build-vs2022.bat is untouched and keeps working - it is the proven Windows
# baseline, and this Windows branch below deliberately mirrors its flags rather
# than inventing new ones (see the MSVC block).
#
# Flavours:
#
#   Windows (MSVC), the arch comes from the generator, NOT from a switch here:
#     cmake -S . -B build-win64 -A x64        -> PILOTS2_RE_x64.EXE
#     cmake -S . -B build-win32 -A Win32      -> PILOTS2_RE.EXE
#     cmake --build build-win64 --config Release
#   or under a vcvars prompt (Ninja picks cl.exe up from the environment):
#     cmake -S . -B build-win64 -G Ninja -DCMAKE_BUILD_TYPE=Release
#   CMAKE_SIZEOF_VOID_P is what selects SDL2's lib/x64 vs lib/x86, so both
#   generators need no separate code path - the target's pointer width is the
#   only thing that matters, and it is what SDL2.lib must match.
#
#   Linux (GCC), native x86_64 is the phase-2 target:
#     cmake -S . -B build64                   -> PILOTS2_RE (the LP64 layout
#                                             of the generated game-struct headers)
#     cmake -S . -B build32 -DPILOTS2_M32=ON  32-bit (-m32) - the byte-comparable
#                                             baseline; build it inside the
#                                             pilots-build container (the host
#                                             carries no i386 toolchain)
#   Run with CWD = the dir holding PILOTS2.EXE; the data and MOVIES2 resolve
#   against the CWD, the debug log next to the image.
#
#   Nintendo Switch (devkitA64), cross-compiled inside the devkitpro/devkita64
#   container - scripts/build_switch_podman.sh is the front door:
#     cmake -S . -B build-switch -DCMAKE_TOOLCHAIN_FILE=/opt/devkitpro/cmake/Switch.cmake \
#          -DPLATFORM_SWITCH=ON -DCMAKE_BUILD_TYPE=Release   -> PILOTS2_RE.nro
#   The Switch toolchain file sets CMAKE_SYSTEM_NAME=NintendoSwitch, which is what
#   selects Platform/NintendoSwitch.cmake and brings nx_create_nro() into scope for
#   the .nro step at the bottom. Debug = -DCMAKE_BUILD_TYPE=Debug (the _DEBUG
#   genex below), and it needs its own build dir: both flavours produce a file
#   named PILOTS2_RE.nro (the script calls the dir build-switch-dbg).
#
# Keeping the build dirs separate matters: SDL2 and libavcodec must come from
# the matching architecture, so a build dir is tied to one of them for good.
cmake_minimum_required(VERSION 3.16)

# Must be decided before project(): the Switch toolchain file sets
# CMAKE_SYSTEM_NAME=NintendoSwitch, which is what selects Platform/*.cmake and
# brings nx_generate_nacp / nx_create_nro into scope for the step at the bottom.
option(PLATFORM_SWITCH "Cross-compile the Nintendo Switch .nro (devkitA64/libnx)" OFF)

project(PILOTS2_RE C CXX)

if(MSVC)
  # ---- MSVC setup, mirroring SRC/build-vs2022.bat ----
  # The .bat stays the proven Windows baseline and keeps working; this block only
  # makes the CMake path produce the same image, so a CMake x64 exe can be handed
  # to the same tests (they look for PILOTS2_RE_x64.EXE, hence the OUTPUT_NAME set
  # further down).
  #
  # Static CRT: the .bat links /MT (and /MTd for debug), not CMake's default /MD,
  # so the exe carries no vcruntime/msvcp dependency - a rebuilt copy can be
  # dropped next to the game data anywhere.
  set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
  # CMake's own MSVC flags carry /W3 (CMAKE_C_FLAGS_INIT); the .bat builds at
  # /W4 /WX and the sources are clean there, so drop the default instead of
  # letting cl.exe warn about being overridden (D9025).
  string(REGEX REPLACE "/W[0-4]" "" CMAKE_C_FLAGS "${CMAKE_C_FLAGS}")
  # /utf-8: the sources are UTF-8 but the machine code page is not, and every
  # Cyrillic byte lives in a comment or a string - without it cl.exe reads them
  # as CP1251, which is both wrong and, for a byte pair that happens to look
  # like a comment terminator, not merely cosmetic. build-vs2022.bat passes the
  # same flag.
  add_compile_options(/W4 /WX /utf-8)
  add_compile_definitions(_CRT_SECURE_NO_WARNINGS)
endif()

if(NOT MSVC)
  # ---- GCC (Linux) ----
  # -fcommon: the decompiled code defines its globals tentatively in several
  # translation units (GCC's -fno-common default since 10 turns every one of
  # those into a duplicate-symbol link error against sources that must stay
  # byte-faithful). -fno-strict-aliasing: the game puns DWORD views over its
  # struct fields constantly; strict aliasing is exactly the assumption that
  # breaks. Mirrors the v1 port, where both flags earned their keep on the
  # first Linux build.
  add_compile_options(-fno-strict-aliasing -fcommon)
  # gnu17, not the compiler default. GCC 14+ defaults to C23, where `()` in a
  # declaration means "(void)" - and the decompiled code declares the engine's
  # callbacks with empty parameter lists and calls them with arguments. C17 keeps
  # the pre-C23 meaning of `()` as "unspecified parameters", which is what this
  # code was written against. Harmless on MSVC; this is where it starts to
  # matter.
  set(CMAKE_C_STANDARD 17)
  set(CMAKE_C_EXTENSIONS ON)
  # GCC 14 promoted -Wincompatible-pointer-types and -Wint-conversion from
  # warning to error-by-default. The decompiled code is full of deliberate
  # IDA-typedef puns; these are not bugs to fix, the sources have to stay
  # byte-faithful, so both go back to being visible warnings. A no-op on older
  # GCC. Diagnostics that point at a real portability gap (implicit function
  # declaration, return mismatch) are deliberately NOT demoted.
  add_compile_options(
    $<$<COMPILE_LANGUAGE:C>:-Wno-error=incompatible-pointer-types>
    $<$<COMPILE_LANGUAGE:C>:-Wno-error=int-conversion>
  )
  # -rdynamic: symbol names in crash backtraces (debug_log.h's handler is the
  # only diagnostics a headless box has). NOT on the Switch: it links a static
  # PIE through switch.specs, where exporting the dynamic symbol table is
  # neither supported nor useful - and there the crash channel is Atmosphere's
  # report anyway (scripts/decode_switch_crash.sh decodes it off the card).
  if(NOT PLATFORM_SWITCH)
    add_link_options(-rdynamic)
  endif()
endif()

# -fsigned-char: plain `char` in this code means the x86 char, which is SIGNED,
# and parts of the decompiled original leaned on that default rather than saying
# it. AArch64 (AAPCS64) makes plain char UNSIGNED by default - on the v1 port
# that turned one LZSS back-reference loop's `v13 >= 0` exit test into a
# tautology and the copy wrote ~26 MB past a 76-byte resource (Data Abort on the
# first unmapped page, both Switch configs). v2's own GmLzss_Unpack no longer
# has that loop shape (load.c counts with an int over uint8_t*), but the
# rest of the decompiled corpus was written against signed char and may lean on
# it again, so the flag stays a property of the build, not of one loop. MSVC and
# x86/x86-64 GCC already default to signed - a no-op on every baseline here,
# measured unchanged (x86check.ps1, datapath.sh). Guarded like v1's: MSVC has no
# such flag (/J would only make it unsigned).
if(NOT MSVC)
  add_compile_options(-fsigned-char)
endif()

option(PILOTS2_M32 "Build 32-bit (-m32) instead of native x86_64" OFF)
if(PILOTS2_M32)
  if(WIN32)
    # -m32 is a GCC driver flag; MSVC picks the arch from the generator instead
    # (-A Win32 vs -A x64). Passing it here would just reach cl.exe as an
    # unknown option.
    message(STATUS "PILOTS2_M32 is a GCC/Linux switch - on Windows pick the arch "
                   "with -A Win32 (or -A x64) instead; ignoring it")
  else()
    # pkg-config must pick the i386 .pc files (multiarch), not the amd64 host ones
    set(ENV{PKG_CONFIG_PATH}
        "/usr/lib/i386-linux-gnu/pkgconfig:/usr/lib/x86_64-linux-gnu/pkgconfig:/usr/share/pkgconfig:$ENV{PKG_CONFIG_PATH}")
    add_compile_options(-m32)
    add_link_options(-m32)
  endif()
endif()

# ---- Self-contained Linux release: static SDL2, ffmpeg, C++ runtime ----
# Non-Windows only. The release asset is meant to be one file, so a player does
# not have to install libSDL2-2.0.so.0 and the libav* stack before the game
# starts. The toolchain that builds those two archives is Containerfile.static,
# driven by scripts/build_linux_static_podman.sh. Everything else stays dynamic
# on purpose: glibc, and with it the X11/Wayland/ALSA/PulseAudio libraries SDL2
# links or dlopen()s at runtime - a fully static glibc cannot load drivers.
option(PILOTS2_STATIC_SDL2 "Link SDL2 statically (self-contained exe, non-Windows)" OFF)
# ffmpeg: the four libav* libraries come from their .a files, and whatever they
# need from outside ffmpeg (libm, pthread, zlib, ...) comes from
# `pkg-config --static --libs`. Every archive is pinned by path, never -lavcodec:
# the linker prefers a shared object sitting next to the archive, which is
# exactly what this option exists to avoid.
option(PILOTS2_STATIC_AV "Link ffmpeg (libav*) statically (self-contained exe, non-Windows)" OFF)
# libADLMIDI is C++, so libstdc++ and libgcc_s would otherwise be the last two
# dynamic entries in ldd; folding them in with -static-libgcc/-static-libstdc++
# leaves glibc plus the desktop libraries - the intended dependency set of the
# release asset. GCC/Clang only: MSVC links a static CRT (/MT) and the Switch
# toolchain links its runtime already, so those two say so and do nothing.
option(PILOTS2_STATIC_RUNTIME "Link libgcc/libstdc++ statically (GCC, non-Windows)" OFF)

if(PILOTS2_STATIC_RUNTIME)
  if(WIN32 OR PLATFORM_SWITCH)
    message(STATUS "PILOTS2_STATIC_RUNTIME: the platform links its runtime already, ignoring")
  else()
    add_link_options(-static-libgcc -static-libstdc++)
  endif()
endif()

# Where the game sources and the vendored third_party trees live. Defined before
# the Windows block below needs them (the icon check).
set(GAME_DIR ${CMAKE_CURRENT_SOURCE_DIR}/SRC)

# Версия проекта живёт в SRC/version.h: там же её читает rc.exe, когда собирает
# VERSIONINFO для Windows. CMake парсит этот же файл, чтобы версия везде была
# той же строкой, а не копией, про которую забыли, когда меняли оригинал.
file(STRINGS "${GAME_DIR}/version.h" _pilots_version_line REGEX "^#define PILOTS_VERSION[ ]+")
string(REGEX REPLACE "^#define PILOTS_VERSION[ ]+\"([^\"]+)\"" "\\1"
       PILOTS_VERSION "${_pilots_version_line}")
if(PILOTS_VERSION STREQUAL "")
  message(FATAL_ERROR "PILOTS2_RE: cannot read PILOTS_VERSION from SRC/version.h")
endif()
message(STATUS "PILOTS2_RE: version ${PILOTS_VERSION} (from SRC/version.h)")
set(THIRD_PARTY ${CMAKE_CURRENT_SOURCE_DIR}/third_party)

if(MSVC)
  # The icon is SRC/pilots2.rc -> pilots2.ico. Hosting it needs rc.exe from the
  # Windows SDK plus the RC language switched on. The Visual Studio generator
  # does that by itself; Ninja does not, so ask for it here - and only when the
  # icon is there, so a checkout that lost the file still configures and builds
  # (the exe then just ships without a custom icon, see the .rc).
  if(EXISTS "${GAME_DIR}/pilots2.ico")
    enable_language(RC)
  endif()
endif()

# Debug logging: DBG_* macros are the diagnostics channel. On MSVC _DEBUG has
# to follow the configuration's CRT, because debug_log.h does not only log:
# under _WIN32 its DbgLogInit calls _CrtSetReportMode(_CRT_ASSERT, 0) to stop
# the debug CRT firing assertion popups on invalid handles, and that function
# exists in the debug CRT only. Defining _DEBUG in a Release build therefore
# fails at link with LNK2019 _CrtSetReportMode, which is exactly what the first
# CMake attempt did. build-vs2022.bat never allows the combination either: its
# debug flavour is /Od /Zi /MTd /D_DEBUG and its release one /O2 /MT /DNDEBUG,
# so /D_DEBUG is always paired with the /MTd runtime. A generator expression
# keeps that pairing - the log appears in a Debug build, which is also what
# tests\windows\x86check.ps1 wants (it runs the debug image and greps
# <exe>_debug.log).
add_compile_definitions("$<$<CONFIG:Debug>:_DEBUG>")

if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Debug)
endif()

# The port file set (the .bat builds compile *.c, CMake lists explicitly).
# win32_shim.c and mci_ffmpeg.c are #ifndef _WIN32 down to the last line and
# switch_libnx.c is #ifdef __SWITCH__ all the way down: all three compile to
# empty translation units on Windows and are listed for symmetry - the same
# mechanism that lets the .bat build *.c without a per-platform list.
set(GAME_SOURCES
  ${GAME_DIR}/audio.c
  ${GAME_DIR}/data.c
  ${GAME_DIR}/frame.c
  ${GAME_DIR}/game.c
  ${GAME_DIR}/heap.c
  ${GAME_DIR}/host.c
  ${GAME_DIR}/load.c
  ${GAME_DIR}/mci_ffmpeg.c
  ${GAME_DIR}/movie.c
  ${GAME_DIR}/natives.c
  ${GAME_DIR}/objects.c
  ${GAME_DIR}/path.c
  ${GAME_DIR}/rules.c
  ${GAME_DIR}/save.c
  ${GAME_DIR}/sdl_backend.c
  ${GAME_DIR}/switch_libnx.c
  ${GAME_DIR}/text.c
  ${GAME_DIR}/version.c
  ${GAME_DIR}/vm.c
  ${GAME_DIR}/wave.c
  ${GAME_DIR}/win32_shim.c
)

add_executable(PILOTS2_RE ${GAME_SOURCES})
target_include_directories(PILOTS2_RE PRIVATE ${GAME_DIR})
if(NOT WIN32)
  # Fake <windows.h>/<mmsystem.h>/<io.h>/<vfw.h>/<intrin.h>/<crtdbg.h> -> win32_shim.h
  # ONLY off Windows: on Linux and the Switch these stand in for the SDK headers
  # the game sources still include verbatim. On Windows the real SDK headers are
  # what the .bat builds have always used, and adding this dir to the path would
  # shadow them - the fake windows.h has no HMIDIOUT, so gm.h's winmm globals
  # (g_hMidiOut, g_hWaveOut, WAVEHDR, ...) stop parsing on the first one.
  # (Linux/Switch phase; inert on Windows.)
  target_include_directories(PILOTS2_RE PRIVATE ${GAME_DIR}/winshim)
endif()

if(WIN32)
  # ---- SDL2 on Windows: the vendored dev tree, exactly as SRC/build-vs2022.bat ----
  # third_party/SDL2 carries headers plus one import lib per arch
  # (lib/x86/SDL2.lib, lib/x64/SDL2.lib). There is no pkg-config here and ffmpeg
  # is not wanted at all: mci_ffmpeg.c is `#ifndef _WIN32` down to its last line,
  # because video goes through the real MCI on Windows - so libavcodec/libavformat/
  # libavutil/libswscale, which the Linux and Switch builds will need for exactly
  # that file, must NOT be linked in or the exe would drag in four libs for a TU
  # that compiles to nothing.
  set(SDL2_ROOT ${THIRD_PARTY}/SDL2)
  if(CMAKE_SIZEOF_VOID_P EQUAL 8)
    set(SDL2_ARCH_DIR x64)
  else()
    set(SDL2_ARCH_DIR x86)
  endif()
  set(SDL2_LIB ${SDL2_ROOT}/lib/${SDL2_ARCH_DIR}/SDL2.lib)
  if(NOT EXISTS "${SDL2_LIB}")
    message(FATAL_ERROR "PILOTS2_RE: ${SDL2_LIB} not found - the ${SDL2_ARCH_DIR} SDL2 "
                        "import lib is required (got it from third_party/SDL2)")
  endif()
  # SYSTEM: SDL2's own headers are not our sources, so at /W4 /WX they must not
  # contribute a single warning (build-vs2022.bat passes /external:W0 for the same
  # reason).
  target_include_directories(PILOTS2_RE SYSTEM PRIVATE ${SDL2_ROOT}/include)
  # winmm is the midiOut + timeSetEvent + MCI half of the audio and video path
  # (the .bat links it too): on Windows midiOutShortMsg/timeSetEvent and the
  # cdaudio/avi MCI devices are the real winmm calls and the SDL-side synth is
  # compiled out by #ifndef _WIN32, so there is no libADLMIDI below.
  target_link_libraries(PILOTS2_RE PRIVATE ${SDL2_LIB} winmm)

  # The Windows exe entry is WinMain (host.c), so /SUBSYSTEM:WINDOWS.
  set_target_properties(PILOTS2_RE PROPERTIES WIN32_EXECUTABLE TRUE)
  # Same names as the .bat puts in out\x86 / out\x64, so the tests in tests\
  # (audio.ps1, clickskip.ps1, datapath.ps1, ...) run against a CMake build
  # without knowing where it came from: x86 -> PILOTS2_RE.EXE, x64 ->
  # PILOTS2_RE_x64.EXE. The build dir already keeps the two apart; the name is
  # what the process filter matches on.
  if(CMAKE_SIZEOF_VOID_P EQUAL 8)
    set_target_properties(PILOTS2_RE PROPERTIES OUTPUT_NAME PILOTS2_RE_x64)
    # The game stores addresses in 32-bit int and its static buffers must fit a
    # signed int32, so the 64-bit image is pinned below 2 GB with ASLR off -
    # exactly what build-vs2022.bat does for its x64 flavour. x86 needs neither
    # (the loader puts it there anyway), and the .bat passes nothing there either.
    target_link_options(PILOTS2_RE PRIVATE /BASE:0x10000000 /DYNAMICBASE:NO)
  else()
    set_target_properties(PILOTS2_RE PROPERTIES OUTPUT_NAME PILOTS2_RE)
  endif()

  # pilots2.rc несёт и иконку, и VERSIONINFO (цифры берутся из version.h), так
  # что он собирается всегда, а не только когда есть .ico: версия не должна
  # исчезать вместе с картинкой. PILOTS2_NO_ICON гасит одну ICON-строку, если
  # файла нет; PILOTS2_X64 делает OriginalFilename честным для x64-сборки — у
  # двух архитектур разные имена exe.
  #
  # rc.exe ищет .ico относительно своего CWD, а не .rc, поэтому SRC отдаём
  # явно — под Ninja рабочий каталог сборки.
  set(CMAKE_RC_FLAGS "${CMAKE_RC_FLAGS} /I\"${GAME_DIR}\"")
  if(CMAKE_SIZEOF_VOID_P EQUAL 8)
    set(CMAKE_RC_FLAGS "${CMAKE_RC_FLAGS} /DPILOTS2_X64")
  endif()
  if(NOT EXISTS "${GAME_DIR}/pilots2.ico")
    set(CMAKE_RC_FLAGS "${CMAKE_RC_FLAGS} /DPILOTS2_NO_ICON")
    message(STATUS "PILOTS2_RE: no SRC/pilots2.ico, the exe ships without its own icon "
                   "(only Explorer/Alt-Tab will notice; the game itself does not load it)")
  endif()
  target_sources(PILOTS2_RE PRIVATE ${GAME_DIR}/pilots2.rc)

  # SDL2.dll next to the exe: both arches ship the same DLL name, and each build
  # dir gets its own copy so the x86 and x64 outputs stay independently runnable.
  add_custom_command(POST_BUILD TARGET PILOTS2_RE COMMAND ${CMAKE_COMMAND} -E copy_if_different
                     "${SDL2_ROOT}/lib/${SDL2_ARCH_DIR}/SDL2.dll" "$<TARGET_FILE_DIR:PILOTS2_RE>")
  message(STATUS "PILOTS2_RE: SDL2 from ${SDL2_ROOT}/lib/${SDL2_ARCH_DIR} "
                 "(${CMAKE_SIZEOF_VOID_P}-byte pointers)")
else()
  # ---- SDL2 and ffmpeg via pkg-config (Linux and the Switch) ----
  # The same SDL2 the port layer is written against. On the Switch both this and
  # the AV libraries come out of the devkitA64 image's portlibs (switch-sdl2,
  # switch-ffmpeg), and FindPkgConfig runs the toolchain's aarch64-none-elf-pkg-
  # config because the toolchain file pointed it there - the same two lines serve
  # both platforms. ffmpeg's four libraries are needed by exactly one TU,
  # mci_ffmpeg.c, which on Windows is #ifndef _WIN32 down to its last line - there
  # they must NOT be linked (the WIN32 block above links none), here the AVI
  # playback has no other backend. switch-ffmpeg matters for one more reason: it
  # contains ff_msrle_decoder, and MS RLE is what the game's own AVI files use.
  find_package(PkgConfig REQUIRED)
  pkg_check_modules(SDL2 REQUIRED IMPORTED_TARGET sdl2)
  pkg_check_modules(AV REQUIRED IMPORTED_TARGET libavcodec libavformat libavutil libswscale)

  if(PILOTS2_STATIC_SDL2 OR PILOTS2_STATIC_AV)
    # Headers and -D flags come from pkg-config either way; only the linking
    # differs. Taking them from the imported targets would drag their
    # INTERFACE_LINK_LIBRARIES (-lSDL2, -lavcodec) onto the link line, which is
    # precisely what the archive paths below have to avoid.
    target_compile_options(PILOTS2_RE PRIVATE ${SDL2_CFLAGS_OTHER} ${AV_CFLAGS_OTHER})
    target_include_directories(PILOTS2_RE SYSTEM PRIVATE ${SDL2_INCLUDE_DIRS} ${AV_INCLUDE_DIRS})

    set(PILOTS2_LINK_LIBS "")

    if(PILOTS2_STATIC_SDL2)
      # Explicit archive, not -lSDL2: the linker prefers a shared object sitting
      # next to libSDL2.a, which is what this option exists to avoid. The .a is
      # also how the arch is pinned - a multi-arch SDL2 would silently pick a
      # slice of its own.
      set(SDL2_STATIC_LIB ${SDL2_LIBDIR}/libSDL2.a)
      if(NOT EXISTS "${SDL2_STATIC_LIB}")
        message(FATAL_ERROR "PILOTS2_RE: ${SDL2_STATIC_LIB} not found - "
                            "PILOTS2_STATIC_SDL2 needs an SDL2 built with static libs")
      endif()
      # Everything a static SDL2 references but that -lSDL2 would have carried
      # via the shared object's own NEEDED entries (X11, Wayland, ALSA, pulse,
      # ...). This is `Libs.private` from sdl2.pc - the list SDL2 itself
      # declares - minus the -lSDL2 we just pinned by path.
      execute_process(COMMAND pkg-config --static --libs sdl2
                      OUTPUT_VARIABLE SDL2_PRIVATE_LIBS
                      OUTPUT_STRIP_TRAILING_WHITESPACE)
      separate_arguments(SDL2_PRIVATE_LIBS_LIST UNIX_COMMAND "${SDL2_PRIVATE_LIBS}")
      list(REMOVE_ITEM SDL2_PRIVATE_LIBS_LIST -lSDL2)
      list(APPEND PILOTS2_LINK_LIBS ${SDL2_STATIC_LIB} ${SDL2_PRIVATE_LIBS_LIST})
      message(STATUS "PILOTS2_RE: static SDL2 ${SDL2_STATIC_LIB}")
    endif()

    if(PILOTS2_STATIC_AV)
      # Every archive pinned by path, in dependency order: avformat -> avcodec
      # -> swscale/swresample -> avutil. The directory comes from each module's
      # own .pc (`libdir`), not from AV_LIBDIR: pkg_check_modules only fills
      # <prefix>_LIBDIR for a single-module query and leaves it empty for the
      # four-module AV one.
      foreach(av_lib avformat avcodec swscale swresample avutil)
        execute_process(COMMAND pkg-config --variable=libdir lib${av_lib}
                        OUTPUT_VARIABLE av_libdir
                        OUTPUT_STRIP_TRAILING_WHITESPACE)
        set(av_archive "${av_libdir}/lib${av_lib}.a")
        if(NOT EXISTS "${av_archive}")
          message(FATAL_ERROR "PILOTS2_RE: ${av_archive} not found - "
                              "PILOTS2_STATIC_AV needs an ffmpeg built with static libs")
        endif()
        list(APPEND PILOTS2_LINK_LIBS "${av_archive}")
        if(NOT av_libdir_reported)
          set(av_libdir_reported "${av_libdir}")
        endif()
      endforeach()
      # Whatever those archives need from outside ffmpeg (libm, pthread, zlib,
      # ...) is what Libs.private declares. The -lav*/-lsw* tokens are dropped
      # because they would re-open the shared objects the paths above avoid.
      execute_process(COMMAND pkg-config --static --libs libavcodec libavformat libavutil libswscale
                      OUTPUT_VARIABLE AV_PRIVATE_LIBS
                      OUTPUT_STRIP_TRAILING_WHITESPACE)
      separate_arguments(AV_PRIVATE_LIBS_LIST UNIX_COMMAND "${AV_PRIVATE_LIBS}")
      set(AV_EXTERNAL_LIBS "")
      foreach(flag IN LISTS AV_PRIVATE_LIBS_LIST)
        if(NOT flag MATCHES "^-l(av|sw)")
          list(APPEND AV_EXTERNAL_LIBS "${flag}")
        endif()
      endforeach()
      list(APPEND PILOTS2_LINK_LIBS ${AV_EXTERNAL_LIBS})
      message(STATUS "PILOTS2_RE: static ffmpeg from ${av_libdir_reported}")
    endif()

    # The half that was not asked to be static links the usual way, straight
    # from `pkg-config --libs`. An imported target cannot be used there when
    # the other half is static - PkgConfig::SDL2 would put -lSDL2 back on the
    # line next to the archive that is supposed to replace it.
    if(NOT PILOTS2_STATIC_SDL2)
      execute_process(COMMAND pkg-config --libs sdl2
                      OUTPUT_VARIABLE SDL2_LINK_FLAGS
                      OUTPUT_STRIP_TRAILING_WHITESPACE)
      separate_arguments(SDL2_LINK_FLAGS_LIST UNIX_COMMAND "${SDL2_LINK_FLAGS}")
      list(APPEND PILOTS2_LINK_LIBS ${SDL2_LINK_FLAGS_LIST})
    endif()
    if(NOT PILOTS2_STATIC_AV)
      execute_process(COMMAND pkg-config --libs libavcodec libavformat libavutil libswscale
                      OUTPUT_VARIABLE AV_LINK_FLAGS
                      OUTPUT_STRIP_TRAILING_WHITESPACE)
      separate_arguments(AV_LINK_FLAGS_LIST UNIX_COMMAND "${AV_LINK_FLAGS}")
      list(APPEND PILOTS2_LINK_LIBS ${AV_LINK_FLAGS_LIST})
    endif()
    list(APPEND PILOTS2_LINK_LIBS m)
    target_link_libraries(PILOTS2_RE PRIVATE ${PILOTS2_LINK_LIBS})
  else()
    target_link_libraries(PILOTS2_RE PRIVATE PkgConfig::SDL2 PkgConfig::AV m)
  endif()
endif()

if(WIN32)
  if(CMAKE_SIZEOF_VOID_P EQUAL 8)
    message(STATUS "PILOTS2_RE: Windows x64, build dir ${CMAKE_BINARY_DIR}")
  else()
    message(STATUS "PILOTS2_RE: Windows x86, build dir ${CMAKE_BINARY_DIR}")
  endif()
  message(STATUS "PILOTS2_RE: debug log in the Debug config, run the exe from a dir "
                 "holding the original PILOTS2.EXE (the engine opens .\\PILOTS2.EXE next to its own image)")
elseif(PLATFORM_SWITCH)
  message(STATUS "PILOTS2_RE: Nintendo Switch (aarch64), build dir ${CMAKE_BINARY_DIR}")
  message(STATUS "PILOTS2_RE: game data goes to sdmc:/switch/pilots2, the debug log lands "
                 "next to the .nro (libnx chdir's to it), _DEBUG follows CMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}")
else()
  message(STATUS "PILOTS2_RE: native ${CMAKE_SYSTEM_PROCESSOR}, build dir ${CMAKE_BINARY_DIR}")
  message(STATUS "PILOTS2_RE: run with the game data in reach - PILOTS2.EXE and MOVIES2 "
                 "(the debug log goes next to the image)")
endif()

# ---- libADLMIDI: the OPL3 synth under midiOut (the music) ----
# NOT built on Windows: there midiOutShortMsg/timeSetEvent are real winmm calls
# (build-vs2022.bat links winmm), SdlMidi_* is #ifndef _WIN32, and sdl_backend.c
# does not even include adlmidi.h - so the whole library, and the GCC-only -O2 it
# is compiled with below, is Linux and Switch only - on Windows midiOutShortMsg/
# timeSetEvent are real winmm calls and the SDL-side synth is #ifndef _WIN32.
if(NOT WIN32)
# Source list and defines as the v1 port builds them (libADLMIDI tag v0.1): the
# sequencer and every emulator except Nuked/DOSBox are compiled out - the game
# feeds realtime events through midiOutShortMsg and renders with adl_generate,
# so no sequencer path ever runs.
set(ADLMIDI_OPTS
  ADLMIDI_DISABLE_MIDI_SEQUENCER
  BWMIDI_DISABLE_XMI_SUPPORT
  ADLMIDI_DISABLE_OPAL_EMULATOR
  ADLMIDI_DISABLE_JAVA_EMULATOR
  ADLMIDI_DISABLE_ESFMU_EMULATOR
  ADLMIDI_DISABLE_MAME_OPL2_EMULATOR
  ADLMIDI_DISABLE_YMFM_EMULATOR)

set(ADLMIDI_CXX_SOURCES
  ${THIRD_PARTY}/libADLMIDI/src/adlmidi.cpp
  ${THIRD_PARTY}/libADLMIDI/src/adlmidi_load.cpp
  ${THIRD_PARTY}/libADLMIDI/src/adlmidi_midiplay.cpp
  ${THIRD_PARTY}/libADLMIDI/src/adlmidi_opl3.cpp
  ${THIRD_PARTY}/libADLMIDI/src/adlmidi_private.cpp
  ${THIRD_PARTY}/libADLMIDI/src/inst_db.cpp
  ${THIRD_PARTY}/libADLMIDI/src/chips/dosbox_opl2.cpp
  ${THIRD_PARTY}/libADLMIDI/src/chips/dosbox_opl3.cpp
  ${THIRD_PARTY}/libADLMIDI/src/chips/dosbox/dbopl.cpp
  ${THIRD_PARTY}/libADLMIDI/src/chips/nuked_opl3.cpp
  ${THIRD_PARTY}/libADLMIDI/src/chips/nuked_opl3_fast.cpp
  ${THIRD_PARTY}/libADLMIDI/src/chips/nuked_opl2.cpp
  ${THIRD_PARTY}/libADLMIDI/src/chips/nuked_cqm.cpp)

set(ADLMIDI_C_SOURCES
  ${THIRD_PARTY}/libADLMIDI/src/wopl/wopl_file.c
  ${THIRD_PARTY}/libADLMIDI/src/models/model_ail.c
  ${THIRD_PARTY}/libADLMIDI/src/models/model_apogee.c
  ${THIRD_PARTY}/libADLMIDI/src/models/model_dmx.c
  ${THIRD_PARTY}/libADLMIDI/src/models/model_generic.c
  ${THIRD_PARTY}/libADLMIDI/src/models/model_hmi_sos.c
  ${THIRD_PARTY}/libADLMIDI/src/models/model_msadlib.c
  ${THIRD_PARTY}/libADLMIDI/src/models/model_oconnell.c
  ${THIRD_PARTY}/libADLMIDI/src/models/model_win9x.c
  ${THIRD_PARTY}/libADLMIDI/src/chips/nuked/nukedopl3.c
  ${THIRD_PARTY}/libADLMIDI/src/chips/nuked_fast/nukedopl3_fast.c
  ${THIRD_PARTY}/libADLMIDI/src/chips/nuked/nukedopl2.c
  ${THIRD_PARTY}/libADLMIDI/src/chips/nuked_cqm/cqm.c)

add_library(adlmidi STATIC ${ADLMIDI_CXX_SOURCES} ${ADLMIDI_C_SOURCES})
target_include_directories(adlmidi PUBLIC ${THIRD_PARTY}/libADLMIDI/include)
target_compile_definitions(adlmidi PRIVATE ${ADLMIDI_OPTS})
# The lib stays optimized in a Debug game build too (the game gets -O0 there):
# Nuked OPL3 is cycle-accurate and this is audio rendered on a 10 ms timer - an
# unoptimized debug build is where music would start underrunning while
# everything else looks fine.
target_compile_options(adlmidi PRIVATE -O2)

target_link_libraries(PILOTS2_RE PRIVATE adlmidi)
endif() # NOT WIN32

# ---- Nintendo Switch: wrap the ELF into PILOTS2_RE.nro ----
# nx_create_nro / nx_generate_nacp come from devkitPro's
# cmake/Platform/NintendoSwitch.cmake, which CMake loads as the platform file
# once the toolchain has set CMAKE_SYSTEM_NAME=NintendoSwitch. elf2nro wants an
# ELF, a NACP and an icon; the icon has to be an uncompressed 128x128 8bpp BMP,
# because it is copied into the .nro verbatim and hbmenu draws it as-is.
#
# assets/switch_icon.bmp is that icon, committed in the tree - a .nro carries its
# icon inside the file it ships, so it cannot be produced from the user's own
# copy at build time. The art is this project's own: v1's propeller in a ring
# with a red "2" badge in the lower-right corner, drawn by
# scripts/make_icons.ps1 - the same script rewrites SRC/pilots2.ico and
# assets/store_icon.png, so the three stay one picture. It replaced the CD's
# AUTORUN.ICO the first import had carried, which is not redistributed.
#
# Missing asset degrades to devkitPro's default icon rather than failing the
# build, exactly like the Windows icon does.
if(PLATFORM_SWITCH)
  set(SWITCH_ICON "${CMAKE_CURRENT_SOURCE_DIR}/assets/switch_icon.bmp")
  if(EXISTS "${SWITCH_ICON}")
    set(SWITCH_ICON_ARGS ICON "${SWITCH_ICON}")
  else()
    set(SWITCH_ICON_ARGS "")
    message(WARNING "PILOTS2_RE: no assets/switch_icon.bmp, using devkitPro's default icon")
  endif()

  nx_generate_nacp(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/PILOTS2_RE.nacp"
                   NAME    "Pilots 2"
                   AUTHOR  "pilots2_re reconstruction"
                   VERSION "${PILOTS_VERSION}")
  nx_create_nro(PILOTS2_RE NACP "${CMAKE_CURRENT_BINARY_DIR}/PILOTS2_RE.nacp" ${SWITCH_ICON_ARGS})
  message(STATUS "PILOTS2_RE: nro target PILOTS2_RE_nro -> ${CMAKE_CURRENT_BINARY_DIR}/PILOTS2_RE.nro")
  message(STATUS "PILOTS2_RE: nro icon ${SWITCH_ICON_ARGS}")
endif()
