BITS 16
ORG 0x10000

start:
    cli
    mov ax, cs
    mov ds, ax
    mov es, ax
    mov ax, 0x9000
    mov ss, ax
    mov sp, 0xFFF0

    ; Ask the BIOS for the physical memory map while BIOS services are available.
    call collect_e820
    call detect_vbe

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

; Query VBE 2.0+ controller information while BIOS video services are available.
; The information block is placed at physical 0x6000 and remains readable
; after entering protected mode (inside the initial identity map).
detect_vbe:
    push es
    push di
    xor ax, ax
    mov es, ax
    mov di, 0x6000
    mov dword [es:di], 0x32454256 ; "VBE2"
    mov ax, 0x4F00
    int 0x10
    push ax
    mov ax, cs
    mov ds, ax
    pop ax
    cmp ax, 0x004F
    jne .unavailable
    mov byte [vbe_available - 0x10000], 1
    call find_vbe_mode
    jmp .done
.unavailable:
    mov byte [vbe_available - 0x10000], 0
.done:
    pop di
    pop es
    mov ax, cs
    mov ds, ax
    ret

; Walk the VBE mode list and select a supported direct-color LFB mode.
; Prefer 32 bpp; accept 24 bpp as a fallback. BIOS mode information is
; queried into physical 0x6200 while still in real mode.
find_vbe_mode:
    pushad
    push es
    xor ax, ax
    mov es, ax
    mov bx, [es:0x600E]
    mov dx, [es:0x6010]
    mov [vbe_modes_offset - 0x10000], bx
    mov [vbe_modes_segment - 0x10000], dx
.next_mode:
    mov ax, [vbe_modes_segment - 0x10000]
    mov es, ax
    mov si, [vbe_modes_offset - 0x10000]
    mov cx, [es:si]
    add si, 2
    mov [vbe_modes_offset - 0x10000], si
    cmp cx, 0xFFFF
    je .done
    mov [vbe_candidate - 0x10000], cx
    xor ax, ax
    mov es, ax
    mov di, 0x6200
    mov ax, 0x4F01
    mov cx, [vbe_candidate - 0x10000]
    int 0x10
    push ax
    mov ax, cs
    mov ds, ax
    pop ax
    cmp ax, 0x004F
    jne .next_mode
    xor ax, ax
    mov es, ax
    mov di, 0x6200
    mov ax, [es:di]
    and ax, 0x0091
    cmp ax, 0x0091
    jne .next_mode
    cmp byte [es:di+27], 6
    jne .next_mode
    mov al, [es:di+25]
    cmp al, 32
    je .supported_bpp
    cmp al, 24
    jne .next_mode
.supported_bpp:
    cmp dword [es:di+40], 0
    je .next_mode
    ; The current framebuffer window maps 4 MiB. Reject modes that exceed
    ; it, and reject pitches too small for the reported width and depth.
    movzx eax, word [es:di+18]
    movzx edx, byte [es:di+25]
    shr edx, 3
    imul eax, edx
    movzx edx, word [es:di+16]
    cmp edx, eax
    jb .next_mode
    mov eax, edx
    movzx edx, word [es:di+20]
    mul edx
    test edx, edx
    jnz .next_mode
    cmp eax, 0x00400000
    ja .next_mode
    mov ax, [vbe_candidate - 0x10000]
    mov [vbe_selected_mode - 0x10000], ax
    mov ax, [es:di+16]
    mov [vbe_pitch - 0x10000], ax
    mov ax, [es:di+18]
    mov [vbe_width - 0x10000], ax
    mov ax, [es:di+20]
    mov [vbe_height - 0x10000], ax
    mov al, [es:di+25]
    mov [vbe_bpp - 0x10000], al
    mov eax, [es:di+40]
    mov [vbe_framebuffer - 0x10000], eax
    mov byte [vbe_mode_found - 0x10000], 1
    ; The browser viewport needs a useful physical pixel area. Prefer modes
    ; at least 800x600 so a 500x500 web-content surface is not upscaled from
    ; a tiny framebuffer. The existing 4 MiB limit still bounds the mode.
    movzx eax, word [es:di+18]
    cmp eax, 800
    jb .next_mode
    movzx eax, word [es:di+20]
    cmp eax, 600
    jb .next_mode
    ; Keep scanning for a 32-bpp mode if the current candidate is 24-bpp.
    cmp byte [vbe_bpp - 0x10000], 32
    je .done
    jmp .next_mode
.done:
    cmp byte [vbe_mode_found - 0x10000], 0
    je .restore
    call activate_vbe_mode
.restore:
    pop es
    popad
    mov ax, cs
    mov ds, ax
    ret

; Obtain the BIOS 8x8 font, copy it below 1 MiB, then activate the chosen
; VBE mode with its linear framebuffer enabled.
activate_vbe_mode:
    pushad
    push es
    mov ax, 0x1130
    mov bh, 0x03
    int 0x10
    push es
    push bp
    xor ax, ax
    mov es, ax
    mov di, 0x7000
    pop si
    pop ds
    mov cx, 2048
    rep movsb
    mov ax, cs
    mov ds, ax
    mov bx, [vbe_selected_mode - 0x10000]
    or bx, 0x4000
    mov ax, 0x4F02
    int 0x10
    cmp ax, 0x004F
    jne .failed
    mov byte [vbe_mode_active - 0x10000], 1
    jmp .done
.failed:
    mov byte [vbe_mode_active - 0x10000], 0
.done:
    pop es
    popad
    ret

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
    mov al, 'P'
    out 0xE9, al
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    mov esp, 0x000A0000
    cld

    ; Relocate the 512 KiB NetSurf C module from the BIOS-loaded staging
    ; area at 0x16000 to its linked address at 1 MiB. This keeps the large
    ; parser/DOM image clear of the real-mode stack and page-table workspace.
    mov esi, 0x00016000
    mov edi, 0x00100000
    mov ecx, 0x00080000 / 4
    rep movsd
    mov al, 'R'
    out 0xE9, al

    ; Build a small physical-frame allocator from the BIOS E820 map, then
    ; identity-map the first 4 MiB so kernel data, VGA, and page tables remain
    ; accessible after paging is enabled.
    call memory_init
    mov al, 'M'
    out 0xE9, al
    call paging_init
    mov al, 'G'
    out 0xE9, al
    ; The VBE mode switch does not guarantee cleared video memory. Clear the
    ; entire validated framebuffer before the first graphics-console output.
    cmp byte [vbe_mode_active], 0
    je .text_display_ready
    call gfx_clear
.text_display_ready:
    call interrupts_init
    mov al, 'I'
    out 0xE9, al
    call ps2_mouse_init
    mov al, 'S'
    out 0xE9, al

    ; Clear the complete 80x25 VGA text buffer before drawing the kernel
    ; banner, so no SeaBIOS or bootloader characters remain visible.
    mov edi, 0xB8000
    mov ecx, 1000
    mov eax, 0x07200720
    rep stosd
    mov edi, 0xB8000

    mov al, 'C'
    out 0xE9, al
    call serial_init
%ifdef NETSURF_BOOT_TEST
    mov esi, netsurf_test_before_c
    call serial_print
%endif
    ; First mixed-language ABI check: call the linked C entry at 0x00100000.
    push dword 0              ; emit callback (unused by operation 0)
    push dword 0              ; C entry operation: ABI probe
    mov eax, 0x00100000
    call eax
    add esp, 8
%ifdef NETSURF_BOOT_TEST
    mov esi, netsurf_test_after_c
    call serial_print
%endif
    cmp eax, 0x43505242
    jne .c_runtime_unavailable
    mov esi, c_runtime_ready_text
    call puts
.c_runtime_unavailable:
    mov esi, boot_signal
    call serial_print

%ifdef NETSURF_BOOT_TEST
    ; CI injects browser-demo.html through the exact COM1 receiver used by
    ; the browser UI, exercising the real serial-to-guest-renderer path.
    mov byte [browser_rx_mode], 1
    mov byte [webview_mode], 1
    mov esi, netsurf_uart_ready
    call serial_print
.netsurf_uart_loop:
    call browser_serial_poll
    jmp .netsurf_uart_loop
%endif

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
    sti

.shell:
    call read_key
    cmp al, 13
    je .submit
    cmp al, 8
    je .backspace
    test al, al
    jz .shell
    cmp byte [input_length], 127
    jae .shell
    movzx ebx, byte [input_length]
    mov [input_buffer + ebx], al
    inc byte [input_length]
    cmp byte [vbe_mode_active], 0
    je .echo_text
    call gfx_put_char
    jmp .shell
.echo_text:
    mov ah, 0x07
    mov [edi], ax
    add edi, 2
    jmp .shell

.backspace:
    cmp byte [input_length], 0
    je .shell
    dec byte [input_length]
    cmp byte [vbe_mode_active], 0
    je .backspace_text
    cmp dword [gfx_cursor_x], 8
    jb .shell
    sub dword [gfx_cursor_x], 8
    mov al, ' '
    call gfx_put_char
    sub dword [gfx_cursor_x], 8
    jmp .shell
.backspace_text:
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
    mov esi, input_buffer
    mov ebp, cmd_ticks
    call match_command
    jnc .ticks
    mov esi, input_buffer
    mov ebp, cmd_mouse
    call match_command
    jnc .mouse
    mov esi, input_buffer
    mov ebp, cmd_gfx
    call match_command
    jnc .gfx
    mov esi, input_buffer
    mov ebp, cmd_ls
    call match_command
    jnc .ls
    mov esi, input_buffer
    mov ebp, cmd_cat
    call match_command
    jnc .cat
    mov esi, input_buffer
    mov ebp, cmd_cat
    call match_prefix
    jnc .cat
    mov esi, input_buffer
    mov ebp, cmd_net
    call match_command
    jnc .net
    mov esi, input_buffer
    mov ebp, cmd_ipconfig
    call match_command
    jnc .ipconfig
    mov esi, input_buffer
    mov ebp, cmd_netstat
    call match_command
    jnc .netstat
    mov esi, input_buffer
    mov ebp, cmd_arp
    call match_command
    jnc .arp
    mov esi, input_buffer
    mov ebp, cmd_dhcp
    call match_command
    jnc .dhcp
    mov esi, input_buffer
    mov ebp, cmd_cweb
    call match_command
    jnc .cweb
    mov esi, input_buffer
    mov ebp, cmd_webview
    call match_command
    jnc .webview
    mov esi, input_buffer
    mov ebp, cmd_exit
    call match_command
    jnc .webview_exit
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
.ls:
    call fs_list
    jmp .next
 .cat:
    ; "cat" defaults to README; "cat <path>" resolves a VFS entry.
    mov esi, fs_readme_content
    cmp byte [input_buffer+3], 0
    je .cat_print
    cmp byte [input_buffer+3], ' '
    jne .cat_not_found
    lea esi, [input_buffer+4]
    mov ebp, fs_readme_path
    call match_command
    jnc .cat_readme
    lea esi, [input_buffer+4]
    mov ebp, fs_info_path
    call match_command
    jnc .cat_info
    jmp .cat_not_found
.cat_readme:
    mov esi, fs_readme_content
    jmp .cat_print
.cat_info:
    mov esi, fs_info_content
    jmp .cat_print
.cat_not_found:
    mov esi, fs_not_found
.cat_print:
    call puts
    jmp .next
.net:
    call pci_find_ne2k
    cmp byte [net_found], 0
    je .net_missing
    call ne2k_init
    cmp byte [net_initialized], 0
    je .net_init_failed
    mov esi, net_init_text
    call puts
    jmp .net_report
.net_init_failed:
    mov esi, net_init_failed_text
    call puts
    movzx eax, byte [net_init_error]
    call print_hex32
    call newline
    mov esi, net_isr_text
    call puts
    movzx eax, byte [net_dma_status]
    call print_hex32
    call newline
.net_report:
    mov esi, net_found_text
    call puts
    mov eax, [net_bar0]
    and eax, 0xFFFFFFFC
    call print_hex32
    call newline
    mov esi, net_irq_text
    call puts
    movzx eax, byte [net_irq]
    call print_hex32
    call newline
    jmp .next
.ipconfig:
    cmp byte [net_initialized], 0
    jne .ipconfig_ready
    call pci_find_ne2k
    cmp byte [net_found], 0
    je .net_missing
    call ne2k_init
.ipconfig_ready:
    cmp byte [net_initialized], 0
    je .net_init_failed
    mov esi, ipconfig_header
    call puts
    mov esi, ipconfig_mac
    call puts
    xor ecx, ecx
.mac_loop:
    movzx eax, byte [net_mac + ecx]
    push ecx
    call print_hex8
    pop ecx
    inc ecx
    cmp ecx, 6
    je .mac_done
    mov al, ':'
    call console_putc
    jmp .mac_loop
.mac_done:
    call newline
    cmp byte [net_ipv4_configured], 0
    je .ipconfig_pending
    mov esi, ipconfig_ipv4_ready
    call puts
    mov esi, net_ipv4_address
    call print_ipv4
    call newline
    mov esi, ipconfig_mask
    call puts
    mov esi, net_ipv4_mask
    call print_ipv4
    call newline
    mov esi, ipconfig_gateway
    call puts
    mov esi, net_ipv4_gateway
    call print_ipv4
    call newline
    mov esi, ipconfig_dns
    call puts
    mov esi, net_dns_server
    call print_ipv4
    call newline
    jmp .next
.ipconfig_pending:
    mov esi, ipconfig_ipv4_pending
    call puts
    jmp .next
.netstat:
    cmp byte [net_initialized], 0
    jne .netstat_ready
    call pci_find_ne2k
    cmp byte [net_found], 0
    je .net_missing
    call ne2k_init
    cmp byte [net_initialized], 0
    je .net_init_failed
.netstat_ready:
    call ne2k_poll_receive
    mov esi, netstat_header
    call puts
    mov eax, [net_rx_frames]
    call print_hex32
    call newline
    mov esi, netstat_dropped
    call puts
    mov eax, [net_rx_dropped]
    call print_hex32
    call newline
    mov esi, netstat_arp
    call puts
    mov eax, [net_rx_arp]
    call print_hex32
    call newline
    mov esi, netstat_ipv4
    call puts
    mov eax, [net_rx_ipv4]
    call print_hex32
    call newline
    mov esi, netstat_other
    call puts
    mov eax, [net_rx_other]
    call print_hex32
    call newline
    mov esi, netstat_tx
    call puts
    mov eax, [net_tx_frames]
    call print_hex32
    call newline
    mov esi, netstat_tx_errors
    call puts
    mov eax, [net_tx_errors]
    call print_hex32
    call newline
    mov esi, netstat_arp_requests
    call puts
    mov eax, [net_arp_requests]
    call print_hex32
    call newline
    mov esi, netstat_arp_replies
    call puts
    mov eax, [net_arp_replies]
    call print_hex32
    call newline
    mov esi, netstat_arp_invalid
    call puts
    mov eax, [net_arp_invalid]
    call print_hex32
    call newline
    mov esi, netstat_ipv4_invalid
    call puts
    mov eax, [net_ipv4_invalid]
    call print_hex32
    call newline
    mov esi, netstat_udp_valid
    call puts
    mov eax, [net_udp_valid]
    call print_hex32
    call newline
    mov esi, netstat_udp_invalid
    call puts
    mov eax, [net_udp_invalid]
    call print_hex32
    call newline
    mov esi, netstat_dhcp_frames
    call puts
    mov eax, [net_dhcp_frames]
    call print_hex32
    call newline
    mov esi, netstat_dhcp_offers
    call puts
    mov eax, [net_dhcp_offers]
    call print_hex32
    call newline
    mov esi, netstat_dhcp_acks
    call puts
    mov eax, [net_dhcp_acks]
    call print_hex32
    call newline
    mov esi, netstat_dhcp_invalid
    call puts
    mov eax, [net_dhcp_invalid]
    call print_hex32
    call newline
    jmp .next
.arp:
    cmp byte [net_initialized], 0
    jne .arp_ready
    call pci_find_ne2k
    cmp byte [net_found], 0
    je .net_missing
    call ne2k_init
    cmp byte [net_initialized], 0
    je .net_init_failed
.arp_ready:
    call ne2k_send_arp_probe
    jc .arp_failed
    mov esi, net_arp_sent_text
    call puts
    jmp .next
.arp_failed:
    mov esi, net_arp_failed_text
    call puts
    jmp .next
.dhcp:
    cmp byte [net_initialized], 0
    jne .dhcp_ready
    call pci_find_ne2k
    cmp byte [net_found], 0
    je .net_missing
    call ne2k_init
    cmp byte [net_initialized], 0
    je .net_init_failed
.dhcp_ready:
    call ne2k_dhcp_configure
    jc .dhcp_failed
    mov esi, net_dhcp_ok_text
    call puts
    jmp .next
.webview:
    mov byte [webview_mode], 1
    mov byte [browser_rx_mode], 1
    mov byte [browser_rx_state], 0
    cmp byte [vbe_mode_active], 0
    je .webview_text_only
    call gfx_clear
    mov dword [gfx_cursor_x], 0
    mov dword [gfx_cursor_y], 0
.webview_text_only:
    mov esi, webview_title
    call puts
    mov esi, webview_width_text
    call puts
    mov eax, [gfx_width]
    call print_hex32
    call newline
    mov esi, webview_height_text
    call puts
    mov eax, [gfx_height]
    call print_hex32
    call newline
    mov esi, webview_target_text
    call puts
    mov esi, webview_engine_text
    call puts
    mov esi, webview_status_text
    call puts
    mov esi, webview_exit_text
    call puts
    mov esi, webview_mode_ready
    call serial_print
    jmp .next
.webview_exit:
    mov byte [webview_mode], 0
    mov byte [browser_rx_mode], 0
    mov esi, webview_exit_done
    call puts
    jmp .next
.dhcp_failed:
    mov esi, net_dhcp_failed_text
    call puts
    ; Include live counters immediately after a failed lease attempt so the
    ; next diagnosis distinguishes TX failure, no RX, IPv4 rejection, and
    ; DHCP identity/options rejection without requiring another command.
    mov esi, dhcp_diag_rx
    call puts
    mov eax, [net_rx_frames]
    call print_hex32
    call newline
    mov esi, dhcp_diag_drop
    call puts
    mov eax, [net_rx_dropped]
    call print_hex32
    call newline
    mov esi, dhcp_diag_ipv4
    call puts
    mov eax, [net_rx_ipv4]
    call print_hex32
    call newline
    mov esi, dhcp_diag_ipv4_bad
    call puts
    mov eax, [net_ipv4_invalid]
    call print_hex32
    call newline
    mov esi, dhcp_diag_dhcp
    call puts
    mov eax, [net_dhcp_frames]
    call print_hex32
    call newline
    mov esi, dhcp_diag_offer
    call puts
    mov eax, [net_dhcp_offers]
    call print_hex32
    call newline
    mov esi, dhcp_diag_bad
    call puts
    mov eax, [net_dhcp_invalid]
    call print_hex32
    call newline
    mov esi, dhcp_diag_tx
    call puts
    mov eax, [net_tx_frames]
    call print_hex32
    call newline
    mov esi, dhcp_diag_tx_bad
    call puts
    mov eax, [net_tx_errors]
    call print_hex32
    call newline
    jmp .next
.net_missing:
    mov esi, net_missing_text
    call puts
    jmp .next
.gfx:
    cmp byte [vbe_available], 0
    je .gfx_unavailable
    cmp byte [vbe_mode_found], 0
    je .gfx_no_mode
    mov esi, gfx_mode_text
    call puts
    mov esi, gfx_resolution_text
    call puts
    movzx eax, word [vbe_width]
    call print_hex32
    mov al, 'x'
    call console_putc
    movzx eax, word [vbe_height]
    call print_hex32
    call newline
    jmp .next
.gfx_no_mode:
    mov esi, gfx_no_mode_text
    call puts
    jmp .next
.gfx_unavailable:
    mov esi, gfx_unavailable_text
    call puts
    jmp .next
.ticks:
    mov esi, ticks_text
    call puts
    mov eax, [timer_ticks]
    call print_hex32
    call newline
    jmp .next
.cweb:
    call browser_render_begin
    push dword c_browser_emit
    push dword 1
    mov eax, 0x00100000
    call eax
    add esp, 8
    cmp eax, 0x48544D4C
    jne .cweb_error
    call newline
    mov esi, c_html_demo_done
    call puts
    jmp .next
.cweb_error:
    push eax
    mov esi, c_html_demo_error
    call puts
    pop eax
    call print_hex32
    call newline
    jmp .next

.mouse:
    mov esi, mouse_status_text
    call puts
    mov eax, [mouse_x]
    call print_hex32
    mov al, ','
    call console_putc
    mov eax, [mouse_y]
    call print_hex32
    call newline
    mov esi, mouse_buttons_text
    call puts
    movzx eax, byte [mouse_buttons]
    call print_hex32
    call newline
    mov esi, mouse_packets_text
    call puts
    mov eax, [mouse_packets]
    call print_hex32
    call newline
    jmp .next
.clear:
    cmp byte [vbe_mode_active], 0
    je .clear_text
    call gfx_clear
    mov dword [gfx_cursor_x], 0
    mov dword [gfx_cursor_y], 0
    jmp .next
.clear_text:
    mov edi, 0xB8000
    mov ecx, 2000
    mov ax, 0x0720
    rep stosw
    mov edi, 0xB8000
.next:
    mov byte [input_length], 0
    cmp byte [webview_mode], 0
    je .normal_prompt
    mov esi, webview_prompt
    call puts
    jmp .shell
.normal_prompt:
    mov esi, prompt
    call puts
    jmp .shell

; Print a four-octet network address as hexadecimal dotted notation.
print_ipv4:
    pushad
    mov ecx, 4
.next_octet:
    movzx eax, byte [esi]
    call print_hex8
    inc esi
    dec ecx
    jz .done
    mov al, '.'
    call console_putc
    jmp .next_octet
.done:
    popad
    ret

; Print zero-terminated DS:ESI to the active console.
puts:
    lodsb
    test al, al
    jz .done
    ; Handle control characters before choosing the output backend.
    ; Newline must move the cursor, never be sent to the bitmap font table.
    cmp al, 10
    je .linefeed
    cmp al, 13
    je puts
    cmp byte [vbe_mode_active], 0
    je .text_console
    call gfx_put_char
    jmp puts
.text_console:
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
    cmp byte [vbe_mode_active], 0
    je .text_newline
    mov dword [gfx_cursor_x], 0
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    add [gfx_cursor_y], eax
    mov edx, [gfx_cursor_y]
    cmp edx, [gfx_height]
    jb .newline_done
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    call gfx_scroll_up
    mov edx, [gfx_height]
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    sub edx, eax
    mov [gfx_cursor_y], edx
.newline_done:
    ret
.text_newline:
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

; Scroll the guest framebuffer upward by EAX pixel rows and clear the
; newly exposed rows. The active font line height is 8 or 16 pixels.
gfx_scroll_up:
    pushad
    mov ebp, eax
    mov esi, [gfx_framebuffer]
    mov edi, esi
    mov ebx, [gfx_pitch]
    imul eax, ebx
    add esi, eax
    movzx ecx, word [vbe_height]
    sub ecx, ebp
    imul ecx, ebx
    shr ecx, 2
    cld
    rep movsd
    mov ecx, ebx
    imul ecx, ebp
    shr ecx, 2
    xor eax, eax
    rep stosd
    popad
    ret

; Draw a crisp native 8x8 BIOS-font character in white on black.
; Keep the font at its original 1:1 pixel resolution: no downsampling.
; AL contains the character. Coordinates and framebuffer geometry are pixels.
gfx_put_char:
    pushad
    ; Wrap before drawing so a scaled glyph is never clipped at the right edge.
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    add eax, [gfx_cursor_x]
    cmp eax, [gfx_width]
    jbe .horizontal_ready
    mov dword [gfx_cursor_x], 0
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    add [gfx_cursor_y], eax
    mov edx, [gfx_cursor_y]
    cmp edx, [gfx_height]
    jb .horizontal_ready
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    call gfx_scroll_up
    mov edx, [gfx_height]
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    sub edx, eax
    mov [gfx_cursor_y], edx
.horizontal_ready:
    movzx ebx, byte [esp+28]
    shl ebx, 3
    add ebx, 0x7000
    xor ebp, ebp
.row:
    mov dl, [ebx+ebp]
    mov [gfx_glyph_row], dl
    xor ecx, ecx
.column:
    test byte [gfx_glyph_row], 0x80
    setnz byte [gfx_pixel_foreground]
    mov byte [gfx_scale_y], 0
.scale_y:
    mov byte [gfx_scale_x], 0
.scale_x:
    mov eax, [gfx_framebuffer]
    movzx edx, byte [browser_font_scale]
    imul edx, ebp
    add edx, [gfx_cursor_y]
    movzx esi, byte [gfx_scale_y]
    add edx, esi
    imul edx, [gfx_pitch]
    movzx esi, byte [browser_font_scale]
    imul esi, ecx
    add esi, [gfx_cursor_x]
    movzx edi, byte [gfx_scale_x]
    add esi, edi
    movzx edi, byte [gfx_bpp]
    shr edi, 3
    imul esi, edi
    add edx, esi
    add eax, edx
    cmp byte [gfx_pixel_foreground], 0
    je .background
    cmp byte [gfx_bpp], 32
    jne .foreground24
    mov edx, [browser_text_color]
    mov [eax], edx
    jmp .pixel_done
.foreground24:
    mov edx, [browser_text_color]
    mov word [eax], dx
    shr edx, 16
    mov byte [eax+2], dl
    jmp .pixel_done
.background:
    cmp byte [gfx_bpp], 32
    jne .background24
    mov edx, [browser_background_color]
    mov [eax], edx
    jmp .pixel_done
.background24:
    mov edx, [browser_background_color]
    mov word [eax], dx
    shr edx, 16
    mov byte [eax+2], dl
.pixel_done:
    inc byte [gfx_scale_x]
    mov al, [browser_font_scale]
    cmp [gfx_scale_x], al
    jb .scale_x
    inc byte [gfx_scale_y]
    mov al, [browser_font_scale]
    cmp [gfx_scale_y], al
    jb .scale_y
    shl byte [gfx_glyph_row], 1
    inc ecx
    cmp ecx, 8
    jb .column
    inc ebp
    cmp ebp, 8
    jb .row
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    add [gfx_cursor_x], eax
    mov eax, [gfx_cursor_x]
    cmp eax, [gfx_width]
    jb .done
    mov dword [gfx_cursor_x], 0
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    add [gfx_cursor_y], eax
    mov eax, [gfx_cursor_y]
    cmp eax, [gfx_height]
    jb .done
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    call gfx_scroll_up
    mov edx, [gfx_height]
    movzx eax, byte [browser_font_scale]
    shl eax, 3
    sub edx, eax
    mov [gfx_cursor_y], edx
.done:
    popad
    ret

; Clear the mapped framebuffer. The mapping covers one 4 MiB window.
gfx_clear:
    pushad
    mov edi, [gfx_framebuffer]
    mov eax, [gfx_pitch]
    movzx ecx, word [vbe_height]
    mul ecx
    mov ecx, eax
    shr ecx, 2
    xor eax, eax
    rep stosd
    popad
    ret

; Read-only in-memory filesystem catalogue. Files are immutable kernel
; assets for now; later milestones can replace the table with disk-backed data.
fs_list:
    mov esi, fs_header
    call puts
    mov ebx, fs_entries
.next_entry:
    mov esi, [ebx]
    test esi, esi
    jz .done
    call puts
    add ebx, 4
    jmp .next_entry
.done:
    ret

; Match a command prefix, accepting only end-of-string or a space after it.
; ESI points at input and EBP at the zero-terminated command name.
match_prefix:
    push esi
    push ebp
.next_prefix:
    mov al, [ebp]
    cmp al, 0
    je .boundary
    cmp al, [esi]
    jne .prefix_no
    inc esi
    inc ebp
    jmp .next_prefix
.boundary:
    cmp byte [esi], 0
    je .prefix_yes
    cmp byte [esi], ' '
    jne .prefix_no
.prefix_yes:
    clc
    jmp .prefix_done
.prefix_no:
    stc
.prefix_done:
    pop ebp
    pop esi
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
; Translate PS/2 set-1 scan codes using a complete US keyboard map.
; Shift and Caps Lock are tracked; unsupported/modifier keys produce no input.
read_key:
.wait:
    cli
    ; Browser page bytes use COM1 while the guest is in browser mode.
    cmp byte [browser_rx_mode], 0
    je .check_uart
    sti
    call browser_serial_poll
    cli
.check_uart:
    mov dx, 0x3FD
    in al, dx
    test al, 1
    jnz .serial_key
    movzx eax, byte [keyboard_head]
    cmp al, [keyboard_tail]
    jne .have_key
    sti
    hlt
    cmp byte [browser_rx_mode], 0
    je .poll_network
    call browser_serial_poll
.poll_network:
    ; The PIT wakes this loop periodically; poll the NIC while the shell is
    ; idle so later DNS/TCP replies are not dependent on a diagnostic command.
    cmp byte [net_initialized], 0
    je .wait
    call ne2k_poll_receive
    jmp .wait
.serial_key:
    mov dx, 0x3F8
    in al, dx
    sti
    ; The host serial API sends line-feed; the shell uses carriage-return.
    cmp al, 10
    jne .serial_return
    mov al, 13
.serial_return:
    ret
.have_key:
    movzx eax, byte [keyboard_tail]
    mov al, [keyboard_buffer + eax]
    inc byte [keyboard_tail]
    sti
    cmp al, 0x2A
    je .shift_down
    cmp al, 0x36
    je .shift_down
    cmp al, 0xAA
    je .shift_up
    cmp al, 0xB6
    je .shift_up
    cmp al, 0x3A
    je .caps_toggle
    test al, 0x80
    jnz .wait
    cmp al, 0x1C
    je .enter
    cmp al, 0x0E
    je .backspace
    movzx ebx, al
    cmp byte [shift_state], 0
    jne .shifted
    mov al, [keymap_plain + ebx]
    jmp .case_adjust
.shifted:
    mov al, [keymap_shifted + ebx]
.case_adjust:
    ; Caps Lock reverses Shift only for alphabetic characters.
    cmp al, 'a'
    jb .return_key
    cmp al, 'z'
    ja .return_key
    cmp byte [caps_lock_state], 0
    je .return_key
    sub al, 32
.return_key:
    ret
.shift_down:
    mov byte [shift_state], 1
    jmp .wait
.shift_up:
    mov byte [shift_state], 0
    jmp .wait
.caps_toggle:
    xor byte [caps_lock_state], 1
    jmp .wait
.enter:
    mov al, 13
    ret
.backspace:
    mov al, 8
    ret

keymap_plain:
    db 0, 0, '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '-', '=', 0, 0
    db 'q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p', '[', ']', 0, 0, 'a', 's'
    db 'd', 'f', 'g', 'h', 'j', 'k', 'l', ';', 0x27, '`', 0, 0x5C, 'z', 'x', 'c', 'v'
    db 'b', 'n', 'm', ',', '.', '/', 0, 0, 0, ' ', 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
keymap_shifted:
    db 0, 0, '!', '@', '#', '$', '%', '^', '&', '*', '(', ')', '_', '+', 0, 0
    db 'Q', 'W', 'E', 'R', 'T', 'Y', 'U', 'I', 'O', 'P', '{', '}', 0, 0, 'A', 'S'
    db 'D', 'F', 'G', 'H', 'J', 'K', 'L', ':', '"', '~', 0, '|', 'Z', 'X', 'C', 'V'
    db 'B', 'N', 'M', '<', '>', '?', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

banner db '  WebViewOS',10,0
subtitle db '  A browser-first x86 operating system',10,0
rule db '  ------------------------------------',10,0
pm_message db '  Protected Mode active (32-bit).',10,0
shell_hint db '  Minimal shell ready. Type help.',10,10,0
prompt db '  webviewos> ',0
unknown db '  Unknown command. Type help.',10,0
help_text db '  Commands: help, about, version, clear, mem, alloc, ticks, mouse, gfx, ls, cat, net, ipconfig, netstat, arp, dhcp, cweb, webview, exit',10,0
fs_header db '  WebViewOS files:',10,0
fs_readme_name db '    /README.TXT',10,0
fs_info_name db '    /SYSTEM/INFO.TXT',10,0
fs_entries dd fs_readme_name, fs_info_name, 0
fs_readme_path db '/README.TXT',0
fs_info_path db '/SYSTEM/INFO.TXT',0
fs_readme_content db '  WebViewOS',10,'  A browser-first x86 operating system.',10,'  This is the read-only in-memory filesystem.',10,0
fs_info_content db '  System information',10,'  Kernel: 32-bit protected mode',10,'  Console: VBE linear framebuffer',10,'  Filesystem: read-only in-memory VFS',10,0
fs_not_found db '  File not found. Use ls to list files.',10,0
cmd_ls db 'ls',0
cmd_cat db 'cat',0
cmd_net db 'net',0
cmd_ipconfig db 'ipconfig',0
cmd_netstat db 'netstat',0
cmd_arp db 'arp',0
cmd_dhcp db 'dhcp',0
cmd_webview db 'webview',0
cmd_exit db 'exit',0
webview_title db '  WEBVIEW BROWSER TEST MODE',10,'  --------------------------',10,0
webview_width_text db '  Framebuffer width (hex): 0x',0
webview_height_text db '  Framebuffer height (hex): 0x',0
webview_target_text db '  Target: at least 500 x 500 pixels; preferred mode is 800 x 600 or higher.',10,0
webview_engine_text db '  Guest renderer: text and basic CSS colors active; images/scripts pending.',10,0
webview_status_text db '  This is the real guest display test surface, not a simulated web page.',10,0
webview_exit_text db '  Type exit to return to the shell prompt.',10,0
webview_exit_done db '  Returned to WebViewOS shell.',10,0
webview_prompt db '  webview> ',0
webview_mode db 0
webview_mode_ready db 'WEBVIEW_MODE_READY',13,10,0
webview_page_rendered db 'WEBVIEW_PAGE_RENDERED',13,10,0
browser_render_error db '  Native HTML renderer failed: 0x',0
browser_render_error_serial db 'WEBVIEW_RENDER_ERROR',13,10,0
webview_page_header db '  WEBVIEWOS HTML VIEW',10,'  -------------------',10,0
browser_rx_mode db 0
browser_rx_state db 0
browser_rx_digits db 0
browser_rx_expected dw 0
browser_render_error_code dd 0
serial_line_end db 13,10,0
browser_rx_received dw 0
browser_tag_state db 0
browser_tag_closing db 0
browser_style_state db 0
browser_text_color dd 0x00FFFFFF
browser_background_color dd 0
browser_font_scale db 1
gfx_scale_x db 0
gfx_scale_y db 0
gfx_pixel_foreground db 0
browser_color_palette dd 0x00000000, 0x00FF5555, 0x0055FF55, 0x00FFFF55, 0x005588FF, 0x00FF55FF, 0x0055FFFF, 0x00FFFFFF
netstat_header db '  Ethernet frames received: 0x',0
netstat_dropped db '  Invalid receive headers: 0x',0
netstat_arp db '  ARP frames copied: 0x',0
netstat_ipv4 db '  IPv4 frames copied: 0x',0
netstat_other db '  Other Ethernet frames copied: 0x',0
netstat_tx db '  Ethernet frames transmitted: 0x',0
netstat_tx_errors db '  Ethernet transmit errors: 0x',0
netstat_arp_requests db '  ARP requests received: 0x',0
netstat_arp_replies db '  ARP replies transmitted: 0x',0
netstat_arp_invalid db '  Invalid ARP packets: 0x',0
netstat_ipv4_invalid db '  Invalid IPv4 packets: 0x',0\nnetstat_ipv4_stage db '  Last IPv4 validation failure stage: 0x',0
netstat_udp_valid db '  UDP datagrams validated: 0x',0
netstat_udp_invalid db '  Invalid UDP datagrams: 0x',0
netstat_dhcp_frames db '  DHCP UDP frames: 0x',0
netstat_dhcp_offers db '  DHCP offers accepted: 0x',0
netstat_dhcp_acks db '  DHCP acknowledgements accepted: 0x',0
netstat_dhcp_invalid db '  Invalid DHCP replies: 0x',0
net_arp_sent_text db '  ARP request transmitted for test address 192.0.2.1.',10,0
net_arp_failed_text db '  ARP request transmission failed.',10,0
net_rx_frames dd 0
net_rx_dropped dd 0
net_rx_curr db 0
net_rx_boundary db 0
net_rx_next db 0
net_rx_status db 0
net_rx_count dw 0
net_rx_payload_len dw 0
net_rx_header times 4 db 0
net_rx_buffer times 1518 db 0
net_rx_arp dd 0
net_rx_ipv4 dd 0
net_rx_other dd 0
net_tx_frames dd 0
net_tx_errors dd 0
net_arp_requests dd 0
net_arp_replies dd 0
net_arp_invalid dd 0
net_ipv4_invalid dd 0\nnet_ipv4_invalid_stage db 0
net_udp_valid dd 0
net_udp_invalid dd 0
net_udp_context times 4 dd 0
net_dhcp_frames dd 0
net_dhcp_offers dd 0
net_dhcp_acks dd 0
net_dhcp_invalid dd 0
net_ip_header_len db 0
net_ip_total_len dw 0
net_ipv4_configured db 0
net_ipv4_address dd 0
net_ipv4_mask dd 0
net_ipv4_gateway dd 0
net_dns_server dd 0
net_dhcp_xid dd 0
net_dhcp_server dd 0
net_dhcp_offer_ip dd 0
net_dhcp_deadline dd 0
net_tx_length dw 60
net_dhcp_send_type db 0
net_dhcp_msgtype db 0
net_dhcp_state db 0
net_tx_buffer times 600 db 0
net_found_text db '  NE2000-compatible PCI adapter found. BAR0: 0x',0
net_irq_text db '  PCI interrupt line: 0x',0
net_init_text db '  NE2000 initialized; receive ring configured.',10,0
net_init_failed_text db '  NE2000 initialization failed; diagnostic code: 0x',0
net_isr_text db '  Last NE2000 ISR status: 0x',0
net_missing_text db '  NE2000-compatible PCI adapter not found.',10,0
ipconfig_header db '  WebViewOS network configuration',10,0
ipconfig_mac db '  MAC address: ',0
ipconfig_ipv4_pending db '  IPv4 address: not configured; type dhcp to request one.',10,0
ipconfig_ipv4_ready db '  IPv4 address: ',0
ipconfig_mask db '  Subnet mask: ',0
ipconfig_gateway db '  Default gateway: ',0
ipconfig_dns db '  DNS server: ',0
net_dhcp_ok_text db '  DHCP lease acquired.',10,0
net_dhcp_failed_text db '  DHCP failed or timed out; no address configured.',10,0
dhcp_diag_rx db '  Diagnostic RX frames: 0x',0
dhcp_diag_drop db '  Diagnostic RX drops: 0x',0
dhcp_diag_ipv4 db '  Diagnostic IPv4 frames: 0x',0
dhcp_diag_ipv4_bad db '  Diagnostic invalid IPv4: 0x',0
dhcp_diag_dhcp db '  Diagnostic matching DHCP replies: 0x',0
dhcp_diag_offer db '  Diagnostic DHCP offers: 0x',0
dhcp_diag_bad db '  Diagnostic invalid DHCP: 0x',0
dhcp_diag_tx db '  Diagnostic TX frames: 0x',0
dhcp_diag_tx_bad db '  Diagnostic TX errors: 0x',0
net_found db 0
net_initialized db 0
net_pci_device db 0
net_bar0 dd 0
net_io_base dw 0
net_reset_value db 0
net_init_error db 0
net_irq db 0
net_mac times 6 db 0
net_dma_status db 0
memory_text db '  E820 memory map loaded; paging: 4 MiB identity map.',10,'  Frame allocator: 4 KiB pages; type alloc to test.',10,0
allocated_text db '  Allocated 4 KiB frame at 0x',0
no_frames_text db '  No free physical frames available.',10,0
ticks_text db '  PIT ticks since boot: 0x',0
mouse_status_text db '  PS/2 mouse X,Y: 0x',0
mouse_buttons_text db '  PS/2 buttons (left=1 right=2 middle=4): 0x',0
mouse_packets_text db '  Complete mouse packets: 0x',0
gfx_detected_text db '  VBE controller detected; graphics mode discovery is ready.',10,0
gfx_mode_text db '  Compatible linear-framebuffer mode found (24/32 bpp).',10,0
gfx_resolution_text db '  Active framebuffer resolution (hex): 0x',0
gfx_no_mode_text db '  No supported 24/32-bpp linear-framebuffer mode found.',10,0
gfx_unavailable_text db '  VBE controller not detected; keeping text mode.',10,0
cmd_gfx db 'gfx',0
vbe_available db 0
vbe_mode_found db 0
vbe_mode_active db 0
vbe_bpp db 0
vbe_modes_offset dw 0
vbe_modes_segment dw 0
vbe_candidate dw 0
vbe_selected_mode dw 0
vbe_pitch dw 0
vbe_width dw 0
vbe_height dw 0
vbe_framebuffer dd 0
gfx_framebuffer dd 0
gfx_physical_page dd 0
gfx_pitch dd 0
gfx_width dd 0
gfx_height dd 0
gfx_cursor_x dd 0
gfx_cursor_y dd 0
gfx_glyph_row db 0
gfx_bpp db 0
about_text db '  WebViewOS 32-bit protected-mode kernel.',10,0
version_text db '  WebViewOS kernel prototype 0.3 (32-bit protected mode)',10,0
cmd_help db 'help',0
cmd_about db 'about',0
cmd_version db 'version',0
cmd_clear db 'clear',0
cmd_mem db 'mem',0
cmd_alloc db 'alloc',0
cmd_ticks db 'ticks',0
cmd_mouse db 'mouse',0
cmd_cweb db 'cweb',0
hex_digits db '0123456789ABCDEF'
frame_next dd 0
frame_limit dd 0
memory_map_count dw 0
input_length db 0
input_buffer times 128 db 0
    db 0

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
; Select a usable E820 region extending beyond 3 MiB. The first 3 MiB are
; reserved for boot/kernel structures, page tables, and the temporary C heap.
memory_init:
    mov dword [frame_next], 0x00300000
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

    ; Map a 4 MiB window for the VBE linear framebuffer at 0xE0000000.
    ; The physical base is rounded down to a page boundary; the original
    ; low 12-bit offset is retained in gfx_framebuffer.
    cmp byte [vbe_mode_active], 0
    je .no_framebuffer
    mov edi, 0x93000
    xor eax, eax
    mov ecx, 1024
    rep stosd
    mov eax, [vbe_framebuffer]
    and eax, 0xFFFFF000
    mov [gfx_physical_page], eax
    mov edx, eax
    mov edi, 0x93000
    mov ecx, 1024
.framebuffer_table:
    mov eax, edx
    or eax, 3
    mov [edi], eax
    add edx, 0x1000
    add edi, 4
    loop .framebuffer_table
    mov dword [0x91000 + 896*4], 0x00093003
    mov eax, [vbe_framebuffer]
    and eax, 0x00000FFF
    add eax, 0xE0000000
    mov [gfx_framebuffer], eax
    movzx eax, word [vbe_pitch]
    mov [gfx_pitch], eax
    movzx eax, word [vbe_width]
    mov [gfx_width], eax
    movzx eax, word [vbe_height]
    mov [gfx_height], eax
    mov al, [vbe_bpp]
    mov [gfx_bpp], al
.no_framebuffer:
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
    mov eax, ebx
    shr eax, 28
    and eax, 0x0F
    mov al, [hex_digits+eax]
    cmp byte [vbe_mode_active], 0
    jne .graphics_digit
    mov ah, 0x07
    mov [edi], ax
    add edi, 2
    jmp .digit_done
.graphics_digit:
    call gfx_put_char
.digit_done:
    shl ebx, 4
    loop .digit
    popad
    ret

 
; Print the low byte of EAX as two hexadecimal digits.
print_hex8:
    push ebx
    push ecx
    mov ebx, eax
    mov ecx, 2
.hex8_digit:
    rol bl, 4
    movzx eax, bl
    and eax, 0x0F
    mov al, [hex_digits + eax]
    call console_putc
    loop .hex8_digit
    pop ecx
    pop ebx
    ret

; Output AL through the currently active console.
console_putc:
    cmp byte [vbe_mode_active], 0
    jne .graphics
    mov ah, 0x07
    mov [edi], ax
    add edi, 2
    ret
.graphics:
    call gfx_put_char
    ret

; Scan PCI bus 0 for the v86-emulated Realtek RTL8029/NE2000-compatible NIC.
; PCI configuration mechanism #1 uses ports 0xCF8 (address) and 0xCFC (data).
pci_find_ne2k:
    mov byte [net_found], 0
    xor ebx, ebx
.scan_device:
    mov eax, 0x80000000
    mov edx, ebx
    shl edx, 11
    or eax, edx
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    cmp ax, 0x10EC
    jne .next_device
    shr eax, 16
    cmp ax, 0x8029
    jne .next_device
    mov byte [net_found], 1
    mov [net_pci_device], bl
    ; Read BAR0 (configuration offset 0x10).
    mov eax, 0x80000010
    mov edx, ebx
    shl edx, 11
    or eax, edx
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    mov [net_bar0], eax
    ; Read the interrupt line at configuration offset 0x3C.
    mov eax, 0x8000003C
    mov edx, ebx
    shl edx, 11
    or eax, edx
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    mov [net_irq], al
    ret
.next_device:
    inc ebx
    cmp ebx, 32
    jb .scan_device
    ret

; ---------------------------------------------------------------------------
; Interrupt subsystem: IDT, CPU exception stubs, remapped PIC, PIT and IRQ
; keyboard input. The first implementation keeps handlers deliberately small.
; ---------------------------------------------------------------------------

interrupts_init:
    ; Clear all 256 IDT entries.
    mov edi, idt
    xor eax, eax
    mov ecx, 512
    rep stosd

    ; Install exception gates 0..31.
%assign vec 0
%rep 32
    mov eax, isr%+vec
    mov ebx, vec
    call idt_set_gate
%assign vec vec+1
%endrep
    mov eax, irq_timer
    mov ebx, 32
    call idt_set_gate
    mov eax, irq_keyboard
    mov ebx, 33
    call idt_set_gate
    mov eax, irq_mouse
    mov ebx, 44
    call idt_set_gate

    lidt [idtr]

    ; Remap master/slave PIC to vectors 0x20/0x28.
    mov al, 0x11
    out 0x20, al
    out 0xA0, al
    mov al, 0x20
    out 0x21, al
    mov al, 0x28
    out 0xA1, al
    mov al, 0x04
    out 0x21, al
    mov al, 0x02
    out 0xA1, al
    mov al, 0x01
    out 0x21, al
    out 0xA1, al

    ; PIT channel 0: approximately 100 ticks per second.
    mov al, 0x36
    out 0x43, al
    mov ax, 11932
    out 0x40, al
    mov al, ah
    out 0x40, al

    ; Unmask IRQ0, IRQ1 and cascade IRQ2; leave all slave IRQs masked
    ; until the PS/2 auxiliary device is initialized.
    mov al, 0xF8
    out 0x21, al
    mov al, 0xFF
    out 0xA1, al
    ret

; Poll one packet from the NE2000 receive ring.
; The ring is page 0x46..0x7F; BNRY points to the last consumed page and
; CURR points to the next page the NIC will use. This first receive path
; deliberately polls from the shell rather than enabling IRQ10 prematurely.
ne2k_poll_receive:
    pushad
    cmp byte [net_initialized], 0
    je .done
    ; Drain a bounded batch so bursts do not leave the receive ring backed up.
    ; The budget prevents a continuous stream from starving the shell.
    mov ebp, 16
.poll_again:
    ; Read CURR from register page one.
    mov dx, [net_io_base]
    mov al, 0x62
    out dx, al
    mov dx, [net_io_base]
    add dx, 7
    in al, dx
    mov [net_rx_curr], al
    ; Read BNRY from register page zero.
    mov dx, [net_io_base]
    mov al, 0x22
    out dx, al
    mov dx, [net_io_base]
    add dx, 3
    in al, dx
    mov [net_rx_boundary], al
    ; The next unread page is BNRY+1, wrapping at PSTOP.
    mov al, [net_rx_boundary]
    inc al
    cmp al, 0x80
    jb .expected_ready
    mov al, 0x46
.expected_ready:
    cmp al, [net_rx_curr]
    je .done
    mov [net_rx_next], al
    ; Remote-DMA read the four-byte packet header at page:offset zero.
    mov dx, [net_io_base]
    add dx, 8
    xor al, al
    out dx, al
    inc dx
    mov al, [net_rx_next]
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0A
    mov al, 4
    out dx, al
    inc dx
    xor al, al
    out dx, al
    mov dx, [net_io_base]
    mov al, 0x0A
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x10
    in ax, dx
    mov [net_rx_header], ax
    in ax, dx
    mov [net_rx_header+2], ax
    ; As with PROM DMA, drain the complete transfer before checking RDC.
    mov ecx, 100000
.dma_wait:
    mov dx, [net_io_base]
    add dx, 7
    in al, dx
    test al, 0x40
    jnz .dma_complete
    loop .dma_wait
    inc dword [net_rx_dropped]
    jmp .done
.dma_complete:
    mov dx, [net_io_base]
    add dx, 7
    mov al, 0x40
    out dx, al
    mov al, [net_rx_header]
    mov [net_rx_status], al
    mov al, [net_rx_header+1]
    mov [net_rx_next], al
    mov ax, [net_rx_header+2]
    mov [net_rx_count], ax
    ; Reject malformed headers before trusting their next-page pointer.
    test byte [net_rx_status], 1
    jz .bad_header
    cmp byte [net_rx_next], 0x46
    jb .bad_header
    cmp byte [net_rx_next], 0x80
    jae .bad_header
    cmp word [net_rx_count], 4
    jb .bad_header
    cmp word [net_rx_count], 1522
    ja .bad_header
    ; Header length includes the four-byte CRC. Copy only the Ethernet
    ; frame bytes into a bounded kernel buffer before releasing ring pages.
    movzx eax, word [net_rx_count]
    sub eax, 4
    mov [net_rx_payload_len], ax
    call ne2k_copy_frame
    jc .copy_failed
    inc dword [net_rx_frames]
    ; Classify the Ethernet EtherType (bytes 12..13, network byte order).
    cmp word [net_rx_buffer+12], 0x0608
    je .arp_frame
    cmp word [net_rx_buffer+12], 0x0008
    je .ipv4_frame
    inc dword [net_rx_other]
    jmp .advance_ring
.arp_frame:
    inc dword [net_rx_arp]
    call ne2k_process_arp
    jmp .advance_ring
.ipv4_frame:
    inc dword [net_rx_ipv4]
    call ne2k_process_ipv4
    jmp .advance_ring
.copy_failed:
    inc dword [net_rx_dropped]
    jmp .advance_ring
.bad_header:
    inc dword [net_rx_dropped]
    ; On a malformed header, advance by one page to avoid wedging the ring.
    mov al, [net_rx_boundary]
    inc al
    cmp al, 0x80
    jb .bad_next_ready
    mov al, 0x46
.bad_next_ready:
    mov [net_rx_next], al
.advance_ring:
    ; BNRY must be the page immediately before the packet's next-page field.
    mov al, [net_rx_next]
    dec al
    cmp al, 0x45
    ja .boundary_ready
    mov al, 0x7F
.boundary_ready:
    mov dx, [net_io_base]
    add dx, 3
    out dx, al
    dec ebp
    jnz .poll_again
.done:
    popad
    ret

; Copy the current receive-ring packet payload into net_rx_buffer.
; The NIC's header count includes the four-byte CRC; the payload length
; therefore excludes those bytes. Word-mode remote DMA may read one padding
; byte for an odd transfer, which is deliberately not stored.
ne2k_copy_frame:
    pushad
    movzx ebx, word [net_rx_payload_len]
    cmp ebx, 1518
    ja .copy_error
    ; Packet data begins four bytes after its receive-ring page header.
    mov dx, [net_io_base]
    add dx, 8
    mov al, 4
    out dx, al
    inc dx
    mov al, [net_rx_boundary]
    inc al
    cmp al, 0x80
    jb .page_ready
    mov al, 0x46
.page_ready:
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0A
    mov eax, ebx
    out dx, al
    inc dx
    mov al, ah
    out dx, al
    mov dx, [net_io_base]
    mov al, 0x0A
    out dx, al
    mov edi, net_rx_buffer
    mov ecx, ebx
    shr ecx, 1
    test ebx, 1
    jz .word_count_ready
    inc ecx
.word_count_ready:
    test ecx, ecx
    jz .wait_complete
    mov dx, [net_io_base]
    add dx, 0x10
.read_words:
    in ax, dx
    cmp ebx, 1
    je .last_byte
    stosw
    sub ebx, 2
    loop .read_words
    jmp .wait_complete
.last_byte:
    stosb
.wait_complete:
    mov ecx, 100000
.dma_wait:
    mov dx, [net_io_base]
    add dx, 7
    in al, dx
    test al, 0x40
    jnz .dma_done
    loop .dma_wait
    jmp .copy_error
.dma_done:
    mov dx, [net_io_base]
    add dx, 7
    mov al, 0x40
    out dx, al
    popad
    clc
    ret
.copy_error:
    ; Abort any timed-out remote DMA operation and acknowledge stale RDC.
    mov dx, [net_io_base]
    mov al, 0x21
    out dx, al
    mov dx, [net_io_base]
    add dx, 7
    mov al, 0x40
    out dx, al
    popad
    stc
    ret

; Validate IPv4 framing/checksum and classify UDP traffic. The parser
; rejects fragments for now; DHCP uses unfragmented IPv4/UDP datagrams.
ne2k_process_ipv4:
    pushad
    mov byte [net_ipv4_invalid_stage], 0
    cmp word [net_rx_payload_len], 34
    jae .length_ok
    mov byte [net_ipv4_invalid_stage], 1
    jmp .invalid
.length_ok:
    mov al, [net_rx_buffer+14]
    mov ah, al
    and ah, 0xF0
    cmp ah, 0x40
    je .version_ok
    mov byte [net_ipv4_invalid_stage], 2
    jmp .invalid
.version_ok:
    and al, 0x0F
    cmp al, 5
    jae .ihl_min_ok
    mov byte [net_ipv4_invalid_stage], 3
    jmp .invalid
.ihl_min_ok:
    cmp al, 15
    jbe .ihl_max_ok
    mov byte [net_ipv4_invalid_stage], 4
    jmp .invalid
.ihl_max_ok:
    shl al, 2
    mov [net_ip_header_len], al
    movzx ecx, al
    mov esi, net_rx_buffer+14
    call net_checksum_valid
    jnc .checksum_ok
    mov byte [net_ipv4_invalid_stage], 5
    jmp .invalid
.checksum_ok:
    mov ax, [net_rx_buffer+16]
    xchg al, ah
    mov [net_ip_total_len], ax
    movzx eax, byte [net_ip_header_len]
    cmp [net_ip_total_len], ax
    jae .total_min_ok
    mov byte [net_ipv4_invalid_stage], 6
    jmp .invalid
.total_min_ok:
    movzx eax, word [net_rx_payload_len]
    sub eax, 14
    cmp [net_ip_total_len], ax
    jbe .total_max_ok
    mov byte [net_ipv4_invalid_stage], 7
    jmp .invalid
.total_max_ok:
    ; Only accept IPv4 packets without fragmentation at this stage.
    mov ax, [net_rx_buffer+20]
    xchg al, ah
    and ax, 0x3FFF
    jz .fragment_ok
    mov byte [net_ipv4_invalid_stage], 8
    jmp .invalid
.fragment_ok:
    cmp byte [net_rx_buffer+23], 17
    jne .done
    movzx eax, byte [net_ip_header_len]
    add eax, 8
    cmp [net_ip_total_len], ax
    jae .udp_min_ok
    mov byte [net_ipv4_invalid_stage], 9
    jmp .invalid
.udp_min_ok:
    movzx ebx, byte [net_ip_header_len]
    lea esi, [net_rx_buffer+14+ebx]
    mov ax, [esi+4]
    xchg al, ah
    cmp ax, 8
    jae .udp_len_min_ok
    mov byte [net_ipv4_invalid_stage], 10
    jmp .invalid
.udp_len_min_ok:
    movzx ebx, ax
    movzx eax, byte [net_ip_header_len]
    add eax, 14
    movzx edx, ax
    movzx eax, word [net_ip_total_len]
    sub eax, edx
    cmp ebx, eax
    jbe .udp_len_max_ok
    mov byte [net_ipv4_invalid_stage], 11
    jmp .invalid
.udp_len_max_ok:
    ; Validate every UDP datagram in the guest C codec, including its
    ; IPv4 pseudo-header checksum. The context lives in assembly memory;
    ; C operation 3 returns 0x5544xxxx for a validated datagram.
    mov [net_udp_context], esi
    mov [net_udp_context+4], ebx
    mov eax, [net_rx_buffer+26]
    mov [net_udp_context+8], eax
    mov eax, [net_rx_buffer+30]
    mov [net_udp_context+12], eax
    push dword 16
    push dword net_udp_context
    push dword 0
    push dword 3
    mov eax, 0x00100000
    call eax
    add esp, 16
    mov edx, eax
    and edx, 0xFFFF0000
    cmp edx, 0x55440000
    jne .udp_invalid
    inc dword [net_udp_valid]
    ; DHCP remains the only UDP application handler at this stage.
    mov ax, [esi]
    xchg al, ah
    cmp ax, 67
    jne .done
    mov ax, [esi+2]
    xchg al, ah
    cmp ax, 68
    jne .done
    add esi, 8
    sub ebx, 8
    call ne2k_process_dhcp
    jmp .done
.udp_invalid:
    inc dword [net_udp_invalid]
    jmp .done
.invalid:
    inc dword [net_ipv4_invalid]
.done:
    popad
    ret

; ESI points to an IPv4 header and ECX is its byte length. Carry is clear
; only when the one's-complement header checksum verifies to 0xFFFF.
net_checksum_valid:
    pushad
    xor ebx, ebx
    mov edi, ecx
    shr ecx, 1
.sum_words:
    test ecx, ecx
    jz .odd_byte
    movzx edx, byte [esi]
    shl edx, 8
    mov dl, [esi+1]
    add ebx, edx
    add esi, 2
    dec ecx
    jmp .sum_words
.odd_byte:
    test edi, 1
    jz .fold
    movzx edx, byte [esi]
    shl edx, 8
    add ebx, edx
.fold:
    mov eax, ebx
    shr eax, 16
    and ebx, 0xFFFF
    add ebx, eax
    mov eax, ebx
    shr eax, 16
    and ebx, 0xFFFF
    add ebx, eax
    cmp bx, 0xFFFF
    popad
    je .valid
    stc
    ret
.valid:
    clc
    ret

; Consume DHCP replies carried in validated IPv4/UDP datagrams.
; ESI points at the BOOTP/DHCP payload and EBX is its UDP payload length.
ne2k_process_dhcp:
    pushad
    cmp ebx, 240
    jb .invalid
    cmp byte [esi], 2
    jne .done
    cmp byte [esi+1], 1
    jne .invalid
    cmp byte [esi+2], 6
    jne .invalid
    mov eax, [esi+4]
    cmp eax, [net_dhcp_xid]
    jne .done
    mov eax, [esi+28]
    cmp eax, [net_mac]
    jne .done
    mov ax, [esi+32]
    cmp ax, [net_mac+4]
    jne .done
    inc dword [net_dhcp_frames]
    cmp dword [esi+236], 0x63538263
    jne .invalid
    mov eax, [esi+16]
    mov [net_dhcp_offer_ip], eax
    mov byte [net_dhcp_msgtype], 0
    mov dword [net_dhcp_server], 0
    lea edi, [esi+240]
    mov ecx, ebx
    sub ecx, 240
.options:
    test ecx, ecx
    jz .options_done
    mov al, [edi]
    inc edi
    dec ecx
    cmp al, 255
    je .options_done
    test al, al
    jz .options
    test ecx, ecx
    jz .invalid
    mov dl, [edi]
    inc edi
    dec ecx
    movzx edx, dl
    cmp edx, ecx
    ja .invalid
    cmp al, 53
    jne .not_type
    cmp dl, 1
    jne .invalid
    mov al, [edi]
    mov [net_dhcp_msgtype], al
    jmp .option_advance
.not_type:
    cmp al, 54
    jne .not_server
    cmp dl, 4
    jne .invalid
    mov eax, [edi]
    mov [net_dhcp_server], eax
    jmp .option_advance
.not_server:
    cmp al, 1
    jne .not_mask
    cmp dl, 4
    jne .option_advance
    mov eax, [edi]
    mov [net_ipv4_mask], eax
    jmp .option_advance
.not_mask:
    cmp al, 3
    jne .not_router
    cmp dl, 4
    jb .option_advance
    mov eax, [edi]
    mov [net_ipv4_gateway], eax
    jmp .option_advance
.not_router:
    cmp al, 6
    jne .option_advance
    cmp dl, 4
    jb .option_advance
    mov eax, [edi]
    mov [net_dns_server], eax
.option_advance:
    add edi, edx
    sub ecx, edx
    jmp .options
.options_done:
    mov al, [net_dhcp_msgtype]
    cmp al, 2
    je .offer
    cmp al, 5
    je .ack
    cmp al, 6
    je .nak
    jmp .done
.offer:
    cmp byte [net_dhcp_state], 1
    jne .done
    cmp dword [net_dhcp_server], 0
    je .done
    mov byte [net_dhcp_state], 2
    inc dword [net_dhcp_offers]
    jmp .done
.ack:
    cmp byte [net_dhcp_state], 3
    jne .done
    cmp dword [net_dhcp_offer_ip], 0
    je .done
    mov eax, [net_dhcp_offer_ip]
    mov [net_ipv4_address], eax
    mov byte [net_ipv4_configured], 1
    mov byte [net_dhcp_state], 4
    inc dword [net_dhcp_acks]
    jmp .done
.nak:
    mov byte [net_dhcp_state], 0
    mov byte [net_ipv4_configured], 0
    jmp .done
.invalid:
    inc dword [net_dhcp_invalid]
.done:
    popad
    ret

; Send a DHCP Discover (type 1) or Request (type 3) broadcast.
ne2k_dhcp_send:
    pushad
    mov edi, net_tx_buffer
    xor eax, eax
    mov ecx, 86
    rep stosd
    ; Ethernet broadcast header.
    mov edi, net_tx_buffer
    mov al, 0xFF
    mov ecx, 6
    rep stosb
    mov esi, net_mac
    mov edi, net_tx_buffer+6
    mov ecx, 6
    rep movsb
    mov word [net_tx_buffer+12], 0x0008
    ; IPv4: 0.0.0.0 -> 255.255.255.255, UDP.
    mov byte [net_tx_buffer+14], 0x45
    mov word [net_tx_buffer+16], 0x4801
    mov word [net_tx_buffer+18], 0x3412
    mov word [net_tx_buffer+20], 0x0040
    mov byte [net_tx_buffer+22], 64
    mov byte [net_tx_buffer+23], 17
    mov dword [net_tx_buffer+26], 0
    mov dword [net_tx_buffer+30], 0xFFFFFFFF
    ; UDP client port 68 -> server port 67, no UDP checksum.
    mov word [net_tx_buffer+34], 0x4400
    mov word [net_tx_buffer+36], 0x4300
    mov word [net_tx_buffer+38], 0x3401
    ; BOOTP request header.
    mov byte [net_tx_buffer+42], 1
    mov byte [net_tx_buffer+43], 1
    mov byte [net_tx_buffer+44], 6
    mov eax, [net_dhcp_xid]
    mov [net_tx_buffer+46], eax
    mov word [net_tx_buffer+52], 0x0080
    mov esi, net_mac
    mov edi, net_tx_buffer+70
    mov ecx, 6
    rep movsb
    mov dword [net_tx_buffer+278], 0x63538263
    mov edi, net_tx_buffer+282
    mov byte [edi], 53
    mov byte [edi+1], 1
    mov al, [net_dhcp_send_type]
    mov [edi+2], al
    add edi, 3
    cmp al, 3
    jne .parameter_list
    ; Requested address and DHCP server identifier from the OFFER.
    mov byte [edi], 50
    mov byte [edi+1], 4
    mov eax, [net_dhcp_offer_ip]
    mov [edi+2], eax
    add edi, 6
    mov byte [edi], 54
    mov byte [edi+1], 4
    mov eax, [net_dhcp_server]
    mov [edi+2], eax
    add edi, 6
.parameter_list:
    mov byte [edi], 55
    mov byte [edi+1], 4
    mov byte [edi+2], 1
    mov byte [edi+3], 3
    mov byte [edi+4], 6
    mov byte [edi+5], 15
    add edi, 6
    mov byte [edi], 61
    mov byte [edi+1], 7
    mov byte [edi+2], 1
    mov esi, net_mac
    lea edi, [edi+3]
    mov ecx, 6
    rep movsb
    mov byte [edi], 255
    ; Calculate the IPv4 header checksum after all fields are set.
    call ne2k_build_ip_checksum
    mov word [net_tx_length], 342
    call ne2k_send_frame
    popad
    ret

ne2k_build_ip_checksum:
    pushad
    xor ebx, ebx
    mov esi, net_tx_buffer+14
    mov ecx, 10
.sum:
    movzx edx, byte [esi]
    shl edx, 8
    mov dl, [esi+1]
    add ebx, edx
    add esi, 2
    loop .sum
    mov eax, ebx
    shr eax, 16
    and ebx, 0xFFFF
    add ebx, eax
    mov eax, ebx
    shr eax, 16
    and ebx, 0xFFFF
    add ebx, eax
    not bx
    xchg bl, bh
    mov [net_tx_buffer+24], bx
    popad
    ret

; Perform a bounded DHCP DORA exchange. Network receive polling remains
; synchronous here until the guest has an idle-loop network scheduler.
ne2k_dhcp_configure:
    pushad
    mov dword [net_dhcp_xid], 0x78563412
    mov byte [net_dhcp_state], 1
    mov byte [net_ipv4_configured], 0
    mov dword [net_ipv4_address], 0
    mov dword [net_ipv4_mask], 0
    mov dword [net_ipv4_gateway], 0
    mov dword [net_dns_server], 0
    mov dword [net_dhcp_server], 0
    mov byte [net_dhcp_send_type], 1
    call ne2k_dhcp_send
    jc .failed
    mov eax, [timer_ticks]
    add eax, 500
    mov [net_dhcp_deadline], eax
.wait_offer:
    call ne2k_poll_receive
    cmp byte [net_dhcp_state], 2
    je .have_offer
    mov eax, [timer_ticks]
    cmp eax, [net_dhcp_deadline]
    jb .wait_offer
    jmp .failed
.have_offer:
    mov byte [net_dhcp_state], 3
    mov byte [net_dhcp_send_type], 3
    call ne2k_dhcp_send
    jc .failed
    mov eax, [timer_ticks]
    add eax, 500
    mov [net_dhcp_deadline], eax
.wait_ack:
    call ne2k_poll_receive
    cmp byte [net_dhcp_state], 4
    je .success
    mov eax, [timer_ticks]
    cmp eax, [net_dhcp_deadline]
    jb .wait_ack
    jmp .failed
.success:
    popad
    clc
    ret
.failed:
    mov byte [net_dhcp_state], 0
    popad
    stc
    ret

; Parse a copied Ethernet/IPv4 ARP packet. Reply only when an IPv4
; address has been configured and the request targets that address.
ne2k_process_arp:
    pushad
    cmp word [net_rx_payload_len], 42
    jb .invalid
    cmp word [net_rx_buffer+14], 0x0100
    jne .invalid
    cmp word [net_rx_buffer+16], 0x0008
    jne .invalid
    cmp word [net_rx_buffer+18], 0x0406
    jne .invalid
    mov ax, [net_rx_buffer+20]
    cmp ax, 0x0100
    je .request
    cmp ax, 0x0200
    je .reply
    jmp .invalid
.request:
    inc dword [net_arp_requests]
    cmp byte [net_ipv4_configured], 0
    je .done
    mov eax, [net_rx_buffer+38]
    cmp eax, [net_ipv4_address]
    jne .done
    ; Clear the full minimum frame so Ethernet padding cannot leak stale data.
    mov edi, net_tx_buffer
    xor eax, eax
    mov ecx, 15
    rep stosd
    ; Ethernet destination = request sender; source = our station MAC.
    mov esi, net_rx_buffer+22
    mov edi, net_tx_buffer
    mov ecx, 6
    rep movsb
    mov esi, net_mac
    mov edi, net_tx_buffer+6
    mov ecx, 6
    rep movsb
    mov word [net_tx_buffer+12], 0x0608
    mov word [net_tx_length], 60
    ; ARP reply: Ethernet/IPv4, 6-byte MACs, 4-byte IPv4 addresses.
    mov word [net_tx_buffer+14], 0x0100
    mov word [net_tx_buffer+16], 0x0008
    mov word [net_tx_buffer+18], 0x0406
    mov word [net_tx_buffer+20], 0x0200
    mov esi, net_mac
    mov edi, net_tx_buffer+22
    mov ecx, 6
    rep movsb
    mov eax, [net_ipv4_address]
    mov [net_tx_buffer+28], eax
    mov esi, net_rx_buffer+22
    mov edi, net_tx_buffer+32
    mov ecx, 6
    rep movsb
    mov eax, [net_rx_buffer+28]
    mov [net_tx_buffer+38], eax
    call ne2k_send_frame
    jc .done
    inc dword [net_arp_replies]
    jmp .done
.reply:
    ; Replies are counted as valid ARP input; neighbor learning follows
    ; when the IPv4 configuration and routing table are introduced.
    jmp .done
.invalid:
    inc dword [net_arp_invalid]
.done:
    popad
    ret

; Build and transmit a broadcast ARP request for documentation-only test
; address 192.0.2.1. The source protocol address is 0.0.0.0, so this is a
; link-layer transmit diagnostic, not an address claim or an Internet probe.
ne2k_send_arp_probe:
    pushad
    mov edi, net_tx_buffer
    xor eax, eax
    mov ecx, 60
    rep stosb
    mov edi, net_tx_buffer
    mov al, 0xFF
    mov ecx, 6
    rep stosb
    mov esi, net_mac
    mov edi, net_tx_buffer+6
    mov ecx, 6
    rep movsb
    mov word [net_tx_buffer+12], 0x0608
    mov word [net_tx_buffer+14], 0x0100
    mov word [net_tx_buffer+16], 0x0008
    mov word [net_tx_buffer+18], 0x0406
    mov word [net_tx_buffer+20], 0x0100
    mov esi, net_mac
    mov edi, net_tx_buffer+22
    mov ecx, 6
    rep movsb
    mov word [net_tx_length], 60
    mov dword [net_tx_buffer+38], 0x010200C0
    mov dword [net_tx_buffer+42], 0
    call ne2k_send_frame
    popad
    ret

; Send the 60-byte diagnostic frame from TX page 0x40 using remote DMA.
; v86's NE2000 model completes transmission synchronously when TXP is set.
ne2k_send_frame:
    pushad
    cmp byte [net_initialized], 0
    je .tx_error
    ; Select page zero and clear stale completion/error status.
    mov dx, [net_io_base]
    mov al, 0x22
    out dx, al
    mov dx, [net_io_base]
    add dx, 7
    mov al, 0x4A
    out dx, al
    ; Remote DMA write to physical NIC buffer at page 0x40.
    mov dx, [net_io_base]
    add dx, 8
    xor al, al
    out dx, al
    inc dx
    mov al, 0x40
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0A
    mov ax, [net_tx_length]
    out dx, al
    inc dx
    mov al, ah
    out dx, al
    mov dx, [net_io_base]
    mov al, 0x12
    out dx, al
    mov esi, net_tx_buffer
    movzx ecx, word [net_tx_length]
    shr ecx, 1
    mov dx, [net_io_base]
    add dx, 0x10
.write_words:
    mov ax, [esi]
    out dx, ax
    add esi, 2
    loop .write_words
    ; Wait for remote-DMA completion after all bytes have been written.
    mov ecx, 100000
.dma_wait:
    mov dx, [net_io_base]
    add dx, 7
    in al, dx
    test al, 0x40
    jnz .dma_done
    loop .dma_wait
    jmp .tx_error
.dma_done:
    mov dx, [net_io_base]
    add dx, 7
    mov al, 0x40
    out dx, al
    ; Program transmit page and exact Ethernet frame length.
    mov dx, [net_io_base]
    add dx, 4
    mov al, 0x40
    out dx, al
    inc dx
    mov ax, [net_tx_length]
    out dx, al
    inc dx
    mov al, ah
    out dx, al
    ; Start NIC and request transmission (TXP); page zero, DMA abort.
    mov dx, [net_io_base]
    mov al, 0x26
    out dx, al
    mov ecx, 100000
.tx_wait:
    mov dx, [net_io_base]
    add dx, 7
    in al, dx
    test al, 0x08
    jnz .tx_error
    test al, 0x02
    jnz .tx_done
    loop .tx_wait
    jmp .tx_error
.tx_done:
    mov dx, [net_io_base]
    add dx, 7
    mov al, 0x02
    out dx, al
    inc dword [net_tx_frames]
    popad
    clc
    ret
.tx_error:
    ; Restore a known stopped-DMA state and clear TX/RDC status.
    mov dx, [net_io_base]
    mov al, 0x22
    out dx, al
    mov dx, [net_io_base]
    add dx, 7
    mov al, 0x4A
    out dx, al
    inc dword [net_tx_errors]
    popad
    stc
    ret

; Initialize the 8390 core of the NE2000-compatible adapter using PIO.
; The PROM is read with remote DMA; on a 16-bit NE2000, MAC octets are
; stored in alternating bytes in the first twelve PROM bytes.
; Initialize the 8390 core with the correct 16-bit PROM DMA sequence.
ne2k_init:
    mov byte [net_initialized], 0
    mov byte [net_init_error], 0
    ; BAR0 must be an I/O BAR (bit 0 set), not a memory-mapped BAR.
    mov eax, [net_bar0]
    test al, 1
    jz .bad_bar
    and eax, 0xFFFFFFFC
    test eax, 0xFFFF0000
    jnz .bad_bar
    mov [net_io_base], ax
    ; Enable PCI I/O decoding in this device's command register.
    movzx eax, byte [net_pci_device]
    shl eax, 11
    or eax, 0x80000004
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in ax, dx
    or ax, 1
    out dx, ax
    ; Read it back so a PCI config failure is reported separately.
    mov dx, 0xCF8
    movzx eax, byte [net_pci_device]
    shl eax, 11
    or eax, 0x80000004
    out dx, eax
    mov dx, 0xCFC
    in ax, dx
    test al, 1
    jz .pci_io_disabled
    ; Reset the adapter through its reset port.
    mov dx, [net_io_base]
    add dx, 0x1F
    in al, dx
    mov [net_reset_value], al
    cmp al, 0xFF
    je .bad_registers
    out dx, al
    ; Wait for the 8390 reset-complete bit before touching its registers.
    mov ecx, 1000000
.reset_wait:
    mov dx, [net_io_base]
    add dx, 0x07
    in al, dx
    test al, 0x80
    jnz .reset_done
    loop .reset_wait
    mov [net_dma_status], al
    mov byte [net_init_error], 0x14
    ret
.reset_done:
    mov [net_dma_status], al
    ; Clear reset-complete and any other pending ISR bits.
    mov dx, [net_io_base]
    add dx, 0x07
    mov al, 0xFF
    out dx, al
    ; Stop NIC, select page zero, configure 16-bit DMA BEFORE PROM read.
    mov dx, [net_io_base]
    mov al, 0x21
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0E
    mov al, 0x49
    out dx, al
    ; Clear pending interrupt status and configure a 32-byte PROM read.
    mov dx, [net_io_base]
    add dx, 0x07
    mov al, 0xFF
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0A
    mov al, 32
    out dx, al
    inc dx
    xor al, al
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x08
    xor al, al
    out dx, al
    inc dx
    xor al, al
    out dx, al
    mov dx, [net_io_base]
    mov al, 0x0A
    out dx, al
    ; Consume the complete PROM transfer before polling RDC. In v86's
    ; NE2000 model, the RDC bit is raised when the final data-port byte is
    ; read; waiting for RDC before draining the FIFO deadlocks forever.
    ; The 16-bit PROM contains 16 words; low bytes 0..5 are the MAC.
    mov dx, [net_io_base]
    add dx, 0x10
    xor ebx, ebx
.read_prom:
    in ax, dx
    cmp bl, 6
    jae .skip_mac_store
    mov [net_mac + ebx], al
.skip_mac_store:
    inc bl
    cmp bl, 16
    jb .read_prom
    ; The final word should have exhausted RBCR and asserted ISR.RDC.
    mov ecx, 1000000
.dma_wait:
    mov dx, [net_io_base]
    add dx, 0x07
    in al, dx
    test al, 0x40
    jnz .dma_ready
    loop .dma_wait
    mov [net_dma_status], al
    mov byte [net_init_error], 0x30
    ret
.dma_ready:
    mov [net_dma_status], al
    ; Configure receive ring pages 0x46..0x7F and transmit page 0x40.
    mov dx, [net_io_base]
    mov al, 0x21
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0C
    mov al, 0x20
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0D
    mov al, 0x02
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x01
    mov al, 0x46
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x02
    mov al, 0x80
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x03
    mov al, 0x46
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x04
    mov al, 0x40
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x07
    mov al, 0xFF
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0F
    xor al, al
    out dx, al
    ; Select page one, program PAR, CURR and multicast filter.
    mov dx, [net_io_base]
    mov al, 0x61
    out dx, al
    mov dx, [net_io_base]
    inc dx
    xor ebx, ebx
    mov ecx, 6
.set_mac:
    mov al, [net_mac + ebx]
    out dx, al
    inc dx
    inc ebx
    loop .set_mac
    mov dx, [net_io_base]
    add dx, 7
    mov al, 0x47
    out dx, al
    mov dx, [net_io_base]
    add dx, 8
    mov ecx, 8
.clear_mcast:
    xor al, al
    out dx, al
    inc dx
    loop .clear_mcast
    ; Start NIC and accept broadcast frames. IRQs stay masked for now.
    mov dx, [net_io_base]
    mov al, 0x22
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0C
    mov al, 0x04
    out dx, al
    mov dx, [net_io_base]
    add dx, 0x0D
    xor al, al
    out dx, al
    mov byte [net_initialized], 1
    ret
.bad_bar:
    mov byte [net_init_error], 0x11
    ret
.pci_io_disabled:
    mov byte [net_init_error], 0x12
    ret
.bad_registers:
    mov byte [net_init_error], 0x13
    ret
; EAX = handler address, EBX = IDT vector.
idt_set_gate:
    push edi
    mov edi, idt
    lea edi, [edi + ebx*8]
    mov word [edi], ax
    mov word [edi+2], 0x08
    mov byte [edi+4], 0
    mov byte [edi+5], 0x8E
    shr eax, 16
    mov word [edi+6], ax
    pop edi
    ret

; IRQ0: periodic timer tick.
irq_timer:
    pushad
    inc dword [timer_ticks]
    mov al, 0x20
    out 0x20, al
    popad
    iretd

; IRQ1: copy the scan code into a 32-byte single-producer/single-consumer ring.
irq_keyboard:
    pushad
    in al, 0x60
    mov bl, [keyboard_head]
    mov dl, bl
    inc dl
    cmp dl, [keyboard_tail]
    je .drop
    movzx edi, bl
    mov [keyboard_buffer + edi], al
    mov [keyboard_head], dl
.drop:
    mov al, 0x20
    out 0x20, al
    popad
    iretd

; IRQ12: collect the standard three-byte PS/2 mouse packet. Keep the ISR
; short: update guest pointer coordinates and button state only.
irq_mouse:
    pushad
    in al, 0x60
    mov bl, [mouse_packet_index]
    cmp bl, 0
    jne .packet_data
    test al, 0x08
    jz .ack
    mov [mouse_packet], al
    mov byte [mouse_packet_index], 1
    jmp .ack
.packet_data:
    movzx edi, bl
    mov [mouse_packet + edi], al
    inc byte [mouse_packet_index]
    cmp byte [mouse_packet_index], 3
    jb .ack
    mov byte [mouse_packet_index], 0
    movzx eax, byte [mouse_packet]
    and al, 7
    mov [mouse_buttons], al
    movsx eax, byte [mouse_packet + 1]
    add [mouse_x], eax
    movsx eax, byte [mouse_packet + 2]
    sub [mouse_y], eax
    cmp dword [mouse_x], 0
    jge .x_high
    mov dword [mouse_x], 0
.x_high:
    mov eax, [gfx_width]
    dec eax
    cmp [mouse_x], eax
    jle .y_low
    mov [mouse_x], eax
.y_low:
    cmp dword [mouse_y], 0
    jge .y_high
    mov dword [mouse_y], 0
.y_high:
    mov eax, [gfx_height]
    dec eax
    cmp [mouse_y], eax
    jle .count
    mov [mouse_y], eax
.count:
    inc dword [mouse_packets]
.ack:
    mov al, 0x20
    out 0xA0, al
    out 0x20, al
    popad
    iretd

; Initialize the 8042 auxiliary port, enable standard PS/2 mouse streaming,
; and unmask IRQ12. The v86 host adapter supplies physical pointer events.
ps2_mouse_init:
    pushad
    ; Enable the auxiliary PS/2 port.
    mov dx, 0x64
    mov al, 0xA8
    out dx, al
    ; Read controller configuration byte.
    mov al, 0x20
    out dx, al
    mov ecx, 0x10000
.wait_config:
    in al, dx
    test al, 1
    jnz .config_ready
    loop .wait_config
    jmp .failed
.config_ready:
    mov dx, 0x60
    in al, dx
    or al, 0x02
    and al, 0xDF
    mov bl, al
    mov dx, 0x64
    mov al, 0x60
    out dx, al
    mov dx, 0x60
    mov al, bl
    out dx, al
    ; Send F4 (enable data reporting) to the auxiliary device.
    mov dx, 0x64
    mov al, 0xD4
    out dx, al
    mov dx, 0x60
    mov al, 0xF4
    out dx, al
    ; Drain the expected ACK if available; do not hang if a backend omits it.
    mov dx, 0x64
    mov ecx, 0x10000
.wait_ack:
    in al, dx
    test al, 1
    jnz .ack_ready
    loop .wait_ack
    jmp .failed
.ack_ready:
    mov dx, 0x60
    in al, dx
    cmp al, 0xFA
    jne .failed
    mov dword [mouse_x], 400
    mov dword [mouse_y], 300
    mov byte [mouse_buttons], 0
    mov byte [mouse_packet_index], 0
    mov dword [mouse_packets], 0
    ; Unmask IRQ12 (slave PIC bit 4); IRQ2 cascade is already unmasked.
    mov dx, 0xA1
    in al, dx
    and al, 0xEF
    out dx, al
    mov byte [mouse_ready], 1
    popad
    ret
.failed:
    mov byte [mouse_ready], 0
    popad
    ret

; All exception paths print a diagnostic. Error-code exceptions
; have a CPU-pushed error code; both stub types normalize the stack layout.
exception_common:
    cli
    pushad
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov edi, 0xB8000
    mov esi, exception_text
    call puts
.halt:
    cli
    hlt
    jmp .halt

%macro ISR_NOERR 1
isr%1:
    push dword 0
    push dword %1
    jmp exception_common
%endmacro

%macro ISR_ERR 1
isr%1:
    push dword %1
    jmp exception_common
%endmacro

ISR_NOERR 0
ISR_NOERR 1
ISR_NOERR 2
ISR_NOERR 3
ISR_NOERR 4
ISR_NOERR 5
ISR_NOERR 6
ISR_NOERR 7
ISR_ERR   8
ISR_NOERR 9
ISR_ERR   10
ISR_ERR   11
ISR_ERR   12
ISR_ERR   13
ISR_ERR   14
ISR_NOERR 15
ISR_NOERR 16
ISR_ERR   17
ISR_NOERR 18
ISR_NOERR 19
ISR_NOERR 20
ISR_ERR   21
ISR_NOERR 22
ISR_NOERR 23
ISR_NOERR 24
ISR_NOERR 25
ISR_NOERR 26
ISR_NOERR 27
ISR_NOERR 28
ISR_ERR   29
ISR_ERR   30
ISR_NOERR 31

align 8
idt:
    times 256*8 db 0
idtr:
    dw 256*8-1
    dd idt

timer_ticks dd 0
mouse_ready db 0
mouse_packet_index db 0
mouse_packet times 3 db 0
mouse_buttons db 0
mouse_x dd 400
mouse_y dd 300
mouse_packets dd 0
keyboard_head db 0
keyboard_tail db 0
keyboard_buffer times 256 db 0
shift_state db 0
caps_lock_state db 0
exception_text db '  FATAL: CPU exception; system halted.',10,0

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
    ; Enable the 16550 receive FIFO so paced page data can arrive in bursts.
    mov dx, 0x3FA
    mov al, 0xC7
    out dx, al
    ret

 
; Receive a length-prefixed HTML document over COM1 and paint its visible text
; directly into the guest's VBE framebuffer. Frame: STX, four hex length
; digits, LF, then exactly that many HTML bytes. This first renderer strips
; tags and preserves text; CSS layout and JavaScript are later engine work.
browser_serial_poll:
    pushad
.poll:
    mov dx, 0x3FD
    in al, dx
    test al, 1
    jz .done
    mov dx, 0x3F8
    in al, dx
    cmp byte [browser_rx_state], 0
    jne .header
    cmp al, 2
    jne .poll
    call browser_render_begin
    mov byte [browser_rx_state], 1
    mov byte [browser_rx_digits], 0
    mov word [browser_rx_expected], 0
    mov word [browser_rx_received], 0
    mov byte [browser_tag_state], 0
    mov byte [browser_tag_closing], 0
    jmp .poll
.header:
    cmp byte [browser_rx_state], 1
    jne .header_end
    call browser_hex_nibble
    jc .reset
    shl word [browser_rx_expected], 4
    movzx ebx, al
    or [browser_rx_expected], bx
    inc byte [browser_rx_digits]
    cmp byte [browser_rx_digits], 4
    jb .poll
    mov byte [browser_rx_state], 2
    jmp .poll
.header_end:
    cmp byte [browser_rx_state], 2
    jne .payload
    cmp al, 10
    jne .reset
    mov byte [browser_rx_state], 3
    cmp word [browser_rx_expected], 0
    jne .poll
    jmp .complete
.payload:
    ; Preserve original HTML bytes for the guest-side parser and DOM engine.
    movzx ebx, word [browser_rx_received]
    mov [0x00300000 + ebx], al
    inc word [browser_rx_received]
    mov ax, [browser_rx_received]
    cmp ax, [browser_rx_expected]
    jb .poll
.complete:
    mov byte [browser_rx_state], 0
    ; c_kernel_entry(2, c_browser_emit, 0x00300000, received_length)
    push dword [browser_rx_expected]
    push dword 0x00300000
    push dword c_browser_emit
    push dword 2
    mov eax, 0x00100000
    call eax
    add esp, 16
    cmp eax, 0x48544D4C
    jne .render_failed
    call newline
    mov esi, webview_page_rendered
    call serial_print
    jmp .poll
.render_failed:
    push eax
    mov esi, browser_render_error
    call puts
    pop eax
    mov [browser_render_error_code], eax
    call print_hex32
    call newline
    ; Include the exact C/NetSurf error code in the CI serial transcript.
    mov esi, browser_render_error_serial
    call serial_print
    mov eax, [browser_render_error_code]
    call serial_print_hex32
    mov esi, serial_line_end
    call serial_print
    jmp .poll
.reset:
    mov byte [browser_rx_state], 0
    jmp .poll
.done:
    popad
    ret

browser_hex_nibble:
    cmp al, '0'
    jb .invalid
    cmp al, '9'
    jbe .numeric
    cmp al, 'A'
    jb .lowercase
    cmp al, 'F'
    jbe .uppercase
.lowercase:
    cmp al, 'a'
    jb .invalid
    cmp al, 'f'
    ja .invalid
    sub al, 'a' - 10
    clc
    ret
.numeric:
    sub al, '0'
    clc
    ret
.uppercase:
    sub al, 'A' - 10
    clc
    ret
.invalid:
    stc
    ret

browser_render_begin:
    cmp byte [vbe_mode_active], 0
    je .text_only
    call gfx_clear
    mov dword [gfx_cursor_x], 0
    mov dword [gfx_cursor_y], 0
.text_only:
    mov byte [browser_tag_state], 0
    mov byte [browser_tag_closing], 0
    mov byte [browser_style_state], 0
    mov dword [browser_text_color], 0x00FFFFFF
    mov dword [browser_background_color], 0
    mov byte [browser_font_scale], 1
    mov esi, webview_page_header
    call puts
    ret

browser_render_byte:
    cmp byte [browser_style_state], 1
    je .set_text_color
    cmp byte [browser_style_state], 2
    je .set_background_color
    cmp byte [browser_style_state], 3
    je .set_font_scale
    jmp .style_marker
.set_text_color:
    mov byte [browser_style_state], 0
    cmp al, 7
    ja .done
    movzx eax, al
    mov eax, [browser_color_palette + eax*4]
    mov [browser_text_color], eax
    ret
.set_background_color:
    mov byte [browser_style_state], 0
    cmp al, 7
    ja .done
    movzx eax, al
    mov eax, [browser_color_palette + eax*4]
    mov [browser_background_color], eax
    ret
.set_font_scale:
    mov byte [browser_style_state], 0
    cmp al, 2
    ja .done
    cmp al, 1
    jb .done
    mov [browser_font_scale], al
    ret
.style_marker:
    cmp al, 0x1C
    je .text_style_marker
    cmp al, 0x1D
    je .background_style_marker
    cmp al, 0x1E
    jne .normal_byte
    mov byte [browser_style_state], 3
    ret
.text_style_marker:
    mov byte [browser_style_state], 1
    ret
.background_style_marker:
    mov byte [browser_style_state], 2
    ret
.normal_byte:
    cmp al, 10
    je .line_break
    cmp al, 13
    je .done
    cmp al, 9
    je .tab
    ; The C HTML5 engine and host DOM formatter already remove markup.
    ; Keep literal angle brackets visible for decoded text such as &lt;tag&gt;.
    jmp .visible_text
.done:
    ret
.line_break:
    call newline
    ret
.tab:
    mov al, ' '
    call browser_draw_character
    mov al, ' '
    call browser_draw_character
    mov al, ' '
    call browser_draw_character
    ret
.visible_text:
    cmp al, 32
    jb .done
    cmp al, 126
    jbe .draw
    mov al, '?'
.draw:
    call browser_draw_character
    ret

browser_draw_character:
    cmp byte [vbe_mode_active], 0
    je .text_mode
    call gfx_put_char
    ret
.text_mode:
    mov ah, 0x07
    mov [edi], ax
    add edi, 2
    ret


; cdecl callback passed to the C HTML tokenizer. Preserve all callee-saved
; registers while forwarding the byte to the guest framebuffer renderer.
c_browser_emit:
    pushad
    mov al, [esp+36]
    call browser_render_byte
    popad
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

; Emit the eight hexadecimal digits in EAX over COM1.
serial_print_hex32:
    pushad
    mov ebx, eax
    mov ecx, 8
.digit:
    mov eax, ebx
    shr eax, 28
    and eax, 0x0F
    mov al, [hex_digits + eax]
    push eax
.wait:
    mov dx, 0x3FD
    in al, dx
    test al, 0x20
    jz .wait
    pop eax
    mov dx, 0x3F8
    out dx, al
    shl ebx, 4
    loop .digit
    popad
    ret

c_runtime_ready_text db '  C runtime: freestanding i386 module online.',10,0
c_html_demo_done db '  HTML5 DOM renderer complete.',10,0
c_html_demo_error db '  HTML5 DOM renderer failed (stage/error): ',0

boot_signal db 'WEBVIEW_OS_BOOTED',13,10,0
netsurf_test_before_c db 'NETSURF_BEFORE_C',13,10,0
netsurf_test_after_c db 'NETSURF_AFTER_C',13,10,0
netsurf_uart_ready db 'NETSURF_UART_READY',13,10,0
