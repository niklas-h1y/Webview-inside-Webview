BITS 16
ORG 0x0000

start:
    cli
    mov ax, cs
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0xFFF0
    sti

    mov ax, 0x0003
    int 0x10

    mov si, banner
    call print
    mov si, subtitle
    call print
    mov si, rule
    call print
    mov si, status
    call print
    mov si, hint
    call print

    call serial_init
    mov si, ready_message
    call serial_print

    mov si, prompt
    call print

.input:
    xor ah, ah
    int 0x16
    cmp al, 13
    je .submit
    cmp al, 8
    je .backspace
    cmp al, 32
    jb .input
    cmp byte [input_length], 63
    jae .input

    xor bx, bx
    mov bl, [input_length]
    mov [input_buffer + bx], al
    inc byte [input_length]

    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp .input

.backspace:
    cmp byte [input_length], 0
    je .input
    dec byte [input_length]
    mov si, erase
    call print
    jmp .input

.submit:
    mov al, [input_length]
    xor ah, ah
    mov bx, ax
    mov byte [input_buffer + bx], 0
    mov si, newline
    call print

    mov si, input_buffer
    mov di, cmd_help
    call match_command
    jnc .help
    mov si, input_buffer
    mov di, cmd_clear
    call match_command
    jnc .clear
    mov si, input_buffer
    mov di, cmd_about
    call match_command
    jnc .about
    mov si, input_buffer
    mov di, cmd_version
    call match_command
    jnc .version
    cmp byte [input_length], 0
    je .next_prompt
    mov si, unknown
    call print
    jmp .next_prompt

.help:
    mov si, help_text
    call print
    jmp .next_prompt
.clear:
    mov ax, 0x0003
    int 0x10
    jmp .next_prompt
.about:
    mov si, about_text
    call print
    jmp .next_prompt
.version:
    mov si, version_text
    call print

.next_prompt:
    mov byte [input_length], 0
    mov si, prompt
    call print
    jmp .input

; Compare zero-terminated DS:SI and ES:DI strings.
; Carry clear means equal; carry set means different.
match_command:
.compare:
    lodsb
    cmp al, [es:di]
    jne .different
    inc di
    test al, al
    jnz .compare
    clc
    ret
.different:
    stc
    ret

print:
    lodsb
    test al, al
    jz .done
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp print
.done:
    ret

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
    mov dx, 0x3FA
    mov al, 0xC7
    out dx, al
    mov dx, 0x3FC
    mov al, 0x0B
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
    mov al, [si-1]
    mov dx, 0x3F8
    out dx, al
    jmp serial_print
.done:
    ret

banner db 13,10,'  WebViewOS',13,10,0
subtitle db '  A browser-first x86 operating system',13,10,0
rule db '  ------------------------------------',13,10,0
status db '  Kernel booted successfully.',13,10,0
hint db 13,10,'  Minimal command shell ready. Type help.',13,10,0
prompt db 13,10,'  webviewos> ',0
newline db 13,10,0
erase db 8,' ',8,0
unknown db '  Unknown command. Type help.',13,10,0
help_text db '  Commands: help, about, version, clear',13,10,0
about_text db '  WebViewOS is an experimental x86 guest OS.',13,10,0
version_text db '  WebViewOS kernel prototype 0.2 (16-bit real mode)',13,10,0
cmd_help db 'help',0
cmd_clear db 'clear',0
cmd_about db 'about',0
cmd_version db 'version',0
ready_message db 'WEBVIEW_OS_BOOTED',13,10,0
input_length db 0
input_buffer times 64 db 0
