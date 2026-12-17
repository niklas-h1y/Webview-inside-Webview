/* Compact, position-fixed layout for the freestanding guest C module. */
ENTRY(c_kernel_entry)
SECTIONS
{
    . = 0x00016000;
    .text : { KEEP(*(.text.c_kernel_entry)) *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) }
    .bss : { *(.bss .bss.*) *(COMMON) }
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) *(.eh_frame_hdr*) }
}
