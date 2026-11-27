#include <metal_stdlib>
using namespace metal;
// Multi-stop coverage-driven source-over for linear (kind 1), radial
// (kind 2) and box (kind 3) gradients with up to 8 normalized stops.
// Stop lookup mirrors scalar `sampleStops` (last-wins duplicates,
// degenerate end segments); geometry matches `shade_over`.
struct MultiP {
  uint kind;
  float alpha;
  float2 g0;
  float2 g1;
  float2 g2;
  uint nstops;
  float pos[8];
  float _mpad[3];
  float4 col[8];
};
float4 msample_stops(float t, constant MultiP &u) {
  int n = int(u.nstops);
  if (n <= 0) return float4(0.0);
  if (n == 1) return u.col[0];
  float tc = clamp(t, 0.0, 1.0);
  if (tc < u.pos[0]) {
    int k = 0;
    while (k + 1 < n && u.pos[k + 1] == u.pos[0]) k++;
    return u.col[k];
  }
  if (tc >= u.pos[n - 1]) {
    int j = n - 1;
    while (j > 0 && u.pos[j - 1] == u.pos[n - 1]) j--;
    if (j == 0) return u.col[n - 1];
    j--;
    float uu = (tc - u.pos[j]) / (u.pos[n - 1] - u.pos[j]);
    return mix(u.col[j], u.col[n - 1], clamp(uu, 0.0, 1.0));
  }
  int L = 0;
  for (int i = 0; i < n; i++) {
    if (u.pos[i] <= tc) L = i;
    else break;
  }
  int R = L + 1;
  float uu = (tc - u.pos[L]) / (u.pos[R] - u.pos[L]);
  return mix(u.col[L], u.col[R], clamp(uu, 0.0, 1.0));
}
kernel void shade_multi(device uchar4 *io [[buffer(0)]],
                        constant MultiP &u [[buffer(1)]],
                        constant uint2 &dims [[buffer(2)]],
                        device float *cov [[buffer(3)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  float c = cov[i];
  if (c <= 0.0) return;
  float2 pc = float2(gid) + 0.5;
  float t = 0.0;
  switch (u.kind) {
    case 1: {
      float2 d = u.g1 - u.g0;
      float len2 = dot(d, d);
      if (len2 > 1e-12) t = dot(pc - u.g0, d) / len2;
      break;
    }
    case 2: {
      float dist = length(pc - u.g0);
      float f = max(1.0, u.g1.y - u.g1.x);
      t = (dist - u.g1.x) / f;
      break;
    }
    default: {
      float2 p = pc - u.g0;
      float2 q = abs(p) - (u.g1 - u.g2.x);
      float sd = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - u.g2.x;
      float f = max(1.0, u.g2.y);
      t = (sd + f * 0.5) / f;
      break;
    }
  }
  float4 src = msample_stops(t, u);
  float4 dd = float4(io[i]) * (1.0 / 255.0);
  float sa = clamp(src.a * u.alpha, 0.0, 1.0) * clamp(c, 0.0, 1.0);
  if (sa <= 0.0) return;
  float inv = 1.0 - sa;
  float3 rgb = src.rgb * sa + dd.rgb * inv;
  float a = sa + dd.a * inv;
  io[i] = uchar4(saturate(float4(rgb, a)) * 255.0 + 0.5);
}
