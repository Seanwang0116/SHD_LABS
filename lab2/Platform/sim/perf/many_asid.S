# many_asid -- Lab 2 Part 3 workload (tag, random): many processes take turns, each
# calling a little shared code (e.g. 12 processes using the same two libc functions).
#
# 12 processes (ASID 1..12) run round-robin, 2 rounds (after one warm-up round); each
# turn calls the last 2 library functions (jal x20, lib_run2: 5 JALRs).
#   x12 = cycles of the 24 timed turns
#   Before each timed turn, EVICT (not timed) pushes the cold lines of the library out of the
#   I-cache (perf_lib.inc; both functions of lib_run2 are cold): a return that is not
#   predicted there waits for memory, so the cost of a defense grows with LAT.
# Original BTB: all 12 processes share the 5 entries: all hit.
# A BTB that keeps contexts apart needs 5 entries per process, 60 in all, and has 32.
# Every process uses the page tables of A (only the ASID field of satp changes).
# x31 = mepc if anything trapped (0 = no trap).

        .include "common.inc"
        .include "perf_lib.inc"

        .equ NPROC, 12
        .equ R, 2
        .equ ASID_1, 1 << 22

        .text
        BOOT_TO_S SATP_A
        .org    0x80
s_entry:
        LI2     x23, ASID_1
        addi    x30, x0, R + 1                  # one warm-up round, then R timed rounds
1:      LI2     x22, SATP_A                     # ASID 1 first
        addi    x29, x0, NPROC
2:      EVICT                                   # cold lines out of the I-cache (not timed)
        SETSATP x22
        TIMED_LIB lib_run2
        add     x22, x22, x23                   # next process: next ASID
        addi    x29, x29, -1
        bne     x29, x0, 2b
        addi    x6, x0, R + 1
        bne     x30, x6, 3f
        addi    x12, x0, 0                      # end of the warm-up round: restart the sum
3:      addi    x30, x30, -1
        bne     x30, x0, 1b
done:   j       .

        PERF_LIB
        PERF_PAGE_TABLES
