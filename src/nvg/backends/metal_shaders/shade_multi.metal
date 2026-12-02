#include <metal_stdlib>
using namespace metal;
// Multi-stop coverage-driven composite for linear (kind 1), radial
// (kind 2) and box (kind 3) gradients with up to 8 normalized stops,
// under any CompOp. Stop lookup mirrors scalar `sampleStops`
// (last-wins duplicates, degenerate end segments); geometry and the
// blend helpers mirror `shadeMsl` (kept in sync by the blend tests).
struct MultiP {
  uint kind;
  float alpha;
  float2 g0;
  float2 g1;
  float2 g2;
  uint nstops;
  float pos[8];
  uint op;
  float _mpad[2];
  float4 col[8];
  float2 mapA; float2 mapB; float2 mapT;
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
float mblendM(uint op, float cs, float cb) {
  switch (op) {
    case 11: return cs * cb;
    case 12: return cs + cb - cs * cb;
    case 13:
      return cb <= 0.5 ? 2.0 * cs * cb
                       : 1.0 - 2.0 * (1.0 - cs) * (1.0 - cb);
    case 14: return min(cs, cb);
    case 15: return max(cs, cb);
    case 16:
      if (cs <= 0.0) return 0.0;
      if (cb >= 1.0) return 1.0;
      return min(1.0, cs / (1.0 - cb));
    case 17:
      if (cs >= 1.0) return 1.0;
      if (cb <= 0.0) return 0.0;
      return 1.0 - min(1.0, (1.0 - cs) / cb);
    case 18:
      return cs <= 0.5 ? 2.0 * cs * cb
                       : 1.0 - 2.0 * (1.0 - cs) * (1.0 - cb);
    case 19: {
      if (cs <= 0.5) return cb - (1.0 - 2.0 * cs) * cb * (1.0 - cb);
      float d = cb <= 0.25 ? ((16.0 * cb - 12.0) * cb + 4.0) * cb
                           : sqrt(cb);
      return cb + (2.0 * cs - 1.0) * (d - cb);
    }
    case 20: return abs(cs - cb);
    default: return cs + cb - 2.0 * cs * cb;
  }
}
float mlumM(float3 c) { return 0.3 * c.r + 0.59 * c.g + 0.11 * c.b; }
float3 mclipM(float3 c) {
  float l = mlumM(c);
  float n = min(c.r, min(c.g, c.b));
  float x = max(c.r, max(c.g, c.b));
  float3 r = c;
  if (n < 0.0) r = l + ((c - l) * l / (l - n));
  if (x > 1.0) r = l + ((r - l) * (1.0 - l) / (x - l));
  return r;
}
float3 msetlumM(float3 c, float l) {
  float d = l - mlumM(c);
  return mclipM(c + d);
}
float msatM(float3 c) {
  return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
}
float3 msetsatM(float3 c, float s) {
  float vals[3] = {c.r, c.g, c.b};
  float mx = max(c.r, max(c.g, c.b));
  float mn = min(c.r, min(c.g, c.b));
  if (mx == mn) return float3(0.0);
  int iMax = c.r == mx ? 0 : (c.g == mx ? 1 : 2);
  int iMin = c.r == mn ? 0 : (c.g == mn ? 1 : 2);
  int iMid = 3 - iMax - iMin;
  float o[3] = {0.0, 0.0, 0.0};
  o[iMax] = s;
  o[iMid] = ((vals[iMid] - vals[iMin]) * s) / (vals[iMax] - vals[iMin]);
  return float3(o[0], o[1], o[2]);
}
kernel void shade_multi(device uchar4 *io [[buffer(0)]],
                        constant MultiP &u [[buffer(1)]],
                        constant uint4 &dims [[buffer(2)]],
                        device float *cov [[buffer(3)]],
                        uint2 gid [[thread_position_in_grid]]) {
  uint2 xy = gid + uint2(dims.z, dims.w);
  if (xy.x >= dims.x || xy.y >= dims.y) return;
  uint i = xy.y * dims.x + xy.x;
  float c = cov[i];
  if (c <= 0.0) return;
  float2 pc = float2(xy) + 0.5;
  float2 pu = float2(dot(u.mapA, pc) + u.mapT.x,
                     dot(u.mapB, pc) + u.mapT.y);
  float t = 0.0;
  switch (u.kind) {
    case 1: {
      float2 d = u.g1 - u.g0;
      float len2 = dot(d, d);
      if (len2 > 1e-12) t = dot(pu - u.g0, d) / len2;
      break;
    }
    case 2: {
      float dist = length(pu - u.g0);
      float f = max(1.0, u.g1.y - u.g1.x);
      t = (dist - u.g1.x) / f;
      break;
    }
    default: {
      float2 p = pu - u.g0;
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
  if (u.op == 0u) {
    if (sa <= 0.0) return;
    float inv = 1.0 - sa;
    float3 rgb = src.rgb * sa + dd.rgb * inv;
    float a = sa + dd.a * inv;
    io[i] = uchar4(saturate(float4(rgb, a)) * 255.0 + 0.5);
    return;
  }
  float3 sr3 = src.rgb;
  float3 csr = sr3 * sa;
  float3 cdr = dd.rgb * dd.a;
  float da = dd.a;
  float3 cor;
  float ao;
  switch (u.op) {
    case 1: cor = csr * da; ao = sa * da; break;
    case 2: cor = csr * (1.0 - da); ao = sa * (1.0 - da); break;
    case 3: cor = csr * da + cdr * (1.0 - sa); ao = da; break;
    case 4: cor = csr * (1.0 - da) + cdr; ao = sa + da * (1.0 - sa); break;
    case 5: cor = cdr * sa; ao = da * sa; break;
    case 6: cor = cdr * (1.0 - sa); ao = da * (1.0 - sa); break;
    case 7: cor = csr * (1.0 - da) + cdr * sa; ao = sa; break;
    case 8:
      cor = csr + cdr;
      ao = min(1.0, sa + da);
      break;
    case 9: cor = csr; ao = sa; break;
    case 10:
      cor = csr * (1.0 - da) + cdr * (1.0 - sa);
      ao = sa + da - 2.0 * sa * da;
      break;
    default: {
      float3 br = float3(mblendM(u.op, sr3.r, dd.r),
                         mblendM(u.op, sr3.g, dd.g),
                         mblendM(u.op, sr3.b, dd.b));
      if (u.op >= 22u) {
        float3 sc = sr3;
        float3 dc = dd.rgb;
        if (u.op == 22u) {
          br = msetlumM(msetsatM(sc, msatM(dc)), mlumM(dc));
        } else if (u.op == 23u) {
          br = msetlumM(msetsatM(dc, msatM(sc)), mlumM(dc));
        } else if (u.op == 24u) {
          br = msetlumM(sc, mlumM(dc));
        } else {
          br = msetlumM(dc, mlumM(sc));
        }
      }
      cor = (1.0 - da) * sa * sr3 + (1.0 - sa) * da * dd.rgb + sa * da * br;
      ao = sa + da * (1.0 - sa);
      break;
    }
  }
  if (ao <= 1e-6) {
    io[i] = uchar4(0, 0, 0, 0);
  } else {
    io[i] = uchar4(saturate(float4(cor / ao, ao)) * 255.0 + 0.5);
  }
}
