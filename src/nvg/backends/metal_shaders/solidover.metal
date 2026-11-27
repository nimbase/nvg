#include <metal_stdlib>
using namespace metal;
kernel void comp_solid_over(device uchar4 *io [[buffer(0)]],
                            constant float4 &col [[buffer(1)]],
                            constant uint2 &dims [[buffer(2)]],
                            uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  float4 d = float4(io[i]) * (1.0 / 255.0);
  float sa = clamp(col.a, 0.0, 1.0);
  float inv = 1.0 - sa;
  float3 rgb = col.rgb * sa + d.rgb * inv;
  float a = sa + d.a * inv;
  io[i] = uchar4(saturate(float4(rgb, a)) * 255.0 + 0.5);
}
