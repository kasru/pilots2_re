# Сторонние библиотеки

Код самого порта распространяется по MIT (`LICENSE`). Готовые сборки в релизах содержат ещё и
сторонние библиотеки — вот они и их лицензии.

| Библиотека | Лицензия | Где в сборке |
|---|---|---|
| [SDL2](https://github.com/libsdl-org/SDL) 2.26.5 | zlib | вшита в `PILOTS2_RE` (Linux) и в `PILOTS2_RE.nro` (Switch); на Windows едет рядом как `SDL2.dll` (лежит в `third_party/SDL2`) |
| [libADLMIDI](https://github.com/Wohlstand/libADLMIDI) | LGPL-2.1+ (часть банков — GPL-3.0+) | вшита в Linux и Switch: там это единственный синтезатор музыки. На Windows библиотека не собирается — музыка идёт через winmm midiOut |
| [FFmpeg](https://ffmpeg.org): 5.1.x на Linux (libavcodec 59.37.100), 7.1 на Switch (пакет `switch-ffmpeg`) | LGPL-2.1+ | вшита в Linux и Switch: проигрывание AVI |
| [libnx](https://switchbrew.github.io/libnx), devkitPro | MIT / zlib | только `PILOTS2_RE.nro` |

LGPL-требование «возможность заменить библиотеку» выполняется исходниками: сам код порта целиком
лежит в этом репозитории, а библиотеки подключает сборка — на Windows это `third_party/SDL2`,
на Linux системные пакеты дистрибутива (`libsdl2-dev` и libav-пакеты), на Switch пакеты devkitPro
из образа `devkitpro/devkita64` (`switch-sdl2`, `switch-ffmpeg`, см. `scripts/build_switch_podman.sh`).
Какая библиотека попадает в сборку и как именно подключается, закреплено в `CMakeLists.txt`.

Игра и её данные — `PILOTS.EXE` (первая часть) и `PILOTS2.EXE`, фильмы, графика, звук — в репозиторий
и релизы не входят: нужна своя копия. Права на игру принадлежат Gamos, Студии «Пилот» и 1C; проект
с ними не связан.
