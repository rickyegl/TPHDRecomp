// Cafe OS and nn library functions Twilight Princess HD imports that The Wind Waker HD never called.
// Online services (Miiverse, amiibo) report "unavailable"; the rest follows Cafe OS (as documented by Cemu).
#include "../runtime.h"

#include <zlib.h>

#include <atomic>
#include <cstring>
#include <mutex>
#include <unordered_map>

namespace {
constexpr uint32_t kResultOk = 0;
constexpr uint32_t kResultFail = 0xA0000000;  // nn::Result with bit 31: failure
void note(const char* what, uint32_t lr) {
    static std::atomic<int> n{0};
    if (n.fetch_add(1) < 64) LOG("[tphd] %s (lr %08X)", what, lr);
}
}  // namespace

// ---------------------------------------------------------------- coreinit
HLE(coreinit, COSWarn) {}
HLE(coreinit, OSCoherencyBarrier) { __atomic_thread_fence(__ATOMIC_SEQ_CST); }
HLE(coreinit, OSEnforceInorderIO) { __atomic_thread_fence(__ATOMIC_SEQ_CST); }
HLE(coreinit, OSCheckActiveThreads) { ret(c, 1); }
HLE(coreinit, OSDriver_Register) { ret(c, 0); }
HLE(coreinit, OSGetConsoleType) { ret(c, 0x03000050); }  // retail Wii U (bit 0x10000000 is a development unit: TP shows its process bar)
HLE(coreinit, OSGetCurrentContext) { ret(c, threads::current_thread()); }  // the context is the OSThread's first member
HLE(coreinit, OSGetShutdownReason) { ret(c, 0); }
HLE(coreinit, OSGetStackPointer) { ret(c, c->r[1]); }
HLE(coreinit, OSIsHomeButtonMenuEnabled) { ret(c, 1); }
HLE(coreinit, OSReadRegister16) { ret(c, 0); }
HLE(coreinit, OSWriteRegister16) {}
HLE(coreinit, __OSReadRegister32Ex) { ret(c, 0); }
HLE(coreinit, __OSWriteRegister32Ex) {}
HLE(coreinit, __PPCHalt) { fatal("guest __PPCHalt (lr %08X)", c->lr); }
HLE(coreinit, bspGetHardwareVersion) {
    if (arg(c, 0)) st32(arg(c, 0), 0x26100010);  // Wii U retail (Latte ACR)
    ret(c, 0);
}
extern "C" void imp_coreinit_OSRestoreInterrupts(Cpu* c);
HLE(coreinit, OSEnableInterrupts) {
    c->r[3] = 1;
    imp_coreinit_OSRestoreInterrupts(c);
}

// OSGetMemBound(type, addrOut, sizeOut): 1 = MEM1, 2 = MEM2 (the default heap's range, logged: a game heap over
// it would share it with the default heap)
HLE(coreinit, OSGetMemBound) {
    const uint32_t type = arg(c, 0);
    uint32_t a = 0, s = 0;
    if (type == 1) a = mem::kMem1, s = mem::kMem1Size;
    else if (type == 2) {
        a = mem::kMem2Start, s = mem::kMem2End - mem::kMem2Start;
        note("OSGetMemBound(MEM2)", c->lr);
    }
    if (arg(c, 1)) st32(arg(c, 1), a);
    if (arg(c, 2)) st32(arg(c, 2), s);
    ret(c, s ? 0 : (uint32_t)-1);
}

// locked cache: 16 KiB of scratch memory, handed out as a stack
namespace {
std::mutex g_lc_m;
uint32_t g_lc_base = 0, g_lc_top = 0;
constexpr uint32_t kLcSize = 0x4000;
}  // namespace
HLE(coreinit, LCAlloc) {
    std::lock_guard<std::mutex> lk(g_lc_m);
    if (!g_lc_base) g_lc_base = mem::runtime_alloc(kLcSize, 512);
    const uint32_t size = (arg(c, 0) + 511) & ~511u;
    if (g_lc_top + size > kLcSize) { ret(c, 0); return; }
    const uint32_t p = g_lc_base + g_lc_top;
    g_lc_top += size;
    ret(c, p);
}
HLE(coreinit, LCDealloc) {
    std::lock_guard<std::mutex> lk(g_lc_m);
    const uint32_t p = arg(c, 0);
    if (p >= g_lc_base && p < g_lc_base + g_lc_top) g_lc_top = p - g_lc_base;
}
HLE(coreinit, LCEnableDMA) { ret(c, 1); }
HLE(coreinit, LCDisableDMA) {}
HLE(coreinit, LCHardwareIsAvailable) { ret(c, 1); }
HLE(coreinit, LCGetDMAQueueLength) { ret(c, 0); }
HLE(coreinit, LCWaitDMAQueue) {}
HLE(coreinit, LCLoadDMABlocks) {  // (dst, src, blocks of 32 bytes)
    const uint32_t n = arg(c, 2) ? arg(c, 2) : 128;
    memmove(mem::ptr(arg(c, 0)), mem::ptr(arg(c, 1)), n * 32);
}
HLE(coreinit, LCStoreDMABlocks) {
    const uint32_t n = arg(c, 2) ? arg(c, 2) : 128;
    memmove(mem::ptr(arg(c, 0)), mem::ptr(arg(c, 1)), n * 32);
}

// MCP: system settings. SysProdSettings: platform region at +3, game region at +0xB (USA = 2)
HLE(coreinit, MCP_Open) { ret(c, 1); }
HLE(coreinit, MCP_Close) { ret(c, 0); }
HLE(coreinit, MCP_GetSysProdSettings) {
    const uint32_t out = arg(c, 1);
    if (out) {
        memset(mem::ptr(out), 0, 0x46);
        st8(out + 0x03, 2);
        st8(out + 0x0B, 2);
    }
    ret(c, 0);
}

// ---------------------------------------------------------------- sndcore2 (the same AX as snd_core)
extern "C" void imp_snd_core_AXInit(Cpu* c);
extern "C" void imp_snd_core_AXQuit(Cpu* c);
extern "C" void imp_snd_core_AXGetDeviceMode(Cpu* c);
extern "C" void imp_snd_core_AXRegisterDeviceFinalMixCallback(Cpu* c);
extern "C" void imp_snd_core_AXSetDRCVSMode(Cpu* c);
HLE(sndcore2, AXInitWithParams) { imp_snd_core_AXInit(c); ret(c, 0); }
HLE(sndcore2, AXQuit) { imp_snd_core_AXQuit(c); }
HLE(sndcore2, AXGetDeviceMode) { imp_snd_core_AXGetDeviceMode(c); }
HLE(sndcore2, AXRegisterDeviceFinalMixCallback) { imp_snd_core_AXRegisterDeviceFinalMixCallback(c); }
HLE(sndcore2, AXSetDRCVSMode) { imp_snd_core_AXSetDRCVSMode(c); }

// ---------------------------------------------------------------- zlib125: inflate on the host's zlib
// The guest z_stream (32-bit): next_in 0, avail_in 4, total_in 8, next_out 0xC, avail_out 0x10, total_out 0x14,
// msg 0x18, state 0x1C, zalloc 0x20, zfree 0x24, opaque 0x28, data_type 0x2C, adler 0x30, reserved 0x34.
namespace {
std::mutex g_z_m;
std::unordered_map<uint32_t, z_stream*> g_z;
z_stream* zs(uint32_t g) {
    std::lock_guard<std::mutex> lk(g_z_m);
    auto it = g_z.find(g);
    return it == g_z.end() ? nullptr : it->second;
}
void z_in(z_stream* z, uint32_t g) {
    z->next_in = mem::ptr(ld32(g + 0x00));
    z->avail_in = ld32(g + 0x04);
    z->next_out = mem::ptr(ld32(g + 0x0C));
    z->avail_out = ld32(g + 0x10);
}
void z_out(z_stream* z, uint32_t g) {
    st32(g + 0x00, mem::guest(z->next_in));
    st32(g + 0x04, z->avail_in);
    st32(g + 0x08, (uint32_t)z->total_in);
    st32(g + 0x0C, mem::guest(z->next_out));
    st32(g + 0x10, z->avail_out);
    st32(g + 0x14, (uint32_t)z->total_out);
    st32(g + 0x18, 0);
    st32(g + 0x2C, (uint32_t)z->data_type);
    st32(g + 0x30, (uint32_t)z->adler);
}
}  // namespace
HLE(zlib125, inflateInit2_) {  // (strm, windowBits, version, stream_size)
    const uint32_t g = arg(c, 0);
    z_stream* z = new z_stream{};
    z_in(z, g);
    int r = inflateInit2(z, (int)arg(c, 1));
    if (r != Z_OK) { delete z; ret(c, (uint32_t)r); return; }
    {
        std::lock_guard<std::mutex> lk(g_z_m);
        if (auto it = g_z.find(g); it != g_z.end()) { inflateEnd(it->second); delete it->second; }
        g_z[g] = z;
    }
    st32(g + 0x1C, g);  // a non-null state
    z_out(z, g);
    ret(c, Z_OK);
}
HLE(zlib125, inflateInit_) {
    const uint32_t g = arg(c, 0);
    z_stream* z = new z_stream{};
    z_in(z, g);
    int r = inflateInit(z);
    if (r != Z_OK) { delete z; ret(c, (uint32_t)r); return; }
    {
        std::lock_guard<std::mutex> lk(g_z_m);
        g_z[g] = z;
    }
    st32(g + 0x1C, g);
    z_out(z, g);
    ret(c, Z_OK);
}
HLE(zlib125, inflate) {
    const uint32_t g = arg(c, 0);
    z_stream* z = zs(g);
    if (!z) { ret(c, (uint32_t)Z_STREAM_ERROR); return; }
    z_in(z, g);
    int r = inflate(z, (int)arg(c, 1));
    z_out(z, g);
    ret(c, (uint32_t)r);
}
HLE(zlib125, inflateReset) {
    z_stream* z = zs(arg(c, 0));
    ret(c, z ? (uint32_t)inflateReset(z) : (uint32_t)Z_STREAM_ERROR);
}
HLE(zlib125, inflateEnd) {
    const uint32_t g = arg(c, 0);
    z_stream* z = nullptr;
    {
        std::lock_guard<std::mutex> lk(g_z_m);
        if (auto it = g_z.find(g); it != g_z.end()) z = it->second, g_z.erase(it);
    }
    if (z) { inflateEnd(z); delete z; }
    st32(g + 0x1C, 0);
    ret(c, Z_OK);
}

// ---------------------------------------------------------------- controllers
HLE(padscore, KPADInit) {}
HLE(padscore, KPADShutdown) {}
HLE(padscore, KPADEnableDPD) {}
HLE(padscore, KPADDisableDPD) {}
HLE(padscore, KPADEnableMpls) {}
HLE(padscore, KPADDisableMpls) {}
HLE(padscore, KPADSetConnectCallback) { ret(c, 0); }  // the previous callback: none
HLE(vpad, VPADEnableGyroZeroPlay) {}
HLE(vpad, VPADSetGyroZeroPlayParam) {}
HLE(vpad, VPADSetButtonProcMode) {}

// ---------------------------------------------------------------- system
extern "C" void imp_proc_ui_ProcUIInit(Cpu* c);
HLE(proc_ui, ProcUIInitEx) { imp_proc_ui_ProcUIInit(c); }
HLE(sysapp, SYSGetArguments) { ret(c, 0); }  // started from the menu: no arguments
HLE(sysapp, SYSSwitchToEManual) { note("SYSSwitchToEManual: the electronic manual is not available", c->lr); }
HLE(nlibcurl, curl_global_init) { ret(c, 0); }
HLE(nn_act, GetUuid__Q2_2nn3actFP7ACTUuid) {
    static const uint8_t uuid[16] = {0x54, 0x50, 0x48, 0x44, 0x72, 0x65, 0x63, 0x6F, 0x6D, 0x70, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05};
    if (arg(c, 0)) memcpy(mem::ptr(arg(c, 0)), uuid, 16);
    ret(c, kResultOk);
}

// ---------------------------------------------------------------- nn_olv (Miiverse: offline)
HLE(nn_olv, __ct__Q3_2nn3olv15InitializeParamFv) { memset(mem::ptr(arg(c, 0)), 0, 0x40); }
HLE(nn_olv, SetWork__Q3_2nn3olv15InitializeParamFPUcUi) { ret(c, kResultOk); }
HLE(nn_olv, GetErrorCode__Q2_2nn3olvFRCQ2_2nn6Result) { ret(c, 1159999); }
HLE(nn_olv, __ct__Q3_2nn3olv28UploadPostDataByPostAppParamFv) { memset(mem::ptr(arg(c, 0)), 0, 0x40); }
HLE(nn_olv, __dt__Q3_2nn3olv28UploadPostDataByPostAppParamFv) {}
HLE(nn_olv, SetWork__Q3_2nn3olv28UploadPostDataByPostAppParamFPUcUi) { ret(c, kResultOk); }
HLE(nn_olv, SetFlags__Q3_2nn3olv28UploadPostDataByPostAppParamFUi) { ret(c, kResultOk); }
HLE(nn_olv, SetBodyTextMaxLength__Q3_2nn3olv28UploadPostDataByPostAppParamFUi) { ret(c, kResultOk); }
HLE(nn_olv, SetExternalImageData__Q3_2nn3olv15UploadParamBaseFPCUcUi) { ret(c, kResultOk); }
HLE(nn_olv, AddCommonData__Q3_2nn3olv15UploadParamBaseFUiPCUcT1) { ret(c, kResultOk); }
HLE(nn_olv, GetDataTypeNum__Q3_2nn3olv15UploadParamBaseCFUi) { ret(c, 0); }
HLE(nn_olv, UploadPostDataByPostApp__Q2_2nn3olvFPCQ3_2nn3olv28UploadPostDataByPostAppParam) {
    note("Miiverse post: not available", c->lr);
    ret(c, kResultFail);
}

// ---------------------------------------------------------------- nn_nfp (amiibo: no reader; nothing is ever detected)
HLE(nn_nfp, Initialize__Q2_2nn3nfpFv) { ret(c, kResultOk); }
HLE(nn_nfp, Finalize__Q2_2nn3nfpFv) { ret(c, kResultOk); }
HLE(nn_nfp, SetActivateEvent__Q2_2nn3nfpFP7OSEvent) { ret(c, kResultOk); }
HLE(nn_nfp, SetDeactivateEvent__Q2_2nn3nfpFP7OSEvent) { ret(c, kResultOk); }
HLE(nn_nfp, StartDetection__Q2_2nn3nfpFv) { ret(c, kResultOk); }
HLE(nn_nfp, StopDetection__Q2_2nn3nfpFv) { ret(c, kResultOk); }
HLE(nn_nfp, Mount__Q2_2nn3nfpFv) { ret(c, kResultFail); }
HLE(nn_nfp, Unmount__Q2_2nn3nfpFv) { ret(c, kResultOk); }
HLE(nn_nfp, Flush__Q2_2nn3nfpFv) { ret(c, kResultFail); }
HLE(nn_nfp, GetTagInfo__Q2_2nn3nfpFPQ3_2nn3nfp7TagInfo) { ret(c, kResultFail); }
HLE(nn_nfp, GetNfpCommonInfo__Q2_2nn3nfpFPQ3_2nn3nfp10CommonInfo) { ret(c, kResultFail); }
HLE(nn_nfp, GetNfpRegisterInfo__Q2_2nn3nfpFPQ3_2nn3nfp12RegisterInfo) { ret(c, kResultFail); }
HLE(nn_nfp, OpenApplicationArea__Q2_2nn3nfpFUi) { ret(c, kResultFail); }
HLE(nn_nfp, ReadApplicationArea__Q2_2nn3nfpFPvUi) { ret(c, kResultFail); }
HLE(nn_nfp, WriteApplicationArea__Q2_2nn3nfpFPCvUiRCQ3_2nn3nfp5TagId) { ret(c, kResultFail); }
HLE(nn_nfp, CreateApplicationArea__Q2_2nn3nfpFRCQ3_2nn3nfp25ApplicationAreaCreateInfo) { ret(c, kResultFail); }
HLE(nn_nfp, InitializeCreateInfo__Q2_2nn3nfpFPQ3_2nn3nfp25ApplicationAreaCreateInfo) {
    if (arg(c, 0)) memset(mem::ptr(arg(c, 0)), 0, 0x60);
    ret(c, kResultOk);
}
HLE(nn_nfp, InitializeAmiiboSettingsArgsIn__Q2_2nn3nfpFPQ3_2nn3nfp20AmiiboSettingsArgsIn) {
    if (arg(c, 0)) memset(mem::ptr(arg(c, 0)), 0, 0x60);
    ret(c, kResultOk);
}
HLE(nn_nfp, SwitchToAmiiboSettings__Q2_2nn3nfpFRCQ3_2nn3nfp20AmiiboSettingsArgsInPCcUi) { ret(c, kResultFail); }
HLE(nn_nfp, GetAmiiboSettingsResult__Q2_2nn3nfpFPQ3_2nn3nfp20AmiiboSettingsResultRC15SysArgDataBlock) { ret(c, kResultFail); }
HLE(nn_nfp, GetErrorCode__Q2_2nn3nfpFRCQ2_2nn6Result) { ret(c, 1520000); }
