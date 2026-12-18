BITS 16
ORG 0x7C00

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti
    mov [boot_drive], dl
    mov al, 'B'
    out 0xE9, al

    ; Load 1,072 sectors (536 KiB) for the kernel and HTML5 engine.
    ; Requests are split at floppy-track and 64 KiB DMA boundaries.
    ; QEMU debug-port markers trace each BIOS transfer during CI.
    mov ax, 0x1000
    mov es, ax
    xor bx, bx
    push es
    push bx
    push cx
    push dx
    mov ah, 0x02
    mov al, 17
    mov ch, 0
    mov cl, 2
    mov dh, 0
    mov dl, [boot_drive]
    int 0x13
    pop dx
    pop cx
    pop bx
    pop es
    jc disk_error
    mov al, '1'
    out 0xE9, al

    mov bx, 17*512
    mov si, 58
    mov ch, 0
    mov dh, 1
.read_full_track:
    ; Keep each BIOS transfer inside a 64 KiB ES:BX window.
    cmp bx, 0xDC00
    jbe .buffer_ready
    mov ax, es
    add ax, 0x0E00
    mov es, ax
    sub bx, 0xE000
.buffer_ready:
    push es
    push bx
    push cx
    push dx
    push si
    mov al, 'a'
    out 0xE9, al
    mov ah, 0x02
    mov al, 18
    mov cl, 1
    mov dl, [boot_drive]
    int 0x13
    pop si
    pop dx
    pop cx
    pop bx
    pop es
    jc disk_error
    mov al, 'b'
    out 0xE9, al

    add bx, 18*512
    jnc .buffer_advanced
    mov ax, es
    add ax, 0x1000
    mov es, ax
.buffer_advanced:
    cmp dh, 0
    jne .next_cylinder
    mov dh, 1
    jmp .track_advanced
.next_cylinder:
    mov dh, 0
    inc ch
.track_advanced:
    dec si
    jnz .read_full_track
    mov al, '2'
    out 0xE9, al

    push es
    push bx
    push cx
    push dx
    mov ah, 0x02
    mov al, 11
    mov cl, 1
    mov dl, [boot_drive]
    int 0x13
    pop dx
    pop cx
    pop bx
    pop es
    jc disk_error
    mov al, '3'
    out 0xE9, al

    jmp 0x1000:0x0000

disk_error:
    mov al, 'E'
    out 0xE9, al
    mov si, error_text
.print:
    lodsb
    test al, al
    jz .halt
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp .print
.halt:
    cli
    hlt
    jmp .halt

boot_drive db 0
error_text db 'WebViewOS: disk read error', 0

times 510-($-$$) db 0
dw 0xAA55
