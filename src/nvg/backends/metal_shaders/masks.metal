#include <metal_stdlib>
using namespace metal;
// Pure mask builders mirroring scalar `layer.nim`: white RGB with the
// derived alpha. Unary kernels run in place on buffer(0); `mask_combine`
// reads the second mask from buffer(3) (aux as byte scratch, same shape
// as the blur passes) and writes back in place. Each thread owns its
// pixel, so the in-place read-modify-write needs no ordering.
kernel void mask_from_alpha(device uchar4 *io [[buffer(0)]],
                            constant uint2 &dims [[buffer(2)]],
                            uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  uchar a = io[i].a;
  io[i] = uchar4(255u, 255u, 255u, a);
}
kernel void mask_invert(device uchar4 *io [[buffer(0)]],
                        constant uint2 &dims [[buffer(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  uint a = uint(io[i].a);
  io[i] = uchar4(255u, 255u, 255u, uchar(255u - a));
}
// Rec.601 luma of straight channels scaled by alpha, mirroring scalar
// `maskFromLuminance`. CPU sums in float64, this in float32, so the
// pair agrees within 1 LSB.
kernel void mask_from_luma(device uchar4 *io [[buffer(0)]],
                           constant uint2 &dims [[buffer(2)]],
                           uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  uchar4 p = io[i];
  float r = float(p.r) * (1.0 / 255.0);
  float g = float(p.g) * (1.0 / 255.0);
  float b = float(p.b) * (1.0 / 255.0);
  float a = float(p.a) * (1.0 / 255.0);
  float lum = (0.299 * r + 0.587 * g + 0.114 * b) * a;
  io[i] = uchar4(255u, 255u, 255u,
                 uchar(saturate(lum) * 255.0 + 0.5));
}
// Alpha combine mirroring scalar `maskCombine`: op 0 add (max),
// 1 subtract (a*(1-b)), 2 intersect (min), 3 difference (abs).
// Float32 normalize/combine/denormalize vs float64 on the CPU, so
// the pair agrees within 1 LSB.
struct MaskCombP { uint op; };
kernel void mask_combine(device uchar4 *io [[buffer(0)]],
                         constant MaskCombP &u [[buffer(1)]],
                         constant uint2 &dims [[buffer(2)]],
                         device uchar4 *b [[buffer(3)]],
                         uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  float aa = float(io[i].a) * (1.0 / 255.0);
  float ba = float(b[i].a) * (1.0 / 255.0);
  float m;
  switch (u.op) {
    case 0: m = max(aa, ba); break;
    case 1: m = aa * (1.0 - ba); break;
    case 2: m = min(aa, ba); break;
    default: m = abs(aa - ba); break;
  }
  io[i] = uchar4(255u, 255u, 255u,
                 uchar(saturate(m) * 255.0 + 0.5));
}
