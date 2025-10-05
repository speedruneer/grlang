; GR -> NASM .s generated (bits=64)
; Code (top)

; NOTE: stream ops call `gr_print_string` (provide implementation in your OS/runtime)

; --- function print ---
print:
    push rbp
    mov rbp, rsp
    ; src: stdout << stdout;
    ; UNHANDLED: stdout << stdout;
    pop rbp
    ret

; --- function while ---
while:
    push rbp
    mov rbp, rsp
    ; src: asm("hlt");
    hlt ; inline asm
    pop rbp
    ret

; Data (bottom)
