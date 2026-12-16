BITS 16
ORG 0x10000

start:
    cli
    mov ax, cs
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xFFF0

    ; Ask the BIOS for the physical memory map while BIOS services are available.
    call collect_e820

    ; Enable A20 through the fast gate.
    in al, 0x92
    or al, 2
    and al, 0xFE
    out 0x92, al

    ; Load flat 32-bit code/data descriptors and enter protected mode.
    lgdt [gdt_descriptor - 0x10000]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword 0x08:protected_entry

align 8
gdt_start:
    dq 0x0000000000000000
    dq 0x00CF9A000000FFFF
    dq 0x00CF92000000FFFF
gdt_end:

gdt_descriptor:
    dw gdt_end - gdt_start - 1
    dd gdt_start

[BITS 32]
protected_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x90000
    cld

    ; Build a small physical-frame allocator from the BIOS E820 map, then
    ; identity-map the first 4 MiB so kernel data, VGA, and page tables remain
    ; accessible after paging is enabled.
    call memory_init
    call paging_init

    ; Clear the complete 80x25 VGA text buffer before drawing the kernel
    ; banner, so no SeaBIOS or bootloader characters remain visible.
    mov edi, 0xB8000
    mov ecx, 1000
    mov eax, 0x07200720
    rep stosd
    mov edi, 0xB8000

    call serial_init
    mov esi, boot_signal
    call serial_print

    mov edi, 0xB8000
    mov esi, banner
    call puts
    mov esi, subtitle
    call puts
    mov esi, rule
    call puts
    mov esi, pm_message
    call puts
    mov esi, shell_hint
    call puts
    mov esi, prompt
    call puts

.shell:
    call read_key
    cmp al, 13
    je .submit
    cmp al, 8
    je .backspace
    test al, al
    jz .shell
    cmp byte [input_length], 63
    jae .shell
    movzx ebx, byte [input_length]
    mov [input_buffer + ebx], al
    inc byte [input_length]
    mov ah, 0x07
    mov [edi], ax
    add edi, 2
    jmp .shell

.backspace:
    cmp byte [input_length], 0
    je .shell
    dec byte [input_length]
    sub edi, 2
    mov word [edi], 0x0720
    jmp .shell

.submit:
    movzx ebx, byte [input_length]
    mov byte [input_buffer + ebx], 0
    call newline
    mov esi, input_buffer
    mov ebp, cmd_help
    call match_command
    jnc .help
    mov esi, input_buffer
    mov ebp, cmd_about
    call match_command
    jnc .about
    mov esi, input_buffer
    mov ebp, cmd_version
    call match_command
    jnc .version
    mov esi, input_buffer
    mov ebp, cmd_clear
    call match_command
    jnc .clear
    mov esi, input_buffer
    mov ebp, cmd_mem
    call match_command
    jnc .mem
    mov esi, input_buffer
    mov ebp, cmd_alloc
    call match_command
    jnc .alloc
    cmp byte [input_length], 0
    je .next
    mov esi, unknown
    call puts
    jmp .next
.help:
    mov esi, help_text
    call puts
    jmp .next
.about:
    mov esi, about_text
    call puts
    jmp .next
.version:
    mov esi, version_text
    call puts
    jmp .next
.mem:
    mov esi, memory_text
    call puts
    jmp .next
.alloc:
    call allocate_frame
    test eax, eax
    jz .alloc_failed
    push eax
    mov esi, allocated_text
    call puts
    pop eax
    call print_hex32
    call newline
    jmp .next
.alloc_failed:
    mov esi, no_frames_text
    call puts
    jmp .next
.clear:
    mov edi, 0xB8000
    mov ecx, 2000
    mov ax, 0x0720
    rep stosw
    mov edi, 0xB8000
.next:
    mov byte [input_length], 0
    mov esi, prompt
    call puts
    jmp .shell

; Print zero-terminated DS:ESI to VGA text memory.
puts:
    lodsb
    test al, al
    jz .done
    cmp al, 10
    je .linefeed
    cmp al, 13
    je puts
    mov ah, 0x07
    mov [edi], ax
    add edi, 2
    jmp puts
.linefeed:
    call newline
    jmp puts
.done:
    ret

newline:
    mov eax, edi
    sub eax, 0xB8000
    xor edx, edx
    mov ebx, 160
    div ebx
    inc eax
    imul eax, 160
    add eax, 0xB8000
    mov edi, eax
    ret

; Match ESI input with EBP command. Carry clear means equal.
match_command:
.next_char:
    lodsb
    cmp al, [ebp]
    jne .different
    inc ebp
    test al, al
    jnz .next_char
    clc
    ret
.different:
    stc
    ret

; Poll the PS/2 controller and translate the small set of keys used by
; the shell commands. Ignore key releases and unsupported keys.
read_key:
.wait:
    in al, 0x64
    test al, 1
    jz .wait
    in al, 0x60
    test al, 0x80
    jnz .wait
    cmp al, 0x1C
    je .enter
    cmp al, 0x0E
    je .bksp
    cmp al, 0x23
    je .h
    cmp al, 0x12
    je .e
    cmp al, 0x26
    je .l
    cmp al, 0x19
    je .p
    cmp al, 0x1E
    je .a
    cmp al, 0x30
    je .b
    cmp al, 0x18
    je .o
    cmp al, 0x16
    je .u
    cmp al, 0x14
    je .t
    cmp al, 0x2F
    je .v
    cmp al, 0x13
    je .r
    cmp al, 0x1F
    je .s
    cmp al, 0x17
    je .i
    cmp al, 0x31
    je .n
    cmp al, 0x2E
    je .c
    cmp al, 0x32
    je .m
    cmp al, 0x39
    je .space
    xor al, al
    ret
.enter:
    mov al, 13
    ret
.bksp:
    mov al, 8
    ret
.h: mov al, 'h'
    ret
.e: mov al, 'e'
    ret
.l: mov al, 'l'
    ret
.p: mov al, 'p'
    ret
.a: mov al, 'a'
    ret
.b: mov al, 'b'
    ret
.o: mov al, 'o'
    ret
.u: mov al, 'u'
    ret
.t: mov al, 't'
    ret
.v: mov al, 'v'
    ret
.r: mov al, 'r'
    ret
.s: mov al, 's'
    ret
.i: mov al, 'i'
    ret
.n: mov al, 'n'
    ret
.c: mov al, 'c'
    ret
.m: mov al, 'm'
    ret
.space:
    mov al, ' '
    ret

banner db '  WebViewOS',10,0
subtitle db '  A browser-first x86 operating system',10,0
rule db '  ------------------------------------',10,0
pm_message db '  Protected Mode active (32-bit).',10,0
shell_hint db '  Minimal shell ready. Type help.',10,10,0
prompt db '  webviewos> ',0
unknown db '  Unknown command. Type help.',10,0
help_text db '  Commands: help, about, version, clear, mem, alloc',10,0
memory_text db '  E820 memory map loaded; paging: 4 MiB identity map.',10,'  Frame allocator: 4 KiB pages; type alloc to test.',10,0
allocated_text db '  Allocated 4 KiB frame at 0x',0
no_frames_text db '  No free physical frames available.',10,0
about_text db '  WebViewOS 32-bit protected-mode kernel.',10,0
version_text db '  WebViewOS kernel prototype 0.3 (32-bit protected mode)',10,0
cmd_help db 'help',0
cmd_about db 'about',0
cmd_version db 'version',0
cmd_clear db 'clear',0
cmd_mem db 'mem',0
cmd_alloc db 'alloc',0
hex_digits db '0123456789ABCDEF'
frame_next dd 0
frame_limit dd 0
memory_map_count dw 0
input_length db 0
input_buffer times 64 db 0

[BITS 16]
; Collect up to 32 BIOS E820 memory-map entries into physical address 0x5000.
; This must run in real mode, before the BIOS is no longer callable.
collect_e820:
    push es
    push di
    push bp
    xor bp, bp
    xor ax, ax
    mov es, ax
    mov di, 0x5000
.next_entry:
    cmp bp, 32
    jae .done
    mov dword [es:di+20], 1
    mov eax, 0xE820
    mov edx, 0x534D4150
    mov ecx, 24
    int 0x15
    jc .done
    cmp eax, 0x534D4150
    jne .done
    inc bp
    add di, 24
    test ebx, ebx
    jnz .next_entry
.done:
    mov ax, cs
    mov ds, ax
    mov [memory_map_count - 0x10000], bp
    pop bp
    pop di
    pop es
    mov ax, cs
    mov es, ax
    ret

[BITS 32]
; Select a usable E820 region extending beyond 2 MiB. The first 2 MiB are
; reserved for the boot environment, kernel, stack, VGA, and page tables.
memory_init:
    mov dword [frame_next], 0x00200000
    mov dword [frame_limit], 0
    mov esi, 0x5000
    movzx ecx, word [memory_map_count]
.scan:
    test ecx, ecx
    jz .done
    cmp dword [esi+16], 1
    jne .next
    cmp dword [esi+4], 0
    jne .next
    cmp dword [esi+12], 0
    jne .next
    mov eax, [esi]
    cmp eax, 0x00200000
    ja .next
    add eax, [esi+8]
    jc .cap
    cmp eax, 0x00200000
    jbe .next
    and eax, 0xFFFFF000
    mov [frame_limit], eax
    ret
.cap:
    mov dword [frame_limit], 0xFFFFF000
    ret
.next:
    add esi, 24
    dec ecx
    jmp .scan
.done:
    ret

; Identity-map physical addresses 0..4 MiB with 4 KiB pages.
paging_init:
    mov edi, 0x91000
    xor eax, eax
    mov ecx, 1024
    rep stosd

    mov edi, 0x92000
    mov eax, 0x00000003
    mov ecx, 1024
.fill_table:
    mov [edi], eax
    add eax, 0x1000
    add edi, 4
    loop .fill_table

    mov dword [0x91000], 0x00092003
    mov eax, 0x00091000
    mov cr3, eax
    mov eax, cr0
    or eax, 0x80000000
    mov cr0, eax
    jmp short .paging_on
.paging_on:
    ret

; Return the next available 4 KiB physical frame in EAX, or zero on exhaustion.
allocate_frame:
    mov eax, [frame_next]
    cmp eax, [frame_limit]
    jae .empty
    add dword [frame_next], 0x1000
    ret
.empty:
    xor eax, eax
    ret

; Display EAX as eight hexadecimal digits without a prefix.
print_hex32:
    pushad
    mov ebx, eax
    mov ecx, 8
.digit:
    rol ebx, 4
    mov eax, ebx
    shr eax, 28
    and eax, 0x0F
    mov al, [hex_digits+eax]
    mov ah, 0x07
    mov [edi], ax
    add edi, 2
    loop .digit
    popad
    ret

; COM1 boot signal consumed by the host status UI.
serial_init:
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dx, 0x3FB
    mov al, 0x80
    out dx, al
    mov dx, 0x3F8
    mov al, 1
    out dx, al
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dx, 0x3FB
    mov al, 3
    out dx, al
    ret

serial_print:
    lodsb
    test al, al
    jz .done
.wait:
    mov dx, 0x3FD
    in al, dx
    test al, 0x20
    jz .wait
    mov al, [esi-1]
    mov dx, 0x3F8
    out dx, al
    jmp serial_print
.done:
    ret

boot_signal db 'WEBVIEW_OS_BOOTED',13,10,0
