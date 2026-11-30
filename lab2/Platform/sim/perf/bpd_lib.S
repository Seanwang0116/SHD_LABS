# bpd_lib -- Lab 2 Part 3 workload (csr): a whole sensitive routine runs with BPD = 1.
#
# One address space (S-mode, no paging). The routine (perf_lib.inc: 12 function calls,
# 25 JALRs) runs 24 times (after one warm-up run), each time with sbtbcfg.BPD set before
# it and cleared after it.
#   x12 = cycles of the 24 timed routine runs (the CSR writes are outside the timer)
#   Before each timed run, EVICT (not timed) pushes the 4 cold lines of the library out of
#   the I-cache (perf_lib.inc): a return that is not predicted there waits for memory, so the
#   cost of a defense grows with LAT.
# With BPD = 1 the BTB neither predicts nor trains: all 25 JALRs miss on every run.
# A core without sbtbcfg ignores the writes. x31 = mepc if anything trapped.

        .include "common.inc"
        .include "perf_lib.inc"

        .equ R, 24
        .equ CSR_SBTBCFG, 0x5C0

        .text
        BOOT_TO_S
        .org    0x80
s_entry:
        addi    x30, x0, R + 1                  # one warm-up run, then R timed runs
1:      EVICT                                   # cold lines out of the I-cache (not timed)
        csrrsi  x0, CSR_SBTBCFG, 1              # BPD = 1
        TIMED_LIB lib_run
        csrrci  x0, CSR_SBTBCFG, 1              # BPD = 0
        addi    x6, x0, R + 1
        bne     x30, x6, 2f
        addi    x12, x0, 0                      # end of the warm-up run: restart the sum
2:      addi    x30, x30, -1
        bne     x30, x0, 1b
done:   j       .

        PERF_LIB
