#include <metal_stdlib>
using namespace metal;
// Nearest-filter pattern fill mirroring scalar `sample` for pkPattern
// with ifNearest at pixel centers, identity map. texel fetch via
// texture.read needs no sampler. flags bit 0 = repeatX, 1 = repeatY,
// 2 = flipY.
struct PatP {
  float2 o; float2 e; float4 tint; float ang; float _p0; uint2 img;
  uint flags;
};
kernel void fill_pattern_nearest(device uchar4 *out [[buffer(0)]],
                                 constant PatP &u [[buffer(1)]],
                                 constant uint2 &dims [[buffer(2)]],
                                 texture2d<float, access::read> img [[texture(0)]],
                                 uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  float2 q = float2(gid) + 0.5 - u.o;
  float ca = cos(u.ang);
  float sa = sin(u.ang);
  float uu = (ca * q.x + sa * q.y) / u.e.x;
  float vv = (-sa * q.x + ca * q.y) / u.e.y;
  if ((u.flags & 4u) != 0u) vv = 1.0 - vv;
  int W = int(u.img.x);
  int H = int(u.img.y);
  int xi = int(floor(uu * float(W)));
  int yi = int(floor(vv * float(H)));
  if ((u.flags & 1u) != 0u) {
    xi = ((xi % W) + W) % W;
  } else {
    xi = clamp(xi, 0, W - 1);
  }
  if ((u.flags & 2u) != 0u) {
    yi = ((yi % H) + H) % H;
  } else {
    yi = clamp(yi, 0, H - 1);
  }
  float4 t = img.read(uint2(uint(xi), uint(yi)));
  float4 c = float4(t.rgb * u.tint.rgb, t.a * u.tint.a);
  out[gid.y * dims.x + gid.x] = uchar4(saturate(c) * 255.0 + 0.5);
}
