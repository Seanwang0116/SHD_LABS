# shared_big -- Lab 2 Part 3 workload (tag, random): two processes take turns and share
# a library (the same code page and the same functions, e.g. libc).
#
# A (ASID 1) and B (ASID 2) alternate 12 rounds (after one warm-up round); in each turn
# the running process calls the 12 library functions once (perf_lib.inc, 25 JALRs).
#   x12 = cycles of the 24 timed library runs
#   Before each timed run, EVICT (not timed) pushes the 4 cold lines of the library out of
#   the I-cache (perf_lib.inc): a return that is not predicted there waits for memory, so the
#   cost of a defense grows with LAT.
# Original BTB: A and B share the 25 entries (same PCs, same targets): all hit.
# A BTB that keeps contexts apart needs 25 entries per process, 50 in all, and has 32;
# a direct-mapped one even puts A's and B's copy of each JALR at the same index.
# x31 = mepc if anything trapped (0 = no trap).

        .include "common.inc"
        .include "perf_lib.inc"

        .equ R, 12

        .text
        BOOT_TO_S SATP_A
        .org    0x80
s_entry:
        LI2     x21, SATP_A
        LI2     x22, SATP_B
        addi    x30, x0, R + 1                  # one warm-up round, then R timed rounds
1:      EVICT   0                               # cold lines out of the I-cache (not timed)
        SETSATP x21
        TIMED_LIB lib_run                       # A
        EVICT   1
        SETSATP x22
        TIMED_LIB lib_run                       # B
        addi    x6, x0, R + 1
        bne     x30, x6, 2f
        addi    x12, x0, 0                      # end of the warm-up round: restart the sum
2:      addi    x30, x30, -1
        bne     x30, x0, 1b
done:   j       .

        PERF_LIB 2
        PERF_PAGE_TABLES
