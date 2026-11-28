// GX2 functions Twilight Princess HD imports that The Wind Waker HD never called.
// Register packing follows the GX2 SDK as documented by Cemu (GX2_State.cpp, GX2_Surface.cpp).
#include "gx2_cmd.h"
#include "gx2_regs.h"
#include "runtime.h"

#include <atomic>
#include <cstring>

using namespace Latte;
using gx2::set_reg;

namespace {
float fa(Cpu* c, int i) { return (float)c->f[1 + i].ps0; }  // i-th float argument
uint32_t fb(float f) { uint32_t u; memcpy(&u, &f, 4); return u; }
void once(const char* what, uint32_t a = 0, uint32_t b = 0) {
    static std::atomic<int> n{0};
    if (n.fetch_add(1) < 64) LOG("[gx2] %s (%08X %08X): not emulated", what, a, b);
}
}  // namespace

// GX2SetDepthOnlyControl(test, write, func): depth/stencil control with the stencil test off
HLE(gx2, GX2SetDepthOnlyControl) {
    LATTE_DB_DEPTH_CONTROL r;
    r.set_Z_ENABLE(arg(c, 0) != 0).set_Z_WRITE_ENABLE(arg(c, 1) != 0).set_Z_FUNC((LATTE_DB_DEPTH_CONTROL::E_ZFUNC)arg(c, 2));
    r.set_STENCIL_ENABLE(false).set_BACK_STENCIL_ENABLE(false);
    set_reg(REGADDR::DB_DEPTH_CONTROL, r.getRawValue());
}

// GX2SetCullOnlyControl(frontFace, cullFront, cullBack): polygon control with fill mode and offsets at defaults
HLE(gx2, GX2SetCullOnlyControl) {
    LATTE_PA_SU_SC_MODE_CNTL v;
    v.set_FRONT_FACE((LATTE_PA_SU_SC_MODE_CNTL::E_FRONTFACE)arg(c, 0));
    v.set_CULL_FRONT((arg(c, 1) & 1) != 0);
    v.set_CULL_BACK((arg(c, 2) & 1) != 0);
    v.set_POLYGON_MODE((LATTE_PA_SU_SC_MODE_CNTL::E_POLYGONMODE)0);
    v.set_FRONT_POLY_MODE((LATTE_PA_SU_SC_MODE_CNTL::E_PTYPE)2);  // triangles
    v.set_BACK_POLY_MODE((LATTE_PA_SU_SC_MODE_CNTL::E_PTYPE)2);
    v.set_OFFSET_FRONT_ENABLED(false);
    v.set_OFFSET_BACK_ENABLED(false);
    v.set_OFFSET_PARA_ENABLED(false);
    set_reg(REGADDR::PA_SU_SC_MODE_CNTL, v.getRawValue());
}

// GX2SetPolygonOffset(frontOffset, frontScale, backOffset, backScale, clamp): the scales are in 1/16 units
HLE(gx2, GX2SetPolygonOffset) {
    set_reg(REGADDR::PA_SU_POLY_OFFSET_FRONT_SCALE, fb(fa(c, 1) * 16.0f));
    set_reg(REGADDR::PA_SU_POLY_OFFSET_FRONT_OFFSET, fb(fa(c, 0)));
    set_reg(REGADDR::PA_SU_POLY_OFFSET_BACK_SCALE, fb(fa(c, 3) * 16.0f));
    set_reg(REGADDR::PA_SU_POLY_OFFSET_BACK_OFFSET, fb(fa(c, 2)));
    set_reg(REGADDR::PA_SU_POLY_OFFSET_CLAMP, fb(fa(c, 4)));
}

HLE(gx2, GX2SetPrimitiveRestartIndex) { set_reg(REGADDR::VGT_MULTI_PRIM_IB_RESET_INDX, arg(c, 0)); }

// stream out, tessellation, HiStencil: TP sets them to their off states; a real use is logged
HLE(gx2, GX2SetStreamOutEnable) { if (arg(c, 0)) once("GX2SetStreamOutEnable on"); }
HLE(gx2, GX2SetTessellation) { if (arg(c, 0)) once("GX2SetTessellation", arg(c, 0), arg(c, 1)); }
HLE(gx2, GX2SetMaxTessellationLevel) {}
HLE(gx2, GX2SetMinTessellationLevel) {}
HLE(gx2, GX2SetHiStencilInfo) {}
HLE(gx2, GX2SetAAMode) { if (arg(c, 0)) once("GX2SetAAMode", arg(c, 0)); }
HLE(gx2, GX2SetSpecialState) { if (arg(c, 1)) once("GX2SetSpecialState", arg(c, 0), arg(c, 1)); }

// gamma and debug
HLE(gx2, GX2SetTVGamma) {}
HLE(gx2, GX2SetDRCGamma) {}
HLE(gx2, GX2DebugTagUserString) {}
HLE(gx2, GX2DebugTagUserStringVA) {}
HLE(gx2, GX2PrintGPUStatus) {}
HLE(gx2, GX2TempDumpResources) {}
HLE(gx2, GX2TempGetResourceCount) { ret(c, 0); }
HLE(gx2, GX2RGetDebugOptions) { ret(c, 0); }
HLE(gx2, GX2RSetAllocator) {}
HLE(gx2, GX2Shutdown) {}

static std::atomic<uint32_t> g_gpu_timeout{10000};
HLE(gx2, GX2GetGPUTimeout) { ret(c, g_gpu_timeout.load()); }
HLE(gx2, GX2SetGPUTimeout) { g_gpu_timeout = arg(c, 0); }

// GX2GetMiscParam / GX2SetMiscParam: a small parameter table (0: hang response, 1: hang reset swap timeout, ...)
static std::atomic<uint32_t> g_misc[8];
HLE(gx2, GX2GetMiscParam) { ret(c, arg(c, 0) < 8 ? g_misc[arg(c, 0)].load() : 0); }
HLE(gx2, GX2SetMiscParam) {
    if (arg(c, 0) < 8) g_misc[arg(c, 0)] = arg(c, 1);
    ret(c, arg(c, 0) < 8 ? 1 : 0);
}

namespace gx2 { uint32_t swap_interval(); }
HLE(gx2, GX2GetSwapInterval) { ret(c, gx2::swap_interval()); }

// surfaces: GX2Surface.swizzle (+0x34) holds the bank swizzle in bits 8..15
HLE(gx2, GX2GetSurfaceSwizzle) { ret(c, (ld32(arg(c, 0) + 0x34) >> 8) & 0xFF); }
HLE(gx2, GX2SurfaceIsCompressed) {
    const uint32_t f = arg(c, 0) & 0x3F;
    ret(c, f >= 0x31 && f <= 0x35 ? 1 : 0);
}
// bits per element of a GX2 surface format (for BC formats: per 4x4 block divided by 16, as GX2 reports)
static uint32_t format_bits(uint32_t format) {
    switch (format & 0x3F) {
    case 0x01: case 0x02: return 8;                       // R8, R4G4
    case 0x05: case 0x07: case 0x08: case 0x0A: case 0x0B: case 0x0C: return 16;
    case 0x03: return 16;                                 // R16
    case 0x06: case 0x0D: case 0x0E: case 0x0F: case 0x10: case 0x11: case 0x13: case 0x16: case 0x19: case 0x1A: case 0x1B: case 0x1C: return 32;
    case 0x04: return 16;
    case 0x1D: case 0x1E: case 0x1F: return 64;
    case 0x20: case 0x22: case 0x23: return 128;
    case 0x31: case 0x34: return 4;                       // BC1, BC4
    case 0x32: case 0x33: case 0x35: return 8;            // BC2, BC3, BC5
    default: return 32;
    }
}
HLE(gx2, GX2GetSurfaceFormatBits) { ret(c, format_bits(arg(c, 0))); }
