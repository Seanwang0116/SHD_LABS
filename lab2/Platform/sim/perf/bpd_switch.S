# bpd_switch -- Lab 2 Part 3 workload (csr): the OS protects ONE process with BPD.
#
# A (ASID 1) and B (ASID 2) alternate 12 rounds (after one warm-up round); each turn
# calls the 12 library functions once (perf_lib.inc). The kernel sets sbtbcfg.BPD when
# it switches to A and clears it when it switches to B (sbtbcfg is an S-mode CSR).
#   x12 = cycles of the 24 timed library runs (A and B)
#   Before each turn of A, EVICT (not timed) pushes the 4 cold lines of the library out of
#   the I-cache (perf_lib.inc): a return that is not predicted there waits for memory, so the
#   cost of a defense grows with LAT.
# With BPD = 1 the BTB neither predicts nor trains, so A's 25 JALRs miss every turn;
# B runs as on the original core. A core without sbtbcfg ignores the writes.
# x31 = mepc if anything trapped (0 = no trap).

        .include "common.inc"
        .include "perf_lib.inc"

        .equ R, 12
        .equ CSR_SBTBCFG, 0x5C0

        .text
        BOOT_TO_S SATP_A
        .org    0x80
s_entry:
        LI2     x21, SATP_A
        LI2     x22, SATP_B
        addi    x30, x0, R + 1                  # one warm-up round, then R timed rounds
1:      EVICT                                   # cold lines out of the I-cache (not timed)
        csrrsi  x0, CSR_SBTBCFG, 1              # switch to A: BPD = 1
        SETSATP x21
        TIMED_LIB lib_run                       # A (protected)
        csrrci  x0, CSR_SBTBCFG, 1              # switch to B: BPD = 0
        SETSATP x22
        TIMED_LIB lib_run                       # B
        addi    x6, x0, R + 1
        bne     x30, x6, 2f
        addi    x12, x0, 0                      # end of the warm-up round: restart the sum
2:      addi    x30, x30, -1
        bne     x30, x0, 1b
done:   j       .

        PERF_LIB
        PERF_PAGE_TABLES
