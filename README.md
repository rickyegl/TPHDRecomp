# The Legend of Zelda: Twilight Princess HD — native port (`TPHDRecomp`)

Static PowerPC-to-C recompilation and native PC runtime for *The Legend of Zelda: Twilight Princess HD*, built on the [ZeldaWWHDRecomp](https://github.com/ZeldaWWHDRecomp/ZeldaWWHDRecomp) runtime and recompiler architecture with the [Cemu](https://github.com/cemu-project/Cemu) Latte/GX2 reference layer.

## Legal notice

This repository contains **no game assets, keys, or Nintendo game code**. You must supply your own legally dumped copy of *The Legend of Zelda: Twilight Princess HD* (**USA Rev 2 / title version 81**, title ID `000500001019E500`, `code/Zelda.rpx`) to generate the recompiled C sources locally and run the port.

## Status (Windows / Vulkan / SDL3)

Currently verified end-to-end on Windows (`tphd.exe` built with MSYS2 CLANG64):

- **Boot, menus & languages**: Title / File Select (`F_SP102`), opening sequence (`F_SP108`, `F_SP104`), Wii U Collection menu (`Save Game` / `Options` via D-Pad Down), GamePad Items grid + TV pause notice (`Plus`), and automatic detection of all 6 USA disc languages from `content/res/Msg*` (Japanese, English, French, German, Italian, Spanish).
- **Gameplay & saves**: Ordon Village (`F_SP103`) and Ordon Woods (`F_SP104`) stage transitions, Link movement, and Quest Log saving / reloading (`ZTP00.dat`).
- **Rendering & UI**: Vulkan renderer (`1x`–`3x` internal resolution, dynamic resolution, scRGB HDR, anisotropic filtering, FXAA, smooth/sharp/integer scaling, GamePad separate window / PiP / Off-TV toggle), SDL3 keyboard + gamepad input with rebinding, `F10` screenshots, and the Settings overlay (`Esc` / `F1` / `Home` / hold `Select`).
- **Not yet ported**: Save states, `60`/`120`/`240` fps frame interpolation (runs at native 30 fps unless `TPHD_UNCAPPED=1` is used for debug), and Wind Waker HD mods, world editor, and randomizer tabs (hidden automatically at runtime).

## Install (Windows x86-64 release)

1. Download `TwilightPrincessHD-<version>-windows-x86_64.zip` from Releases and unzip it to a short folder such as `C:\Games\TwilightPrincessHD`.
2. Start **`Twilight Princess HD.exe`** and select your dumped **USA Rev 2** (title version `81`) copy of *Twilight Princess HD* with its final update: the game's folder with the update merged in (`code/Zelda.rpx`, `content/`, `meta/`), Cemu's game folder (`mlc01/usr/title/00050000/1019e500`) with the update installed, or a Cemu `.wua` archive with the game and its update. A disc image alone holds the game without the update and is not enough.
3. First-run setup translates and builds `tphd.exe` locally inside the folder's `data/` directory (everything stays portable in that folder; hold `Shift` on launch or run with `--setup` to repair or change the game later).

## Requirements & building from source (Windows / MSYS2 CLANG64)

1. Extract your dumped USA Rev 2 copy of *Twilight Princess HD* into `game/` at the repository root so it contains:
   - `game/code/Zelda.rpx`
   - `game/content/...`
   - `game/meta/...`

   Alternatively, extract a `.wud`, `.wux`, or `.wua` image using `tphd-extract` once built.

2. Put MSYS2 `CLANG64` first on `PATH` (in MSYS2 / Git Bash; if running from Git Bash with MSYS2 installed outside `C:\msys64`, set `MSYS2_ROOT=/path/to/msys64` first):

   ```bash
   . tools/tphd_env.sh
   ```

3. Recompile `Zelda.rpx` to C under `build/gen/` (stays local on your machine):

   ```bash
   python3 tools/recomp/recomp.py game/code/Zelda.rpx build/gen
   ```

4. Configure and build `tphd.exe` (and `tphd-extract.exe`) with CMake, Ninja, and Clang:

   ```bash
   cmake -S . -B build/win -G Ninja -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_BUILD_TYPE=Release
   cmake --build build/win --target tphd tphd-extract -j
   ```

5. Run unit and UI tests via CTest:

   ```bash
   ctest --test-dir build/win -R "quit_prompt|quit_menu_ui|controls_options_ui|controller_setup" --output-on-failure
   ```

## Running & environment switches

Run directly from a working directory (`run/`):

```bash
./build/win/tphd.exe --game ./game --save ./save
```

Or use the helper script from the repository root (`tools/tphd_run.sh <seconds> <log> [VAR=value ...]`):

```bash
bash tools/tphd_run.sh 30 run.log
```

Common `TPHD_*` environment switches:

- `TPHD_UNCAPPED=1`: disable the 30 fps frame limiter (runs faster for debugging/testing).
- `TPHD_USER_DIR=<dir>`: override the user config/screenshots directory.
- `TPHD_CONTROLS=<file>`: override the `controls.json` bindings file path.
- `TPHD_LOG_FILE=1` (on by default when the `Log file` advanced setting is enabled): writes `captures/tphd.log` and preserves the previous run as `captures/tphd-previous.log`.
- `TPHD_DUMP_FRAMES=100,300` (`TPHD_DUMP_PRESENT=1` for composed window + overlay): write `frame_<n>.png`, `frame_<n>_drc.png`, and `frame_<n>_present.png`.
- `TPHD_EXIT_AT_FRAME=<n>`: exit automatically after TV frame `n`.
- `TPHD_PRESS=<from>-<to>:<hex>,...` / `TPHD_STICK=<from>-<to>:<lx>,<ly>,...`: scripted VPAD input ranges by frame.
- `TPHD_TEST_OVERLAY=open[:<tab>][@<frame>]`: open the Settings overlay (`saves`, `graphics`, `display`, `audio`, `controls`, `about`) at TV frame `<frame>`.

## Controls & Settings

- Press `Esc` or `F1` on keyboard (or press `Home` / hold `Select` on a controller) to open/close the Settings overlay.
- Press `F10` in game to save a PNG screenshot to `<user data>/screenshots`.
- Crash diagnostics are written automatically to `captures/crash-*.log`.

## License

This project's source code is licensed under the **Mozilla Public License 2.0** (see [`LICENSE`](LICENSE)). Vendored third-party components keep their own licenses; the game itself remains Nintendo's property and is not distributed with this project.

## Credits

- Based on [ZeldaWWHDRecomp](https://github.com/ZeldaWWHDRecomp/ZeldaWWHDRecomp) (static PowerPC recompiler, native Cafe OS runtime, Dear ImGui settings overlay, Vulkan renderer, and SDL3 host).
- GPU address library, Latte format/surface logic, and shader decompiler reference components from [Cemu](https://github.com/cemu-project/Cemu) (MPL-2.0, `runtime/third_party/cemu/LICENSE.txt`).
- Third-party libraries: [SDL3](https://github.com/libsdl-org/SDL), [Vulkan](https://www.khronos.org/vulkan/) & [glslang](https://github.com/KhronosGroup/glslang), [Dear ImGui](https://github.com/ocornut/imgui) (MIT), [{fmt}](https://github.com/fmtlib/fmt) (MIT), [zstd](https://github.com/facebook/zstd) (BSD-3-Clause), and [metal-cpp](https://developer.apple.com/metal/cpp/) (Apache-2.0).
