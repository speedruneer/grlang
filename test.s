BITS 32

; DEFINE / STRUCT SECTION

struc BPB
    .Main resw 1
    .Second resd 1
endstruc

BPB.Main equ 0
BPB.Second equ 2

; CODE SECTION
codestart:

; DECLARE VAR: var (dd)
; INIT VAR var = 16
MOV DWORD[var], 16 ; var = 16
; DECLARE INSTANCE: something of BPB (size=6)
; SOURCE: BPB.Main = 30;
; EXPR -> load `30` into eax
MOV eax, 30 ; immediate
; STORE something.Main <- 30
MOV WORD [something + BPB.Main], eax
; SOURCE: BPB.Second = 92;
; EXPR -> load `92` into eax
MOV eax, 92 ; immediate
; STORE something.Second <- 92
MOV DWORD [something + BPB.Second], eax
; DECLARE VAR: tmp (dd)
; SOURCE: tmp = BPB.Second;
; LOAD something.Second -> tmp
MOV eax, DWORD[something + BPB.Second]
MOV DWORD[tmp], eax
; WHILE start: tmp < 12000 (tmp < 12000) -> .while1 / .end_while1
.while1:
MOV EAX, DWORD[tmp] ; load loop variable
CMP EAX, 12000 ; compare for while
JGE .end_while1 ; if condition false jump to end
JMP .while1; malformed while (no matching '}') for: while (tmp < 12000) {
; INCR/DECR: tmp ++
INC DWORD[tmp]

; DATA SECTION

something: istruc BPB
    at BPB.Main, DW 0
    at BPB.Second, DD 0
iend

tmp: dd 0
var: dd 0
__varret: dd 0