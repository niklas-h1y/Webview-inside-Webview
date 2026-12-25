#include <assert.h>
#include <stdint.h>
#include <stdio.h>
typedef struct { int32_t x, y; uint32_t z; } wos3d_vertex;
typedef struct { uint32_t *pixels, *depth, width, height, stride_pixels; } wos3d_surface;
void wos3d_clear(wos3d_surface *, uint32_t, uint32_t);
uint32_t wos3d_triangle(wos3d_surface *, const wos3d_vertex *,
 const wos3d_vertex *, const wos3d_vertex *, uint32_t);
#define FP(n) ((int32_t)((n) * 65536))
int main(void) {
 uint32_t pixels[64], depth[64]; wos3d_surface s={pixels,depth,8,8,8};
 wos3d_vertex a={FP(1),FP(1),100}, b={FP(7),FP(1),100}, c={FP(1),FP(7),100};
 wos3d_vertex na={FP(1),FP(1),50}, nb={FP(7),FP(1),50}, nc={FP(1),FP(7),50};
 wos3d_clear(&s,0x112233,0xffffffffu);
 assert(wos3d_triangle(&s,&a,&b,&c,0xff0000)>0);
 assert(pixels[2*8+2]==0xff0000 && depth[2*8+2]==100);
 assert(wos3d_triangle(&s,&a,&b,&c,0x00ff00)==0);
 assert(pixels[2*8+2]==0xff0000);
 assert(wos3d_triangle(&s,&na,&nb,&nc,0x0000ff)>0);
 assert(pixels[2*8+2]==0x0000ff && depth[2*8+2]==50);
 assert(wos3d_triangle(&s,&a,&a,&a,0)==0);
 a.x=FP(20); b.x=FP(24); c.x=FP(20);
 a.y=FP(20); b.y=FP(20); c.y=FP(24);
 assert(wos3d_triangle(&s,&a,&b,&c,0xffffff)==0);
 wos3d_clear(&s,0x010203,0xffffffffu);
 assert(pixels[0]==0x010203 && depth[0]==0xffffffffu);
 assert(pixels[63]==0x010203 && depth[63]==0xffffffffu);
 puts("PASS: software 3D triangle rasterizer and depth-buffer smoke test");
 return 0;
}
