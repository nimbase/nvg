#include <metal_stdlib>
using namespace metal;
struct BoxP { float2 c; float2 e; float2 rf; float2 _pad; float4 c0; float4 c1; };
kernel void fill_box(device uchar4 *out [[buffer(0)]],
                     constant BoxP &u [[buffer(1)]],
                     constant uint2 &dims [[buffer(2)]],
                     uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  float2 p = float2(gid) + 0.5 - u.c;
  float2 q = abs(p) - (u.e - u.rf.x);
  float sd = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - u.rf.x;
  float f = max(1.0, u.rf.y);
  float t = (sd + f * 0.5) / f;
  float4 col = mix(u.c0, u.c1, clamp(t, 0.0, 1.0));
  out[gid.y * dims.x + gid.x] = uchar4(saturate(col) * 255.0 + 0.5);
}
