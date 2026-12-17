#include <stdio.h>
#include <string.h>

#define malloc wos_malloc
#define free wos_free
#define calloc wos_calloc
#define realloc wos_realloc
#define memset wos_memset
#define memcpy wos_memcpy
#define memmove wos_memmove
#define memchr wos_memchr
#define memcmp wos_memcmp
#define strlen wos_strlen
#define strncmp wos_strncmp
#define strncasecmp wos_strncasecmp
#define strncpy wos_strncpy
#define strdup wos_strdup
#define abs wos_abs
#define time wos_time
#define bsearch wos_bsearch
#define tolower wos_tolower
#define strtol wos_strtol
#define strtoul wos_strtoul
#define snprintf wos_snprintf
#define vsnprintf wos_vsnprintf
#include "../guest/netsurf_runtime.c"
#undef malloc
#undef free
#undef calloc
#undef realloc
#undef memset
#undef memcpy
#undef memmove
#undef memchr
#undef memcmp
#undef strlen
#undef strncmp
#undef strncasecmp
#undef strncpy
#undef strdup
#undef abs
#undef time
#undef bsearch
#undef tolower
#undef strtol
#undef strtoul
#undef snprintf
#undef vsnprintf

static unsigned char test_heap[8192];

int main(void)
{
    unsigned char *a, *b, *c;
    wos_heap_init(test_heap, sizeof(test_heap));

    a = (unsigned char *)wos_malloc(100);
    b = (unsigned char *)wos_calloc(32, 4);
    if (!a || !b) return 1;
    for (unsigned int i = 0; i < 100; ++i) a[i] = (unsigned char)i;
    for (unsigned int i = 0; i < 128; ++i) if (b[i] != 0) return 2;

    wos_free(a);
    c = (unsigned char *)wos_malloc(80);
    if (!c) return 3;
    wos_memset(c, 0x5a, 80);
    if (c[0] != 0x5a || c[79] != 0x5a) return 4;

    b = (unsigned char *)wos_realloc(b, 256);
    if (!b) return 5;
    for (unsigned int i = 0; i < 128; ++i) if (b[i] != 0) return 6;

    wos_free(b);
    wos_free(c);
    a = (unsigned char *)wos_malloc(7000);
    if (!a) return 7;
    wos_free(a);
    a = (unsigned char *)wos_malloc(7800);
    if (!a) return 8;

    {
        char formatted[64], *end = (char *)0;
        if (wos_snprintf(formatted, sizeof(formatted), "h=%02x n=%d", 10u, -7) != 10)
            return 9;
        if (strcmp(formatted, "h=0a n=-7") != 0) return 10;
        if (wos_strtol("-123", &end, 10) != -123 || *end != 0) return 11;
        if (wos_strtoul("0x2a", &end, 0) != 42 || *end != 0) return 12;
        if (wos_tolower('Q') != 'q') return 13;
        
    }
    puts("PASS: freestanding heap, memory/string, integer parsing and formatting runtime.");
    return 0;
}
