// GX2 RECTS emulation: the geometry shader that completes each rectangle (rects.h).
#include "rects.h"

#include <map>
#include <set>

namespace gfxvk::vk {
namespace {
// SPIR-V opcodes, decorations and built-ins read here
enum : uint32_t {
  kOpTypeInt = 21, kOpTypeFloat = 22, kOpTypeVector = 23, kOpTypeArray = 28, kOpTypeStruct = 30,
  kOpTypePointer = 32, kOpConstant = 43, kOpVariable = 59, kOpDecorate = 71, kOpMemberDecorate = 72,
  kDecBuiltIn = 11, kDecNoPerspective = 13, kDecFlat = 14, kDecCentroid = 16, kDecSample = 17,
  kDecLocation = 30, kDecComponent = 31,
  kBuiltInPosition = 0, kBuiltInPointSize = 1, kBuiltInClipDistance = 3, kBuiltInCullDistance = 4,
  kStorageOutput = 3,
};
struct Type { uint32_t op = 0, a = 0, b = 0; std::vector<uint32_t> members; };
}  // namespace

std::string rects_geometry_shader(const std::vector<uint32_t>& w, std::string& why) {
  if (w.size() < 5 || w[0] != 0x07230203u) { why = "no vertex shader SPIR-V"; return {}; }
  std::map<uint32_t, Type> types;
  std::map<uint32_t, uint32_t> constants;
  std::map<uint32_t, std::map<uint32_t, uint32_t>> decorations;           // id -> decoration -> value
  std::map<std::pair<uint32_t, uint32_t>, uint32_t> memberBuiltIns;       // (struct, member) -> built-in
  std::vector<std::pair<uint32_t, uint32_t>> outputs;                     // (variable, pointer type)
  for (size_t i = 5; i < w.size();) {
    const uint32_t op = w[i] & 0xFFFF, n = w[i] >> 16;
    if (!n || i + n > w.size()) { why = "malformed SPIR-V"; return {}; }
    const uint32_t* o = &w[i + 1];
    switch (op) {
    case kOpTypeInt: case kOpTypeFloat: case kOpTypeVector: case kOpTypeArray: case kOpTypePointer:
      types[o[0]] = {op, n > 2 ? o[1] : 0, n > 3 ? o[2] : 0, {}};
      break;
    case kOpTypeStruct: types[o[0]] = {op, 0, 0, std::vector<uint32_t>(o + 1, o + n - 1)}; break;
    case kOpConstant: if (n >= 4) constants[o[1]] = o[2]; break;
    case kOpVariable: if (n >= 4 && o[2] == kStorageOutput) outputs.push_back({o[1], o[0]}); break;
    case kOpDecorate: if (n >= 3) decorations[o[0]][o[1]] = n >= 4 ? o[2] : 1; break;
    case kOpMemberDecorate:
      if (n >= 5 && o[2] == kDecBuiltIn) memberBuiltIns[{o[0], o[1]}] = o[3];
      break;
    }
    i += n;
  }
  auto glsl_type = [&](uint32_t id) -> std::string {
    auto it = types.find(id);
    if (it == types.end()) return {};
    uint32_t count = 1, scalar = id;
    if (it->second.op == kOpTypeVector) { scalar = it->second.a; count = it->second.b; }
    auto s = types.find(scalar);
    if (s == types.end() || count < 1 || count > 4 || s->second.a != 32) return {};
    const char* prefix = s->second.op == kOpTypeFloat ? "" : s->second.op == kOpTypeInt ? (s->second.b ? "i" : "u") : nullptr;
    if (!prefix) return {};
    if (count == 1) return s->second.op == kOpTypeFloat ? "float" : s->second.b ? "int" : "uint";
    return std::string(prefix) + "vec" + std::to_string(count);
  };
  bool pointSize = false;
  uint32_t clip = 0, cull = 0;
  struct Out { uint32_t location; std::string type, qualifiers; };
  std::vector<Out> located;
  auto array_length = [&](uint32_t type) -> uint32_t {
    auto t = types.find(type);
    if (t == types.end() || t->second.op != kOpTypeArray) return 0;
    auto c = constants.find(t->second.b);
    return c == constants.end() ? 0 : c->second;
  };
  for (auto [var, pointer] : outputs) {
    auto p = types.find(pointer);
    if (p == types.end() || p->second.op != kOpTypePointer) { why = "output without a pointer type"; return {}; }
    const uint32_t pointee = p->second.b;
    const auto& dec = decorations[var];
    auto t = types.find(pointee);
    if (t != types.end() && t->second.op == kOpTypeStruct) {  // gl_PerVertex
      for (uint32_t m = 0; m < t->second.members.size(); m++) {
        auto b = memberBuiltIns.find({pointee, m});
        if (b == memberBuiltIns.end()) { why = "output block member without a built-in"; return {}; }
        if (b->second == kBuiltInPointSize) pointSize = true;
        else if (b->second == kBuiltInClipDistance) clip = array_length(t->second.members[m]);
        else if (b->second == kBuiltInCullDistance) cull = array_length(t->second.members[m]);
        else if (b->second != kBuiltInPosition) { why = "output built-in " + std::to_string(b->second); return {}; }
      }
      continue;
    }
    if (auto b = dec.find(kDecBuiltIn); b != dec.end()) {
      if (b->second == kBuiltInPointSize) pointSize = true;
      else if (b->second != kBuiltInPosition) { why = "output built-in " + std::to_string(b->second); return {}; }
      continue;
    }
    auto loc = dec.find(kDecLocation);
    if (loc == dec.end() || dec.count(kDecComponent)) { why = "output without a plain location"; return {}; }
    const std::string type = glsl_type(pointee);
    if (type.empty()) { why = "output type at location " + std::to_string(loc->second); return {}; }
    std::string q;
    if (dec.count(kDecFlat)) q += "flat ";
    if (dec.count(kDecNoPerspective)) q += "noperspective ";
    if (dec.count(kDecCentroid)) q += "centroid ";
    if (dec.count(kDecSample)) q += "sample ";
    located.push_back({loc->second, type, q});
  }
  std::string s =
      "#version 450\n"
      "// GX2 RECTS: three corners in, the whole rectangle out (runtime/src/gfx/vulkan/rects.h)\n"
      "layout(triangles) in;\n"
      "layout(triangle_strip, max_vertices = 4) out;\n";
  std::string members = "  vec4 gl_Position;\n";
  if (pointSize) members += "  float gl_PointSize;\n";
  if (clip) members += "  float gl_ClipDistance[" + std::to_string(clip) + "];\n";
  if (cull) members += "  float gl_CullDistance[" + std::to_string(cull) + "];\n";
  s += "in gl_PerVertex {\n" + members + "} gl_in[];\n";
  s += "out gl_PerVertex {\n" + members + "};\n";
  for (const Out& o : located) {
    const std::string l = std::to_string(o.location);
    s += "layout(location = " + l + ") " + o.qualifiers + "in " + o.type + " i" + l + "[];\n";
    s += "layout(location = " + l + ") " + o.qualifiers + "out " + o.type + " o" + l + ";\n";
  }
  // a corner as it came
  s += "void corner(int k) {\n  gl_Position = gl_in[k].gl_Position;\n";
  if (pointSize) s += "  gl_PointSize = gl_in[k].gl_PointSize;\n";
  if (clip) s += "  for (int j = 0; j < " + std::to_string(clip) + "; j++) gl_ClipDistance[j] = gl_in[k].gl_ClipDistance[j];\n";
  if (cull) s += "  for (int j = 0; j < " + std::to_string(cull) + "; j++) gl_CullDistance[j] = gl_in[k].gl_CullDistance[j];\n";
  for (const Out& o : located) s += "  o" + std::to_string(o.location) + " = i" + std::to_string(o.location) + "[k];\n";
  s += "  EmitVertex();\n}\n";
  // The right angle is at the corner opposite the longest side (screen space); the fourth corner is
  // the other two plus the difference to it, for every output (flat ones: the corner's value).
  s += "void main() {\n"
       "  vec2 p0 = gl_in[0].gl_Position.xy / gl_in[0].gl_Position.w;\n"
       "  vec2 p1 = gl_in[1].gl_Position.xy / gl_in[1].gl_Position.w;\n"
       "  vec2 p2 = gl_in[2].gl_Position.xy / gl_in[2].gl_Position.w;\n"
       "  float d12 = dot(p1 - p2, p1 - p2), d02 = dot(p0 - p2, p0 - p2), d01 = dot(p0 - p1, p0 - p1);\n"
       "  int c = d12 >= d02 && d12 >= d01 ? 0 : d02 >= d01 ? 1 : 2;\n"
       "  int a = (c + 1) % 3, b = (c + 2) % 3;  // (c, a, b): the guest's winding\n"
       "  corner(c); corner(a); corner(b);\n"
       "  gl_Position = gl_in[a].gl_Position + gl_in[b].gl_Position - gl_in[c].gl_Position;\n";
  if (pointSize) s += "  gl_PointSize = gl_in[c].gl_PointSize;\n";
  if (clip) s += "  for (int j = 0; j < " + std::to_string(clip) + "; j++) gl_ClipDistance[j] = gl_in[a].gl_ClipDistance[j] + gl_in[b].gl_ClipDistance[j] - gl_in[c].gl_ClipDistance[j];\n";
  if (cull) s += "  for (int j = 0; j < " + std::to_string(cull) + "; j++) gl_CullDistance[j] = gl_in[a].gl_CullDistance[j] + gl_in[b].gl_CullDistance[j] - gl_in[c].gl_CullDistance[j];\n";
  for (const Out& o : located) {
    const std::string l = std::to_string(o.location);
    if (o.qualifiers.find("flat") != std::string::npos) s += "  o" + l + " = i" + l + "[c];\n";
    else s += "  o" + l + " = i" + l + "[a] + i" + l + "[b] - i" + l + "[c];\n";
  }
  s += "  EmitVertex();\n  EndPrimitive();\n}\n";
  return s;
}
}  // namespace gfxvk::vk
