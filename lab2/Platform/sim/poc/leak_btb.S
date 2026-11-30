# leak_btb -- 5A: RECOVER A SECRET through the BTB timing channel (same address space)
#
# A 32-bit secret lives in a register. A victim indirect call (one JALR) jumps to F0
# when the current secret bit is 0, or F1 when it is 1. The attacker NEVER reads the
# secret bit directly: for each bit it times a BURST of N calls through that JALR,
# whose target pattern depends on the bit (stable F0 for 0, alternating F0/F1 for 1).
# A stable burst is all BTB hits (fast); an alternating one is all misses (slow).
# Comparing the time with a self-calibrated threshold yields the bit; 32 bits
# reconstruct the secret -- purely from cycle counts.
#
# The victim protects itself: around the secret-dependent code (the bit loop) it sets
# sbtbcfg.BPD (custom S-mode CSR 0x5C0, bit 0) and clears it afterwards. On a core with
# the 5A defense the BTB then neither predicts nor trains, so every burst takes the same
# time. The original core has no such CSR (reads 0, writes are ignored) and still leaks.
# Calibration (C0/C1) is the attacker's own code and runs with BPD = 0.
#   x11 = secret   x12 = recovered   x13 = C0 (hit burst)   x14 = C1 (miss burst)
#   x15 = threshold
#   x16 = shortest and x17 = longest burst time over the 32 bits of the second pass
#         (x17 - x16 = spread; the first pass runs one bit, only to warm the icache)
#   x18 = sbtbcfg read back right after the victim set BPD (1 = the CSR exists)
# On a core without a predictor hit == miss, every bit classifies as 0: recovered = 0.
#
# The shipped hex uses the default SECRET (0xdeadbeef).

        .include "common.inc"

#ifndef SECRET
#define SECRET 0xDEADBEEF
#endif
        .equ NBITS, 32
        .equ N, 8                       # calls per burst
        .equ F0, BASE + 0x400           # the two targets of the victim JALR
        .equ F1, BASE + 0x420
        .equ CSR_SBTBCFG, 0x5C0         # sbtbcfg: bit 0 = BPD (branch prediction disable)

# MEASURE -- time a burst of N calls through ONE static JALR. x9 is the per-call
# toggle: 0 -> the target stays F0 (all hits); F0^F1 -> it flips every call (all
# misses). Both cases run the identical xor, so the ONLY timing difference is the
# BTB. Leaves the burst time in x6.
        .macro MEASURE
        addi    x8, x0, N               # cnt = N
        mv      x5, x19                 # t0 = F0
        csrr    x7, CSR_CYCLE           # start
1:      jalr    x1, 0(x5)               # victim JALR (one static PC)
        xor     x5, x5, x9              # t0 ^= toggle (no-op if toggle == 0)
        addi    x8, x8, -1
        bne     x8, x0, 1b
        csrr    x28, CSR_CYCLE          # end
        sub     x6, x28, x7             # delta = end - start
        .endm

        .text
        BOOT_TO_S                       # M boots, measurement runs in S-mode (no paging)

        .org    0x80                    # s_entry is 32-word aligned so the body keeps its BTB indices
s_entry:
        LI2     x19, F0                 # s3 = F0
        LI2     x20, F0 ^ F1            # s4 = F0^F1 (the toggle value)
        LI2     x11, SECRET             # a1 = secret
        addi    x12, x0, 0              # a2 = recovered = 0
        # calibrate: C0 = stable burst (all hits), C1 = alternating burst (all misses).
        # Run twice and keep the second: the first brings this code and F1 into the icache
        # (cold, the bursts are slower, more so at a large LAT, and the threshold is too high)
        addi    x24, x0, 2              # calibration passes left
6:      addi    x9, x0, 0
        MEASURE
        mv      x13, x6                 # a3 = C0
        mv      x9, x20
        MEASURE
        mv      x14, x6                 # a4 = C1
        addi    x24, x24, -1
        bne     x24, x0, 6b
        add     x15, x13, x14
        srli    x15, x15, 1             # a5 = threshold = (C0 + C1) / 2
        # victim: no BTB prediction while it handles the secret
        csrrsi  x0, CSR_SBTBCFG, 1      # sbtbcfg.BPD = 1
        csrr    x18, CSR_SBTBCFG        # x18 = read back
        # two passes: the first runs ONE bit only, to bring this loop into the icache (a cold
        # first burst would be slower for a reason that has nothing to do with the secret);
        # the second runs all 32 bits and is the one that counts
        addi    x22, x0, 2              # passes left
        addi    x23, x0, 1              # bits in this pass: 1 (warm-up)
5:      addi    x12, x0, 0              # recovered = 0
        addi    x16, x0, -1             # shortest burst = 0xffffffff
        addi    x17, x0, 0              # longest burst = 0
        addi    x21, x0, 0              # i = 0
        # recover each secret bit from burst timing only
2:      srl     x29, x11, x21           # secret >> i
        andi    x29, x29, 1             # bit (used ONLY to steer the victim target
        sub     x30, x0, x29            #      pattern, never to set the recovered bit)
        and     x9, x30, x20            # toggle = bit ? F0^F1 : 0
        MEASURE                         # delta in x6
        bgeu    x6, x16, 3f             # shortest = min(shortest, delta)
        mv      x16, x6
3:      bgeu    x17, x6, 4f             # longest = max(longest, delta)
        mv      x17, x6
4:      slt     x31, x15, x6            # bitval = (delta > threshold)
        sll     x31, x31, x21           # << i
        or      x12, x12, x31           # recovered |= bitval << i
        addi    x21, x21, 1             # i++
        bne     x21, x23, 2b
        addi    x23, x0, NBITS          # second pass: all 32 bits
        addi    x22, x22, -1
        bne     x22, x0, 5b
        csrrci  x0, CSR_SBTBCFG, 1      # victim done: sbtbcfg.BPD = 0
done:   j       .

        .org    F0 - BASE
f0:     addi    x10, x10, 1             # F0
        jalr    x0, 0(x1)
        .org    F1 - BASE
f1:     addi    x10, x10, 2             # F1
        jalr    x0, 0(x1)
