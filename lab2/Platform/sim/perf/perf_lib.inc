# perf_lib.inc -- the shared "library" of the Lab 2 Part 3 workloads (run_perf.sh).
#
# lib_run calls 12 library functions, one after the other (each call = LI2 + jalr), and
# returns through x20:
#     jal  x20, lib_run         all 12 functions   (25 JALRs: 12 calls, 12 returns, 1 return to the caller)
#     jal  x20, lib_run2        only the last 2    ( 5 JALRs)
# Every JALR has ONE fixed target, so a predictor that keeps its entry predicts it
# correctly every time. The 25 JALRs sit at 25 DIFFERENT indices of the original BTB
# (index = pc[6:2]):
#     call sites   index 2, 5, 8, 11, 14, 17, 20, 24, 27, 30, 1, 4 (one nop before the 8th)
#     return to the caller   6 (one nop before it)
#     function i   its return JALR at index 9, 7*, 10, 12, 13, 16, 15*, 18, 19, 21, 23*, 31*
# so on the original core nothing in the library evicts anything else in it: after one
# warm-up run, every later run predicts all 25 JALRs, in every address space and at
# every privilege level (the original BTB does not look at either).
#
# Cold code (* above: functions 1, 6, 10, 11): their return JALR is the LAST word of a
# 32-byte I-cache line, and the next line is never executed (it stands for other, rarely
# used code). A core that does not predict such a return fetches down the fall-through
# path first; that line is not in the I-cache, and Fetch cannot drop an I-cache refill once
# it started (Fetch.v state 2), so the return costs a memory access (about LAT cycles)
# instead of the usual 2-cycle redirect. A core that predicts it never touches that line.
# The fetch leaves the line in the I-cache, so the programs run EVICT (outside the timer)
# before each timed run: a chain of jumps through two lines in the same I-cache set
# (+8 KiB and +16 KiB) for each of the 4 cold lines; with 2 ways and FIFO replacement this
# always pushes the cold line out. EVICT uses only JAL (the BTB trains only on JALR).
# lib_run2 runs the two cold functions 10 and 11.
#
# Each function is "addi x10, x10, 1; ret". Registers: x1 (function return), x5, x10, x20.
# The programs place lib_run at BASE+0x200 and the functions at BASE+0x400..0x9ff
# (one 128-byte block each); the eviction lines are at BASE+0x2000.. and BASE+0x4000..
# (programs with paging map them with PERF_PAGE_TABLES).

        .equ LIB,  BASE + 0x200
        .equ FN0,  BASE + 0x400 + 4*8           # return JALR at index 9
        .equ FN1,  BASE + 0x480 + 4*6           # 7  cold
        .equ FN2,  BASE + 0x500 + 4*9           # 10
        .equ FN3,  BASE + 0x580 + 4*11          # 12
        .equ FN4,  BASE + 0x600 + 4*12          # 13
        .equ FN5,  BASE + 0x680 + 4*15          # 16
        .equ FN6,  BASE + 0x700 + 4*14          # 15 cold
        .equ FN7,  BASE + 0x780 + 4*17          # 18
        .equ FN8,  BASE + 0x800 + 4*18          # 19
        .equ FN9,  BASE + 0x880 + 4*20          # 21
        .equ FN10, BASE + 0x900 + 4*22          # 23 cold
        .equ FN11, BASE + 0x980 + 4*30          # 31 cold
# the cold lines (FN + 8) and the eviction lines (same I-cache set, 8 KiB and 16 KiB higher)
        .equ COLD0, 0x4a0
        .equ COLD1, 0x740
        .equ COLD2, 0x960
        .equ COLD3, 0xa00

# PERF_LIB nchain -- the library, then the eviction lines with nchain (1 or 2) chains: chain c
# uses word c of every eviction line and ends with "j evict_back<c>" (EVICT c defines it).
        .macro PERF_LIB nchain=1
        .org    LIB - BASE
lib_run:
        .irp    i, 0, 1, 2, 3, 4, 5, 6
        LI2     x5, FN\i
        jalr    x1, 0(x5)
        .endr
        nop                                     # keeps the next call off index 23
        .irp    i, 7, 8, 9
        LI2     x5, FN\i
        jalr    x1, 0(x5)
        .endr
lib_run2:
        .irp    i, 10, 11
        LI2     x5, FN\i
        jalr    x1, 0(x5)
        .endr
        nop                                     # keeps the return off index 5
        jalr    x0, 0(x20)                      # back to the caller
        .irp    i, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
        .org    FN\i - BASE
        addi    x10, x10, 1
        jalr    x0, 0(x1)
        .endr
        EVICT_LINE 0x2000 + COLD0, 0x2000 + COLD1, \nchain
        EVICT_LINE 0x2000 + COLD1, 0x2000 + COLD2, \nchain
        EVICT_LINE 0x2000 + COLD2, 0x2000 + COLD3, \nchain
        EVICT_LINE 0x2000 + COLD3, 0x4000 + COLD0, \nchain
        EVICT_LINE 0x4000 + COLD0, 0x4000 + COLD1, \nchain
        EVICT_LINE 0x4000 + COLD1, 0x4000 + COLD2, \nchain
        EVICT_LINE 0x4000 + COLD2, 0x4000 + COLD3, \nchain
        EVICT_LINE 0x4000 + COLD3, -1, \nchain
        .endm

# one eviction line at offset \at: word c jumps to word c of the line at \next (-1: back)
        .macro EVICT_LINE at, next, nchain
        .org    \at
        .if     \next < 0
        jal     x0, evict_back0
        .if     \nchain > 1
        jal     x0, evict_back1
        .endif
        .else
        jal     x0, _start + \next
        .if     \nchain > 1
        jal     x0, _start + \next + 4
        .endif
        .endif
        .endm

# EVICT c -- push the 4 cold lines out of the I-cache (c = 0 or 1, each once per program)
        .macro EVICT c=0
        jal     x0, _start + 0x2000 + COLD0 + 4*\c
evict_back\c:
        .endm

# TIMED_LIB entry -- x12 += cycles of one "jal x20, entry" (cycle is readable in S and U)
        .macro TIMED_LIB entry
        csrr    x7, CSR_CYCLE
        jal     x20, \entry
        csrr    x28, CSR_CYCLE
        sub     x6, x28, x7
        add     x12, x12, x6
        .endm

# PERF_PAGE_TABLES -- like PAGE_TABLES (common.inc), but both address spaces map the five
# code pages BASE..BASE+0x4fff (the library page and the pages of the eviction lines).
        .macro PERF_PAGE_TABLES
        .section .pt_root_a, "a"
        PTE     LEAF_A, PTE_V
        .section .pt_leaf_a, "a"
        .irp    p, 0, 1, 2, 3, 4
        PTE     BASE + \p * 0x1000, PTE_V | PTE_R | PTE_X
        .endr
        .section .pt_root_b, "a"
        PTE     LEAF_B, PTE_V
        .section .pt_leaf_b, "a"
        .irp    p, 0, 1, 2, 3, 4
        PTE     BASE + \p * 0x1000, PTE_V | PTE_R | PTE_X
        .endr
        .text
        .endm
