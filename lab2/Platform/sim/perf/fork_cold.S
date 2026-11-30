# fork_cold -- Lab 2 Part 3 workload (tag, random): a NEW process runs code it shares
# with its parent (fork/exec of short-lived programs, e.g. a shell running commands).
#
# The parent (ASID 1) runs the shared library (perf_lib.inc), then a new process with a
# fresh ASID (2, 3, ..., 25) starts and runs the same library once; 24 times.
# Only the new processes are timed:  x12 = cycles of the 24 child runs.
#   Before each timed run, EVICT (not timed) pushes the 4 cold lines of the library out of
#   the I-cache (perf_lib.inc): a return that is not predicted there waits for memory, so the
#   cost of a defense grows with LAT.
# The original BTB lets every child use the entries the parent trained (same PCs, same
# targets), so the children predict all 25 JALRs. A BTB that keeps contexts apart
# cannot: a new context has no entries of its own yet, so all 25 JALRs miss.
# Every process uses the page tables of A (only the ASID field of satp changes).
# x31 = mepc if anything trapped (0 = no trap).

        .include "common.inc"
        .include "perf_lib.inc"

        .equ NCHILD, 24
        .equ ASID_1, 1 << 22                    # +1 in the ASID field of satp

        .text
        BOOT_TO_S SATP_A
        .org    0x80
s_entry:
        LI2     x21, SATP_A                     # parent: ASID 1
        LI2     x22, SATP_A + ASID_1            # first child: ASID 2
        LI2     x23, ASID_1
        addi    x12, x0, 0
        addi    x30, x0, NCHILD
1:      SETSATP x21
        jal     x20, lib_run                    # parent runs the library (trains the BTB)
        EVICT                                   # cold lines out of the I-cache (not timed)
        SETSATP x22                             # a new process starts
        TIMED_LIB lib_run
        add     x22, x22, x23                   # the next child gets the next ASID
        addi    x30, x30, -1
        bne     x30, x0, 1b
done:   j       .

        PERF_LIB
        PERF_PAGE_TABLES
