; nasmimage.asm - A console-based 24-bit BMP image viewer
; Architecture: x86_64
; OS: Linux
; Assembler: NASM

section .data
    default rel

    usage_msg db "Usage: ./nasmimage <image.bmp>", 10
    usage_len equ $ - usage_msg
    
    err_open_msg db "Error opening file.", 10
    err_open_len equ $ - err_open_msg
    
    err_mmap_msg db "Error mapping file.", 10
    err_mmap_len equ $ - err_mmap_msg
    
    err_bmp_msg db "Not a valid 8/24/32-bit BMP.", 10
    err_bmp_len equ $ - err_bmp_msg
    
    ansi_reset db 27, "[0m", 10
    ansi_reset_len equ $ - ansi_reset
    
    ; ANSI prefix for truecolor background: \x1b[48;2;
    ansi_prefix db 27, "[48;2;"
    ansi_prefix_len equ $ - ansi_prefix
    
    ; Pixel block: two spaces
    pixel_block db "  "
    pixel_block_len equ $ - pixel_block

section .bss
    ; struct stat (144 bytes on x86_64 Linux)
    stat_buf resb 144
    
    ; struct winsize
    ; ws_row (2 bytes), ws_col (2 bytes), ws_xpixel (2 bytes), ws_ypixel (2 bytes)
    winsize resw 4
    
    fd resq 1
    file_size resq 1
    map_ptr resq 1
    
    img_width resd 1
    img_height resd 1
    pixel_offset resd 1
    row_stride resd 1
    bpp resd 1
    compression resd 1
    decompressed_buf resq 1
    uncompressed_size resq 1
    orig_map_ptr resq 1
    
    term_cols resw 1
    term_rows resw 1
    
    ; Large buffer for building a single line of output
    ; max terminal width ~ 500 cols. Each col takes max ~22 bytes. 500 * 22 = 11000 bytes.
    line_buf resb 16384
    line_buf_len resq 1

section .text
    global _start

_start:
    ; 1. Command-Line Parsing
    pop rdi             ; argc
    cmp rdi, 2
    jl .usage           ; if argc < 2, show usage
    
    pop rdi             ; argv[0]
    pop rdi             ; argv[1] (filename)
    
    ; 2. File Operations - Open
    mov rax, 2          ; sys_open
    ; rdi already has filename ptr
    xor rsi, rsi        ; O_RDONLY
    xor rdx, rdx        ; mode
    syscall
    
    cmp rax, 0
    jl .err_open
    mov [fd], rax       ; save fd
    
    ; File Operations - fstat
    mov rdi, [fd]
    mov rax, 5          ; sys_fstat
    mov rsi, stat_buf
    syscall
    
    ; Extract file size from stat_buf (st_size is at offset 48)
    mov rax, [stat_buf + 48]
    mov [file_size], rax
    
    ; File Operations - mmap
    mov rax, 9          ; sys_mmap
    xor rdi, rdi        ; addr = NULL
    mov rsi, [file_size] ; length = file_size
    mov rdx, 1          ; prot = PROT_READ
    mov r10, 2          ; flags = MAP_PRIVATE
    mov r8, [fd]        ; fd
    xor r9, r9          ; offset = 0
    syscall
    
    ; Check for mmap error
    cmp rax, -4095
    jae .err_mmap
    mov [map_ptr], rax  ; save map ptr
    
    ; 3. BMP Header Parsing
    mov rbx, [map_ptr]
    ; Check 'BM' signature
    cmp word [rbx], 0x4D42 ; 'B' = 0x42, 'M' = 0x4D
    jne .err_bmp
    
    ; Read pixel offset
    mov eax, [rbx + 10]
    mov [pixel_offset], eax
    
    ; Read width
    mov eax, [rbx + 18]
    mov [img_width], eax
    
    ; Read height
    mov eax, [rbx + 22]
    ; Assume positive for bottom-up. If top-down (negative), make positive.
    test eax, eax
    jns .height_pos
    neg eax
.height_pos:
    mov [img_height], eax
    
    ; Check bit count (must be 8, 24 or 32)
    movzx eax, word [rbx + 28]
    cmp eax, 8
    je .bpp_ok
    cmp eax, 24
    je .bpp_ok
    cmp eax, 32
    je .bpp_ok
    jmp .err_bmp
.bpp_ok:
    shr eax, 3          ; eax = bytes per pixel (1, 3 or 4)
    mov [bpp], eax
    
    ; Check compression (0, 1 for RLE8, or 3)
    mov eax, dword [rbx + 30]
    mov [compression], eax
    cmp eax, 0
    je .comp_ok
    cmp eax, 1
    je .comp_ok
    cmp eax, 3
    je .comp_ok
    jmp .err_bmp
.comp_ok:
    
    ; Calculate row stride: stride = (width * bpp + 3) & ~3
    mov eax, [img_width]
    imul eax, [bpp]
    add eax, 3
    and eax, ~3
    mov [row_stride], eax

    ; 3.5 Optional 8-bit RLE Decompression
    cmp dword [bpp], 1
    jne .skip_rle
    cmp dword [compression], 1
    jne .err_bmp

    ; Allocate decompressed_buf
    mov eax, [img_width]
    imul eax, [img_height]
    imul eax, 3
    cdqe
    mov [uncompressed_size], rax

    mov rax, 9          ; sys_mmap
    xor rdi, rdi
    mov rsi, [uncompressed_size]
    mov rdx, 3          ; PROT_READ | PROT_WRITE
    mov r10, 34         ; MAP_PRIVATE | MAP_ANONYMOUS (0x22)
    mov r8, -1          ; fd = -1
    xor r9, r9
    syscall
    cmp rax, -4095
    jae .err_mmap
    mov [decompressed_buf], rax

    ; Set up pointers
    mov rsi, [map_ptr]
    mov eax, [pixel_offset]
    add rsi, rax        ; rsi = src

    ; Find palette
    mov r11, [map_ptr]
    mov eax, dword [r11 + 14] ; DIB header size
    add r11, 14
    add r11, rax        ; r11 = palette_ptr

    xor r8d, r8d        ; x = 0
    xor r9d, r9d        ; y = 0

.rle_loop:
    movzx ecx, byte [rsi]     ; b1
    movzx edx, byte [rsi + 1] ; b2
    add rsi, 2

    test ecx, ecx
    jz .rle_escape

.rle_repeat:
    mov eax, edx
    shl eax, 2
    mov r10d, dword [r11 + rax] ; BGR
.repeat_loop:
    call .write_pixel_buf
    inc r8d
    dec ecx
    jnz .repeat_loop
    jmp .rle_loop

.rle_escape:
    cmp edx, 0
    je .rle_eol
    cmp edx, 1
    je .rle_eof
    cmp edx, 2
    je .rle_delta
    
    mov ecx, edx
.abs_loop:
    movzx ebx, byte [rsi]
    inc rsi
    mov eax, ebx
    shl eax, 2
    mov r10d, dword [r11 + rax]
    call .write_pixel_buf
    inc r8d
    dec ecx
    jnz .abs_loop
    
    test edx, 1
    jz .rle_loop
    inc rsi
    jmp .rle_loop

.rle_eol:
    xor r8d, r8d
    inc r9d
    jmp .rle_loop

.rle_delta:
    movzx eax, byte [rsi]
    add r8d, eax
    movzx eax, byte [rsi + 1]
    add r9d, eax
    add rsi, 2
    jmp .rle_loop

.rle_eof:
    mov rax, [map_ptr]
    mov [orig_map_ptr], rax
    mov dword [bpp], 3
    mov eax, [img_width]
    imul eax, 3
    mov dword [row_stride], eax
    mov dword [pixel_offset], 0
    mov rax, [decompressed_buf]
    mov [map_ptr], rax

.skip_rle:
    
    ; 4. Terminal Constraints
    mov rax, 16         ; sys_ioctl
    mov rdi, 1          ; stdout
    mov rsi, 0x5413     ; TIOCGWINSZ
    mov rdx, winsize
    syscall
    
    movzx eax, word [winsize]       ; ws_row
    ; Subtract 2 from rows to leave space for prompt and avoid scrolling
    sub eax, 2
    cmp eax, 1
    jg .rows_ok
    mov eax, 10         ; default fallback
.rows_ok:
    mov [term_rows], ax
    
    movzx eax, word [winsize + 2]   ; ws_col
    shr eax, 1                      ; 2 spaces per pixel = half columns
    cmp eax, 1
    jg .cols_ok
    mov eax, 20         ; default fallback
.cols_ok:
    mov [term_cols], ax
    
    ; 5. Rendering Logic
    ; Loop terminal rows
    xor r12, r12        ; r12 = current terminal row = 0

.row_loop:
    movzx eax, word [term_rows]
    cmp r12d, eax
    jge .done_render
    
    ; Reset line buffer length
    mov qword [line_buf_len], 0
    
    ; Calculate img_y = ((term_rows - 1 - row) * (img_height - 1)) / (term_rows - 1)
    movzx ecx, word [term_rows]
    dec ecx
    jnz .y_div_ok
    mov ecx, 1
.y_div_ok:
    mov eax, ecx
    sub eax, r12d       ; eax = term_rows - 1 - row
    
    mov ebx, [img_height]
    dec ebx
    jnz .y_h_ok
    mov ebx, 1
.y_h_ok:
    imul eax, ebx
    
    xor edx, edx
    div ecx
    mov r14d, eax       ; r14d = img_y
    
    xor r13, r13        ; r13 = current terminal col = 0
.col_loop:
    movzx eax, word [term_cols]
    cmp r13d, eax
    jge .end_col_loop
    
    ; Calculate img_x = (col * (img_width - 1)) / (term_cols - 1)
    movzx ecx, word [term_cols]
    dec ecx
    jnz .x_div_ok
    mov ecx, 1
.x_div_ok:
    mov eax, r13d       ; eax = col
    
    mov ebx, [img_width]
    dec ebx
    jnz .x_w_ok
    mov ebx, 1
.x_w_ok:
    imul eax, ebx
    
    xor edx, edx
    div ecx
    mov r15d, eax       ; r15d = img_x
    
    ; Calculate pixel address
    mov rbx, [map_ptr]
    mov eax, [pixel_offset]
    cdqe
    add rbx, rax
    
    mov eax, r14d
    imul eax, [row_stride]
    cdqe
    add rbx, rax
    
    mov eax, r15d
    imul eax, [bpp]
    cdqe
    add rbx, rax
    
    ; Read BGR
    ; rbx now points to pixel
    
    ; Format ANSI sequence
    mov rdi, line_buf
    add rdi, [line_buf_len]
    
    mov rcx, ansi_prefix_len
    mov r8, ansi_prefix
.copy_prefix:
    mov al, [r8]
    mov [rdi], al
    inc rdi
    inc r8
    dec rcx
    jnz .copy_prefix
    
    ; Update line_buf_len
    mov rax, rdi
    sub rax, line_buf
    mov [line_buf_len], rax
    
    ; Append R
    movzx edi, byte [rbx + 2]   ; R
    call itoa_append
    
    ; Append ';'
    mov rdi, line_buf
    add rdi, [line_buf_len]
    mov byte [rdi], ';'
    inc qword [line_buf_len]
    
    ; Append G
    movzx edi, byte [rbx + 1]   ; G
    call itoa_append
    
    ; Append ';'
    mov rdi, line_buf
    add rdi, [line_buf_len]
    mov byte [rdi], ';'
    inc qword [line_buf_len]
    
    ; Append B
    movzx edi, byte [rbx]       ; B
    call itoa_append
    
    ; Append 'm' and "  "
    mov rdi, line_buf
    add rdi, [line_buf_len]
    mov byte [rdi], 'm'
    inc rdi
    mov byte [rdi], ' '
    inc rdi
    mov byte [rdi], ' '
    inc rdi
    
    mov rax, rdi
    sub rax, line_buf
    mov [line_buf_len], rax
    
    inc r13
    jmp .col_loop
    
.end_col_loop:
    ; Append reset and newline
    mov rdi, line_buf
    add rdi, [line_buf_len]
    mov rcx, ansi_reset_len
    mov r8, ansi_reset
.copy_reset:
    mov al, [r8]
    mov [rdi], al
    inc rdi
    inc r8
    dec rcx
    jnz .copy_reset
    
    mov rax, rdi
    sub rax, line_buf
    mov [line_buf_len], rax
    
    ; sys_write
    mov rax, 1          ; sys_write
    mov rdi, 1          ; stdout
    mov rsi, line_buf
    mov rdx, [line_buf_len]
    syscall
    
    inc r12
    jmp .row_loop
    
.done_render:
    ; 6. Cleanup
    cmp qword [orig_map_ptr], 0
    je .normal_cleanup
    
    ; Restore original map_ptr
    mov rax, [orig_map_ptr]
    mov [map_ptr], rax
    
    ; unmap decompressed_buf
    mov rax, 11
    mov rdi, [decompressed_buf]
    mov rsi, [uncompressed_size]
    syscall
    
.normal_cleanup:
    mov rax, 11         ; sys_munmap
    mov rdi, [map_ptr]
    mov rsi, [file_size]
    syscall
    
    mov rax, 3          ; sys_close
    mov rdi, [fd]
    syscall
    
    mov rax, 60         ; sys_exit
    xor rdi, rdi
    syscall

.write_pixel_buf:
    cmp r8d, [img_width]
    jae .skip_write
    cmp r9d, [img_height]
    jae .skip_write

    mov eax, r9d
    imul eax, [img_width]
    add eax, r8d
    imul eax, 3
    cdqe
    mov rdi, [decompressed_buf]
    add rdi, rax
    
    mov al, r10b
    mov [rdi], al
    shr r10d, 8
    mov al, r10b
    mov [rdi + 1], al
    shr r10d, 8
    mov al, r10b
    mov [rdi + 2], al
.skip_write:
    ret

; Error handlers
.usage:
    mov rax, 1
    mov rdi, 1
    mov rsi, usage_msg
    mov rdx, usage_len
    syscall
    mov rax, 60
    mov rdi, 1
    syscall

.err_open:
    mov rax, 1
    mov rdi, 1
    mov rsi, err_open_msg
    mov rdx, err_open_len
    syscall
    mov rax, 60
    mov rdi, 1
    syscall

.err_mmap:
    mov rax, 1
    mov rdi, 1
    mov rsi, err_mmap_msg
    mov rdx, err_mmap_len
    syscall
    mov rax, 60
    mov rdi, 1
    syscall

.err_bmp:
    mov rax, 1
    mov rdi, 1
    mov rsi, err_bmp_msg
    mov rdx, err_bmp_len
    syscall
    mov rax, 60
    mov rdi, 1
    syscall


; ---------------------------------------------------------
; itoa_append
; Inputs:
;   edi: unsigned integer to convert
; Global effects:
;   Appends string to line_buf and updates line_buf_len
; Modifies:
;   rax, rcx, rdx, r8, r9, rdi
; ---------------------------------------------------------
itoa_append:
    mov eax, edi
    mov ecx, 10         ; divisor
    
    xor r8, r8          ; digit count
.div_loop:
    xor edx, edx
    div ecx             ; eax = eax / 10, edx = remainder
    add dl, '0'
    push rdx
    inc r8
    test eax, eax
    jnz .div_loop
    
    ; Pop digits
    mov rdi, line_buf
    add rdi, [line_buf_len]
    mov r9, r8          ; save count
.pop_loop:
    pop rdx
    mov [rdi], dl
    inc rdi
    dec r8
    jnz .pop_loop
    
    add [line_buf_len], r9
    ret
