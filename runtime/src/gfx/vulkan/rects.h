// GX2 RECTS (primitive 0x11): each rectangle is three of its corners, the GPU makes the fourth.
// Vulkan has no such primitive: a RECTS draw is a triangle list (three vertices per rectangle) whose
// pipeline adds a geometry stage (rects_geometry_shader) that emits the whole rectangle, as Cemu does.
// The draw code carries it as its own topology value, kRectList, so such pipelines have their own key;
// the pipeline turns it into a triangle list plus the geometry stage (or, without the geometryShader
// device feature, a plain triangle list: half of each rectangle, logged once).
#pragma once
#include <vulkan/vulkan.h>

#include <cstdint>
#include <string>
#include <vector>

namespace gfxvk::vk {
constexpr VkPrimitiveTopology kRectList = VkPrimitiveTopology(0x52454354);  // 'RECT', never a Vulkan value
// The geometry shader (GLSL) for a vertex shader's SPIR-V: passes its outputs (gl_Position, gl_PointSize,
// every located output) through and adds each rectangle's fourth corner. Empty, with `why`, when the
// vertex shader's outputs are not ones it handles.
std::string rects_geometry_shader(const std::vector<uint32_t>& vertexSpirv, std::string& why);
}  // namespace gfxvk::vk
