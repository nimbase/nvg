// See metal_bridge.h. Manual retain/release (MRC): this file must also
// work when the host build does not enable ARC.
// NOTE: Nim only tracks this file's mtime for rebuilds, not the header's;
// touch this file after changing metal_bridge.h (e.g. NVGMTL_SLOTS).
// Slot count: keep in sync with MSlot* in nvg/metal.nim (27 slots).
#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include "metal_bridge.h"
#include <string.h>

@interface NvgMtlCtx : NSObject {
@public
  id<MTLDevice> dev;
  id<MTLCommandQueue> queue;
  id<MTLComputePipelineState> pipes[NVGMTL_SLOTS];
  id<MTLBuffer> bufs[NVGMTL_NBUFS];
  id<MTLTexture> pat;
  // Last async dispatch not yet waited on (nil when fully idle).
  // At most one is ever outstanding: every enqueue and every CPU
  // buffer access waits it out first (see syncInflight).
  id<MTLCommandBuffer> inflight;
  int w;
  int h;
}
@end

@implementation NvgMtlCtx
@end

int nvgmtl_device_count(void) {
  @autoreleasepool {
    NSArray<id<MTLDevice>> *all = MTLCopyAllDevices();
    return (int)[all count];
  }
}

void *nvgmtl_create(int w, int h) {
  @autoreleasepool {
    NSArray<id<MTLDevice>> *all = MTLCopyAllDevices();
    if ([all count] == 0 || w <= 0 || h <= 0) return NULL;
    NvgMtlCtx *c = [[NvgMtlCtx alloc] init];
    c->dev = [[all objectAtIndex:0] retain];
    c->queue = [[c->dev newCommandQueue] retain];
    for (int i = 0; i < NVGMTL_SLOTS; i++) c->pipes[i] = nil;
    for (int i = 0; i < NVGMTL_NBUFS; i++) c->bufs[i] = nil;
    c->pat = nil;
    for (int i = 0; i < NVGMTL_NBUFS; i++) {
      c->bufs[i] = [[c->dev newBufferWithLength:(NSUInteger)(w * h * 4)
                                        options:MTLResourceStorageModeShared] retain];
      if (c->bufs[i] == nil) {
        [c release];
        return NULL;
      }
    }
    c->inflight = nil;
    c->w = w;
    c->h = h;
    return (void *)c;
  }
}

void nvgmtl_destroy(void *p) {
  if (p == NULL) return;
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c->inflight != nil) {
      [c->inflight waitUntilCompleted];
      [c->inflight release];
      c->inflight = nil;
    }
    [c->dev release];
    [c->queue release];
    for (int i = 0; i < NVGMTL_SLOTS; i++) [c->pipes[i] release];
    for (int i = 0; i < NVGMTL_NBUFS; i++) [c->bufs[i] release];
    [c->pat release];
    [c release];
  }
}

// Wait out the outstanding async dispatch, if any. Called with the
// pool active at the top of every enqueue and every CPU buffer
// access, so Shared-storage memcpys never race an in-flight kernel
// and at most one dispatch is ever outstanding.
static void syncInflight(NvgMtlCtx *c) {
  if (c->inflight != nil) {
    [c->inflight waitUntilCompleted];
    [c->inflight release];
    c->inflight = nil;
  }
}

int nvgmtl_build(void *p, int slot, const char *src, int srclen,
    const char *name, int namelen) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || slot < 0 || slot >= NVGMTL_SLOTS) return -1;
    if (src == NULL || srclen <= 0 || name == NULL || namelen <= 0)
      return -2;
    // Process-wide pipeline cache: identical (device, source, entry)
    // builds compile once no matter how many contexts a process
    // creates (t_metal builds 40). Contexts keep their own retains;
    // cached pipelines are never evicted (a few dozen KB per entry).
    static NSMutableDictionary<NSString *,
      id<MTLComputePipelineState>> *cache = nil;
    if (cache == nil) cache = [[NSMutableDictionary alloc] init];
    uint64_t h = 1469598103934665603ull;
    for (int i = 0; i < srclen; i++) {
      h ^= (uint64_t)(unsigned char)src[i];
      h *= 1099511628211ull;
    }
    NSString *key = [NSString stringWithFormat:@"%p|%d|%.*s|%llx",
      c->dev, srclen, namelen, name, h];
    id<MTLComputePipelineState> hit = nil;
    @synchronized (cache) {
      hit = [cache objectForKey:key];
      if (hit != nil) [hit retain];
    }
    if (hit != nil) {
      [c->pipes[slot] release];
      c->pipes[slot] = hit;
      return 0;
    }
    NSString *s = [[NSString alloc] initWithBytes:src
                                           length:(NSUInteger)srclen
                                         encoding:NSUTF8StringEncoding];
    if (s == nil) return -2;
    NSString *n =
        [[NSString alloc] initWithBytes:name length:(NSUInteger)namelen
                               encoding:NSUTF8StringEncoding];
    if (n == nil) {
      [s release];
      return -2;
    }
    NSError *err = nil;
    id<MTLLibrary> lib = [c->dev newLibraryWithSource:s options:nil error:&err];
    [s release];
    if (lib == nil) return -3;
    id<MTLFunction> fn = [lib newFunctionWithName:n];
    [n release];
    [lib release];
    if (fn == nil) return -4;
    id<MTLComputePipelineState> ps =
        [c->dev newComputePipelineStateWithFunction:fn error:&err];
    [fn release];
    if (ps == nil) return -5;
    [c->pipes[slot] release];
    c->pipes[slot] = [ps retain];
    @synchronized (cache) {
      [cache setObject:ps forKey:key];
    }
    [ps release];
    return 0;
  }
}

static void dispatchInner(NvgMtlCtx *c, int slot, const void *params,
    int paramslen, int ox, int oy, int rw, int rh, int wait) {
  syncInflight(c);
  uint32_t dims[4] = {(uint32_t)c->w, (uint32_t)c->h,
    (uint32_t)ox, (uint32_t)oy};
  id<MTLCommandBuffer> cb = [c->queue commandBuffer];
  id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
  [ce setComputePipelineState:c->pipes[slot]];
  [ce setBuffer:c->bufs[0] offset:0 atIndex:0];
  if (params != NULL && paramslen > 0)
    [ce setBytes:params length:(NSUInteger)paramslen atIndex:1];
  [ce setBytes:dims length:sizeof(dims) atIndex:2];
  // Aux doubles as full-size byte scratch (e.g. the blur passes
  // ping-pong RGBA8 through it); bufs[2] is spare (e.g. unsharp
  // keeps the original there). Kernels that ignore a binding
  // simply never declare it.
  [ce setBuffer:c->bufs[1] offset:0 atIndex:3];
  [ce setBuffer:c->bufs[2] offset:0 atIndex:4];
  [ce setTexture:c->pat atIndex:0];
  NSUInteger tx = (NSUInteger)rw < 16 ? (NSUInteger)rw : 16;
  NSUInteger ty = (NSUInteger)rh < 16 ? (NSUInteger)rh : 16;
  [ce dispatchThreads:MTLSizeMake((NSUInteger)rw, (NSUInteger)rh, 1)
      threadsPerThreadgroup:MTLSizeMake(tx, ty, 1)];
  [ce endEncoding];
  [cb commit];
  if (wait) {
    [cb waitUntilCompleted];
  } else {
    c->inflight = [cb retain];
    [cb release];
  }
}

void nvgmtl_fill(void *p, int slot, const void *params, int paramslen) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || slot < 0 || slot >= NVGMTL_SLOTS) return;
    if (c->pipes[slot] == nil) return;
    dispatchInner(c, slot, params, paramslen, 0, 0, c->w, c->h, 1);
  }
}

void nvgmtl_fill_at(void *p, int slot, const void *params,
    int paramslen, int ox, int oy, int rw, int rh) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || slot < 0 || slot >= NVGMTL_SLOTS) return;
    if (c->pipes[slot] == nil) return;
    if (ox < 0 || oy < 0 || rw <= 0 || rh <= 0) return;
    if (ox + rw > c->w || oy + rh > c->h) return;
    dispatchInner(c, slot, params, paramslen, ox, oy, rw, rh, 1);
  }
}

// Async twin of `nvgmtl_fill`: the previous dispatch (if any) is
// waited out, the new one is committed and retained as inflight, and
// control returns immediately. Pair with `nvgmtl_sync` before reading
// results back (every other bridge entry already syncs, so only an
// explicit result read needs it).
void nvgmtl_fill_async(void *p, int slot, const void *params,
    int paramslen) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || slot < 0 || slot >= NVGMTL_SLOTS) return;
    if (c->pipes[slot] == nil) return;
    dispatchInner(c, slot, params, paramslen, 0, 0, c->w, c->h, 0);
  }
}

// Async rect-scoped twin (`fill_at` dispatch, `fill_async` waiting).
// Empty or out-of-range rects are a no-op.
void nvgmtl_fill_async_at(void *p, int slot, const void *params,
    int paramslen, int ox, int oy, int rw, int rh) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || slot < 0 || slot >= NVGMTL_SLOTS) return;
    if (c->pipes[slot] == nil) return;
    if (ox < 0 || oy < 0 || rw <= 0 || rh <= 0) return;
    if (ox + rw > c->w || oy + rh > c->h) return;
    dispatchInner(c, slot, params, paramslen, ox, oy, rw, rh, 0);
  }
}

// Wait out the outstanding async dispatch, if any. No-op when idle.
void nvgmtl_sync(void *p) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL) return;
    syncInflight(c);
  }
}

int nvgmtl_pattern(void *p, const unsigned char *px, int w, int h) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || px == NULL || w <= 0 || h <= 0) return -1;
    syncInflight(c);
    MTLTextureDescriptor *td =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                           width:w height:h
                                                        mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [c->dev newTextureWithDescriptor:td];
    if (t == nil) return -2;
    MTLRegion rg = MTLRegionMake2D(0, 0, w, h);
    [t replaceRegion:rg mipmapLevel:0 withBytes:px bytesPerRow:w * 4];
    [c->pat release];
    c->pat = [t retain];
    [t release];
    return 0;
  }
}

void nvgmtl_copy(void *p, int dstSlot, int srcSlot) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL) return;
    if (dstSlot < 0 || dstSlot >= NVGMTL_NBUFS) return;
    if (srcSlot < 0 || srcSlot >= NVGMTL_NBUFS) return;
    syncInflight(c);
    id<MTLCommandBuffer> cb = [c->queue commandBuffer];
    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
    [bl copyFromBuffer:c->bufs[srcSlot] sourceOffset:0
        toBuffer:c->bufs[dstSlot] destinationOffset:0
        size:(NSUInteger)(c->w * c->h * 4)];
    [bl endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
  }
}

void nvgmtl_upload(void *p, int slot, const unsigned char *src) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || src == NULL) return;
    if (slot < 0 || slot >= NVGMTL_NBUFS) return;
    syncInflight(c);
    memcpy([c->bufs[slot] contents], src, (size_t)(c->w * c->h * 4));
  }
}

void nvgmtl_readback(void *p, int slot, unsigned char *dst) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || dst == NULL) return;
    if (slot < 0 || slot >= NVGMTL_NBUFS) return;
    syncInflight(c);
    memcpy(dst, [c->bufs[slot] contents], (size_t)(c->w * c->h * 4));
  }
}

void nvgmtl_zero(void *p, int slot) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL) return;
    if (slot < 0 || slot >= NVGMTL_NBUFS) return;
    syncInflight(c);
    memset([c->bufs[slot] contents], 0, (size_t)(c->w * c->h * 4));
  }
}

void nvgmtl_upload_rect(void *p, int slot, const unsigned char *src,
    int frameW, int x, int y, int rw, int rh) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || src == NULL) return;
    if (slot < 0 || slot >= NVGMTL_NBUFS) return;
    if (frameW != c->w || x < 0 || y < 0 || rw <= 0 || rh <= 0) return;
    if (x + rw > c->w || y + rh > c->h) return;
    syncInflight(c);
    unsigned char *buf = (unsigned char *)[c->bufs[slot] contents];
    size_t rowBytes = (size_t)rw * 4;
    for (int i = 0; i < rh; i++) {
      memcpy(buf + ((size_t)(y + i) * (size_t)c->w + (size_t)x) * 4,
        src + ((size_t)(y + i) * (size_t)frameW + (size_t)x) * 4, rowBytes);
    }
  }
}

void nvgmtl_readback_rect(void *p, int slot, unsigned char *dst,
    int frameW, int x, int y, int rw, int rh) {
  @autoreleasepool {
    NvgMtlCtx *c = (NvgMtlCtx *)p;
    if (c == NULL || dst == NULL) return;
    if (slot < 0 || slot >= NVGMTL_NBUFS) return;
    if (frameW != c->w || x < 0 || y < 0 || rw <= 0 || rh <= 0) return;
    if (x + rw > c->w || y + rh > c->h) return;
    syncInflight(c);
    unsigned char *buf = (unsigned char *)[c->bufs[slot] contents];
    size_t rowBytes = (size_t)rw * 4;
    for (int i = 0; i < rh; i++) {
      memcpy(dst + ((size_t)(y + i) * (size_t)frameW + (size_t)x) * 4,
        buf + ((size_t)(y + i) * (size_t)c->w + (size_t)x) * 4, rowBytes);
    }
  }
}

int nvgmtl_device_name(void *p, char *dst, int cap) {
  NvgMtlCtx *c = (NvgMtlCtx *)p;
  if (c == NULL || dst == NULL || cap <= 0) return -1;
  @autoreleasepool {
    const char *s = [[c->dev name] UTF8String];
    int n = 0;
    while (s[n] != '\0' && n < cap - 1) {
      dst[n] = s[n];
      n++;
    }
    dst[n] = '\0';
    return n;
  }
}
