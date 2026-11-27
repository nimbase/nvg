#include <metal_stdlib>
using namespace metal;
// Deterministic lattice hash mirroring scalar `hashPixel`: uint32
// wraparound throughout (MSL unsigned overflow and signed->unsigned
// conversion both wrap mod 2^32, matching Nim's bit-preserving
// cast), so both backends compute the same bits. Stateless and
// position-only: each thread owns its pixel.
uint hashPixel(int xi, int yi, uint seed, uint salt) {
  uint h = uint(xi) * 374761393u + uint(yi) * 668265263u +
      seed * 1442695041u + salt * 2246822519u;
  h = (h ^ (h >> 13)) * 1274126177u;
  return h ^ (h >> 16);
}
// Uniform map mirroring scalar `noiseDelta`: top 16 hash bits,
// multiply-shift into [-a, +a] (product fits 32 bits, no wrap).
int noiseMap(uint h, int a) {
  return int(((h >> 16) * uint(2 * a + 1)) >> 16) - a;
}
struct NoiseP { int amp; uint seed; int mode; };
kernel void noise_mono(device uchar4 *io [[buffer(0)]],
                       constant NoiseP &u [[buffer(1)]],
                       constant uint2 &dims [[buffer(2)]],
                       uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  int a = u.amp;
  int d;
  if (u.mode == 0) {
    d = noiseMap(hashPixel(int(gid.x), int(gid.y), u.seed, 0u), a);
  } else {
    int u0 = noiseMap(hashPixel(int(gid.x), int(gid.y), u.seed, 0u), a) + a;
    int u1 = noiseMap(hashPixel(int(gid.x), int(gid.y), u.seed, 1u), a) + a;
    int u2 = noiseMap(hashPixel(int(gid.x), int(gid.y), u.seed, 2u), a) + a;
    d = int(uint(u0 + u1 + u2 + 1) / 3u) - a;
  }
  uint i = gid.y * dims.x + gid.x;
  uchar4 p = io[i];
  int3 v = int3(p.r, p.g, p.b) + d;
  io[i] = uchar4(uchar3(clamp(v, 0, 255)), p.a);
}
kernel void noise_color(device uchar4 *io [[buffer(0)]],
                        constant NoiseP &u [[buffer(1)]],
                        constant uint2 &dims [[buffer(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  int a = u.amp;
  int d[3];
  for (int c = 0; c < 3; c++) {
    if (u.mode == 0) {
      d[c] = noiseMap(hashPixel(int(gid.x), int(gid.y), u.seed,
                                uint(c)), a);
    } else {
      int u0 = noiseMap(hashPixel(int(gid.x), int(gid.y), u.seed,
                                  uint(c * 3)), a) + a;
      int u1 = noiseMap(hashPixel(int(gid.x), int(gid.y), u.seed,
                                  uint(c * 3 + 1)), a) + a;
      int u2 = noiseMap(hashPixel(int(gid.x), int(gid.y), u.seed,
                                  uint(c * 3 + 2)), a) + a;
      d[c] = int(uint(u0 + u1 + u2 + 1) / 3u) - a;
    }
  }
  uint i = gid.y * dims.x + gid.x;
  uchar4 p = io[i];
  int3 v = int3(p.r, p.g, p.b) + int3(d[0], d[1], d[2]);
  io[i] = uchar4(uchar3(clamp(v, 0, 255)), p.a);
}
