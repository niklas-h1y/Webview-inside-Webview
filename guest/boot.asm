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

    ; Load 1,072 sectors using single-sector BIOS reads. This avoids
    ; BIOS floppy-DMA boundary quirks seen with multi-track transfers.
    mov ax, 0x1000
    mov es, ax
    xor bx, bx
    mov si, 1072
    mov ch, 0
    mov cl, 2
    mov dh, 0

.read_sector:
    push es
    push bx
    push cx
    push dx
    push si
    mov ah, 0x02
    mov al, 1
    mov dl, [boot_drive]
    int 0x13
    pop si
    pop dx
    pop cx
    pop bx
    pop es
    jc disk_error

    ; Advance the destination, keeping every BIOS buffer below 64 KiB.
    add bx, 512
    jnc .buffer_advanced
    mov ax, es
    add ax, 0x1000
    mov es, ax
.buffer_advanced:
    ; Advance CHS: sector 1..18, head 0..1, then cylinder.
    inc cl
    cmp cl, 19
    jb .chs_advanced
    mov cl, 1
    cmp dh, 0
    jne .next_cylinder
    mov dh, 1
    jmp .chs_advanced
.next_cylinder:
    mov dh, 0
    inc ch
.chs_advanced:
    dec si
    jnz .read_sector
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
