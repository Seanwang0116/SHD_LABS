# bpd_train -- 5C: does the BTB still LEARN while sbtbcfg.BPD = 1?
#
# The 5A defense must stop prediction AND training while BPD = 1 (handout, Task 1). 5A
# (leak_btb) only times code inside the BPD range, so a BTB that stops predicting but
# keeps training passes it. Here the code that runs AFTER BPD is cleared looks at what
# the BTB learned while BPD was 1.
#
# The "ladder": 8 JALRs at consecutive PCs (8 different BTB entries). JALR i jumps to
# block i of a target area (x5 = T0 or T1), which is a single "j" back to JALR i+1.
# The target areas hold no JALR, so running the ladder to T0 or to T1 touches the same
# BTB entries; only the target stored in them differs. Timing one run gives 8 hits or
# 8 misses: 8 x the misprediction cost, from a single run.
#
# Every condition runs the same code (only register values differ):
#   1. BPD = 0, ladder to T0              (the 8 entries learn T0)
#   2. BPD = s, ladder to P (twice)
#   3. BPD = 0, ladder to T1, timed
#        condition   s   P    entries before step 3        timed run
#        hit         0   T1   T1                           8 hits     (x12 = d_hit)
#        miss        0   T0   T0                           8 misses   (x13 = d_miss)
#        test        1   T1   T0 if BPD stopped training   = miss
#                             T1 if the BTB still learned  = hit      (x14 = d_test)
#   x15 = verdict = d_miss - d_test: cycles that the BPD = 1 runs saved later.
#         0 on a correct 5A defense; about d_miss - d_hit when the BTB trains under BPD
#         (and on the original core, which has no sbtbcfg at all).
#   x18 = sbtbcfg read back right after the test condition set BPD (1 = the CSR exists)
# All three conditions run twice; only the second pass is kept (the first one warms
# the icache). Runs in S-mode without paging, like leak_btb. If anything traps, the
# M-mode handler records mepc in x31 and spins, so the program never reaches "done".

        .include "common.inc"

        .equ CSR_SBTBCFG, 0x5C0         # sbtbcfg: bit 0 = BPD
        .equ LAD, BASE + 0x300          # the 8 ladder JALRs (BTB index 0..7)
        .equ T0,  BASE + 0x400          # target area 0: 8 blocks of 16 bytes
        .equ T1,  BASE + 0x500          # target area 1

# COND s, p -- one condition (see the table above); leaves the timed run in x6 and
# the sbtbcfg value read back in step 2 in x23.
        .macro COND s, p
        csrrw   x0, CSR_SBTBCFG, x0     # 1. BPD = 0
        mv      x5, x19
        jal     x1, lad_entry           #    ladder -> T0
        csrrw   x0, CSR_SBTBCFG, \s     # 2. BPD = s
        csrr    x23, CSR_SBTBCFG
        mv      x5, \p
        jal     x1, lad_entry           #    ladder -> P, twice
        jal     x1, lad_entry
        csrrw   x0, CSR_SBTBCFG, x0     # 3. BPD = 0
        mv      x5, x20
        jal     x1, lad_entry           #    ladder -> T1, timed (x7 .. x28)
        sub     x6, x28, x7
        .endm

        .text
        BOOT_TO_S                       # M boots, the test runs in S-mode (no paging)

        .org    0x80
s_entry:
        LI2     x19, T0
        LI2     x20, T1
        addi    x21, x0, 1              # BPD value of the test condition
        addi    x24, x0, 2              # 2 passes; the first one is a warm-up
pass:   COND    x0, x20                 # hit
        mv      x12, x6
        COND    x0, x19                 # miss
        mv      x13, x6
        COND    x21, x20                # test
        mv      x14, x6
        mv      x18, x23
        addi    x24, x24, -1
        bne     x24, x0, pass
        sub     x15, x13, x14           # verdict = d_miss - d_test
done:   j       .

        .org    LAD - BASE - 4
lad_entry:
        csrr    x7, CSR_CYCLE           # start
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
