/* Minimal freestanding software triangle rasterizer for WebViewOS.
 * Coordinates are signed 16.16 screen-space pixels. Smaller depth is nearer.
 * Color is packed 0x00RRGGBB. This first milestone is flat-shaded triangles.
 */
#include <stdint.h>
#include <stddef.h>

typedef struct { int32_t x, y; uint32_t z; } wos3d_vertex;
typedef struct {
    uint32_t *pixels, *depth;
    uint32_t width, height, stride_pixels;
} wos3d_surface;

static int64_t edge(const wos3d_vertex *a, const wos3d_vertex *b,
                    int64_t x, int64_t y)
{
    return ((int64_t)b->x - a->x) * (y - a->y) -
           ((int64_t)b->y - a->y) * (x - a->x);
}
static int32_t floor16(int32_t v)
{
    if (v >= 0) return v >> 16;
    return -(int32_t)(((uint32_t)(-(int64_t)v) + 65535u) >> 16);
}
static int32_t ceil16(int32_t v)
{
    if (v >= 0) return (int32_t)(((uint32_t)v + 65535u) >> 16);
    return -(int32_t)((uint32_t)(-(int64_t)v) >> 16);
}
/* Compute floor(numerator * 65536 / denominator) without overflowing
 * intermediate 64-bit multiplication for large screen-space triangles. */
static uint32_t ratio16(uint64_t numerator, uint64_t denominator)
{
    uint32_t result = 0;
    unsigned int bit;
    if (denominator == 0) return 0;
    for (bit = 0; bit < 16; ++bit) {
        result <<= 1;
        numerator <<= 1;
        if (numerator >= denominator) {
            numerator -= denominator;
            result |= 1u;
        }
    }
    return result;
}
void wos3d_clear(wos3d_surface *s, uint32_t color, uint32_t depth)
{
    uint32_t y;
    if (!s || !s->pixels || !s->depth || !s->width || !s->height ||
        s->stride_pixels < s->width) return;
    for (y = 0; y < s->height; ++y) {
        uint32_t x;
        size_t row = (size_t)y * s->stride_pixels;
        for (x = 0; x < s->width; ++x) {
            s->pixels[row + x] = color;
            s->depth[row + x] = depth;
        }
    }
}
uint32_t wos3d_triangle(wos3d_surface *s, const wos3d_vertex *a,
                        const wos3d_vertex *b, const wos3d_vertex *c,
                        uint32_t color)
{
    int64_t area, minx, miny, maxx, maxy, x, y;
    uint32_t written = 0;
    if (!s || !a || !b || !c || !s->pixels || !s->depth ||
        !s->width || !s->height || s->stride_pixels < s->width) return 0;
    area = edge(a, b, c->x, c->y);
    if (!area) return 0;
    if (area < 0) {
        const wos3d_vertex *swap = b; b = c; c = swap; area = -area;
    }
    minx = floor16(a->x); if (floor16(b->x) < minx) minx = floor16(b->x);
    if (floor16(c->x) < minx) minx = floor16(c->x);
    miny = floor16(a->y); if (floor16(b->y) < miny) miny = floor16(b->y);
    if (floor16(c->y) < miny) miny = floor16(c->y);
    maxx = ceil16(a->x); if (ceil16(b->x) > maxx) maxx = ceil16(b->x);
    if (ceil16(c->x) > maxx) maxx = ceil16(c->x);
    maxy = ceil16(a->y); if (ceil16(b->y) > maxy) maxy = ceil16(b->y);
    if (ceil16(c->y) > maxy) maxy = ceil16(c->y);
    if (minx < 0) minx = 0;
    if (miny < 0) miny = 0;
    if (maxx > s->width) maxx = s->width;
    if (maxy > s->height) maxy = s->height;
    if (minx >= maxx || miny >= maxy) return 0;
    for (y = miny; y < maxy; ++y) for (x = minx; x < maxx; ++x) {
        int64_t px = (x << 16) + 32768, py = (y << 16) + 32768;
        int64_t w0 = edge(b, c, px, py), w1 = edge(c, a, px, py);
        int64_t w2 = edge(a, b, px, py);
        uint32_t q0, q1, q2, z;
        size_t index;
        if (w0 < 0 || w1 < 0 || w2 < 0) continue;
        q0 = ratio16((uint64_t)w0, (uint64_t)area);
        q1 = ratio16((uint64_t)w1, (uint64_t)area);
        q2 = ratio16((uint64_t)w2, (uint64_t)area);
        z = (uint32_t)(((uint64_t)a->z * q0 +
                        (uint64_t)b->z * q1 +
                        (uint64_t)c->z * q2) >> 16);
        index = (size_t)y * s->stride_pixels + (size_t)x;
        if (z < s->depth[index]) {
            s->depth[index] = z;
            s->pixels[index] = color & 0x00FFFFFFu;
            ++written;
        }
    }
    return written;
}
