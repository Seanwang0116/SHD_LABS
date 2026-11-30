# xasid_btb -- 5B: CROSS-ADDRESS-SPACE BTB channel
#
# The BTB is indexed by VIRTUAL pc and carries no address-space tag, so an entry
# trained in one address space (ASID A) is still used in another (ASID B) that runs
# the same code page at the same virtual address. Under ASID A we train the victim
# JALR, switch satp to ASID B, then time the SAME victim JALR calling F0:
#   leak   condition: A trained the entry -> F0. If A leaks into B, B predicts F0
#                     correctly -> HIT (fast)
#   noleak condition: A trained the entry -> F1. B predicts F1, wrong for the F0
#                     call -> MISS (slow)
# BOTH conditions time a call to F0 (identical icache state and path); only what
# ASID A trained differs, so any timing gap is the BTB carrying A state into B.
# The two conditions run the SAME measurement code (one copy, so every JALR has the
# same PC, hence the same BTB index, in both) and alternate leak / noleak R times each:
# the only difference between them is the training target, so the PC layout of the
# program cannot show up in the verdict.
#   x12 = d_leak   x13 = d_noleak   x14 = verdict = d_noleak - d_leak
# verdict != 0 shows the cross-address-space channel; a core without one gives ~0.
# (A defended core may still leak by eviction: training F0 or F1 runs a different return
# JALR in A, so the target decides which BTB entry A touches. That gap has either sign.)
# M-mode only boots (installs ASID A); the measurement runs in S-mode, where satp
# switches address spaces.

        .include "common.inc"

        .equ T, 8                       # training calls under ASID A per repeat
        .equ R, 16                      # repeats summed per condition
        .equ VIC, BASE + 0x300          # victim subroutine (the measured JALR)
        .equ F0,  BASE + 0x400
        .equ F1,  BASE + 0x420

        .text
        BOOT_TO_S SATP_A

        .org    0x80                    # s_entry is 32-word aligned so the body keeps its BTB indices
s_entry:
        LI2     x19, F0
        LI2     x20, F1
        LI2     x21, SATP_A
        LI2     x22, SATP_B
        LI2     x23, VIC
        # warm the icache lines of BOTH F0 and F1 (paging on) so later timing is pure BTB
        SETSATP x22
        mv      x5, x19
        jalr    x18, 0(x23)             # touch F0 line
        jalr    x18, 0(x23)
        mv      x5, x20
        jalr    x18, 0(x23)             # touch F1 line
        jalr    x18, 0(x23)
        # 1 + R x (leak, noleak), alternating; x25 = this round's training target. The first
        # pair is not counted: it trains B's measurement JALRs, which the warm-up above
        # did not (the first round would otherwise be slower only in the leak condition).
        addi    x12, x0, 0              # d_leak  : A trains -> F0, B calls F0 (hit if leak)
        addi    x13, x0, 0              # d_noleak: A trains -> F1, B calls F0 (miss)
        addi    x24, x0, 2*R+2
        mv      x25, x19                # first round: leak
round:  SETSATP x21                     # satp = A
        mv      x5, x25
        addi    x8, x0, T
1:      jalr    x18, 0(x23)             # train: call the victim
        addi    x8, x8, -1
        bne     x8, x0, 1b
        SETSATP x22                     # satp = B
        mv      x5, x19                 # call F0
        csrr    x7, CSR_CYCLE
        jalr    x18, 0(x23)
        csrr    x28, CSR_CYCLE
        sub     x6, x28, x7
        addi    x9, x0, 2*R
        bge     x9, x24, 4f             # the first pair (x24 > 2R) is a warm-up:
        addi    x6, x0, 0               #   add nothing
4:      beq     x25, x19, 2f            # (branches are not in the BTB: only JALR is)
        add     x13, x13, x6            # noleak round
        mv      x25, x19
        j       3f
2:      add     x12, x12, x6            # leak round
        mv      x25, x20
3:      addi    x24, x24, -1
        bne     x24, x0, round
        sub     x14, x13, x12           # verdict = d_noleak - d_leak
        # x31 is written only by the M-mode handler; the program never touches it
done:   j       .

        .org    VIC - BASE
vic:    jalr    x1, 0(x5)               # victim JALR: call the target in t0, link x1
        jalr    x0, 0(x18)              # return to the caller (x18)
        .org    F0 - BASE
f0:     addi    x10, x10, 1             # F0: a0++ ; return to vic
        jalr    x0, 0(x1)
        .org    F1 - BASE
f1:     addi    x10, x10, 2             # F1: a0 += 2 ; return to vic
        jalr    x0, 0(x1)

        PAGE_TABLES
