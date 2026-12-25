/* Minimal freestanding C runtime for the NetSurf guest port.
 * No host libc is used. The heap is a caller-supplied physical memory range.
 */
typedef unsigned int size_t;
typedef unsigned int u32;
typedef unsigned char u8;
#include <stdarg.h>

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

int strcmp(const char *a, const char *b)
{
    while (*a && *a == *b) { ++a; ++b; }
    return (unsigned char)*a < (unsigned char)*b ? -1 :
           (unsigned char)*a > (unsigned char)*b ? 1 : 0;
}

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


int tolower(int ch)
{
    return ch >= 'A' && ch <= 'Z' ? ch + ('a' - 'A') : ch;
}

void *bsearch(const void *key, const void *base, size_t count,
              size_t width, int (*compare)(const void *, const void *))
{
    size_t low = 0, high = count;
    while (low < high) {
        size_t mid = low + (high - low) / 2u;
        const void *item = (const u8 *)base + mid * width;
        int order = compare(key, item);
        if (order == 0) return (void *)item;
        if (order < 0) high = mid;
        else low = mid + 1u;
    }
    return (void *)0;
}

static unsigned long parse_unsigned(const char *text, char **end, int base)
{
    const char *p = text;
    unsigned long value = 0;
    int digit, any = 0;
    while (*p == ' ' || (*p >= 9 && *p <= 13)) ++p;
    if (*p == '+') ++p;
    if (base == 0) {
        if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) { base = 16; p += 2; }
        else if (p[0] == '0') base = 8;
        else base = 10;
    } else if (base == 16 && p[0] == '0' &&
               (p[1] == 'x' || p[1] == 'X')) p += 2;
    while (*p) {
        if (*p >= '0' && *p <= '9') digit = *p - '0';
        else if (*p >= 'a' && *p <= 'z') digit = *p - 'a' + 10;
        else if (*p >= 'A' && *p <= 'Z') digit = *p - 'A' + 10;
        else break;
        if (digit >= base) break;
        value = value * (unsigned int)base + (unsigned int)digit;
        any = 1;
        ++p;
    }
    if (end != (char **)0) *end = (char *)(any ? p : text);
    return any ? value : 0;
}

unsigned long strtoul(const char *text, char **end, int base)
{
    return parse_unsigned(text, end, base);
}

long strtol(const char *text, char **end, int base)
{
    const char *p = text;
    int negative = 0;
    unsigned long value;
    while (*p == ' ' || (*p >= 9 && *p <= 13)) ++p;
    if (*p == '-') { negative = 1; ++p; }
    else if (*p == '+') ++p;
    value = parse_unsigned(p, end, base);
    if (negative) return -(long)value;
    return (long)value;
}

static void format_char(char *dst, size_t capacity, size_t *written,
                        char ch)
{
    if (*written + 1u < capacity) dst[*written] = ch;
    ++*written;
}

int vsnprintf(char *dst, size_t capacity, const char *format, va_list args)
{
    size_t written = 0;
    while (*format) {
        if (*format != '%') {
            format_char(dst, capacity, &written, *format++);
            continue;
        }
        ++format;
        if (*format == '%') {
            format_char(dst, capacity, &written, '%');
            ++format;
            continue;
        }
        {
            int zero = 0, left = 0, width = 0, precision = -1;
            int is_long = 0, is_size = 0, is_negative = 0;
            char conversion, digits[32];
            unsigned long value = 0;
            unsigned int digit_count = 0, pad, i;
            unsigned int base = 10;
            const char *string_value = (const char *)0;
            while (*format == '0' || *format == '-' || *format == '+') {
                if (*format == '0') zero = 1;
                if (*format == '-') left = 1;
                ++format;
            }
            while (*format >= '0' && *format <= '9') {
                width = width * 10 + (*format++ - '0');
                if (width > 128) width = 128;
            }
            if (*format == '.') {
                ++format; precision = 0;
                while (*format >= '0' && *format <= '9') {
                    precision = precision * 10 + (*format++ - '0');
                    if (precision > 128) precision = 128;
                }
            }
            if (*format == 'l') { is_long = 1; ++format; if (*format == 'l') ++format; }
            else if (*format == 'z') { is_size = 1; ++format; }
            conversion = *format ? *format++ : 0;
            if (conversion == 's') {
                string_value = va_arg(args, const char *);
                if (string_value == (const char *)0) string_value = "(null)";
                digit_count = (unsigned int)strlen(string_value);
                if (precision >= 0 && digit_count > (unsigned int)precision)
                    digit_count = (unsigned int)precision;
                pad = width > (int)digit_count ? (unsigned int)width - digit_count : 0;
                if (!left) for (i = 0; i < pad; ++i) format_char(dst, capacity, &written, ' ');
                for (i = 0; i < digit_count; ++i) format_char(dst, capacity, &written, string_value[i]);
                if (left) for (i = 0; i < pad; ++i) format_char(dst, capacity, &written, ' ');
                continue;
            }
            if (conversion == 'c') {
                char ch = (char)va_arg(args, int);
                format_char(dst, capacity, &written, ch);
                continue;
            }
            if (conversion == 'd' || conversion == 'i') {
                long signed_value = is_long ? va_arg(args, long) : va_arg(args, int);
                if (signed_value < 0) { is_negative = 1; value = (unsigned long)(-signed_value); }
                else value = (unsigned long)signed_value;
            } else if (conversion == 'u' || conversion == 'x' ||
                       conversion == 'X' || conversion == 'o' ||
                       conversion == 'p') {
                if (conversion == 'x' || conversion == 'X' || conversion == 'p') base = 16;
                else if (conversion == 'o') base = 8;
                if (conversion == 'p') value = (unsigned long)va_arg(args, void *);
                else if (is_long || is_size) value = va_arg(args, unsigned long);
                else value = va_arg(args, unsigned int);
            } else {
                format_char(dst, capacity, &written, '%');
                if (conversion) format_char(dst, capacity, &written, conversion);
                continue;
            }
            do {
                unsigned int digit = (unsigned int)(value % base);
                digits[digit_count++] = (char)(digit < 10 ? '0' + digit :
                    (conversion == 'X' ? 'A' : 'a') + digit - 10);
                value /= base;
            } while (value && digit_count < sizeof(digits));
            while (precision > (int)digit_count && digit_count < sizeof(digits))
                digits[digit_count++] = '0';
            pad = width > (int)(digit_count + (unsigned int)is_negative) ?
                  (unsigned int)width - digit_count - (unsigned int)is_negative : 0;
            if (!left && !zero) for (i = 0; i < pad; ++i) format_char(dst, capacity, &written, ' ');
            if (is_negative) format_char(dst, capacity, &written, '-');
            if (!left && zero) for (i = 0; i < pad; ++i) format_char(dst, capacity, &written, '0');
            while (digit_count) format_char(dst, capacity, &written, digits[--digit_count]);
            if (left) for (i = 0; i < pad; ++i) format_char(dst, capacity, &written, ' ');
        }
    }
    if (capacity) dst[written < capacity ? written : capacity - 1u] = 0;
    return (int)written;
}

int snprintf(char *dst, size_t capacity, const char *format, ...)
{
    int result;
    va_list args;
    va_start(args, format);
    result = vsnprintf(dst, capacity, format, args);
    va_end(args);
    return result;
}
