# Twilight Princess HD port — process log (append-only)

Entries are only ever appended; earlier entries are never edited. Newest at the bottom.

## 2026-11-28 — Session 1: orientation

- Repo: `rickyegl/TPHDRecomp`.
  It is a verbatim copy of ZeldaWWHDRecomp at `ee0e94d7` (v0.5.3). The `decomp` submodule still points at
  `ZeldaWWHDDecomp/wwhd` (WW only; no TP HD decompilation exists, so the decomp build is out of scope).
- Decisions from the owner: toolchain via MSYS2 pacman; commit locally, never push;
  goal = full playable TP HD + rename wwhd -> tphd throughout.
- Game image: `ZeldaWWHDRecomp/game/Legend of Zelda, The - Twilight Princess HD (USA) (En,Fr,Es) (Rev 2).wua`
  (Cemu ZArchive; Rev 2 = latest update merged).
- Machine: Windows 11, 24 threads. C: nearly full (17 GB), D: 91 GB free, J: 524 GB free.
  No clang/cmake on PATH; VS 2022/18 present without clang. Installed a fresh MSYS2 CLANG64 toolchain
  and the clang64 toolchain (clang, lld, cmake, ninja, python+pycryptodome, vulkan, glslang, shaderc, sdl3,
  lz4, zlib, zstd).
- Architecture recap (from docs/how-it-works.md): `tools/recomp/recomp.py` translates every PPC function of the
  RPX into C (`build/gen/code_*.c`, `f_XXXXXXXX(Cpu*)`); guest memory at host `0x200000000000+ea`; Cafe OS HLE
  in `runtime/src/hle` + `threads.cpp`; GX2 reimplemented natively (`runtime/src/gx2`) with Metal/Vulkan
  backends (`runtime/src/gfx`) and Cemu's vendored Latte shader decompiler.
- Game coupling measured: hook lists `tools/recomp/hooks*.txt` (WW USA addresses), build identity in
  `tools/recomp/builds.py` (WW SHA-256/title id), 61 runtime files define `hook_XXXXXXXX`/`site_XXXXXXXX`
  (interp*, mods/, aspect, fonts, text, camera...). Generic parts: recompiler core (analyze/ppc2c), loader
  (core.cpp), threads, hle/, gx2/, gfx/, platform/.
- Plan: (1) extract TP HD RPX; (2) make the recompiler game-agnostic for TP (new build identity, empty TP hook
  lists) and fix whatever instructions/patterns TP's RPX adds; (3) build a runtime with all WW-specific layers
  compiled out; (4) fill HLE imports TP needs; (5) boot to title, then gameplay; (6) rename wwhd -> tphd.

## 2026-11-28 — Extraction and first recompile

- Extracted the .wua with a Python port of `tools/wudextract/zarchive.cpp` (scratch script, uses `zstandard`):
  4,488 files into `game/` (code/content/meta). The archive is one merged folder `0000000000000000_v0` that also
  holds a stray system title's `code/app.xml`, `code/cos.xml`, `meta/iconTex.tga`, `meta/meta.xml`
  (title 0005001010060000); those duplicates were skipped (first copy kept).
- Game: title `000500001019E500`, title_version 81 (0x51), sdk 21213. Executable `code/Zelda.rpx`,
  SHA-256 `28922198517578c9261ac0b0b04a586252033d3bbcf7980b79e37638775b12a9`.
- Imports: 342 (coreinit 154, gx2 99, nn_nfp 22, nn_olv 15, padscore 15, nn_save 8, vpad 8, sndcore2 6, ...).
  195 already have an HLE implementation in the WW runtime; 147 are missing (list in build/tp_imports.txt diff).
  Notably TP's audio uses only AXInitWithParams + AXRegisterDeviceFinalMixCallback (software mixer, no voices).
- `tools/recomp/builds.py`: canonical build is now TP HD USA v81. WW hook lists and EU/JP maps moved to
  `tools/recomp/ww_reference/` (not read); new empty `tools/recomp/hooks.txt`.
- `python tools/recomp/recomp.py game/code/Zelda.rpx build/gen`: 1m44s, 46,657 functions, 108 files, 402 MB C,
  334/342 imports used, only 6 unhandled `op=0` words. The recompiler core needed no change.
- Runtime coupling audit: 153 runtime files hard-code WW addresses through GC()/GD() (even ax.cpp writes
  GD(0x10170030) every audio frame). Strategy chosen: keep the runtime building, make every canonical WW address
  *invalid* for the TP build so GC()/GD() abort loudly (GC_OPTIONAL returns 0), add link stubs for WW guest
  functions the runtime references, then boot-iterate and progressively cut the WW layers.

## 2026-11-28 — Toolchain build + first HLE additions

- `tools/tphd_env.sh` puts MSYS2 `clang64/bin` on PATH (clang 23.1.6, cmake, ninja).
  `cmake -S . -B build/win -G Ninja -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_BUILD_TYPE=Release`
  configures (Vulkan + SDL3 host from MSYS2 packages).
- `ninja -C build/win gamecode -j6`: all 108 TP code files + table.c + imports.c compile with no error (2m13s).
- `builds.py`: TP canonical build gets code/data bounds FFFFFFFE..FFFFFFFF, so every WW address in the runtime is
  invalid (table.c now emits them).
- New HLE (TP imports the WW runtime lacked):
  - threads.cpp: OSSignalEventAll, OSInitSemaphore(Ex)/OSWaitSemaphore/OSTryWaitSemaphore/OSSignalSemaphore/
    OSGetSemaphoreCount, OSInitCond(Ex)/OSWaitCond/OSSignalCond, OSSetThreadPriority, OSIsThreadTerminated,
    OSDetachThread, OSCancelThread (logged), OSSuspendThread (self-suspend waits; others counted+logged),
    OSContinueThread, OSSwitchFiber(Ex), OSInitMessageQueueEx, OSCreateAlarmEx.
  - fs.cpp: FSReadFileWithPos, FSOpenFileAsync, FSCloseFileAsync, FSReadFileAsync, FSReadFileWithPosAsync,
    FSGetStatAsync (done at once; completion via callback or an FSAsyncResult OSMessage type 8 posted to the
    queue, result block kept at cmdblock+0xA00), FSGetAsyncResult, FSGetErrorCodeForViewer, SAVERemove,
    SAVERollbackQuota.
  - gx2/gx2_tphd.cpp (new): GX2SetDepthOnlyControl, GX2SetCullOnlyControl, GX2SetPolygonOffset (scales x16),
    GX2SetPrimitiveRestartIndex, misc params, GPU timeout, surface swizzle/format bits/compressed, and no-op
    stream-out/tessellation/AA/special-state/gamma/debug (non-default values logged).
    gx2_core.cpp: GX2SetClearDepth/Stencil, GX2CopySurfaceEx (whole level), GX2ConvertDepthBufferToTextureSurface
    (as a surface copy), GX2AllocateTilingApertureEx/GX2FreeTilingAperture (image handed out as-is, logged),
    gx2::swap_interval() for GX2GetSwapInterval.
  - hle/tphd_imports.cpp (new): misc coreinit (OSGetMemBound, locked cache LC*, MCP_GetSysProdSettings USA,
    register stubs, bspGetHardwareVersion...), sndcore2 -> snd_core forwarders (AXInitWithParams -> AXInit),
    zlib125 inflate on the host zlib (guest z_stream mirrored per call), KPAD/VPAD no-ops, ProcUIInitEx,
    SYSGetArguments, nn_act GetUuid, nn_olv offline, nn_nfp (amiibo) never detecting.

## 2026-11-28 (4) Link, boot 1-18: the logo and the title demo render

- Link: the runtime calls ~1100 WW game functions by name (f_XXXXXXXX, f_XXXXXXXX_orig) that do not exist in
  TP. recomp.py now writes build/gen/code_zzz_runtime_refs.c: a weak stub for every such name found in
  runtime/src and in tools/recomp/ww_reference/*hooks*.txt (ppc_unimplemented if one is ever called); names
  the TP code defines win. wwhd.exe links.
- Boot 1: static initializers (GD(0x101F84DC) in mods/) aborted on WW addresses. Now every canonical WW
  address is *poisoned* instead (guest_addr.h): it maps to 0xFFF00000 | low 20 bits, a window mem::init keeps
  PAGE_NOACCESS, so a WW layer that touches TP memory faults at a recognisable FFFxxxxx address. First few
  per file logged.
- Boot 2: "cannot load cking.rpx" -> runtime/src/game_id.h (kRpx Zelda.rpx, title id, names).
- Boot 3: TP runs ("ZeldaTP RELEASE build, version 10442"), threads, heaps, GX2Init; then OSPanic
  "TMGXSystem.cpp:152: Scan buffer alloc failed". TP builds its own page allocator over the range of the
  MEM1 and foreground base heaps (MEMHeapHead +0x18 heapStart, +0x1C heapEnd), which our heap heads left 0.
  Fixed: write_heap_head() in coreinit_mem.cpp. (tools/ppcdis.py now reads Zelda.rpx.)
- Boot 4-5: faults on poisoned addresses from WW layers: VPADRead's mods/story/settings chain, AX DSP guard
  and sound-player faders. game_id::kWwLayers = false gates them (kept compiled for now). erreula:
  ErrEulaSetVersion / PlayAppearSE / Jump added (dynamic exports).
- Boot 6-8: logo scene, then stage F_SP102 + Demo38_01 (title demo) load; the renderer met GX2 primitive
  0x11 (RECTS), unused by WW. Mapped to a triangle list for now (first half of each rectangle, logged once);
  TODO proper rect emulation (geometry stage or vertex replay).
- Boots 9-17 "hang": not a hang. MSYS2 `timeout` drops the caller's environment for a native program, so
  no WWHD_* debug variable (frame dumps, traces, watchdog) reached the game and nothing more was logged.
  tools/tphd_run.sh SECS LOG [VAR=v...] passes them through `env`. log_msg now flushes stderr per line.
  (lldb installed in MSYS2 clang64 for thread dumps: `lldb -p PID --batch -o "thread backtrace all"`.)
- Boot 18: frames dumped at 60/300/900: the Twilight Princess HD logo screen and the title demo (Link on
  Epona through Castle Town and Hyrule Field) render in Vulkan at 1920x1080, GamePad image too.
  Visible issues: TP's debug process bar (JUTProcBar) drawn at the bottom; a large black sharp-edged shape
  over Hyrule Field (some effect or the RECTS fallback); no "Press START" layer seen yet.

## 2026-11-28 (5) Process bar, title screen, menus

- A debug bar (CPU/GPU/heap meters, JUTProcBar) was drawn over every frame. TP's main entry (02AF1418)
  parses argv (--develop, --nodevelop, --noprint, --autotest=, --e3menu=0x, --gameheapsize=0x, ...) and then
  turns developmentMode (byte 1012B51C, initially -1) into 1 when no argument chose it; development mode
  shows the bar. cos.xml's argstr is only "Zelda.rpx", so what keeps the bar off on a retail console is still
  open (OSGetConsoleType: now the retail 0x03000050 instead of a CAT-DEV value, which only decides 02AF424C).
  The game's own --nodevelop is passed by default (game_id::kDefaultGuestArgs; WWHD_GUEST_ARGS overrides).
- Found with a new debug aid, WWHD_HW_WATCH=ADDR[:SIZE] (platform/hw_watch_win.cpp): a hardware write
  watchpoint in every thread (guest threads armed before they start) logging each writer's backtrace with
  game function names. lldb cannot run the game (it exits under the debugger), so this replaces watchpoints.
- Scripted input (WWHD_PRESS=from-to:bits in TV frames; TP runs at 30 fps) reaches the title screen
  ("PRESS START", logo over the castle demo), Choose a Quest Log, Enter Name, Enter Horse Name: all 2D layouts
  and fonts render.
- Boot 26 (240 s, A pressed every 300 frames): a new quest starts the opening at the Ordon spring (Rusl and
  Link); 3D scene, characters and dialogue boxes ("A Next") render; no crash, no unknown import.

## 2026-11-28 (6) Gameplay in Ordon, settings overlay, RECTS, rename start

- Boot 27 (A every 150 frames): past the opening into player control in Ordon Village at frame 9000 (Link,
  hearts, minimap, rupees, button HUD, an NPC with a talk marker). Then a crash: an Xbox controller was
  connected, the settings overlay opened (controller setup) and its Saves tab read the stage name at WW's
  address (ss::stage_name, poisoned). stage_name() is "" for TP until TP's own is known (in_gameplay false).
  All eight overlay tabs then opened in game (WWHD_TEST_OVERLAY=open:<tab>@2500) without a crash.
- Config/user folder: was %APPDATA%\WWHD (the Wind Waker port's). Now %APPDATA%\TPHD (~/.config/tphd,
  ~/Library/Application Support/TPHD). (%APPDATA%\WWHD was created by these test runs only: ModManager and
  shader-prebuild folders, made today.)
- Rename (user-visible part): program tphd.exe (CMake target still wwhd), Windows version info "Twilight
  Princess HD, native PC port", window title, message boxes, boot log line and settings.ini header from
  game_id::kName / kShortTitle. Not renamed: WWHD_* environment variables (~70k references; debug and test
  switches), internal identifiers, the WW setup/launcher, release CI and mod tooling (WW-only for now).
- GX2 RECTS emulated (gfx/vulkan/rects.{h,cpp}): RECTS draws carry their own topology value (kRectList),
  their pipeline is made at once with a geometry stage generated from the vertex shader's SPIR-V outputs
  (reflection: located outputs with flat/noperspective, gl_PointSize/ClipDistance), which emits the corner
  opposite the longest side, the other two, and the fourth (a + b - corner). geometryShader feature enabled.
  Without the feature: the old half-rectangle fallback. Seen: one vertex shader in a title-to-gameplay run.
- The black sharp-edged slab over Hyrule Field in the title demo (frame 900) remains: not RECTS.
- Audio: WWHD_AUDIO_DUMP of 400 s is non-silent throughout (peaks 2-8k/32k in the title and opening).
- New debug aid WWHD_MEM_FIND=TEXT@FRAME (hw_watch_win.cpp): guest addresses holding a string.
- Movement: scripted left stick (WWHD_STICK) runs Link through Ordon Woods; the user also played with an Xbox
  controller (movement fine). That controller's arrival had opened the overlay behind the earlier crash.
- TP's start stage name: 1014A5E8 (game_id::kStartStageName). Found with WWHD_MEM_FIND in .bss (1012F600+),
  two candidates told apart with WWHD_HW_WATCH and the game's own "stageName=%s" print (02AC270C passes
  r30 + 0x52A0, r30 = 10145348). ss::stage_name() reads it; ss::in_gameplay() stays false for TP (its users
  read WW save/player data). Save states are not ported: they run from the WW frame-interpolation hook and
  restore through WW actor addresses.


## 2026-11-28 (7) Title demo black slab fix (`FMT_4_4` / `RG4`), draw/shader trace aids

- Diagnosed the black sharp-edged slab over Hyrule Field in the title demo (`frame_900`):
  - Added env-gated Vulkan debug switches: `WWHD_VK_TRACE_DRAWS=FRAME` (logs per-draw shaders, primitive, blend/depth/target state, and tex0-3 bindings/samplers in `gfx/vulkan/draw.cpp`), `WWHD_VK_SKIP_PS=ID[,ID...]` (skips pixel shaders by `pipelineId`), and `WWHD_VK_DUMP_SHADERS=DIR` (writes translated GLSL to `DIR/<vs|ps>_<pipelineId>.glsl` in `gfx/vulkan/shaders.cpp`).
  - Bisected frame 900's 149 draws: skipping pixel shader `74e36f1d` cleared the slab (the composite pass reading draw 81's sun-occlusion / light-shaft buffer), and narrowing further isolated pixel shader `3165` (light-shaft draws 86-100).
  - Shader `3165`'s `tex1` is format `0x02` (`FMT_4_4`), and Cemu's `LatteTextureLoader.h` (`TextureDecoder_R4_G4_UNORM_*`) puts R in the low nibble (`v & 0xF`) and G in the high nibble (`v >> 4`). Our `Convert::RG4` in `gfx/vulkan/formats.cpp` and `gfx/formats.mm` had the nibbles swapped.
- Fixed `Convert::RG4` in both `gfx/vulkan/formats.cpp` and `gfx/formats.mm` (`dst[2*i+0] = ex4(v & 0xF); dst[2*i+1] = ex4(v >> 4);`).
- Rebuilt `tphd.exe` and dumped `run/frame_900.png` and `run/frame_900_drc.png`: the black slab is completely gone, replaced by golden sun shafts over Hyrule Field.


## 2026-11-28 (8) GX2 surface format/tiling fixes and end-to-end Ordon gameplay verification

- GX2 HLE fixes in `runtime/src/gx2/gx2_tphd.cpp` and `runtime/src/gx2/gx2_core.cpp`:
  - `GX2GetSurfaceFormatBits` (`gx2_tphd.cpp`): replaced the rough lookup with Cemu's exact `Latte::GetFormatBits(fmt)` logic (divided by 16 for compressed formats `Latte::IsCompressedFormat(fmt)`), fixing wrong bit widths for `R16_FLOAT` (`0x06`), `X24_8_32F` (`0x1C`), and `R16G16B16A16_FLOAT` (`0x20`).
  - `GX2SetSpecialState` (`gx2_tphd.cpp`): silenced per-frame log spam for `stateId == 2` (`FAST_CLEAR_HIZ`, ignored in Cemu too) while keeping once-logged diagnostics for other non-zero states.
  - `GX2CopySurfaceEx` (`gx2_core.cpp`): reads `numRects`, `srcRects`, and stack argument `dstPoints` and logs up to 16 times if a multi-rect or partial sub-rect copy is encountered.
  - `GX2AllocateTilingApertureEx` / `GX2FreeTilingAperture` (`gx2_core.cpp`): untiles non-depth uncompressed surfaces through `LatteAddrLib` into a reusable mutex-guarded guest buffer pool (supporting endian swaps `1/2/3`, freed on `GX2FreeTilingAperture`), and logs unique depth surfaces (`D24_S8_UNORM` `0011` `tile 4`) once before returning their base pointer without a per-frame CPU stall.
  - Rebuilt and checked `frame_900.png` + `frame_900_drc.png`: zero `GX2SetSpecialState` spam, clean golden sun shafts over Hyrule Field.
- End-to-end gameplay verification (`tphd.exe` under `WWHD_UNCAPPED=1` + scripted inputs):
  - Title/File Select (`F_SP102`) -> opening (`F_SP108`, `F_SP104`) -> Ordon Village (`F_SP103`) player control verified (`step3_ordon2.log`, TV + GamePad Minimap screenshots `frame_1950`, `frame_11000`, `frame_14500`); confirmed TP HD file select keeps `stageName=F_SP102`.
  - Verified Wii U menus (`step3_menu_probe.log`): D-Pad Down (`0x0100`) opens Collection (`Save Game` / `Options`); Plus (`0x0008`) pauses TV (`Look at the Wii U GamePad`) and opens Items grid on the GamePad.
  - Verified in-game Save & Reload (`step3_save1.log`, `step3_reload2.log`): saved Quest Log 1 (`Link / Ordon Village`) to `run/save/user/ZTP00.dat` (3,584 bytes, `dSv_save_c` size 3,576) and cleanly reloaded directly into Ordon Village (`F_SP103`) from the Quest Log menu.
  - Verified gameplay movement (`WWHD_STICK`) and stage transition (`step3_stage_nw2.log`): ran Link from Ordon Village (`F_SP103`) along the northwest trail into Ordon Woods (`F_SP104`, `dScnRoom_Create` + `Epona` minimap icon on GamePad); zero crashes, zero missing HLE errors, and zero `GX2CopySurfaceEx` partial-rect hits.



## 2026-11-28 (9) Twilight Princess HD UI, language detection, and quit prompt cleanup

- `runtime/src/game_languages.cpp`: added a TP HD `content/res/Msg*` directory scan (`msgjp`->0, `msgus`/`msguk`->1, `msgusfr`/`msgfr`->2, `msgde`->3, `msgit`->4, `msgussp`/`msgsp`->5) when `!game_id::kWwLayers`. Verified in `run/step4_saves.log`: `[config] game languages (USA): Japanese, English, French, German, Italian, Spanish` with the missing `content/Common/Pack` warning eliminated.
- `runtime/src/quit_prompt.h`, `runtime/src/gfx/quit_prompt.mm`, `runtime/src/savestate.h`, `runtime/src/savestate.cpp`: exported `ss::stage_name()` while keeping `ss::in_gameplay()` returning `false` for TP; updated quit prompt title to `"Quit Twilight Princess HD?"` and `gameplay_stage()` to `!stage.empty() && stage != "F_SP102"` when `!game_id::kWwLayers`.
- `runtime/src/main.cpp`, `runtime/src/overlay/overlay.cpp`, `runtime/src/overlay/controller_setup.h`, `runtime/src/overlay/controls_options.h`:
  - Skipped WW-only `editor_ui` / `randomizer_tab` registration and called `overlay::ext::hide_tab("mods")` for `!game_id::kWwLayers`; updated player-question fallback titles and Settings window title (`"Twilight Princess HD  -  Settings"`).
  - Gated WW-specific UI sections (save states, WW Graphics options such as 60/120/240 fps interpolation / Grass / FOV / Aspect / Stereo / Effects, Display `One screen` / `Screen (HUD)`, Controls `Jump` row and `Prompts`/`Camera`/`Gameplay` sub-tabs, and About ImGuizmo note) behind `game_id::kWwLayers`, leaving working TP controls intact (`Uncapped`, `Internal resolution`, `Dynamic resolution`, `HDR`, `Anisotropic filtering`, `FXAA`, `Shader compile`, `Audio`, `Controls > Bindings/Controller`, `Shortcuts`, `Language / About`).
  - Updated TP labels in `controller_setup.h` (`Transform / Wolf Sense`) and `controls_options.h`.
- Updated `CMakeLists.txt`, `runtime/tools/quit_prompt_test.cpp`, `runtime/tools/quit_menu_ui_test.cpp`, and `runtime/tools/controls_options_ui_test.cpp`.
- Verification:
  - `ctest --test-dir build/win -R "quit_prompt|quit_menu_ui|controls_options_ui|controller_setup"` passed 4/4 (`quit_prompt`, `quit_menu_ui`, `controls_options_ui`, `controller_setup`).
  - Captured and visually inspected all 5 Settings overlay tabs via `WWHD_DUMP_PRESENT=1` at frame 1920 (`run/step4_saves.png`, `run/step4_graphics.png`, `run/step4_display.png`, `run/step4_controls.png`, `run/step4_about.png`).


## 2026-11-28 (10) Rename wwhd to tphd across build, runtime, tools, and README

- Replaced `\bWWHD_` and `-DWWHD_` prefixes with `TPHD_` / `-DTPHD_` across `CMakeLists.txt`, `cmake/`, `runtime/src/`, `runtime/include/`, `runtime/tools/`, `runtime/guest/`, `tools/recomp/*.py`, `tools/wudextract/`, `tools/guestmod/`, `tools/tphd_env.sh`, and `tools/tphd_run.sh` (excluding `docs/`, `runtime/third_party/`, `decomp/`, `tools/recomp/ww_reference/`, `tools/rando/`, `tools/verify/`, and installer `WWHD-PROGRESS ` strings).
- Updated CMake project/targets/functions/test scripts (`project(tphd_recomp C CXX)`, `tphd`, `tphd-extract`, `tphd-setup`, `tphd_build_info`, `tphd_gcmodel`, `tphd_state_codecs`, `tphd_zstd`, `tphd_yaz0`, `tphd_windows_resources*`, `tphd_vk_smooth`, `tphd_decomp_*`, `tphd_pipeline_runtime_identity`, `runtime_error_test.cmake`, `crash_log_test.cmake`, `cmake/windows/app.rc.in`, `cmake/windows/console.manifest`).
- Updated runtime log paths and Vulkan application metadata (`captures/tphd.log`, `captures/tphd-previous.log` in `main.cpp`, `overlay/overlay.cpp`, `core.cpp`, `snan_count.cpp`; `pApplicationName = "TPHD Vulkan"` in `gfx/vulkan/backend.cpp`; usage text in `tools/wudextract/wwhd_extract.cpp`).
- Rewrote `README.md` for *The Legend of Zelda: Twilight Princess HD* (`TPHDRecomp`).
- Verification after in-place CMake reconfigure (`-- TPHD renderers: VULKAN`) and Ninja rebuild (`tphd`, `tphd-extract`, and test targets):
  - CTest: 6/6 TPHD/host tests passed (`controller_setup`, `quit_prompt`, `runtime_error_log`, `crash_log_module`, `quit_menu_ui`, `controls_options_ui`); WW-only `build_coverage` remains failing due to Wind Waker HD address-map/hook-hash assertions (`EU`, lowercase title ID regex, WW `hooks_sha256`).
  - End-to-end runtime verification with `TPHD_*` switches (`TPHD_UNCAPPED=1`, `TPHD_TEST_OVERLAY=open:about@1900`, `TPHD_DUMP_PRESENT=1` -> `run/step5_about.png`; and `TPHD_PRESS=...` reloading Quest Log 1 into Ordon Village `F_SP103` -> `run/frame_4900.png` + `run/frame_4900_drc.png`), confirming `captures/tphd.log`, `[config] game languages (USA): Japanese, English, French, German, Italian, Spanish`, and zero runtime errors.


## 2026-11-28 (11) Remove upstream Wind Waker HD decomp submodule

- Deinitialized and removed the inherited `decomp` git submodule (`ZeldaWWHDDecomp/wwhd`) and `.gitmodules`, plus local `.git/modules/decomp` metadata; `TPHDRecomp` uses static recompilation (`TPHD_DECOMP=OFF`) and does not yet have a Twilight Princess HD C++ decompilation repo.
- Kept the optional `TPHD_DECOMP` CMake/runtime scaffolding intact so a future TPHD decomp repository can be attached cleanly.


## 2026-11-28 (12) Windows release v0.1.0 (portable, setup builds the game from the player's dump)

- Release build as CI does it: pinned llvm-mingw 20260922 (tools/installer/toolchains.json), Vulkan headers 1.4.363,
  standalone CMake (MSYS2's CMake found MSYS2's own SDL3 headers), `-DTPHD_BUNDLED_DEPS=ON -DTPHD_SETUP_GUI=ON`,
  against placeholder game code (stubgen.py). Built in a git worktree at a neutral path so no local folder names
  end up in the objects; the packaged zip was scanned for user name, host name, local paths and e-mail: none.
- setup.py / launcher ported: TPHD title IDs, code/Zelda.rpx version 81; sources: a merged game folder, Cemu's
  game folder + update folder (combined into data/game), a .wua with game + update (extracted one over the
  other); a disc image alone is refused (version 0, no update). Saves COMMON.dat / ZTP*.dat. TPHD_ variables
  (the runtime reads only those since (10)). Code mods, shader preparation, model sweep, randomizer page and
  GameCube save import are off (Wind Waker only).
- Build fixes found on the way: WW EU/JP address-map tests gated on their map files; stubgen.py writes the weak
  runtime-reference stubs recomp.py writes; fs tests stub guest_call/OSSendMessage; threads.cpp reaches the
  hardware watch through a hook pointer (tests link threads.cpp alone).
- First install from the zip failed at the link: recomp.py found the runtime's guest references by scanning
  runtime/src, which a release does not ship. tools/recomp/runtime_refs.py now does that scan; package.py ships
  its result as tools/recomp/runtime_refs.txt for setup's translation.
- Verified from the unzipped release: tools/release/guard.py (609 files, no game code/files/keys); console setup
  with the bundled Python against the game folder (translate 71 s, compile 111 files, link); the installed
  data/bin/tphd.exe boots to the title demo (frames 900/1800: Hyrule Field, twilight wall); launcher --self-test
  exit 0. tools/installer/test_setup.py still asserts Wind Waker names/fixtures (31 failures, 8 errors): to port.
- Tag tphd-v0.1.0 (v0.1.0 is an inherited Wind Waker tag on the remote).
