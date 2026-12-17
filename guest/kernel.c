/* Minimal freestanding i386 kernel module.
 * No libc, compiler runtime, global constructors, or external symbols.
 * First mixed NASM/C calling-convention proof for WebViewOS.
 */
typedef unsigned int u32;

__attribute__((noinline, used))
u32 c_kernel_probe(void)
{
    return 0x43505242u; /* "CPRB" */
}
