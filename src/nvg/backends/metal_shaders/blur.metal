#include <metal_stdlib>
using namespace metal;
// Separable box blur in premultiplied space, mirroring scalar
// `boxBlur`: taps accumulate rgb*a and a as uints, color divides by
// total alpha (transparent when zero), alpha averages over the
// window. Integer round-half-up throughout, so output is
// byte-identical to the CPU. Horizontal pass reads pixels and writes
// the aux buffer as bytes; vertical pass reads aux and writes pixels.
// (GPUs keep direct taps here; the O(pixels) running sums live on the
// CPU side where a single thread owns each row. Shared-memory tiling
// or downsampling would be the next step for very large radii.)
struct BlurP { int radius; };
kernel void blur_h(device uchar4 *src [[buffer(0)]],
                   constant BlurP &u [[buffer(1)]],
                   constant uint2 &dims [[buffer(2)]],
                   device uchar4 *tmp [[buffer(3)]],
                   uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  int r = u.radius;
  uint3 accC = uint3(0);
  uint accA = 0u;
  for (int k = -r; k <= r; k++) {
    int xx = clamp(int(gid.x) + k, 0, int(dims.x) - 1);
    uchar4 t = src[gid.y * dims.x + uint(xx)];
    accC += uint3(t.r, t.g, t.b) * uint(t.a);
    accA += uint(t.a);
  }
  uint n = uint(2 * r + 1);
  uint3 c = accA > 0u ? (accC + accA / 2u) / accA : uint3(0);
  uint a = (accA + n / 2u) / n;
  tmp[gid.y * dims.x + gid.x] = uchar4(uchar3(c), uchar(a));
}
kernel void blur_v(device uchar4 *dst [[buffer(0)]],
                   constant BlurP &u [[buffer(1)]],
                   constant uint2 &dims [[buffer(2)]],
                   device uchar4 *tmp [[buffer(3)]],
                   uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  int r = u.radius;
  uint3 accC = uint3(0);
  uint accA = 0u;
  for (int k = -r; k <= r; k++) {
    int yy = clamp(int(gid.y) + k, 0, int(dims.y) - 1);
    uchar4 t = tmp[uint(yy) * dims.x + gid.x];
    accC += uint3(t.r, t.g, t.b) * uint(t.a);
    accA += uint(t.a);
  }
  uint n = uint(2 * r + 1);
  uint3 c = accA > 0u ? (accC + accA / 2u) / accA : uint3(0);
  uint a = (accA + n / 2u) / n;
  dst[gid.y * dims.x + gid.x] = uchar4(uchar3(c), uchar(a));
}
