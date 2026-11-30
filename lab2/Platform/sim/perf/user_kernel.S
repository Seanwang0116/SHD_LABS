# user_kernel -- Lab 2 Part 3 workload (tag, random): user code and the kernel share
# code (the same functions at the same addresses, e.g. a shared helper library).
#
# One address space (ASID 1; the code page is a U page). User mode calls the 12 library
# functions (perf_lib.inc), then makes a system call (ecall); the M-mode handler calls
# the same 12 functions and returns (mret). 12 rounds after one warm-up round. M-mode
# does not translate (see the handout), so it runs the same PCs as user mode.
#   x12 = cycles of the 24 timed library runs (12 in U, 12 in M)
#   Before each timed run, EVICT (not timed) pushes the 4 cold lines of the library out of
#   the I-cache (perf_lib.inc): a return that is not predicted there waits for memory, so the
#   cost of a defense grows with LAT.
# Original BTB: user and kernel share the 25 entries: all hit.
# {priv, ASID} contexts differ only in priv here: 25 entries per mode, 50 in all.
#   x11 = system calls handled (25). Any other trap: x31 = mepc, then spin.

        .include "common.inc"
        .include "perf_lib.inc"

        .equ PTE_U, 0x10
        .equ R, 12

        .text
        .globl  _start
_start:                                         # M-mode boot
        LI2     x5, m_handler
        csrrw   x0, 0x305, x5                   # mtvec = m_handler
        LI2     x5, SATP_A
        SETSATP x5                              # satp = ASID 1
        csrrw   x0, 0x300, x0                   # mstatus.MPP = U
        LI2     x5, u_entry
        csrrw   x0, 0x341, x5                   # mepc = u_entry
        mret

m_handler:
        csrr    x26, 0x342                      # mcause
        addi    x27, x0, 8
        bne     x26, x27, m_bad                 # only an ecall from U is expected
        addi    x11, x11, 1
        EVICT   0                               # cold lines out of the I-cache (not timed)
        TIMED_LIB lib_run                       # the kernel runs the shared code
        csrr    x26, 0x341
        addi    x26, x26, 4
        csrrw   x0, 0x341, x26                  # return after the ecall
        EVICT   1                               # again before the next user run
        mret
m_bad:  csrr    x31, 0x341                      # x31 = mepc
        j       .

        .org    0x80
u_entry:
        addi    x30, x0, R + 1                  # one warm-up round, then R timed rounds
1:      TIMED_LIB lib_run                       # user mode runs the shared code
        ecall
        addi    x6, x0, R + 1
        bne     x30, x6, 2f
        addi    x12, x0, 0                      # end of the warm-up round: restart the sum
2:      addi    x30, x30, -1
        bne     x30, x0, 1b
done:   j       .

        PERF_LIB 2

# Page tables (prog.ld places them): ASID 1 identity-maps the one code page as a U page.
        .section .pt_root_a, "a"
        PTE     LEAF_A, PTE_V
        .section .pt_leaf_a, "a"
        PTE     BASE, PTE_V | PTE_R | PTE_X | PTE_U
        .text
