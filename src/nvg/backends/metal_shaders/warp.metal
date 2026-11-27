#include <metal_stdlib>
using namespace metal;
// Bilinear sampler mirroring scalar `sampleBilinearClamp`:
// straight-space taps with clamp edges and the premultiplied
// transparent guard. CPU uses float64, this uses float32, so warp
// pairs agree within 1 LSB.
float4 bilinClamp(device uchar4 *src, uint2 dims, float fx, float fy) {
  int x0 = int(floor(fx));
  int y0 = int(floor(fy));
  float tx = clamp(fx - float(x0), 0.0, 1.0);
  float ty = clamp(fy - float(y0), 0.0, 1.0);
  float4 acc = float4(0.0);
  for (int j = 0; j <= 1; j++) {
    for (int i = 0; i <= 1; i++) {
      int xi = clamp(x0 + i, 0, int(dims.x) - 1);
      int yi = clamp(y0 + j, 0, int(dims.y) - 1);
      float4 t = float4(src[uint(yi) * dims.x + uint(xi)]) *
          (1.0 / 255.0);
      float w = (i == 0 ? 1.0 - tx : tx) *
                (j == 0 ? 1.0 - ty : ty);
      acc += float4(t.rgb * t.a, t.a) * w;
    }
  }
  if (acc.a > 1e-6) return float4(acc.rgb / acc.a, acc.a);
  return float4(0.0);
}
struct RippleP { float amp; float period; float phase; float _p; };
kernel void warp_ripple(device uchar4 *src [[buffer(0)]],
                        constant RippleP &u [[buffer(1)]],
                        constant uint2 &dims [[buffer(2)]],
                        device uchar4 *tmp [[buffer(3)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  float k = 2.0 * 3.14159265 / u.period;
  float sx = float(gid.x) + u.amp * sin(k * float(gid.y) + u.phase);
  float sy = float(gid.y) + u.amp * sin(k * float(gid.x) + u.phase);
  float4 c = bilinClamp(src, dims, sx, sy);
  tmp[gid.y * dims.x + gid.x] = uchar4(saturate(c) * 255.0 + 0.5);
}
struct SwirlP { float cx; float cy; float radius; float angle; };
kernel void warp_swirl(device uchar4 *src [[buffer(0)]],
                       constant SwirlP &u [[buffer(1)]],
                       constant uint2 &dims [[buffer(2)]],
                       device uchar4 *tmp [[buffer(3)]],
                       uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  float dx = float(gid.x) - u.cx;
  float dy = float(gid.y) - u.cy;
  float d = sqrt(dx * dx + dy * dy);
  uint i = gid.y * dims.x + gid.x;
  if (d >= u.radius) {
    tmp[i] = src[i];
    return;
  }
  float t = u.angle * (1.0 - d / u.radius);
  float c = cos(t);
  float sn = sin(t);
  float4 col = bilinClamp(src, dims, u.cx + dx * c + dy * sn,
                          u.cy - dx * sn + dy * c);
  tmp[i] = uchar4(saturate(col) * 255.0 + 0.5);
}
// Hashed value noise mirroring scalar `valueNoise`/`fbm`: lattice
// bits are exactly representable in float32 (u24 / 2^24), but fBm
// summation runs float32 here vs float64 on the CPU, so turbulence
// pairs agree within 2 LSB.
uint thash(int xi, int yi, uint seed, uint salt) {
  uint h = uint(xi) * 374761393u + uint(yi) * 668265263u +
      seed * 1442695041u + salt * 2246822519u;
  h = (h ^ (h >> 13)) * 1274126177u;
  return h ^ (h >> 16);
}
float latVal(int xi, int yi, uint seed) {
  return float(thash(xi, yi, seed, 0u) >> 8) / 16777216.0;
}
float vfade(float t) {
  return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}
float vnoise(float x, float y, uint seed) {
  int xi = int(floor(x));
  int yi = int(floor(y));
  float xf = x - float(xi);
  float yf = y - float(yi);
  float u = vfade(xf);
  float v = vfade(yf);
  float a = latVal(xi, yi, seed);
  float b = latVal(xi + 1, yi, seed);
  float c = latVal(xi, yi + 1, seed);
  float d = latVal(xi + 1, yi + 1, seed);
  return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v;
}
float fbm(float x, float y, float freq, int oct, uint seed) {
  float amp = 1.0;
  float f = freq;
  float sum = 0.0;
  float norm = 0.0;
  for (int o = 0; o < oct; o++) {
    sum += amp * vnoise(x * f, y * f, seed);
    norm += amp;
    amp *= 0.5;
    f *= 2.0;
  }
  return sum / norm;
}
struct TurbP { float freq; int oct; uint seed; int _p; };
kernel void field_turb(device uchar4 *io [[buffer(0)]],
                       constant TurbP &u [[buffer(1)]],
                       constant uint2 &dims [[buffer(2)]],
                       uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  float n = fbm(float(gid.x), float(gid.y), u.freq, u.oct, u.seed);
  uchar v = uchar(saturate(n) * 255.0 + 0.5);
  uint i = gid.y * dims.x + gid.x;
  uchar4 p = io[i];
  io[i] = uchar4(v, v, v, p.a);
}
struct WarpP { float freq; float amp; int oct; uint seed; };
kernel void warp_domain(device uchar4 *src [[buffer(0)]],
                        constant WarpP &u [[buffer(1)]],
                        constant uint2 &dims [[buffer(2)]],
                        device uchar4 *tmp [[buffer(3)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  float nx = fbm(float(gid.x), float(gid.y), u.freq, u.oct, u.seed) -
      0.5;
  float ny = fbm(float(gid.x), float(gid.y), u.freq, u.oct,
                 u.seed ^ 0x9E3779B9u) - 0.5;
  float4 c = bilinClamp(src, dims,
      float(gid.x) + nx * 2.0 * u.amp,
      float(gid.y) + ny * 2.0 * u.amp);
  tmp[gid.y * dims.x + gid.x] = uchar4(saturate(c) * 255.0 + 0.5);
}
// Directional blur mirroring scalar `motionBlur`: `taps` bilinear
// samples along the segment, premultiplied average with the
// transparent guard. Degrees in, full 360 circle, same modulo
// normalization as the CPU (any value works). float32 math, so the
// pair agrees within 1 LSB.
struct MotionP { float degrees; float length; int taps; int _p; };
kernel void motion_blur(device uchar4 *src [[buffer(0)]],
                        constant MotionP &u [[buffer(1)]],
                        constant uint2 &dims [[buffer(2)]],
                        device uchar4 *tmp [[buffer(3)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  float th = u.degrees * 3.14159265 / 180.0;
  float dx = cos(th);
  float dy = sin(th);
  float step = u.length / float(u.taps - 1);
  float mid = float(u.taps - 1) * 0.5;
  float n = float(u.taps);
  float3 accC = float3(0.0);
  float accA = 0.0;
  for (int i = 0; i < u.taps; i++) {
    float t = (float(i) - mid) * step;
    float4 c = bilinClamp(src, dims, float(gid.x) + dx * t,
                          float(gid.y) + dy * t);
    accC += c.rgb * c.a;
    accA += c.a;
  }
  float4 o;
  if (accA > 1e-6) o = float4(accC / accA, accA / n);
  else o = float4(0.0);
  tmp[gid.y * dims.x + gid.x] = uchar4(saturate(o) * 255.0 + 0.5);
}
