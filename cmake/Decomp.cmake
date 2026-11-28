# Decomp build (TPHD_DECOMP=ON, docs/decomp-build.md): the game functions of the decompilation (the
# `decomp` submodule) are compiled and linked into the game, and run in place of the recompiled code.
#
# tphd_decomp_configure(): run at configure time, before the game code library is set up.
#   tools/decomp_build/gen.py writes the function list, the runtime glue (hooks.cpp) and the unit list
#   (units.cmake) into ${CMAKE_BINARY_DIR}/decomp, with the decompilation's GameCube-style sources
#   rewritten by its autoglue.py (decomp/glued) and the model data headers made from your game by its
#   assets.py (decomp/include/assets; game data, kept in the build directory), and GEN_DIR is checked: it must be recompiled with
#   that list (recomp.py --decomp-hooks), which it records as GEN_DIR/decomp_hooks.txt.
# tphd_decomp_link(target): every game unit becomes one object file: its sources compiled with hidden
#   visibility and merged with `ld -r`, which turns hidden symbols into local ones. Units then never see
#   each other's classes, inline helpers or gabi state, as in the decompilation's verification harness,
#   where each unit is its own program. On Android (ELF) ld.lld's `ld -r` keeps hidden symbols global, so
#   llvm-objcopy --localize-hidden then makes them local (the merged object's COMDAT groups are dropped
#   with them: each unit keeps its own copy of an inline function, as with ld64). These objects, the runtime part (runtime/src/decomp) and
#   hooks.cpp go into the target.
set(TPHD_DECOMP_DIR "${CMAKE_SOURCE_DIR}/decomp" CACHE PATH "decomp build: the decompilation (git submodule decomp)")
set(TPHD_DECOMP_GAME "${CMAKE_SOURCE_DIR}/game" CACHE PATH
    "decomp build: your own copy of the game (USA; the folder with code/cking.rpx), read for the model data and the source glue")
set(TPHD_DECOMP_OUT "${CMAKE_BINARY_DIR}/decomp")
# The release's part of the decomp build (tools/release/package.py --decomp-build; setup builds the decomp
# version on the player's machine, docs/decomp-build.md): the runtime compiled for the decomp build, without
# the game units and without reading the game. The generated hooks.cpp is replaced by an empty table
# (tools/decomp_build/hooks_none.cpp, which setup replaces with its own hooks and units); the object library
# tphd_decomp_flags (never built) records in compile_commands.json how setup compiles a game unit.
option(TPHD_DECOMP_THINLTO "decomp build: ThinLTO inside each game unit (experimental)" OFF)
# Fast mode (2026-11-06, decomp build level 1): speed only. Verifier isolation of the call path, save-state compatibility
# and guest-mod hooking are dropped (the game must still play as the normal build); units stay isolated (ld -r, hidden
# symbols local), but a register-exact function is exported by address (extern "C" wwhd_ne_XXXXXXXX, native_rules.py
# --fast) and a call from another unit binds to it at link time (gabi.h GABI_FAST_NE). Forces the level-1 switches it
# builds on (below); TPHD_DECOMP_FAST_LTO: ThinLTO inside each unit (as TPHD_DECOMP_THINLTO, also on Android).
option(TPHD_DECOMP_FAST "decomp build: fast mode (calls between units bound by address; no isolation, no full states)" OFF)
option(TPHD_DECOMP_FAST_LTO "decomp build: fast mode with ThinLTO inside each game unit" ON)
# Fast mode, unit isolation in the IR (tools/decomp_build/unit_ir.py: llvm-link of the unit's bitcode, hidden definitions
# internal) instead of `ld -r` + hidden -> local. TPHD_DECOMP_FAST_UNIT_IR: each unit still optimised alone (native
# object; the baseline of the next one, e.g. for a toolchain without `ld -r` such as ld64.lld); TPHD_DECOMP_FAST_WHOLE_LTO
# (implies it): the units stay ThinLTO bitcode and the final link optimises across them (cross-unit inlining through
# the exported wwhd_ne_* entries). Needs llvm-link / llvm-dis / llvm-as of the compiler's LLVM (the NDK's on Android); on
# macOS without them (Xcode, Command Line Tools) the compiler's own libLTO does the same link and internalisation
# (unit_ir.py --liblto) and the final link is Apple ld's ThinLTO.
option(TPHD_DECOMP_FAST_UNIT_IR "decomp build, fast mode: units isolated in the IR (unit_ir.py), each optimised alone" OFF)
# TPHD_DECOMP_FAST_WHOLE_LTO: ON / OFF force it; AUTO (default, lead/user decision 2026-11-07, phone -1.69 ms per logic
# pass): ON when the building machine has at least TPHD_DECOMP_FAST_WHOLE_LTO_MIN_RAM_GB of memory (the final link peaks
# at ~5.5 GB on Android, ~3.4 GB on macOS; a phone building for itself usually has less) and the compiler's LLVM tools
# are there (llvm-link, or on macOS the compiler's libLTO), else the per-unit link; one configure line says which and why.
set(TPHD_DECOMP_FAST_WHOLE_LTO "AUTO" CACHE STRING "decomp build, fast mode: ThinLTO across all game units at the final link (AUTO / ON / OFF)")
set_property(CACHE TPHD_DECOMP_FAST_WHOLE_LTO PROPERTY STRINGS AUTO ON OFF)
set(TPHD_DECOMP_FAST_WHOLE_LTO_MIN_RAM_GB "12" CACHE STRING "decomp build, fast mode: memory (GB) TPHD_DECOMP_FAST_WHOLE_LTO=AUTO needs for the whole-image link")
set(TPHD_DECOMP_FAST_LTO_JOBS "8" CACHE STRING "decomp build, fast mode: ThinLTO backend jobs of the final link (TPHD_DECOMP_FAST_WHOLE_LTO)")
option(TPHD_DECOMP_RUNTIME_ONLY "decomp build: the runtime only, for packaging (no units, no game)" OFF)

# Decomp build only: compiles through ccache when it is installed (TPHD_DECOMP_CCACHE, default ON when found; the
# environment variable of that name, 0 or 1, sets the default). Configure rewrites generated files with the same content
# after a change elsewhere, and other build directories compile the same units: ccache answers those from its cache.
# CCACHE_BASEDIR is the common parent of the source tree, the decompilation and this build directory (absolute paths
# below it are hashed as relative ones, so build directories laid out alike share hits); CCACHE_NOHASHDIR keeps the
# working directory out of the hash. An explicit CMAKE_<LANG>_COMPILER_LAUNCHER wins. The normal build is not affected.
if(TPHD_DECOMP)
  find_program(TPHD_CCACHE_PROGRAM ccache)
  set(ccache_default OFF)
  if(TPHD_CCACHE_PROGRAM)
    set(ccache_default ON)
  endif()
  if(DEFINED ENV{TPHD_DECOMP_CCACHE})
    set(ccache_default "$ENV{TPHD_DECOMP_CCACHE}")
  endif()
  option(TPHD_DECOMP_CCACHE "decomp build: compile through ccache (default ON when ccache is installed)" ${ccache_default})
  # TPHD_DECOMP_CCACHE_BASEDIR: CCACHE_BASEDIR as given (android/build_native.sh STABLE_SRC=1: the folder of the stable
  # source links, the same for every worktree it builds); empty: the common parent described above
  set(TPHD_DECOMP_CCACHE_BASEDIR "" CACHE PATH "decomp build: CCACHE_BASEDIR (empty: the common parent of the source tree, the decompilation and the build directory)")
  if(TPHD_DECOMP_CCACHE AND TPHD_CCACHE_PROGRAM AND NOT CMAKE_CXX_COMPILER_LAUNCHER AND NOT CMAKE_C_COMPILER_LAUNCHER)
    get_filename_component(base "${CMAKE_SOURCE_DIR}" REALPATH)
    foreach(p "${CMAKE_BINARY_DIR}" "${TPHD_DECOMP_DIR}")
      get_filename_component(p "${p}" REALPATH)
      string(FIND "${p}/" "${base}/" at)
      while(NOT at EQUAL 0 AND NOT base STREQUAL "/")
        get_filename_component(base "${base}" DIRECTORY)
        string(FIND "${p}/" "${base}/" at)
      endwhile()
    endforeach()
    if(TPHD_DECOMP_CCACHE_BASEDIR)
      set(base "${TPHD_DECOMP_CCACHE_BASEDIR}")
    endif()
    set(launcher "${CMAKE_COMMAND}" -E env "CCACHE_BASEDIR=${base}" CCACHE_NOHASHDIR=1 "${TPHD_CCACHE_PROGRAM}")
    set(CMAKE_C_COMPILER_LAUNCHER ${launcher})
    set(CMAKE_CXX_COMPILER_LAUNCHER ${launcher})
    message(STATUS "decomp build: compiling through ccache (${TPHD_CCACHE_PROGRAM}, base ${base}; -DTPHD_DECOMP_CCACHE=OFF: without)")
  endif()
endif()

function(tphd_decomp_configure)
  if(NOT APPLE AND NOT ANDROID AND NOT TPHD_DECOMP_RUNTIME_ONLY)
    # the unit isolation needs ld64's `ld -r` (hidden -> local), or on Android ld.lld -r + llvm-objcopy
    # --localize-hidden (tphd_decomp_link); other platforms need their own step. The release's runtime-only part
    # (TPHD_DECOMP_RUNTIME_ONLY) builds everywhere: on Linux and Windows setup isolates the units itself
    # (tools/installer/decomp_platform.py: ld.lld -r + tools/decomp_build/elf_localize.py, or unit_ir.py --libllvm)
    message(FATAL_ERROR "TPHD_DECOMP: the decomp build is available on macOS and Android only so far "
                        "(elsewhere: -DTPHD_DECOMP_RUNTIME_ONLY=ON, the release's part for setup's decomp version)")
  endif()
  if(NOT EXISTS "${TPHD_DECOMP_DIR}/tools/verify/include/gabi.h")
    message(FATAL_ERROR "TPHD_DECOMP: no decompilation in ${TPHD_DECOMP_DIR}; run: git submodule update --init decomp")
  endif()
  find_package(Python3 REQUIRED COMPONENTS Interpreter)
  # fast mode: the functions the runtime hooks run their decompiled bodies behind the hook (gen.py --hooked-bodies;
  # TPHD_DECOMP_FAST_HOOKED=OFF keeps them recompiled as in the default decomp build)
  option(TPHD_DECOMP_FAST_HOOKED "decomp build, fast mode: runtime-hooked functions run decompiled behind their hook" ON)
  # fast mode: calls by constant address outside the ext stubs (the headers' gabi::call<R>(0xADDR, ...) wrappers and the
  # sources' own) written as gabi::hcall, which binds a register-exact callee of another unit at link time as lcall does
  # (gen.py --hcall: OUT/hinc, native_rules.py --hcall; TPHD_DECOMP_FAST_HCALL=OFF: as before)
  option(TPHD_DECOMP_FAST_HCALL "decomp build, fast mode: header calls by constant address bound at link time" ON)
  set(gen_extra)
  if(TPHD_DECOMP_FAST AND TPHD_DECOMP_FAST_HOOKED)
    list(APPEND gen_extra --hooked-bodies)
  endif()
  if(TPHD_DECOMP_FAST AND TPHD_DECOMP_FAST_HCALL)
    list(APPEND gen_extra --hcall)
  endif()
  # fast mode with code mods (game code translated with recomp.py --mod-hooks): the game functions the code mods hook,
  # one hex address per line (setup: the code-mod build's list; TPHD_DECOMP_MOD_HOOKS_PROBE=FILE on a decomp build
  # writes it). They are never entered natively (gen.py --guest-hooks, native_rules.py callee=guest), so their callers
  # take the guest call where the mod's check is; empty (default): none, the build as before
  set(TPHD_DECOMP_GUEST_HOOKS "" CACHE FILEPATH "decomp build, fast mode: the game functions code mods hook (gen.py --guest-hooks)")
  if(TPHD_DECOMP_FAST AND TPHD_DECOMP_GUEST_HOOKS)
    list(APPEND gen_extra --guest-hooks "${TPHD_DECOMP_GUEST_HOOKS}")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${TPHD_DECOMP_GUEST_HOOKS}")
  endif()
  # fast mode: call_ptr / tail_ptr (function pointers, vtables) keep their last target's native entry per call site
  # (gen.py --ptr-ic, gabi.h GABI_PTR_IC) instead of probing the address table on every call
  option(TPHD_DECOMP_FAST_PTR_IC "decomp build, fast mode: per-call-site cache of call_ptr / tail_ptr targets" ON)
  if(TPHD_DECOMP_FAST AND TPHD_DECOMP_FAST_PTR_IC)
    list(APPEND gen_extra --ptr-ic)
  endif()
  # ... with the last two targets per site (gabi.h GABI_PTR_IC2; for sites whose target alternates)
  option(TPHD_DECOMP_FAST_PTR_IC2 "decomp build, fast mode: two cached call_ptr / tail_ptr targets per call site" OFF)
  # ... with the native entry itself in the site's word (no table read on a hit) and a small per-shape front cache
  # before the address table on a miss (gabi.h GABI_PTR_FRONT; sites whose target changes on most calls, e.g.
  # fpcMtd_Method for every actor's method, missed into the ~4 MB table each time). Same entries and guest calls
  option(TPHD_DECOMP_FAST_PTR_FRONT "decomp build, fast mode: call_ptr site cache holds the native entry, front cache on a miss" ON)
  # ... and gabi::call by address / call_ptr outside the site caches check that front cache before the address table
  # (gabi.h GABI_CALL_FRONT; they probed the ~4 MB table on every call). TPHD_DECOMP_FAST_PTR_FRONT=0 /
  # TPHD_DECOMP_FAST_CALL_FRONT=0 at run time: the table on every lookup, as before
  option(TPHD_DECOMP_FAST_CALL_FRONT "decomp build, fast mode: gabi::call by address checks a front cache before the address table" ON)
  # fast mode: gabi::call by address to a host runtime root or GHS libm function the runtime enters directly
  # (hostrt_fast_direct: their f_X, or sqrtf's bit-exact port) sets up the guest state do_call_g and gmem_call give it and
  # calls that function itself (gabi.h GABI_HOSTRT_DIRECT): no call_g / do_call_g / gmem_call / switch on the way.
  # TPHD_DECOMP_FAST_HOSTRT_DIRECT=0 at run time: the guest call as before
  option(TPHD_DECOMP_FAST_HOSTRT_DIRECT "decomp build, fast mode: gabi::call to directly entered host runtime / libm functions without the guest call path" ON)
  # fast mode: gabi::Local / FrameLocal with one thread-block lookup, one r1 read and the slot zeroed inline (gabi.h
  # GABI_FAST_LOCAL; the runtime's TPHD_DECOMP_FAST_LOCAL=0, or TPHD_NATIVE_LOCALS=1, keeps the general form)
  option(TPHD_DECOMP_FAST_LOCAL "decomp build, fast mode: lean gabi::Local / FrameLocal construction" ON)
  # fast mode: the source's guest_str / guest_addr calls with one cache entry per call site, no thread-local access
  # (gabi.h GABI_FAST_STR; the runtime's TPHD_DECOMP_FAST_STR=0 keeps guest_str's per-thread cache)
  option(TPHD_DECOMP_FAST_STR "decomp build, fast mode: per-call-site cache of host string literals' guest copies" ON)
  # fast mode, statistics only (Mac): gabi.h counts the fast/general Local constructions and guest_str site hits/misses
  # (GABI_FAST_COUNT); the runtime appends "logic_steps local_fast local_general str_hit str_miss" every second to the
  # file TPHD_DECOMP_FAST_COUNT names
  option(TPHD_DECOMP_FAST_COUNT "decomp build, fast mode: Local / guest_str counters (statistics, not for play)" OFF)
  # fast mode: A3 (an under-declared ext line keeps the calls of its source's functions guest calls) only where a caller
  # may depend on the registers left out: a source whose under-declared lines are all shim callees (decl_lint class d,
  # parameters the original never reads) keeps caller=ok (native_rules.py --a3-fn, gabi.h GABI_A3_FN, NativeInfo bit 19;
  # TPHD_DECOMP_FAST_A3_FN=0 at run time: those bodies' calls are guest calls again); OFF: every such source as before
  option(TPHD_DECOMP_FAST_A3_FN "decomp build, fast mode: A3 decl only for sources a caller may depend on" ON)
  # fast mode: an ext line declaring a result its callee's definition never sets makes the bodies that call that stub
  # keep guest calls (native_rules.py --a3-stub: result_stub_callers, by unit), not every function of the ext line's
  # source. OFF: the whole source, as before
  option(TPHD_DECOMP_FAST_A3_STUB "decomp build, fast mode: A3 from result stubs for their callers, not the ext line's source" ON)
  # fast mode: a call through a pointer that passes more registers than its target's definition takes uses the target's
  # native entry too (gabi.h GABI_PTR_SUB; a target that is not register-exact gets the guest registers as the guest call
  # gives them; TPHD_DECOMP_FAST_PTR_SUB=0 at run time: equal shapes only); OFF: equal shapes only, as before
  option(TPHD_DECOMP_FAST_PTR_SUB "decomp build, fast mode: pointer calls to targets that take fewer registers natively" ON)
  # fast mode: leaf bodies (register-exact, no call of any kind in the original or the body, no Local / frame / Cpu access /
  # string literal: native_rules.py --leaf) keep no call state on a native entry (gabi.h GABI_LEAF, NativeInfo bit 20;
  # TPHD_DECOMP_FAST_LEAF=0 at run time: the full scope); _CHECK (diagnostics): the state is poisoned for the body
  # instead and any use traps
  option(TPHD_DECOMP_FAST_LEAF "decomp build, fast mode: leaf bodies keep no call state" ON)
  option(TPHD_DECOMP_FAST_LEAF_CHECK "decomp build, fast mode: trap on any use of call state in a leaf body (diagnostics)" OFF)
  # diagnostics build only: native entries counted per decompiled function (gabi.h GABI_NSTATS; TPHD_DECOMP_FAST_NSTATS=PATH)
  option(TPHD_DECOMP_FAST_NSTATS "decomp build, fast mode: count native entries per function (diagnostics, not for release)" OFF)
  # diagnostics build only: native_enter_ok's checks (depth, caller_ok, the callee's native byte, each pointer argument's
  # guest window) counted per callee with every refusal by caller (gabi.h GABI_CHECKCOUNT; TPHD_DECOMP_FAST_CHECKCOUNT=PATH,
  # written every TPHD_DECOMP_FAST_CHECKCOUNT_EVERY seconds and at exit)
  option(TPHD_DECOMP_FAST_CHECKCOUNT "decomp build, fast mode: count native-entry checks and refusals (diagnostics, not for release)" OFF)
  # fast mode: a nested native call between decompiled bodies skips the callee's native byte and, unless its caller may
  # pass pointers outside the guest window (native_rules.py --unbased, NativeInfo bit 21) or the argument is a char /
  # void / function pointer, the per-argument window check (gabi.h GABI_NOCHECK; both never refused in the 2026-11-09
  # check counts). caller_ok and the compile-time checks stay. TPHD_DECOMP_FAST_NOCHECK=0 at run time: every check again
  option(TPHD_DECOMP_FAST_NOCHECK "decomp build, fast mode: fewer native-entry checks on calls between decompiled bodies" ON)
  # fast mode: the guest halves of gabi::call / call_ptr / lcall and a body's own guest call (TPHD_GLUE_FUNC's, taken
  # when native_enter_ok refuses a nested call) out of line, one function per target / shape, the body's own one cold
  # (gabi.h GABI_COLD_FALLBACK): no ArgPack on a body's stack (no stack-protector canary for it), smaller hot code; the
  # same registers, r1, LR and guest calls. Code layout only, so no run-time switch (OFF: the inline forms, as before)
  option(TPHD_DECOMP_FAST_COLD_FALLBACK "decomp build, fast mode: guest call paths out of line (no ArgPack in hot bodies)" ON)
  # fast mode: a body looks gabi's thread block up once and passes it on to everything that runs in it (its scope,
  # frame, Locals, guest and native calls, and the bodies and ext stubs inlined into it) instead of a table lookup per
  # use (gabi.h GABI_PASS_TS: the unchanged lookup out of line in unit 0, declared const so the compiler keeps one
  # answer per function). The table, its order and its miss path stay as they are. Code only, so no run-time switch
  option(TPHD_DECOMP_FAST_PASS_TS "decomp build, fast mode: one thread-block lookup per function, passed on (needs TP_CACHE)" ON)
  # fast mode: sead::CriticalSection's OSLockMutex / OSUnlockMutex / OSTryLockMutex from decompiled code straight to
  # the host mutex: gabi::call's HLE branch calls the imports' direct host entries (gabi.h GABI_FAST_MUTEX; r3, pc and
  # result as the HLE path leaves them) and the host mutex is found through a lock-free address cache instead of the
  # process-wide table lock (runtime/src/addr_cache.h). Same objects, owner, recursion count and wait order.
  # Run-time off switch: TPHD_DECOMP_FAST_MUTEX=0 (the HLE path; the cache stays)
  option(TPHD_DECOMP_FAST_MUTEX "decomp build, fast mode: OS mutex imports straight to the host mutex (lock-free lookup)" ON)
  # fast mode: a native entry of a body that is not register-exact (its NativeScope puts the arguments into the guest
  # registers, places r1 and hands the result back in the result registers) sets no LR / pc (decomp_native_lr), as a
  # register-exact entry does (LEAN_ENTRY), and does that register work inline instead of in the cold enter_regs /
  # exit_regs / native_args_slow (gabi.h GABI_NX_LEAN). The body's own guest calls get their LR by call site as before.
  # No run-time switch (OFF: as before)
  option(TPHD_DECOMP_FAST_NX_LEAN "decomp build, fast mode: non-register-exact native entries without LR / pc, inline" ON)
  # native draw packets (the port's native renderer; runtime/src/gx2/native_draw.h, native_pass.h): the decompiled
  # draw sites hand the render thread one packet per pass and an instance per draw (decomp: port_native_draw.h,
  # GABI_NATIVE_DRAW) instead of register writes plus a draw, and describe their passes. ON by default in fast mode;
  # OFF builds exactly as before. Run-time switches of an ON build (native_draw.h): packets, multi-draw batches, pass
  # descriptions and pass trust on unless TPHD_NATIVE_DRAW=0 / _MDI=0 / TPHD_NATIVE_PASS=0 / _PASS_TRUST=0; the J3D
  # material cache only with TPHD_NATIVE_DRAW_J3D=1
  option(TPHD_NATIVE_DRAW "decomp build, fast mode: native draw packets and pass descriptions (the native renderer)" ON)
  # native draw packets, shader-rewrite batches (native_draw.h): the run-time default of TPHD_NATIVE_DRAW_BATCH in an
  # ON build (packets on). ON: batches unless TPHD_NATIVE_DRAW_BATCH=0; OFF: only with TPHD_NATIVE_DRAW_BATCH=1
  option(TPHD_NATIVE_DRAW_BATCH "decomp build, fast mode: native draw packets' shader-rewrite batches on by default" ON)
  # fast mode: AutoFrame's frame of a function that is not frame-exact (the place-only "nostore" frame: FrameCtx fields,
  # no prologue stores) set inline in the body instead of in the out-of-line AutoFrame::enter (gabi.h GABI_AF_INLINE);
  # frame-exact functions keep enter(). The same FrameCtx; no run-time switch (OFF: as before)
  option(TPHD_DECOMP_FAST_AF_INLINE "decomp build, fast mode: AutoFrame's place-only frame inline" ON)
  # fast mode: a leaf body (TPHD_DECOMP_FAST_LEAF, NativeInfo bit 20: small, no calls) is inlined into its native-entry
  # thunk (gabi.h GABI_THUNK_INL: NEntryT run_inl), so a call through a function pointer, by address or from another
  # unit runs one function instead of thunk + body. Same conversions and body; the body keeps its own copy for its other
  # callers. No run-time switch (OFF: as before)
  option(TPHD_DECOMP_FAST_THUNK_INL "decomp build, fast mode: leaf bodies inlined into their native-entry thunks" ON)
  # fast mode: a leaf whose game unit has no caller=guest and no unbased function, and that takes no char / void /
  # function pointer, keeps none of TPHD_GLUE_FUNC's glue: no thread-block lookup, refusal check, scope or depth count
  # (native_rules.py --bare, NativeInfo bit 22; gabi.h GABI_LEAF_BARE). Its native entry is the argument conversion and
  # the body. A leaf keeps no call state anyway; in its unit no caller is ever refused, and a caller in another unit
  # checks caller_ok before it takes the native entry. Needs LEAF, PASS_TS and NOCHECK; the run-time diagnostics
  # TPHD_DECOMP_FAST_LEAF=0 / _NOCHECK=0 do not reach bare leaves. No run-time switch
  # (OFF: as before; ON by default since the 2026-11-12 phone pairs)
  option(TPHD_DECOMP_FAST_LEAF_BARE "decomp build, fast mode: leaves without call glue (bare leaves)" ON)
  # fast mode, with TPHD_DECOMP_FAST_LEAF_BARE: a bare leaf that no line of its unit's sources or their headers calls by
  # name (native_rules.py --bare-entry, NativeInfo bit 23; gabi.h GABI_BARE_ENTRY) is bare even with a char / void /
  # function pointer parameter: every call enters it through its native entry, which rebuilds each pointer from a guest
  # address, or from guest code, so the parameter's guest-window check always passes (e.g. cM3d_Cross_AabCyl). No
  # run-time switch (OFF: as before; ON by default since the 2026-11-12 phone pairs)
  option(TPHD_DECOMP_FAST_BARE_ENTRY "decomp build, fast mode: bare leaves with pointer parameters entered only through their native entry" ON)
  # fast mode: the stack-argument guest calls in hot paths as native calls (cM3d_InclusionCheckPosIn3PosBox2d from the
  # c_m3d triangle tests, EnvLight::setLight_palno_get from setLight_bg / setLight_actor): native_rules.py --stackarg
  # makes each such callee native for these calls only (NativeInfo bit 24: no wwhd_ne_ export, no runtime entry), gen.py
  # --stackarg writes its do_call sites as gabi::do_call_sa, and gabi.h GABI_STACKARG calls it natively with r1 and the
  # stack words placed and stored exactly as do_call does (the callee reads and writes them at the same addresses), its
  # result in r3; like every register-exact native entry no LR / pc. No run-time switch
  # (OFF: as before; ON by default since the 2026-11-12 phone pairs)
  option(TPHD_DECOMP_FAST_STACKARG "decomp build, fast mode: stack-argument calls to their readers as native calls" ON)
  # fast mode: a lazy accessor's native entry (kankyo_getEnvlight) returns the object's guest address straight away once
  # its guard word is set, which is what the body returns then, without the body's scope (native_rules.py --accessor
  # checks the body's form and finds the guard and the object; gabi.h GABI_FAST_ACCESSOR, AccEntry). The guest entry and
  # every call while the guard is 0 run the body as before. No run-time switch
  # (OFF: as before; ON by default since the 2026-11-12 phone pairs)
  option(TPHD_DECOMP_FAST_ACCESSOR "decomp build, fast mode: lazy accessors' native entries return the object without the body once initialised" ON)
  # the decompilation's port_hooks.h points call the port in this game build (-DGABI_GAME_BUILD below): their
  # instruction hooks no longer keep the functions recompiled (gen.py --game-build, tools/decomp_build/port_sites.py)
  list(APPEND gen_extra --game-build)
  # hooks.cpp's ~39000 hook_X entry points in files of TPHD_DECOMP_HOOK_SHARD (gen.py --hook-shard; hooks.cpp keeps the
  # slot table): each entry point compiles to the same code, but one file of all of them took 17-37 min at -O3 (the
  # longest single step of a decomp build), the shards a few seconds each, in parallel. 0: one hooks.cpp as before
  set(TPHD_DECOMP_HOOK_SHARD "4096" CACHE STRING "decomp build: hook_X entry points per generated hooks file (0: all in hooks.cpp)")
  if(TPHD_DECOMP_HOOK_SHARD GREATER 0)
    list(APPEND gen_extra --hook-shard ${TPHD_DECOMP_HOOK_SHARD})
  endif()
  if(TPHD_DECOMP_FAST AND TPHD_DECOMP_FAST_STACKARG)  # (gen.py: do_call sites of the stack-argument callees as do_call_sa)
    list(APPEND gen_extra --stackarg)
  endif()
  # TPHD_DECOMP_RUNTIME_ONLY (the release's part): no units and no game; the options above are declared all the same,
  # so tphd_decomp_link gives the runtime and the recorded unit flags the mode's switches
  if(TPHD_DECOMP_RUNTIME_ONLY)
    set(TPHD_DECOMP_UNIT_COUNT 0 PARENT_SCOPE)
    return()
  endif()
  execute_process(COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/decomp_build/gen.py"
                          "${TPHD_DECOMP_DIR}" "${TPHD_DECOMP_OUT}"
                          --game "${TPHD_DECOMP_GAME}/code/cking.rpx" ${gen_extra}
                  RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err OUTPUT_STRIP_TRAILING_WHITESPACE)
  if(NOT rc EQUAL 0)
    message(FATAL_ERROR "TPHD_DECOMP: tools/decomp_build/gen.py failed:\n${out}\n${err}")
  endif()
  message(STATUS "${out}")
  include("${TPHD_DECOMP_OUT}/units.cmake")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${TPHD_DECOMP_GEN_DEPENDS})
  set(list "${TPHD_DECOMP_OUT}/decomp_hooks.txt")
  string(CONCAT fix "Translate the game code with the decomp build's function list:\n"
         "  python3 tools/recomp/recomp.py ${TPHD_DECOMP_GAME}/code/cking.rpx ${GEN_DIR} --decomp-hooks ${list}\n"
         "(keep the normal build's GEN_DIR as it is; e.g. -DGEN_DIR=build/gen-decomp for this build)")
  if(NOT EXISTS "${GEN_DIR}/decomp_hooks.txt")
    message(FATAL_ERROR "TPHD_DECOMP: ${GEN_DIR} is not decomp build code.\n${fix}")
  endif()
  # (DecompHooks.cmake: the same list, the header line naming the decomp commit left out)
  include("${CMAKE_SOURCE_DIR}/cmake/DecompHooks.cmake")
  tphd_decomp_hooks_digest("${GEN_DIR}/decomp_hooks.txt" have)
  tphd_decomp_hooks_digest("${list}" want)
  if(NOT have STREQUAL want)
    message(FATAL_ERROR "TPHD_DECOMP: ${GEN_DIR} was made with another decomp function list.\n${fix}")
  endif()
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${GEN_DIR}/decomp_hooks.txt")
  # the native-call rules (tools/decomp_build/native_rules.py: decomp/native.txt and the units' native tables).
  # TPHD_DECOMP_PARK_RULE=strict: callees that may park (C4, indirect calls included) stay guest calls (comparison)
  set(TPHD_DECOMP_PARK_RULE "" CACHE STRING "decomp build: native-call park rule (empty: none, strict: C4)")
  # the decompilation's declaration table (decl_lint.py --handoff): register-exact functions get real native calls
  # (C++ arguments and result, no guest registers). Empty: the decompilation's tools/verify/decl_handoff.tsv if any.
  set(TPHD_DECOMP_DECL_TABLE "$ENV{TPHD_DECOMP_DECL_TABLE}" CACHE FILEPATH "decomp build: decl_lint.py --handoff table (development override; default: the environment variable of that name)")
  # level 1 step 2: guest-path callees made native, one switch per category (native_rules.py --lift; gabi.h
  # GABI_NATIVE_PLACE places r1 as do_call does on such entries). Off by default until the phone confirms each.
  option(TPHD_DECOMP_NATIVE_AUTOFRAME "decomp build: AutoFrame callees (and their own calls) native (level 1 step 2)" OFF)
  option(TPHD_DECOMP_NATIVE_LOCAL "decomp build: callees with guest-stack Locals native (level 1 step 2)" OFF)
  option(TPHD_DECOMP_NATIVE_TAILPTR "decomp build: tail_ptr callees native (level 1 step 2)" OFF)
  set(lift)
  foreach(k AUTOFRAME LOCAL TAILPTR)
    if(TPHD_DECOMP_NATIVE_${k} OR TPHD_DECOMP_FAST)  # fast mode: all step-2 categories
      string(TOLOWER "${k}" l)
      list(APPEND lift "${l}")
    endif()
  endforeach()
  set(lift_args)
  if(lift)
    list(JOIN lift "," lj)
    set(lift_args --lift "${lj}")
  endif()
  # the shared decomp build cache (tools/decomp_build/decl_cache.py: the declaration table's per-unit entries;
  # native_cache.py: native_rules.py's per-source entries), shared by build directories: TPHD_DECOMP_BUILD_CACHE
  # (default: the environment variable of that name, else the user's cache directory; "off" disables it;
  # TPHD_DECOMP_BUILD_CACHE_MB caps its size, default 3072)
  set(TPHD_DECOMP_BUILD_CACHE "$ENV{TPHD_DECOMP_BUILD_CACHE}" CACHE STRING "decomp build: root of the shared declaration-table and native-rules cache (empty: the user cache directory; off: none)")
  set(cache_args)
  if(TPHD_DECOMP_BUILD_CACHE)
    set(cache_args --cache "${TPHD_DECOMP_BUILD_CACHE}")
  endif()
  set(decl_args)
  if(TPHD_DECOMP_DECL_TABLE)
    set(decl_args --decl "${TPHD_DECOMP_DECL_TABLE}")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${TPHD_DECOMP_DECL_TABLE}")
  elseif(EXISTS "${TPHD_DECOMP_DIR}/tools/verify/decl_handoff.tsv")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${TPHD_DECOMP_DIR}/tools/verify/decl_handoff.tsv")
  elseif(TPHD_DECOMP_FAST)
    # fast mode needs the declaration table: without it no function is register-exact, and fast mode's shape-matched
    # entries of the other functions (gabi.h bit 14) are only safe for the few calls the table leaves to them (a fast
    # build without a table crashed at start, 2026-11-07). Made here from this build's own translation with the
    # decompilation's decl_lint.py (port mode; tools/decomp_build/decl_table.py, cached by a hash of its inputs: a few
    # minutes when the decompilation or the translation changed, nothing otherwise). TPHD_DECOMP_DECL_TABLE overrides it.
    # The per-unit cache (tools/decomp_build/decl_cache.py) recomputes only what a change touches and is shared by
    # build directories (TPHD_DECOMP_BUILD_CACHE above)
    cmake_host_system_information(RESULT ncpu QUERY NUMBER_OF_LOGICAL_CORES)
    execute_process(COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/decomp_build/decl_table.py"
                            "${TPHD_DECOMP_DIR}" "${GEN_DIR}" "${TPHD_DECOMP_OUT}/verify/image.bin"
                            "${TPHD_DECOMP_GAME}/code/cking.rpx" "${TPHD_DECOMP_OUT}/decl" --jobs ${ncpu} ${cache_args}
                    RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err OUTPUT_STRIP_TRAILING_WHITESPACE)
    if(NOT rc EQUAL 0)
      message(FATAL_ERROR "TPHD_DECOMP_FAST needs the decompilation's declaration table and could not make it:\n${out}\n${err}\n"
              "(or give one: TPHD_DECOMP_DECL_TABLE=<decl_lint.py --handoff table>)")
    endif()
    message(STATUS "${out}")
    set(decl_args --decl "${TPHD_DECOMP_OUT}/decl/handoff.tsv")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/tools/decomp_build/decl_table.py"
                 "${CMAKE_SOURCE_DIR}/tools/decomp_build/decl_cache.py" "${CMAKE_SOURCE_DIR}/tools/decomp_build/decl_lint_run.py")
  endif()
  set(fast_args)
  if(TPHD_DECOMP_FAST)
    set(fast_args --fast)
    if(TPHD_DECOMP_FAST_HCALL)
      list(APPEND fast_args --hcall)
    endif()
    if(TPHD_DECOMP_FAST_A3_FN)
      list(APPEND fast_args --a3-fn)
    endif()
    if(TPHD_DECOMP_FAST_A3_STUB)
      list(APPEND fast_args --a3-stub)
    endif()
    if(TPHD_DECOMP_FAST_LEAF)
      list(APPEND fast_args --leaf)
      if(TPHD_DECOMP_FAST_LEAF_BARE)
        list(APPEND fast_args --bare)
        if(TPHD_DECOMP_FAST_BARE_ENTRY)
          list(APPEND fast_args --bare-entry)
        endif()
      endif()
    endif()
    if(TPHD_DECOMP_FAST_NOCHECK)
      list(APPEND fast_args --unbased)
    endif()
    if(TPHD_DECOMP_FAST_STACKARG)
      list(APPEND fast_args --stackarg)
    endif()
    if(TPHD_DECOMP_FAST_ACCESSOR)
      list(APPEND fast_args --accessor)
    endif()
  endif()
  execute_process(COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/decomp_build/native_rules.py"
                          "${TPHD_DECOMP_DIR}" "${TPHD_DECOMP_OUT}" "${GEN_DIR}" ${TPHD_DECOMP_PARK_RULE} ${decl_args} ${cache_args} ${lift_args} ${fast_args}
                  RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err OUTPUT_STRIP_TRAILING_WHITESPACE)
  if(NOT rc EQUAL 0)
    message(FATAL_ERROR "TPHD_DECOMP: tools/decomp_build/native_rules.py failed:\n${out}\n${err}")
  endif()
  message(STATUS "${out}")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/tools/decomp_build/native_rules.py"
               "${CMAKE_SOURCE_DIR}/tools/decomp_build/native_cache.py")
  # site-exact LR (tools/decomp_build/site_lr.py): the original's bl lists per unit and the sited sources' list
  # default OFF (2026-11-04: about 3 ms per logic pass on the phone, ladder step 2); level 1 sets LR only at the edges
option(TPHD_DECOMP_SITE_LR "decomp build: each guest call of a decompiled function gets its own bl's return address where it can be matched" OFF)
  if(TPHD_DECOMP_FAST AND TPHD_DECOMP_SITE_LR)
    message(FATAL_ERROR "TPHD_DECOMP_FAST needs TPHD_DECOMP_SITE_LR off")
  endif()
  if(TPHD_DECOMP_SITE_LR)
    execute_process(COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/decomp_build/site_lr.py" prepare
                            "${TPHD_DECOMP_OUT}" "${GEN_DIR}" "${TPHD_DECOMP_DIR}"
                    RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err OUTPUT_STRIP_TRAILING_WHITESPACE)
    if(NOT rc EQUAL 0)
      message(FATAL_ERROR "TPHD_DECOMP: tools/decomp_build/site_lr.py prepare failed:\n${out}\n${err}")
    endif()
    message(STATUS "${out}")
    include("${TPHD_DECOMP_OUT}/sites/sites.cmake")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/tools/decomp_build/site_lr.py")
  endif()
  set(TPHD_DECOMP_UNIT_COUNT ${TPHD_DECOMP_UNIT_COUNT} PARENT_SCOPE)
  if(DEFINED TPHD_DECOMP_HOOK_SOURCES)
    set(TPHD_DECOMP_HOOK_SOURCES ${TPHD_DECOMP_HOOK_SOURCES} PARENT_SCOPE)
  endif()
  foreach(i RANGE 1 ${TPHD_DECOMP_UNIT_COUNT})
    math(EXPR k "${i} - 1")
    set(TPHD_DECOMP_UNIT_${k}_NAME "${TPHD_DECOMP_UNIT_${k}_NAME}" PARENT_SCOPE)
    set(TPHD_DECOMP_UNIT_${k}_SOURCES "${TPHD_DECOMP_UNIT_${k}_SOURCES}" PARENT_SCOPE)
    set(TPHD_DECOMP_UNIT_${k}_SITED "${TPHD_DECOMP_UNIT_${k}_SITED}" PARENT_SCOPE)
  endforeach()
endfunction()

# the host replacements of the port-owned guest runtime (GHS C/C++ runtime, nn static wrappers): decomp build
# only (recomp.py --decomp-hooks routes tools/recomp/decomp_hostrt_hooks.txt to them)
file(GLOB TPHD_HOSTRT_SOURCES CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/runtime/src/hostrt/*.cpp")

function(tphd_decomp_link target)
  target_sources(${target} PRIVATE ${TPHD_HOSTRT_SOURCES})
  # as the decompilation's verify.py; decomp/include holds the generated assets/ headers
  set(inc "${CMAKE_SOURCE_DIR}/runtime/include" "${TPHD_DECOMP_DIR}/tools/verify/include"
          "${TPHD_DECOMP_DIR}/tools/verify/src" "${TPHD_DECOMP_DIR}/wwhd_src/include" "${TPHD_DECOMP_OUT}/include")
  if(TPHD_DECOMP_FAST AND (TPHD_DECOMP_FAST_HCALL OR TPHD_DECOMP_FAST_PTR_IC))  # gen.py's copy of wwhd_src/include first
    list(INSERT inc 3 "${TPHD_DECOMP_OUT}/hinc")
  endif()
  # as the decompilation's harness compiles them (exact floating point: no contraction, no fast math);
  # these options come after the configuration's, so they win. GABI_GAME_BUILD: gabi.h's game-build forms
  # (its per-thread state in one block, guest memory accessed inline), which the harness never uses;
  # GABI_SHARED_TLS: that block is one for all units (glue/0.cpp defines it; real native calls between units).
  set(opts -O2 -g0 -w -fvisibility=hidden -fvisibility-inlines-hidden -ffp-contract=off -fno-fast-math -fwrapv
           -fno-strict-aliasing -DGABI_GAME_BUILD=1 -include "${CMAKE_SOURCE_DIR}/tools/decomp_build/frames_vis.h")
  # real native calls (gabi.h): one thread-local block for all units, and the units' native entries for calls
  # between units (both on by default; off only to measure what they cost)
  option(TPHD_DECOMP_SHARED_TLS "decomp build: one gabi thread-local block for all game units" ON)
  option(TPHD_DECOMP_NATIVE_ENTRIES "decomp build: native entries for calls between game units (NativeReg)" ON)
  # fast mode forces the level-1 switches it builds on (gabi.h GABI_FAST checks them) and keeps the others off; these
  # are function-scope variables, the cache entries stay as the user set them
  set(fast_on SHARED_TLS NATIVE_ENTRIES LEAN_ENTRY SLIM_SCOPE TP_CACHE TP_ENTRY GUEST_LCALL)
  set(fast_off TP_CACHE_CHECK EDGE_LCALL SITE_LR THINLTO)
  if(TPHD_DECOMP_FAST)
    if(TPHD_DECOMP_EDGE_LCALL)
      message(FATAL_ERROR "TPHD_DECOMP_FAST keeps TPHD_DECOMP_EDGE_LCALL off (no gain on the phone, 2026-11-06)")
    endif()
    foreach(k ${fast_on})
      set(TPHD_DECOMP_${k} ON)
    endforeach()
    foreach(k ${fast_off})
      set(TPHD_DECOMP_${k} OFF)
    endforeach()
    set(TPHD_DECOMP_NATIVE_AUTOFRAME ON)  # (native_rules.py got --lift autoframe,local,tailptr: GABI_NATIVE_PLACE)
    list(APPEND opts -DGABI_FAST=1 -DGABI_FAST_NE=1)
    if(TPHD_DECOMP_FAST_A3_FN)
      list(APPEND opts -DGABI_A3_FN=1)
    endif()
    if(TPHD_DECOMP_FAST_PTR_SUB)
      list(APPEND opts -DGABI_PTR_SUB=1)
    endif()
    if(TPHD_DECOMP_FAST_NSTATS)
      list(APPEND opts -DGABI_NSTATS=1)
    endif()
    if(TPHD_DECOMP_FAST_CHECKCOUNT)
      list(APPEND opts -DGABI_CHECKCOUNT=1)
    endif()
    if(TPHD_DECOMP_FAST_NOCHECK)
      if(TPHD_DECOMP_FAST_CHECKCOUNT)
        message(FATAL_ERROR "TPHD_DECOMP_FAST_NOCHECK and TPHD_DECOMP_FAST_CHECKCOUNT: one at a time (the counts are of the full checks)")
      endif()
      list(APPEND opts -DGABI_NOCHECK=1)
    endif()
    if(TPHD_DECOMP_FAST_LEAF)
      list(APPEND opts -DGABI_LEAF=1)
      if(TPHD_DECOMP_FAST_LEAF_CHECK)
        list(APPEND opts -DGABI_LEAF_CHECK=1)
      endif()
    endif()
    if(TPHD_DECOMP_FAST_PTR_IC)
      list(APPEND opts -DGABI_PTR_IC=1)
      if(TPHD_DECOMP_FAST_PTR_IC2)
        list(APPEND opts -DGABI_PTR_IC2=1)
      endif()
      if(TPHD_DECOMP_FAST_PTR_FRONT)
        list(APPEND opts -DGABI_PTR_FRONT=1)
      endif()
    endif()
    if(TPHD_DECOMP_FAST_CALL_FRONT)
      list(APPEND opts -DGABI_CALL_FRONT=1)
    endif()
    if(TPHD_DECOMP_FAST_HOSTRT_DIRECT)
      list(APPEND opts -DGABI_HOSTRT_DIRECT=1)
    endif()
    if(TPHD_DECOMP_FAST_LOCAL)
      list(APPEND opts -DGABI_FAST_LOCAL=1)
    endif()
    if(TPHD_DECOMP_FAST_STR)
      list(APPEND opts -DGABI_FAST_STR=1)
    endif()
    if(TPHD_DECOMP_FAST_COUNT)
      list(APPEND opts -DGABI_FAST_COUNT=1)
    endif()
    if(TPHD_DECOMP_FAST_COLD_FALLBACK)
      list(APPEND opts -DGABI_COLD_FALLBACK=1)
    endif()
    if(TPHD_DECOMP_FAST_MUTEX)
      list(APPEND opts -DGABI_FAST_MUTEX=1)
    endif()
    if(TPHD_DECOMP_FAST_PASS_TS)
      if(NOT TPHD_DECOMP_TP_CACHE)
        message(FATAL_ERROR "TPHD_DECOMP_FAST_PASS_TS needs TPHD_DECOMP_TP_CACHE (the thread-pointer table it passes on)")
      endif()
      list(APPEND opts -DGABI_PASS_TS=1)
    endif()
    if(TPHD_DECOMP_FAST_NX_LEAN)
      list(APPEND opts -DGABI_NX_LEAN=1)
    endif()
    if(TPHD_DECOMP_FAST_AF_INLINE)
      list(APPEND opts -DGABI_AF_INLINE=1)
    endif()
    if(TPHD_NATIVE_DRAW)
      list(APPEND opts -DGABI_NATIVE_DRAW=1)
    endif()
    if(TPHD_DECOMP_FAST_THUNK_INL)
      if(NOT TPHD_DECOMP_FAST_LEAF)
        message(FATAL_ERROR "TPHD_DECOMP_FAST_THUNK_INL needs TPHD_DECOMP_FAST_LEAF")
      endif()
      list(APPEND opts -DGABI_THUNK_INL=1)
    endif()
    if(TPHD_DECOMP_FAST_LEAF_BARE)
      if(NOT (TPHD_DECOMP_FAST_LEAF AND TPHD_DECOMP_FAST_PASS_TS AND TPHD_DECOMP_FAST_NOCHECK) OR TPHD_DECOMP_FAST_LEAF_CHECK
         OR TPHD_DECOMP_FAST_CHECKCOUNT)
        message(FATAL_ERROR "TPHD_DECOMP_FAST_LEAF_BARE needs TPHD_DECOMP_FAST_LEAF, _PASS_TS and _NOCHECK, and no _LEAF_CHECK / _CHECKCOUNT")
      endif()
      list(APPEND opts -DGABI_LEAF_BARE=1)
    endif()
    if(TPHD_DECOMP_FAST_STACKARG)
      list(APPEND opts -DGABI_STACKARG=1)
    endif()
    if(TPHD_DECOMP_FAST_ACCESSOR)
      list(APPEND opts -DGABI_FAST_ACCESSOR=1)
    endif()
    if(TPHD_DECOMP_FAST_BARE_ENTRY)
      if(NOT TPHD_DECOMP_FAST_LEAF_BARE)
        message(FATAL_ERROR "TPHD_DECOMP_FAST_BARE_ENTRY needs TPHD_DECOMP_FAST_LEAF_BARE")
      endif()
      list(APPEND opts -DGABI_BARE_ENTRY=1)
    endif()
  endif()
  if(TPHD_DECOMP_SHARED_TLS)
    list(APPEND opts -DGABI_SHARED_TLS=1)
  endif()
  # level 1: register-exact native entries keep r1 and LR (guest state only at the edges); on since the phone confirmed
  # it (2026-11-05 P1: 21.35 against 21.65 ms per logic pass, ranges apart)
  option(TPHD_DECOMP_LEAN_ENTRY "decomp build: register-exact native entries set no r1/LR (level 1)" ON)
  if(TPHD_DECOMP_LEAN_ENTRY)
    list(APPEND opts -DGABI_LEAN_ENTRY=1)
  endif()
  # level 1 step 1b: NativeScope's fast path inline in each body, its rare parts out of line (gabi.h GABI_SLIM_SCOPE);
  # on since the phone confirmed it (2026-11-05 S1: 19.16 against 21.31 ms per logic pass, ranges apart)
  option(TPHD_DECOMP_SLIM_SCOPE "decomp build: inline native-call scope fast path (level 1 step 1b)" ON)
  if(TPHD_DECOMP_SLIM_SCOPE)
    list(APPEND opts -DGABI_SLIM_SCOPE=1)
  endif()
  # level 1 step 1a: the shared block through a thread-pointer table instead of a thread-local access per body
  # (gabi.h GABI_TP_CACHE; needs the slim scope); _CHECK traps on any hit that is not the thread's own block (debug)
  option(TPHD_DECOMP_TP_CACHE "decomp build: thread-pointer table for gabi's thread block (level 1 step 1a)" OFF)
  option(TPHD_DECOMP_TP_CACHE_CHECK "decomp build: verify every thread-pointer table hit (debug)" OFF)
  # step 1a-fix: under the table, a guest entry (EntryScope) looks the block up once instead of once per field
  option(TPHD_DECOMP_TP_ENTRY "decomp build: one thread-block lookup per guest entry (level 1 step 1a-fix; needs TP_CACHE)" OFF)
  if(TPHD_DECOMP_TP_ENTRY AND NOT TPHD_DECOMP_TP_CACHE)
    message(FATAL_ERROR "TPHD_DECOMP_TP_ENTRY needs TPHD_DECOMP_TP_CACHE")
  endif()
  if(TPHD_DECOMP_TP_CACHE)
    list(APPEND opts -DGABI_TP_CACHE=1)
    if(TPHD_DECOMP_TP_ENTRY)
      list(APPEND opts -DGABI_TP_ENTRY=1)
    endif()
    if(TPHD_DECOMP_TP_CACHE_CHECK)
      list(APPEND opts -DGABI_TP_CACHE_CHECK=1)
    endif()
  endif()
  if(TPHD_DECOMP_NATIVE_AUTOFRAME OR TPHD_DECOMP_NATIVE_LOCAL OR TPHD_DECOMP_NATIVE_TAILPTR)
    if(NOT TPHD_DECOMP_SLIM_SCOPE OR NOT TPHD_DECOMP_LEAN_ENTRY)
      message(FATAL_ERROR "TPHD_DECOMP_NATIVE_AUTOFRAME/_LOCAL/_TAILPTR need TPHD_DECOMP_SLIM_SCOPE and TPHD_DECOMP_LEAN_ENTRY")
    endif()
    list(APPEND opts -DGABI_NATIVE_PLACE=1)
  endif()
  # level 1 step 3: edges. _EDGE_LCALL: a call to a constant address that is no decompiled function enters the
  # runtime's edge entry (decomp_edge_call: LR through a one-word cache per call site, no site-table lookup);
  # _GUEST_LCALL: a body's guest call of a callee of its own unit enters by slot (decomp_lcall) as calls between units do
  option(TPHD_DECOMP_EDGE_LCALL "decomp build: edge calls through a per-site LR cache (level 1 step 3)" OFF)
  option(TPHD_DECOMP_GUEST_LCALL "decomp build: guest calls inside a unit by slot (level 1 step 3b)" OFF)
  if(TPHD_DECOMP_EDGE_LCALL OR TPHD_DECOMP_GUEST_LCALL)
    if(TPHD_DECOMP_SITE_LR)
      message(FATAL_ERROR "TPHD_DECOMP_EDGE_LCALL / _GUEST_LCALL need TPHD_DECOMP_SITE_LR off (no site marks)")
    endif()
  endif()
  if(TPHD_DECOMP_EDGE_LCALL)
    list(APPEND opts -DGABI_EDGE_LCALL=1)
  endif()
  if(TPHD_DECOMP_GUEST_LCALL)
    list(APPEND opts -DGABI_GUEST_LCALL=1)
  endif()
  if(TPHD_DECOMP_NATIVE_ENTRIES)
    # (without the shared block the units register no entry: glue.cpp)
    list(APPEND opts -DGABI_NATIVE_ENTRIES=1)
  endif()
  if(ANDROID)  # bionic's libc macros that clash with the decompilation's names (android_compat.h)
    list(APPEND opts "SHELL:-include ${CMAKE_SOURCE_DIR}/tools/decomp_build/android_compat.h")
  endif()
  # TPHD_DECOMP_RUNTIME_ONLY (the release's part, tools/release/package.py --decomp-build): no units; the probe records
  # how setup compiles a unit (fast mode: with -flto=thin, as the units below), and the runtime gets every target-side
  # part of the mode below (fast mode's definitions, the native draw sources) as in a full build. The whole-image link
  # options are setup's own (tools/installer/decomp_setup.py), not in the release's link line.
  if(TPHD_DECOMP_RUNTIME_ONLY)
    add_library(tphd_decomp_flags OBJECT "${CMAKE_SOURCE_DIR}/tools/decomp_build/flags_probe.cpp")
    target_include_directories(tphd_decomp_flags PRIVATE ${inc})
    if(TPHD_DECOMP_THINLTO OR (TPHD_DECOMP_FAST AND TPHD_DECOMP_FAST_LTO))
      target_compile_options(tphd_decomp_flags PRIVATE ${opts} -flto=thin)
    else()
      target_compile_options(tphd_decomp_flags PRIVATE ${opts})
    endif()
    set_target_properties(tphd_decomp_flags PROPERTIES CXX_EXTENSIONS OFF EXCLUDE_FROM_ALL ON)
    set_source_files_properties("${CMAKE_SOURCE_DIR}/runtime/src/decomp/frames.cpp"
      PROPERTIES INCLUDE_DIRECTORIES "${TPHD_DECOMP_DIR}/tools/verify/include")
    target_sources(${target} PRIVATE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp"
      "${CMAKE_SOURCE_DIR}/runtime/src/decomp/frames.cpp" "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp_mods.cpp"
      "${CMAKE_SOURCE_DIR}/tools/decomp_build/hooks_none.cpp")
    target_compile_definitions(${target} PRIVATE TPHD_DECOMP=1)
  else()  # (the game units: up to the end of this block)
  # TPHD_DECOMP_THINLTO: ThinLTO inside each unit (its sources and glue are optimised together when `ld -r` merges
  # them; units stay isolated, so nothing is inlined across units or into the runtime)
  set(unit_link "${CMAKE_LINKER}" -r)
  set(unit_lto OFF)
  if(TPHD_DECOMP_THINLTO OR (TPHD_DECOMP_FAST AND TPHD_DECOMP_FAST_LTO))
    set(unit_lto ON)
    list(APPEND opts -flto=thin)
    set(unit_link "${CMAKE_CXX_COMPILER}" -r -nostdlib -flto=thin)  # (no libraries in a relocatable link)
  endif()
  set(unit_ir OFF)
  # TPHD_DECOMP_FAST_WHOLE_LTO: AUTO / ON / OFF -> whole_lto (see the option)
  set(whole_lto OFF)
  if(TPHD_DECOMP_FAST AND unit_lto)
    string(TOUPPER "${TPHD_DECOMP_FAST_WHOLE_LTO}" wl)
    if(ANDROID)
      set(wl_hints "${ANDROID_TOOLCHAIN_ROOT}/bin")
    else()
      get_filename_component(wl_hints "${CMAKE_CXX_COMPILER}" DIRECTORY)
    endif()
    # macOS without llvm-link next to the compiler (Xcode, Command Line Tools): the compiler's own libLTO, the one its
    # driver hands Apple ld (<clang dir>/../lib/libLTO.dylib = <resource dir>/../../libLTO.dylib), so the units' bitcode
    # is read by the LLVM that wrote it
    set(liblto)
    if(APPLE)
      find_program(TPHD_DECOMP_LLVM_LINK_PROBE llvm-link HINTS "${wl_hints}" NO_DEFAULT_PATH)
      if(NOT TPHD_DECOMP_LLVM_LINK_PROBE)
        execute_process(COMMAND "${CMAKE_CXX_COMPILER}" -print-resource-dir RESULT_VARIABLE rd_rc
                        OUTPUT_VARIABLE rd OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
        get_filename_component(rd_lib "${rd}/../../libLTO.dylib" ABSOLUTE)
        if(rd_rc EQUAL 0 AND rd AND EXISTS "${rd_lib}")
          set(liblto "${rd_lib}")
        endif()
      endif()
    endif()
    if(wl STREQUAL "AUTO")
      cmake_host_system_information(RESULT ram_mb QUERY TOTAL_PHYSICAL_MEMORY)
      math(EXPR need_mb "${TPHD_DECOMP_FAST_WHOLE_LTO_MIN_RAM_GB} * 1024")
      find_program(TPHD_DECOMP_LLVM_LINK_PROBE llvm-link HINTS "${wl_hints}" NO_DEFAULT_PATH)
      if(ram_mb LESS need_mb)
        message(STATUS "decomp fast mode: per-unit link (TPHD_DECOMP_FAST_WHOLE_LTO=AUTO: ${ram_mb} MB of memory, the whole-image link needs ${need_mb})")
      elseif(NOT TPHD_DECOMP_LLVM_LINK_PROBE AND NOT liblto)
        message(STATUS "decomp fast mode: per-unit link (TPHD_DECOMP_FAST_WHOLE_LTO=AUTO: no llvm-link next to the compiler)")
      elseif(liblto)
        set(whole_lto ON)
        message(STATUS "decomp fast mode: whole-image ThinLTO link (TPHD_DECOMP_FAST_WHOLE_LTO=AUTO: ${ram_mb} MB of memory; units through ${liblto})")
      else()
        set(whole_lto ON)
        message(STATUS "decomp fast mode: whole-image ThinLTO link (TPHD_DECOMP_FAST_WHOLE_LTO=AUTO: ${ram_mb} MB of memory)")
      endif()
    elseif(wl)
      set(whole_lto ON)
      message(STATUS "decomp fast mode: whole-image ThinLTO link (TPHD_DECOMP_FAST_WHOLE_LTO=${TPHD_DECOMP_FAST_WHOLE_LTO})")
    else()
      message(STATUS "decomp fast mode: per-unit link (TPHD_DECOMP_FAST_WHOLE_LTO=${TPHD_DECOMP_FAST_WHOLE_LTO})")
    endif()
  endif()
  if(TPHD_DECOMP_FAST AND (TPHD_DECOMP_FAST_UNIT_IR OR whole_lto))
    if(NOT unit_lto)
      message(FATAL_ERROR "TPHD_DECOMP_FAST_UNIT_IR needs TPHD_DECOMP_FAST_LTO (bitcode units)")
    endif()
    set(unit_ir ON)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    if(ANDROID)
      set(ir_hints "${ANDROID_TOOLCHAIN_ROOT}/bin")
    else()
      get_filename_component(ir_hints "${CMAKE_CXX_COMPILER}" DIRECTORY)
    endif()
    set(ir_cc "${CMAKE_CXX_COMPILER}")
    if(liblto)  # (macOS, no llvm-link: see above)
      set(ir_args --liblto "${liblto}" --cc "${ir_cc}")
    else()
      find_program(TPHD_DECOMP_LLVM_LINK llvm-link HINTS "${ir_hints}" NO_DEFAULT_PATH REQUIRED)
      get_filename_component(ir_tools "${TPHD_DECOMP_LLVM_LINK}" DIRECTORY)
      set(ir_args --tools "${ir_tools}" --cc "${ir_cc}")
    endif()
    if(NOT whole_lto)
      list(APPEND ir_args --native)
    endif()
  endif()
  set(objs)
  file(MAKE_DIRECTORY "${TPHD_DECOMP_OUT}/units")
  set(merge "${CMAKE_LINKER}" -r)
  set(localize)
  if(ANDROID)  # ELF: ld.lld -r, then hidden -> local with llvm-objcopy (the NDK's)
    find_program(TPHD_DECOMP_LLD ld.lld HINTS "${ANDROID_TOOLCHAIN_ROOT}/bin" NO_DEFAULT_PATH REQUIRED)
    find_program(TPHD_DECOMP_OBJCOPY llvm-objcopy HINTS "${ANDROID_TOOLCHAIN_ROOT}/bin" NO_DEFAULT_PATH REQUIRED)
    set(merge "${TPHD_DECOMP_LLD}" -r)
    set(unit_link ${merge})
    if(unit_lto)  # ld.lld -r runs the (Thin)LTO backend on the unit's bitcode and writes one relocatable object
      if(TPHD_DECOMP_THINLTO AND NOT TPHD_DECOMP_FAST)
        message(FATAL_ERROR "TPHD_DECOMP_THINLTO is not supported on Android (use TPHD_DECOMP_FAST, ThinLTO per unit)")
      endif()
      set(unit_link ${merge} --lto-O2 --thinlto-jobs=1)  # one backend thread per unit link (ninja runs several)
    endif()
  endif()
  if(TPHD_DECOMP_SITE_LR)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
  endif()
  foreach(i RANGE 1 ${TPHD_DECOMP_UNIT_COUNT})
    math(EXPR k "${i} - 1")
    set(lib tphd_decomp_unit_${k})
    set(unit_opts ${opts})
    # the unit's native-call table (tools/decomp_build/native_rules.py; gabi.h GABI_NATIVE_TABLE)
    if(EXISTS "${TPHD_DECOMP_OUT}/native/${k}.h")
      list(APPEND unit_opts "SHELL:-include \"${TPHD_DECOMP_OUT}/native/${k}.h\"")
    endif()
    set(unit_srcs ${TPHD_DECOMP_UNIT_${k}_SOURCES})
    if(TPHD_DECOMP_SITE_LR)
      list(APPEND unit_opts -DGABI_SITE_LR=1)  # gabi.h: calls look for the sites' marks
      # site-exact LR: the unit's sources compiled once more, as LLVM IR scanned for the guest calls of each call
      # expression (the object files are the scans), then the sited copies (tools/decomp_build/site_lr.py)
      add_library(${lib}_scan OBJECT ${TPHD_DECOMP_UNIT_${k}_SOURCES})
      target_include_directories(${lib}_scan PRIVATE ${inc})
      target_compile_options(${lib}_scan PRIVATE ${unit_opts})
      set_target_properties(${lib}_scan PROPERTIES CXX_EXTENSIONS OFF EXCLUDE_FROM_ALL ON
        CXX_COMPILER_LAUNCHER "${Python3_EXECUTABLE};${CMAKE_SOURCE_DIR}/tools/decomp_build/site_lr.py;cc")
      if(ANDROID)
        set_target_properties(${lib}_scan PROPERTIES POSITION_INDEPENDENT_CODE ON)
      endif()
      add_custom_command(OUTPUT ${TPHD_DECOMP_UNIT_${k}_SITED} "${TPHD_DECOMP_OUT}/sites/${k}.txt"
        COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/decomp_build/site_lr.py" unit "${TPHD_DECOMP_OUT}" ${k}
                "$<TARGET_OBJECTS:${lib}_scan>"
        DEPENDS ${lib}_scan "$<TARGET_OBJECTS:${lib}_scan>" "${CMAKE_SOURCE_DIR}/tools/decomp_build/site_lr.py"
                "${TPHD_DECOMP_OUT}/sites/bl_${k}.json" "${TPHD_DECOMP_OUT}/sites/macros.txt" "${TPHD_DECOMP_OUT}/sites/noscope.txt"
        COMMAND_EXPAND_LISTS VERBATIM)
      set(unit_srcs ${TPHD_DECOMP_UNIT_${k}_SITED})
    endif()
    add_library(${lib} OBJECT ${unit_srcs} "${TPHD_DECOMP_OUT}/glue/${k}.cpp")
    target_include_directories(${lib} PRIVATE ${inc})
    target_compile_options(${lib} PRIVATE ${unit_opts})
    set_target_properties(${lib} PROPERTIES CXX_EXTENSIONS OFF EXCLUDE_FROM_ALL ON)
    set(o "${TPHD_DECOMP_OUT}/units/${TPHD_DECOMP_UNIT_${k}_NAME}.o")
    if(ANDROID)
      set_target_properties(${lib} PROPERTIES POSITION_INDEPENDENT_CODE ON)  # linked into libmain.so
      set(localize COMMAND "${TPHD_DECOMP_OBJCOPY}" --localize-hidden "${o}")
    endif()
    if(unit_ir)  # the unit isolated in the IR (unit_ir.py) instead of ld -r + localize
      add_custom_command(OUTPUT "${o}"
        COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/decomp_build/unit_ir.py" "${o}" ${ir_args}
                "$<TARGET_OBJECTS:${lib}>"
        DEPENDS ${lib} "$<TARGET_OBJECTS:${lib}>" "${CMAKE_SOURCE_DIR}/tools/decomp_build/unit_ir.py"
        COMMAND_EXPAND_LISTS VERBATIM)
    else()
    add_custom_command(OUTPUT "${o}"
      COMMAND ${unit_link} -o "${o}" "$<TARGET_OBJECTS:${lib}>"
      ${localize}
      DEPENDS ${lib} "$<TARGET_OBJECTS:${lib}>"
      COMMAND_EXPAND_LISTS VERBATIM)
    endif()
    list(APPEND objs "${o}")
  endforeach()
  set_source_files_properties(${objs} PROPERTIES EXTERNAL_OBJECT TRUE GENERATED TRUE)
  set(hook_srcs "${TPHD_DECOMP_OUT}/hooks.cpp")
  if(DEFINED TPHD_DECOMP_HOOK_SOURCES)  # (units.cmake: hooks.cpp and its shards, TPHD_DECOMP_HOOK_SHARD)
    set(hook_srcs ${TPHD_DECOMP_HOOK_SOURCES})
  endif()
  set_source_files_properties("${CMAKE_SOURCE_DIR}/runtime/src/decomp/frames.cpp" ${hook_srcs}
    PROPERTIES INCLUDE_DIRECTORIES "${TPHD_DECOMP_DIR}/tools/verify/include")
  target_sources(${target} PRIVATE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/decomp/frames.cpp" "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp_mods.cpp"
    ${hook_srcs} ${objs})
  target_compile_definitions(${target} PRIVATE TPHD_DECOMP=1)
  endif()  # (TPHD_DECOMP_RUNTIME_ONLY)
  # cheap in-between frames (runtime/src/cheapib/cheapib.h): the decomp's PORT_CHEAPIB_SKIP_DRAW point links in every
  # decomp build; the switch (TPHD_CHEAPIB, default 0) exists in fast mode only
  target_sources(${target} PRIVATE "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/cheapib.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/cheapib_s2_sway.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/cheapib_s2_material.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/cheapib_s2_vertex.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/cheapib_s2_sky.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/cheapib_s2_sun.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/cheapib_s2_weather.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/cheapib_s2_particles.cpp"
    "${CMAKE_SOURCE_DIR}/runtime/src/cheapib/render_replay.cpp")
  if(TPHD_DECOMP_FAST)  # the runtime's fast-mode parts (runtime/src/decomp)
    target_compile_definitions(${target} PRIVATE TPHD_DECOMP_FAST=1)
    # the DrawDone wait off the critical path (runtime/src/drawoff/drawoff.h; TPHD_DRAWOFF, default 0)
    target_sources(${target} PRIVATE "${CMAKE_SOURCE_DIR}/runtime/src/drawoff/drawoff.cpp"
      "${CMAKE_SOURCE_DIR}/runtime/src/drawoff/gpu_cap.cpp")  # (TPHD_DRAWOFF_GPU_CAP)
    if(TPHD_DECOMP_FAST_LOCAL)
      target_compile_definitions(${target} PRIVATE TPHD_DECOMP_FAST_LOCAL=1)  # (decomp.cpp: g_decomp_fast_local)
    endif()
    if(TPHD_DECOMP_FAST_STR)
      target_compile_definitions(${target} PRIVATE TPHD_DECOMP_FAST_STR=1)  # (decomp.cpp: g_decomp_fast_str)
    endif()
    if(TPHD_DECOMP_FAST_COUNT)
      target_compile_definitions(${target} PRIVATE TPHD_DECOMP_FAST_COUNT=1)  # (decomp.cpp: g_decomp_fast_count)
    endif()
    if(TPHD_DECOMP_FAST_A3_FN)  # (only decomp.cpp reads it: g_decomp_a3_off)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_A3_FN=1)
    endif()
    if(TPHD_DECOMP_FAST_PTR_SUB)  # (only decomp.cpp reads it: g_decomp_ptr_sub)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_PTR_SUB=1)
    endif()
    if(TPHD_DECOMP_FAST_LEAF)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_LEAF=1)
      if(TPHD_DECOMP_FAST_LEAF_BARE)  # (decomp.cpp: the start-up line that says bare leaves are on)
        set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_LEAF_BARE=1)
        if(TPHD_DECOMP_FAST_BARE_ENTRY)  # (decomp.cpp: its start-up line)
          set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_BARE_ENTRY=1)
        endif()
      endif()
      if(TPHD_DECOMP_FAST_LEAF_CHECK)
        set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_LEAF_CHECK=1)
      endif()
    endif()
    if(TPHD_DECOMP_FAST_STACKARG)  # (decomp.cpp: its start-up line)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_STACKARG=1)
    endif()
    if(TPHD_DECOMP_FAST_ACCESSOR)  # (decomp.cpp: its start-up line; with _NSTATS the accessor's callers counted)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_ACCESSOR=1)
    endif()
    if(TPHD_DECOMP_FAST_NSTATS)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_NSTATS=1)
    endif()
    if(TPHD_DECOMP_FAST_MUTEX)  # (decomp.cpp: g_decomp_hle_direct; threads.cpp: the mutex cache and direct entries)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" "${CMAKE_SOURCE_DIR}/runtime/src/threads.cpp"
                   APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_MUTEX=1)
    endif()
    if(TPHD_DECOMP_FAST_CHECKCOUNT)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_CHECKCOUNT=1)
    endif()
    if(TPHD_DECOMP_FAST_NOCHECK)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_NOCHECK=1)
    endif()
    foreach(sw PTR_FRONT CALL_FRONT HOSTRT_DIRECT)  # (only decomp.cpp reads them: g_decomp_front_off, g_decomp_hostrt_tab)
      if(TPHD_DECOMP_FAST_${sw} AND (NOT sw STREQUAL "PTR_FRONT" OR TPHD_DECOMP_FAST_PTR_IC))
        set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_FAST_${sw}=1)
      endif()
    endforeach()
  endif()
  # fast mode: the GHS libm functions decompiled code calls most (sqrtf, sinf, sqrt, cosf, fmodf) go from gmem_call
  # straight to their recompiled originals, without call_to and the dispatch table (runtime/src/hostrt/hostrt_fast.cpp);
  # ON by default (phone pairs 2026-11-08: neutral on logic, no regression); OFF: the guest path as before
  option(TPHD_DECOMP_FAST_LIBM "decomp build, fast mode: GHS libm calls straight to their recompiled originals" ON)
  if(TPHD_DECOMP_FAST AND TPHD_DECOMP_FAST_LIBM)
    target_compile_definitions(${target} PRIVATE TPHD_DECOMP_FAST_LIBM=1)  # (only hostrt_fast.cpp reads it)
  endif()
  # fast mode: those libm functions as bit-exact native C++ ports (runtime/src/hostrt/hostrt_native_math.cpp, proven
  # against the recompiled originals by tools/host_runtime/difftest/nativemath.cpp); needs TPHD_DECOMP_FAST_LIBM.
  # OFF by default until the phone pair; ON: env TPHD_DECOMP_FAST_NATIVE_MATH=0 runs the originals, =check both + compare
  option(TPHD_DECOMP_FAST_NATIVE_MATH "decomp build, fast mode: GHS libm hot functions as native bit-exact ports" ON)
  if(TPHD_DECOMP_FAST AND TPHD_DECOMP_FAST_LIBM AND TPHD_DECOMP_FAST_NATIVE_MATH)
    target_compile_definitions(${target} PRIVATE TPHD_DECOMP_FAST_NATIVE_MATH=1)
    set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/hostrt/hostrt_native_math.cpp"
                 APPEND PROPERTY COMPILE_OPTIONS -ffp-contract=off -fno-fast-math)
  endif()
  if(unit_ir AND whole_lto)  # the final link runs ThinLTO over the units' bitcode
    if(liblto)  # Apple ld (its ThinLTO picks its own backend jobs; TPHD_DECOMP_FAST_LTO_JOBS does not apply)
      target_link_options(${target} PRIVATE -flto=thin "LINKER:-cache_path_lto,${TPHD_DECOMP_OUT}/ltocache")
    elseif(APPLE)
      target_link_options(${target} PRIVATE -flto=thin "LINKER:--thinlto-jobs=${TPHD_DECOMP_FAST_LTO_JOBS}"
                          "LINKER:-cache_path_lto,${TPHD_DECOMP_OUT}/ltocache")  # (ld64.lld: Mach-O option names)
    else()
      # the cache's size and age (ld.lld --thinlto-cache-policy; pruning only, the output is the same): without one
      # lld lets it grow to 75 % of the free disk space (5 GB in the shared Android build, 2026-11-15). Empty: lld's default
      set(TPHD_DECOMP_LTO_CACHE_POLICY "cache_size_bytes=3g:prune_after=168h" CACHE STRING
          "decomp build, fast mode: ThinLTO cache policy of the whole-image link (ld.lld; empty: lld's default)")
      set(policy)
      if(TPHD_DECOMP_LTO_CACHE_POLICY)
        set(policy "LINKER:--thinlto-cache-policy=${TPHD_DECOMP_LTO_CACHE_POLICY}")
      endif()
      target_link_options(${target} PRIVATE -flto=thin "LINKER:--thinlto-jobs=${TPHD_DECOMP_FAST_LTO_JOBS}" "LINKER:--lto-O2"
                          "LINKER:--thinlto-cache-dir=${TPHD_DECOMP_OUT}/ltocache" ${policy})
    endif()
  endif()
  if(TPHD_DECOMP_SITE_LR)
    target_compile_definitions(${target} PRIVATE TPHD_DECOMP_SITE_LR=1)
  endif()
  if(TPHD_DECOMP_FAST AND TPHD_NATIVE_DRAW)  # (only the files that use it: gx2_cmd.h's packet ops, api.h's packet_draw)
    if(NOT TPHD_VK_SMOOTH)
      message(FATAL_ERROR "TPHD_NATIVE_DRAW needs TPHD_VK_SMOOTH (cmake/VkSmooth.cmake): its draw batches and passes use the record worker's multi-threaded recording")
    endif()
    target_sources(${target} PRIVATE "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/native_draw.cpp"
                   "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/coverage.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_desc.cpp"
                   "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_desc.cpp"
                   "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_desc_draw.cpp"
                   "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/pass.cpp"
                   "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_depth.cpp"
                   "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_depth_family.cpp"
                   "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_desc_depth.cpp")
    set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/native_draw.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/coverage.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_desc.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_desc_draw.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/pass.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_depth.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_depth_family.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/j3d_desc_depth.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/gx2/gx2_resources.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/gx2/gx2_core.cpp" "${CMAKE_SOURCE_DIR}/runtime/src/gfx/vulkan/draw.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/gfx/vulkan/backend.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/gfx/vulkan/shaders.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/gfx/vulkan/surfaces.cpp"
                 "${CMAKE_SOURCE_DIR}/runtime/src/gfx/vulkan/batch_pass_end.cpp"
                 APPEND PROPERTY COMPILE_DEFINITIONS TPHD_NATIVE_DRAW=1)
    # (smooth frame pacing, multi-threaded recording and the frame breakdown: every build, cmake/VkSmooth.cmake)
    if(TPHD_NATIVE_DRAW_BATCH)
      set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/native_draw/native_draw.cpp"
                   "${CMAKE_SOURCE_DIR}/runtime/src/gfx/vulkan/shaders.cpp"
                   APPEND PROPERTY COMPILE_DEFINITIONS TPHD_NATIVE_DRAW_BATCH_DEFAULT=1)
    endif()
    message(STATUS "decomp build, fast mode: native draw packets compiled in (on; run-time switch TPHD_NATIVE_DRAW=0 turns them off)")
  endif()
  if(TPHD_DECOMP_EDGE_LCALL)  # the runtime's edge entry (decomp.cpp only)
    set_property(SOURCE "${CMAKE_SOURCE_DIR}/runtime/src/decomp/decomp.cpp" APPEND PROPERTY COMPILE_DEFINITIONS TPHD_DECOMP_EDGE_LCALL=1)
  endif()
endfunction()
