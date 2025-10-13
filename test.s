bits 32
jmp _start
; DEFINE SECTION

_fn_print: ; void print(uint32 str_ptr, uint8 color);
    jmp _fn_print_skip
_fn_print_var_str_ptr: dd 0
_fn_print_var_color: db 0
_fn_print_skip:
_while0:
    mov eax, 1
    mov ebx, 1
    cmp eax, ebx
    je _while0
    mov eax, dword[_fn_print_var_str_ptr]
    mov al, [eax]
    mov ah, 0
    cmp al, ah
    jne _skip_if0
    jmp _while0_end ; break;
_skip_if0:
    mov eax, dword[stdout]
    mov ebx, dword[_fn_print_var_str_ptr]
    mov bl, [ebx] ; %str_ptr
    mov [eax], bl
    inc dword[stdout]
    mov eax, dword[stdout]
    mov bl, byte[_fn_print_var_color]
    mov [eax], bl
    inc dword[stdout]
    inc dword[_fn_print_var_str_ptr]
    jmp _while0
_while0_end:
    ret ; return;


; CODE SECTION
_start:

mov dword[_fn_print_var_str_ptr], _str0
mov byte[_fn_print_var_color], 0x0F
call _fn_print

; DATA SECTION

stdout: dd 0
_str0: db "Hello, World!", 0