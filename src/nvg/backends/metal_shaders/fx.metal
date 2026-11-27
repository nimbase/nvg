#include <metal_stdlib>
using namespace metal;
// Unsharp mask mirroring scalar `unsharpMask`: premultiplied
// `original + amount * (original - blurred)`, divided back out by the
// original alpha. `orig` (buffer 4) is the pre-blur copy the caller
// stashed via `nvgmtl_copy`; `io` holds the blurred image and receives
// the result. CPU uses float64 while this uses float32, so the pair
// agrees within 2 LSB.
struct SharpP { float amount; };
kernel void unsharp(device uchar4 *io [[buffer(0)]],
                    constant SharpP &u [[buffer(1)]],
                    constant uint2 &dims [[buffer(2)]],
                    device uchar4 *orig [[buffer(4)]],
                    uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  uint i = gid.y * dims.x + gid.x;
  uchar4 o = orig[i];
  uchar4 b = io[i];
  if (o.a == 0u) {
    io[i] = uchar4(0, 0, 0, 0);
    return;
  }
  float oa = float(o.a);
  float3 op = float3(o.r, o.g, o.b) * oa;
  float3 bp = float3(b.r, b.g, b.b) * float(b.a);
  float3 sp = op + u.amount * (op - bp);
  float3 c = sp / oa;
  io[i] = uchar4(uchar3(saturate(c * (1.0 / 255.0)) * 255.0 + 0.5),
                 o.a);
}
// Mosaic/pixelation mirroring scalar `mosaic`: each cell averages its
// available pixels premultiplied (partial cells at the edges), integer
// round-half-up throughout, so output is byte-identical to the CPU.
// Reads pixels, writes aux; the caller copies aux back to pixels.
struct MosP { int cell; };
kernel void mosaic_avg(device uchar4 *src [[buffer(0)]],
                       constant MosP &u [[buffer(1)]],
                       constant uint2 &dims [[buffer(2)]],
                       device uchar4 *tmp [[buffer(3)]],
                       uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= dims.x || gid.y >= dims.y) return;
  int c = u.cell;
  int ox = (int(gid.x) / c) * c;
  int oy = (int(gid.y) / c) * c;
  uint3 accC = uint3(0);
  uint accA = 0u;
  uint n = 0u;
  for (int y = oy; y < oy + c && y < int(dims.y); y++) {
    for (int x = ox; x < ox + c && x < int(dims.x); x++) {
      uchar4 t = src[uint(y) * dims.x + uint(x)];
      accC += uint3(t.r, t.g, t.b) * uint(t.a);
      accA += uint(t.a);
      n++;
    }
  }
  uint3 rgb = accA > 0u ? (accC + accA / 2u) / accA : uint3(0);
  uint a = (accA + n / 2u) / n;
  tmp[gid.y * dims.x + gid.x] =
      uchar4(uchar3(rgb), uchar(a));
}
