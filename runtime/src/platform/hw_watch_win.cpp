// Debug aid (Windows): TPHD_HW_WATCH=ADDR[:SIZE] puts a hardware write watchpoint (debug register 0) on guest
// address ADDR (SIZE 1, 2, 4 or 8 bytes, aligned; default 1) in every thread of the process, and logs each write:
// the value after it and the writing thread's host backtrace, game functions named ([game function ...]).
// Threads started later get it too (the list of threads is checked every 10 ms), so only writes in the first
// moments of a new thread can be missed. The first 32 writes are logged.
// Finds who writes a guest byte when no static reference explains it (a port layer writing raw addresses,
// a stray pointer), where no debugger can be attached.
#ifdef _WIN32
#include <windows.h>
#include <tlhelp32.h>

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include "../crash_addr.h"
#include "../gfx/renderer.h"
#include "../runtime.h"

namespace hw_watch {
extern void (*g_arm_thread)(unsigned long tid);  // threads.cpp
namespace {
uintptr_t g_host = 0;
uint32_t g_guest = 0, g_size = 1;
std::atomic<int> g_hits{0};

void out(int, const char* s, size_t n) { fwrite(s, 1, n, stderr); }

LONG CALLBACK on_exception(EXCEPTION_POINTERS* e) {
    if (e->ExceptionRecord->ExceptionCode != EXCEPTION_SINGLE_STEP || !(e->ContextRecord->Dr6 & 1))
        return EXCEPTION_CONTINUE_SEARCH;
    e->ContextRecord->Dr6 = 0;
    const int n = g_hits.fetch_add(1);
    if (n < 32) {
        uint64_t v = 0;
        memcpy(&v, (const void*)g_host, g_size);
        fprintf(stderr, "[hw watch] write %d to %08X (thread %lu): now %0*llX\n", n + 1, g_guest, GetCurrentThreadId(),
                (int)g_size * 2, (unsigned long long)v);
        crash_addr::host_backtrace(2, out, e->ContextRecord);
        fflush(stderr);
    }
    return EXCEPTION_CONTINUE_EXECUTION;
}

bool arm(DWORD tid) {
    HANDLE h = OpenThread(THREAD_GET_CONTEXT | THREAD_SET_CONTEXT | THREAD_SUSPEND_RESUME, FALSE, tid);
    if (!h) return false;
    bool ok = false;
    if (SuspendThread(h) != (DWORD)-1) {
        CONTEXT ctx{};
        ctx.ContextFlags = CONTEXT_DEBUG_REGISTERS;
        if (GetThreadContext(h, &ctx)) {
            const DWORD64 len = g_size == 8 ? 2 : g_size == 4 ? 3 : g_size == 2 ? 1 : 0;
            ctx.Dr0 = g_host;
            ctx.Dr7 = (ctx.Dr7 & ~0xF0003ull) | 1ull /* L0 */ | (1ull << 16) /* RW0 = write */ | (len << 18);
            ok = SetThreadContext(h, &ctx) != 0;
        }
        ResumeThread(h);
    }
    CloseHandle(h);
    return ok;
}

void watcher() {
    std::set<DWORD> armed;
    const DWORD self = GetCurrentThreadId(), pid = GetCurrentProcessId();
    for (;;) {
        HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
        if (snap != INVALID_HANDLE_VALUE) {
            THREADENTRY32 te{};
            te.dwSize = sizeof te;
            for (BOOL more = Thread32First(snap, &te); more; more = Thread32Next(snap, &te))
                if (te.th32OwnerProcessID == pid && te.th32ThreadID != self && !armed.count(te.th32ThreadID))
                    if (arm(te.th32ThreadID)) armed.insert(te.th32ThreadID);
            CloseHandle(snap);
        }
        Sleep(10);
    }
}
}  // namespace

// a thread created suspended, before it runs (threads.cpp: guest threads)
void arm_thread(unsigned long tid) {
    if (g_host) arm(tid);
}

// TPHD_MEM_FIND=TEXT@FRAME[@START][,...]: at TV frame FRAME, logs every guest address (committed memory
// from START, default 0x10000000) holding the ASCII TEXT, up to 64 of them. Finds a game global holding a known string
// (a stage name) on a game whose symbols are unknown.
void mem_find() {
    const char* e = getenv("TPHD_MEM_FIND");
    if (!e || !*e) return;
    struct Find { std::string text; uint64_t frame; uint32_t start; };
    std::vector<Find> finds;
    for (std::string s = e; !s.empty();) {
        const size_t comma = s.find(',');
        std::string item = s.substr(0, comma);
        s = comma == std::string::npos ? "" : s.substr(comma + 1);
        const size_t at = item.find('@');
        if (at == std::string::npos || at == 0) continue;
        char* end = nullptr;
        const uint64_t frame = strtoull(item.c_str() + at + 1, &end, 10);
        const uint32_t start = end && *end == '@' ? (uint32_t)strtoul(end + 1, nullptr, 16) : 0x10000000u;
        finds.push_back({item.substr(0, at), frame, start});
    }
    std::thread([finds] {
        for (const Find& f : finds) {
            while (render::frame_count() < f.frame) Sleep(20);
            int hits = 0;
            const uintptr_t lo = (uintptr_t)mem::ptr(f.start), hi = (uintptr_t)mem::ptr(0) + 0x100000000ull;
            for (uintptr_t a = lo; a < hi && hits < 64;) {
                MEMORY_BASIC_INFORMATION mi{};
                if (!VirtualQuery((const void*)a, &mi, sizeof mi)) break;
                const uintptr_t end = std::min<uintptr_t>((uintptr_t)mi.BaseAddress + mi.RegionSize, hi);
                if (mi.State == MEM_COMMIT && !(mi.Protect & (PAGE_NOACCESS | PAGE_GUARD))) {
                    const char* p = (const char*)a;
                    const size_t n = end - a;
                    for (size_t i = 0; i + f.text.size() <= n && hits < 64; i++)
                        if (p[i] == f.text[0] && !memcmp(p + i, f.text.data(), f.text.size())) {
                            LOG("[mem find] \"%s\" at guest %08X (frame %llu)", f.text.c_str(),
                                (uint32_t)(a + i - (uintptr_t)mem::ptr(0)), (unsigned long long)render::frame_count());
                            hits++;
                        }
                }
                a = end;
            }
            if (!hits) LOG("[mem find] \"%s\" not found (frame %llu)", f.text.c_str(), (unsigned long long)render::frame_count());
        }
    }).detach();
}

void start() {
    mem_find();
    const char* e = getenv("TPHD_HW_WATCH");
    if (!e || !*e) return;
    char* end = nullptr;
    g_guest = (uint32_t)strtoul(e, &end, 16);
    if (end && *end == ':') g_size = (uint32_t)strtoul(end + 1, nullptr, 0);
    if (g_size != 1 && g_size != 2 && g_size != 4 && g_size != 8) g_size = 1;
    g_guest &= ~(g_size - 1);
    g_host = (uintptr_t)mem::ptr(g_guest);
    g_arm_thread = arm_thread;
    AddVectoredExceptionHandler(1, on_exception);
    std::thread(watcher).detach();
    LOG("[hw watch] watching writes to guest %08X (%u bytes), now %02X", g_guest, g_size, *(const uint8_t*)g_host);
}
}  // namespace hw_watch
#endif
