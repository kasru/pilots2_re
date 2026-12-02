# Build for the «Братья Пилоты 2» reconstruction (port line). Today it drives
# Windows only (x86/x64, the arch comes from the generator); the Linux and the
# Nintendo Switch branches come with their own phases, so nothing in this file
# claims to build what cannot build yet.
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
# Keeping the build dirs separate matters: SDL2 must come from the matching
# architecture, so a build dir is tied to one of them for good.
cmake_minimum_required(VERSION 3.16)

project(PILOTS2_RE C)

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

# gnu17, not the compiler default. GCC 14+ defaults to C23, where `()` in a
# declaration means "(void)" - and the decompiled code declares the engine's
# callbacks with empty parameter lists and calls them with arguments. C17 keeps
# the pre-C23 meaning of `()` as "unspecified parameters", which is what this
# code was written against. (Harmless on MSVC; kept for when the Linux branch
# of this file lands.)
set(CMAKE_C_STANDARD 17)
set(CMAKE_C_EXTENSIONS ON)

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
endif()

if(WIN32)
  if(CMAKE_SIZEOF_VOID_P EQUAL 8)
    message(STATUS "PILOTS2_RE: Windows x64, build dir ${CMAKE_BINARY_DIR}")
  else()
    message(STATUS "PILOTS2_RE: Windows x86, build dir ${CMAKE_BINARY_DIR}")
  endif()
  message(STATUS "PILOTS2_RE: run the exe from a dir holding the original PILOTS2.EXE "
                 "(the engine opens .\\PILOTS2.EXE next to its own image)")
else()
  message(FATAL_ERROR "PILOTS2_RE: this CMake file builds Windows today; the Linux and "
                      "Nintendo Switch branches land with their own phases")
endif()
