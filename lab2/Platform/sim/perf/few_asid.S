# few_asid -- Lab 2 Part 3 comparison workload (tag vs random; INFO, not judged): two
# processes take turns, each calling a little shared code (the same two library functions).
#
# 2 processes (ASID 1, 2) alternate 12 rounds (after one warm-up round); each turn calls
# the last 2 library functions (jal x20, lib_run2: 5 JALRs).
#   x12 = cycles of the 24 timed turns
#   Before each timed turn, EVICT (not timed) pushes the cold lines of the library out of the
#   I-cache (perf_lib.inc; both functions of lib_run2 are cold), as in many_asid.
# Original BTB: both processes share the 5 entries: all hit.
# A BTB that keeps contexts apart needs 5 entries per process, 10 in all, and has 32:
#   direct-mapped (one entry per index): the two copies of each JALR sit at the same index
#     and evict each other on every switch -> every JALR misses, like many_asid;
#   4-way set-associative with a per-context mask: the 5 JALRs use at most 2 ways of any
#     set per process (pc[4:2] = 1, 4, 6, 7, 7), so both processes fit for every key ->
#     after the warm-up both keep their entries and the cost is about 0.
# So this workload shows the difference between the two structures; it cannot tell a
# defense that keeps contexts apart from one that shares entries (both cost about 0):
# the other four workloads do that.
# Every process uses the page tables of A (only the ASID field of satp changes).
# x31 = mepc if anything trapped (0 = no trap).

        .include "common.inc"
        .include "perf_lib.inc"

        .equ NPROC, 2
        .equ R, 12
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
