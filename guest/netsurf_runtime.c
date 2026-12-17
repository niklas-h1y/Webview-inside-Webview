/* Minimal freestanding C runtime for the NetSurf guest port.
 * No host libc is used. The heap is a caller-supplied physical memory range.
 */
typedef unsigned int size_t;
typedef unsigned int u32;
typedef unsigned char u8;

#define HEAP_MAGIC 0x574F5348u
#define BLOCK_USED 0x55534544u
#define BLOCK_FREE 0x46524545u
#define ALIGN8(v) (((v) + 7u) & ~7u)

typedef struct heap_block {
    u32 size;       /* payload bytes */
    u32 magic;
    u32 state;
    u32 reserved;
} heap_block;

static u8 *heap_begin;
static u8 *heap_end;

void wos_heap_init(void *start, u32 length)
{
    u32 address = ((u32)start + 7u) & ~7u;
    u32 end = ((u32)start + length) & ~7u;
    heap_begin = (u8 *)address;
    heap_end = (u8 *)end;
    if (end > address + sizeof(heap_block) + 8u) {
        heap_block *first = (heap_block *)heap_begin;
        first->size = end - address - sizeof(heap_block);
        first->magic = HEAP_MAGIC;
        first->state = BLOCK_FREE;
        first->reserved = 0;
    } else {
        heap_begin = heap_end = (u8 *)0;
    }
}

static void coalesce(void)
{
    heap_block *block;
    if (heap_begin == (u8 *)0) return;
    block = (heap_block *)heap_begin;
    while ((u8 *)block + sizeof(*block) <= heap_end) {
        u8 *next_addr = (u8 *)block + sizeof(*block) + block->size;
        if (block->magic != HEAP_MAGIC || next_addr > heap_end) return;
        if (next_addr == heap_end) return;
        {
            heap_block *next = (heap_block *)next_addr;
            if (next->magic != HEAP_MAGIC) return;
            if (block->state == BLOCK_FREE && next->state == BLOCK_FREE) {
                block->size += sizeof(*next) + next->size;
                continue;
            }
            block = next;
        }
    }
}

void *malloc(size_t requested)
{
    heap_block *block;
    u32 size = ALIGN8(requested ? requested : 1u);
    if (heap_begin == (u8 *)0 || size < requested) return (void *)0;
    block = (heap_block *)heap_begin;
    while ((u8 *)block + sizeof(*block) <= heap_end) {
        u8 *next_addr = (u8 *)block + sizeof(*block) + block->size;
        if (block->magic != HEAP_MAGIC || next_addr > heap_end) return (void *)0;
        if (block->state == BLOCK_FREE && block->size >= size) {
            u32 remainder = block->size - size;
            if (remainder >= sizeof(heap_block) + 8u) {
                heap_block *split = (heap_block *)((u8 *)block + sizeof(*block) + size);
                split->size = remainder - sizeof(*split);
                split->magic = HEAP_MAGIC;
                split->state = BLOCK_FREE;
                split->reserved = 0;
                block->size = size;
            }
            block->state = BLOCK_USED;
            return (u8 *)block + sizeof(*block);
        }
        if (next_addr == heap_end) break;
        block = (heap_block *)next_addr;
    }
    return (void *)0;
}

void free(void *ptr)
{
    heap_block *block;
    if (ptr == (void *)0 || heap_begin == (u8 *)0) return;
    if ((u8 *)ptr < heap_begin + sizeof(heap_block) || (u8 *)ptr >= heap_end) return;
    block = (heap_block *)((u8 *)ptr - sizeof(heap_block));
    if (block->magic != HEAP_MAGIC || block->state != BLOCK_USED) return;
    block->state = BLOCK_FREE;
    coalesce();
}

void *calloc(size_t count, size_t size)
{
    u32 total = count * size;
    u8 *memory;
    if (count != 0 && total / count != size) return (void *)0;
    memory = (u8 *)malloc(total);
    if (memory == (u8 *)0) return (void *)0;
    for (u32 i = 0; i < total; ++i) memory[i] = 0;
    return memory;
}

void *realloc(void *ptr, size_t size)
{
    heap_block *block;
    void *replacement;
    u32 old_size;
    if (ptr == (void *)0) return malloc(size);
    if (size == 0) { free(ptr); return (void *)0; }
    block = (heap_block *)((u8 *)ptr - sizeof(heap_block));
    if (block->magic != HEAP_MAGIC || block->state != BLOCK_USED) return (void *)0;
    old_size = block->size;
    if (size <= old_size) return ptr;
    replacement = malloc(size);
    if (replacement == (void *)0) return (void *)0;
    for (u32 i = 0; i < old_size; ++i) ((u8 *)replacement)[i] = ((u8 *)ptr)[i];
    free(ptr);
    return replacement;
}

void *memset(void *dst, int value, size_t length)
{
    u8 *out = (u8 *)dst;
    for (u32 i = 0; i < length; ++i) out[i] = (u8)value;
    return dst;
}

void *memcpy(void *dst, const void *src, size_t length)
{
    u8 *out = (u8 *)dst;
    const u8 *in = (const u8 *)src;
    for (u32 i = 0; i < length; ++i) out[i] = in[i];
    return dst;
}

void *memmove(void *dst, const void *src, size_t length)
{
    u8 *out = (u8 *)dst;
    const u8 *in = (const u8 *)src;
    if (out < in) {
        for (u32 i = 0; i < length; ++i) out[i] = in[i];
    } else if (out > in) {
        for (u32 i = length; i != 0; --i) out[i - 1] = in[i - 1];
    }
    return dst;
}

void *memchr(const void *src, int value, size_t length)
{
    const u8 *in = (const u8 *)src;
    for (u32 i = 0; i < length; ++i) if (in[i] == (u8)value) return (void *)(in + i);
    return (void *)0;
}

int memcmp(const void *left, const void *right, size_t length)
{
    const u8 *a = (const u8 *)left, *b = (const u8 *)right;
    for (u32 i = 0; i < length; ++i) if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    return 0;
}

size_t strlen(const char *s) { size_t n = 0; while (s[n]) ++n; return n; }

int strncmp(const char *a, const char *b, size_t n)
{
    for (u32 i = 0; i < n; ++i) {
        u8 x = (u8)a[i], y = (u8)b[i];
        if (x != y) return x < y ? -1 : 1;
        if (x == 0) return 0;
    }
    return 0;
}

int strncasecmp(const char *a, const char *b, size_t n)
{
    for (u32 i = 0; i < n; ++i) {
        u8 x = (u8)a[i], y = (u8)b[i];
        if (x >= 'A' && x <= 'Z') x = (u8)(x + 32);
        if (y >= 'A' && y <= 'Z') y = (u8)(y + 32);
        if (x != y) return x < y ? -1 : 1;
        if (x == 0) return 0;
    }
    return 0;
}

char *strncpy(char *dst, const char *src, size_t n)
{
    u32 i = 0;
    while (i < n && src[i]) { dst[i] = src[i]; ++i; }
    while (i < n) dst[i++] = 0;
    return dst;
}

char *strdup(const char *src)
{
    size_t n = strlen(src) + 1u;
    char *copy = (char *)malloc(n);
    if (copy != (char *)0) memcpy(copy, src, n);
    return copy;
}

int abs(int value) { return value < 0 ? -value : value; }

/* No RTC interface is exposed to C yet; callers receive an epoch of zero. */
long time(long *result)
{
    if (result != (long *)0) *result = 0;
    return 0;
}
