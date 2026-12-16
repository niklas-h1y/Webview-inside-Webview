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

.input:
    xor ah, ah
    int 0x16
    cmp al, 13
    je .newline
    cmp al, 8
    je .backspace
    cmp al, 32
    jb .input
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp .input
.newline:
    mov si, newline
    call print
    jmp .input
.backspace:
    mov si, erase
    call print
    jmp .input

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
hint db 13,10,'  Assembly kernel prototype - keyboard input is active.',13,10,0
newline db 13,10,'  > ',0
erase db 8,' ',8,0
ready_message db 'WEBVIEW_OS_BOOTED',13,10,0
