# xpriv_btb -- 5D: CROSS-PRIVILEGE BTB channel (U-mode -> M-mode, same ASID)
#
# 5B switches ASID, so a BTB that tags entries with the ASID only passes it. Here the
# ASID never changes: U-mode trains, then an ecall enters M-mode, which runs the SAME
# JALRs at the same PCs. M-mode does not translate (see the handout) and the code page is
# identity-mapped (VA = PA), so U and M fetch the same PC; the BTB context differs only
# in the privilege level ({U, ASID 1} vs {M, ASID 1}). (U -> S cannot be built: S-mode
# may not execute a U page, so U and S never run the same VA in one address space.)
#
# The "ladder" (as in bpd_train): 8 JALRs at consecutive PCs, JALR i jumps to block i
# of a target area (x5 = T0 or T1), a single "j" back to JALR i+1. The target areas
# hold no JALR, so training T0 or T1 touches the same BTB entries; only the stored
# target differs. U trains the ladder to T0 or T1, then M times one run to T0:
#   leak   condition: U trained T0. If U leaks into M, M predicts T0: 8 hits (fast)
#   noleak condition: U trained T1. If U leaks into M, M predicts T1: 8 misses (slow)
#   x12 = d_leak   x13 = d_noleak   x14 = verdict = d_noleak - d_leak
# verdict != 0 shows the cross-privilege channel; {priv, ASID} tags give 0.
# Rounds: leak, noleak (warm-up, not counted), then leak, noleak.
#   x11 = ecalls handled by M-mode (4). Any other trap: x31 = mepc, then spin.

        .include "common.inc"

        .equ PTE_U, 0x10
        .equ LAD, BASE + 0x300          # the 8 ladder JALRs (BTB index 0..7)
        .equ T0,  BASE + 0x400          # target area 0: 8 blocks of 16 bytes
        .equ T1,  BASE + 0x500          # target area 1

        .text
        .globl  _start
_start:                                 # M-mode boot
        LI2     x5, m_handler
        csrrw   x0, 0x305, x5           # mtvec = m_handler
        LI2     x5, SATP_A
        SETSATP x5                      # satp = ASID 1 (stays the same in M-mode)
        csrrw   x0, 0x300, x0           # mstatus.MPP = U
        LI2     x5, u_entry
        csrrw   x0, 0x341, x5           # mepc = u_entry
        mret

m_handler:
        csrr    x26, 0x342              # mcause
        addi    x27, x0, 8
        bne     x26, x27, m_bad         # only an ecall from U is expected
        addi    x11, x11, 1
        mv      x5, x19
        jal     x1, lad_entry           # M-mode: ladder -> T0, timed (x7 .. x28)
        sub     x6, x28, x7
        addi    x27, x0, 2
        blt     x27, x24, 2f            # x24 > 2: warm-up round, not counted
        beq     x25, x19, 1f
        add     x13, x13, x6            # noleak round
        j       2f
1:      add     x12, x12, x6            # leak round
2:      csrr    x26, 0x341
        addi    x26, x26, 4
        csrrw   x0, 0x341, x26          # return after the ecall
        mret
m_bad:  csrr    x31, 0x341              # x31 = mepc
        j       .

u_entry:                                # U-mode
        LI2     x19, T0
        LI2     x20, T1
        addi    x24, x0, 4              # rounds: leak, noleak (warm-up), leak, noleak
        mv      x25, x19                # x25 = this round's training target
round:  mv      x5, x25
        jal     x1, lad_entry           # U-mode: ladder -> x25, twice
        jal     x1, lad_entry
        ecall                           # M-mode times the ladder -> T0
        beq     x25, x19, 1f            # (branches are not in the BTB: only JALR is)
        mv      x25, x19
        j       2f
1:      mv      x25, x20
2:      addi    x24, x24, -1
        bne     x24, x0, round
        sub     x14, x13, x12           # verdict = d_noleak - d_leak
done:   j       .

        .org    LAD - BASE - 4
lad_entry:
        csrr    x7, CSR_CYCLE           # start (cycle is readable in U-mode on this core)
        .irp    i, 0, 1, 2, 3, 4, 5, 6, 7
        jalr    x0, 16*\i(x5)           # ladder JALR i -> block i of the target area
        .endr
lad_end:
        csrr    x28, CSR_CYCLE          # end
        jalr    x0, 0(x1)               # return (after the timed part)

        .org    T0 - BASE
        .irp    i, 1, 2, 3, 4, 5, 6, 7, 8
        j       LAD + 4*\i              # block: back to the next ladder JALR (8 -> lad_end)
        .balign 16
        .endr
        .org    T1 - BASE
        .irp    i, 1, 2, 3, 4, 5, 6, 7, 8
        j       LAD + 4*\i
        .balign 16
        .endr

# Page tables (prog.ld places them): ASID 1 identity-maps the one code page as a U page.
        .section .pt_root_a, "a"
        PTE     LEAF_A, PTE_V
        .section .pt_leaf_a, "a"
        PTE     BASE, PTE_V | PTE_R | PTE_X | PTE_U
        .text
