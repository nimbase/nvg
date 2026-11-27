#include <metal_stdlib>
using namespace metal;
struct RadP { float2 c; float2 r; float4 c0; float4 c1; };
kernel void fill_radial(device uchar4 *out [[buffer(0)]],
                        constant RadP &u [[buffer(1)]],
                        constant uint2 &dims [[buffer(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  float2 q = float2(gid) + 0.5 - u.c;
  float dist = length(q);
  float f = max(1.0, u.r.y - u.r.x);
  float t = (dist - u.r.x) / f;
  float4 col = mix(u.c0, u.c1, clamp(t, 0.0, 1.0));
  out[gid.y * dims.x + gid.x] = uchar4(saturate(col) * 255.0 + 0.5);
}
