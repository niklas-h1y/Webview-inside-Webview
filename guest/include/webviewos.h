#ifndef WEBVIEWOS_KERNEL_H
#define WEBVIEWOS_KERNEL_H

typedef unsigned int u32;
typedef unsigned char u8;
typedef void (*emit_fn)(u8);

void *c_memset(void *destination, int value, u32 length);
void *c_memcpy(void *destination, const void *source, u32 length);
u32 c_strlen(const char *text);
void *c_malloc(u32 size);
void c_heap_reset(void);
u32 c_kernel_entry(u32 operation, emit_fn out, const char *html, u32 length);

#endif
