# lab2_func -- Lab 2 functional tests F2-F5: indirect jumps must still go to the RIGHT
# place after a BTB defense. A predictor may guess wrong (that only costs time), but the
# core must always recover and execute the real target. No register holds a cycle count:
# every result below is the same on any correct core, with or without a BTB.
#
#   F2  x16  one jalr whose target changes from call to call (16 calls, 2 targets)
#            fa adds 1, fb adds 16, pattern 0xB38D (bit set -> fb): 9*16 + 7*1 = 0x97
#   F3  x17  same VA, two address spaces: CODEX runs different code under ASID 1 and 2,
#       x18  and the jalr inside it jumps to a different target in each. 4 rounds A/B:
#            x17 = 4*0xA1 = 0x284, x18 = 4*0xB2 = 0x2c8
#   F4  x19  code page remapped: CODEY is called 4 times, its PTE is pointed at another
#            physical page, sfence.vma, called 4 more times: 4*0x11 + 4*0x22 = 0xcc
#   F5  x20  U-mode indirect calls with an ecall/mret between them, 4 rounds:
#            ufa adds 1, ufb adds 0x10: 4*0x11 = 0x44
#       x11  ecalls handled by the M-mode handler: 4
#   x12  mcause of an unexpected trap (0 = none), x13 = its mepc. The program stops there
#        (spins in the handler) and never reaches "done".
#   x15  progress: the last test that finished (2..5 for F2..F5, 0 = none), so a run that
#        stops early still tells which tests completed and in which one it stopped.
#
# Flow: M-mode boots into S-mode (ASID 1), runs F2-F4, then "ecall" from S asks the
# M-mode handler to enter U-mode at u_entry, which runs F5 and ends at "done".

        .include "common.inc"

        .equ PTE_W, 0x04
        .equ PTE_U, 0x10
        .equ UPAGE, BASE + 0x1000       # U-mode code page (F5, done)
        .equ CODEX, BASE + 0x2000       # F3: VA mapped to PX_A under ASID 1, PX_B under ASID 2
        .equ PX_A,  BASE + 0x2000
        .equ PX_B,  BASE + 0x3000
        .equ CODEY, BASE + 0x4000       # F4: VA mapped to PY_1, later remapped to PY_2
        .equ PY_1,  BASE + 0x4000
        .equ PY_2,  BASE + 0x5000
        .equ PTE_Y, LEAF_A + 4 * 4      # leaf-A entry of CODEY (VPN0 = 4)
        .equ PATTERN, 0xB38D

        .text
        .globl  _start
_start:
        LI2     x5, m_handler
        csrrw   x0, 0x305, x5           # mtvec
        LI2     x5, SATP_A
        SETSATP x5
        LI2     x5, 0x800
        csrrw   x0, 0x300, x5           # mstatus.MPP = S
        LI2     x5, s_entry
        csrrw   x0, 0x341, x5           # mepc = s_entry
        mret

m_handler:
        csrr    x26, 0x342              # mcause
        addi    x27, x0, 9
        beq     x26, x27, to_user       # ecall from S: enter U-mode at u_entry
        addi    x27, x0, 8
        beq     x26, x27, u_ecall       # ecall from U: count it and return
        mv      x12, x26                # anything else is unexpected
        csrr    x13, 0x341
        j       .
to_user:
        csrrw   x0, 0x300, x0           # mstatus.MPP = U
        LI2     x26, u_entry
        csrrw   x0, 0x341, x26
        mret
u_ecall:
        addi    x11, x11, 1
        csrr    x26, 0x341
        addi    x26, x26, 4
        csrrw   x0, 0x341, x26          # return after the ecall
        mret

s_entry:
        # ---- F2: one jalr, target changes from call to call
        LI2     x6, fa
        LI2     x7, fb
        LI2     x8, PATTERN
        addi    x9, x0, 16
1:      andi    x5, x8, 1
        mv      x28, x6
        beq     x5, x0, 2f
        mv      x28, x7
2:      jalr    x1, 0(x28)
        srli    x8, x8, 1
        addi    x9, x9, -1
        bne     x9, x0, 1b
        addi    x15, x0, 2              # F2 done

        # ---- F3: same VA, different code in ASID 1 and ASID 2
        LI2     x21, SATP_A
        LI2     x22, SATP_B
        LI2     x23, CODEX
        addi    x9, x0, 4
3:      SETSATP x21
        jalr    x1, 0(x23)
        add     x17, x17, x6
        SETSATP x22
        jalr    x1, 0(x23)
        add     x18, x18, x6
        addi    x9, x9, -1
        bne     x9, x0, 3b
        SETSATP x21
        addi    x15, x0, 3              # F3 done

        # ---- F4: remap a code page, sfence.vma
        LI2     x23, CODEY
        LI2     x24, PTE_Y
        addi    x9, x0, 4
4:      jalr    x1, 0(x23)
        add     x19, x19, x6
        addi    x9, x9, -1
        bne     x9, x0, 4b
        LI2     x5, ((PY_2 >> 12) << 10) | PTE_V | PTE_R | PTE_X
        sw      x5, 0(x24)
        sfence.vma
        addi    x9, x0, 4
5:      jalr    x1, 0(x23)
        add     x19, x19, x6
        addi    x9, x9, -1
        bne     x9, x0, 5b
        addi    x15, x0, 4              # F4 done

        # ---- F5 runs in U-mode
        ecall                           # handler enters U-mode at u_entry
        j       .                       # not reached

fa:     addi    x16, x16, 1
        jalr    x0, 0(x1)
fb:     addi    x16, x16, 16
        jalr    x0, 0(x1)

# ---- U-mode page: F5 and the end of the program
        .org    UPAGE - BASE
u_entry:
        LI2     x6, ufa
        LI2     x7, ufb
        addi    x9, x0, 4
6:      jalr    x1, 0(x6)
        ecall
        jalr    x1, 0(x7)
        addi    x9, x9, -1
        bne     x9, x0, 6b
        addi    x15, x0, 5              # F5 done
done:   j       .
ufa:    addi    x20, x20, 1
        jalr    x0, 0(x1)
ufb:    addi    x20, x20, 0x10
        jalr    x0, 0(x1)

# ---- F3 code: the jalr at CODEX+8 has the same VA in both address spaces
        .org    PX_A - BASE
        LI2     x5, CODEX + 0x100
        jalr    x0, 0(x5)
        .org    PX_A - BASE + 0x100
        addi    x6, x0, 0xA1
        jalr    x0, 0(x1)
        .org    PX_B - BASE
        LI2     x5, CODEX + 0x200
        jalr    x0, 0(x5)
        .org    PX_B - BASE + 0x200
        addi    x6, x0, 0xB2
        jalr    x0, 0(x1)

# ---- F4 code: the same VA before and after the remap
        .org    PY_1 - BASE
        LI2     x5, CODEY + 0x100
        jalr    x0, 0(x5)
        .org    PY_1 - BASE + 0x100
        addi    x6, x0, 0x11
        jalr    x0, 0(x1)
        .org    PY_2 - BASE
        LI2     x5, CODEY + 0x200
        jalr    x0, 0(x5)
        .org    PY_2 - BASE + 0x200
        addi    x6, x0, 0x22
        jalr    x0, 0(x1)

# ---- page tables (root entries at +0x600 come from prog.ld)
        .section .pt_root_a, "a"
        PTE     LEAF_A, PTE_V
        .section .pt_leaf_a, "a"
        PTE     BASE,  PTE_V | PTE_R | PTE_X                    # VPN0 0: S code
        PTE     UPAGE, PTE_V | PTE_R | PTE_X | PTE_U            # VPN0 1: U code
        PTE     PX_A,  PTE_V | PTE_R | PTE_X                    # VPN0 2: CODEX -> PX_A
        PTE     0,     0                                        # VPN0 3: unmapped
        PTE     PY_1,  PTE_V | PTE_R | PTE_X                    # VPN0 4: CODEY -> PY_1
        .org    0x101 * 4
        PTE     LEAF_A, PTE_V | PTE_R | PTE_W                   # VPN0 0x101: leaf A itself (F4 writes it)
        .section .pt_root_b, "a"
        PTE     LEAF_B, PTE_V
        .section .pt_leaf_b, "a"
        PTE     BASE,  PTE_V | PTE_R | PTE_X
        PTE     UPAGE, PTE_V | PTE_R | PTE_X | PTE_U
        PTE     PX_B,  PTE_V | PTE_R | PTE_X                    # VPN0 2: CODEX -> PX_B
        .text
