#include <metal_stdlib>
using namespace metal;
// Bilinear pattern fill mirroring scalar `sampleImage`: premultiplied
// accumulation with the transparent guard, then tint. Same `PatP`
// params as the nearest kernel; requires a non-nearest image.
struct PatP {
  float2 o; float2 e; float4 tint; float ang; float _p0; uint2 img;
  uint flags;
};
kernel void fill_pattern_bilinear(device uchar4 *out [[buffer(0)]],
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
  float fx = uu * float(W) - 0.5;
  float fy = vv * float(H) - 0.5;
  int x0 = int(floor(fx));
  int y0 = int(floor(fy));
  float tx = clamp(fx - float(x0), 0.0, 1.0);
  float ty = clamp(fy - float(y0), 0.0, 1.0);
  float4 acc = float4(0.0);
  for (int j = 0; j <= 1; j++) {
    for (int i = 0; i <= 1; i++) {
      int xi = x0 + i;
      int yi = y0 + j;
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
      float w = (i == 0 ? 1.0 - tx : tx) * (j == 0 ? 1.0 - ty : ty);
      acc += float4(t.rgb * t.a, t.a) * w;
    }
  }
  float4 c;
  if (acc.a > 1e-6) {
    c = float4(acc.rgb / acc.a, acc.a);
  } else {
    c = float4(0.0);
  }
  c = float4(c.rgb * u.tint.rgb, c.a * u.tint.a);
  out[gid.y * dims.x + gid.x] = uchar4(saturate(c) * 255.0 + 0.5);
}
