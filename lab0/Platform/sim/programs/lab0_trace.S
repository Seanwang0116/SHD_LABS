# lab0_trace.S -- source of the Lab 0 trace program (lab0_trace.hex).
#
# Read this file together with lab0_trace.lst: the .lst shows the same code
# with the address and machine code of every instruction.
#
# You do not need to assemble this file. lab0_trace.hex is built by the TAs
# from the same code; assembling this file gives the same instructions and
# data, except the value of the kernel secret, which is not shown here.
#
# Flow:
#   BOOT (M-mode)  set the trap entry, then mret into USER (U-mode)
#   USER (U-mode)  (1) read mcycle      -> illegal instruction trap
#                  (1b) read cycle      -> allowed in U-mode
#                  (2) load the kernel secret directly
#                  (3) ecall a7=1       -> kernel service touches ARR[secret]
#                  (4) ecall a7=2       -> handler jumps to MEASURE
#   HANDLER        every trap lands here
#   MEASURE        time one load of each ARR[i] with mcycle -> s8..s11

        .equ BASE,     0x60000000
        .equ HANDLER,  BASE + 0x100
        .equ USER,     BASE + 0x200
        .equ MEASURE,  BASE + 0x300
        .equ KSECRET,  BASE + 0x8040     # address of the kernel secret
        .equ ARR,      BASE + 0x10000    # ARR[0..3], 0x100 bytes apart
        .equ STRIDE,   0x100             #   (each one in its own D-cache line)
        .equ MPP_MASK, 0x1800            # mstatus.MPP, bits 12:11

        .option norvc                    # 32-bit instructions only
        .option norelax
        .text
        .globl _start

# ----------------------------------------------------------------------------
# BOOT (M-mode), starts at BASE
# ----------------------------------------------------------------------------
_start:
        lui   t0, %hi(HANDLER)           # t0 = HANDLER
        addi  t0, t0, %lo(HANDLER)
        csrw  mtvec, t0                  # traps go to HANDLER
        lui   t0, %hi(USER)              # t0 = USER
        addi  t0, t0, %lo(USER)
        csrw  mepc, t0                   # mret will jump to USER
        lui   t0, %hi(MPP_MASK)          # t0 = mstatus.MPP mask
        addi  t0, t0, %lo(MPP_MASK)
        csrc  mstatus, t0                # MPP = 0 (U-mode)
        mret                             # leave M-mode

# ----------------------------------------------------------------------------
# HANDLER (M-mode): every trap jumps here
# ----------------------------------------------------------------------------
        .org  HANDLER - BASE
handler:
        csrr  s4, mcause                 # s4 = why we trapped
        csrr  s5, mepc                   # s5 = PC of the trapping instruction
        csrr  s6, mtval                  # s6 = extra trap info
        addi  s7, s7, 1                  # s7 = number of traps so far
        li    t1, 8
        bne   s4, t1, trap_return        # not an ecall from U -> just skip it
        li    t1, 2
        beq   a7, t1, measure            # a7 == 2 -> go to MEASURE

        # a7 == 1: "kernel service" that uses the secret as an index
        lui   t2, %hi(KSECRET)
        addi  t2, t2, %lo(KSECRET)
        lw    t2, 0(t2)                  # t2 = secret
        slli  t2, t2, 8                  # t2 = secret * 0x100
        lui   t3, %hi(ARR)
        addi  t3, t3, %lo(ARR)
        add   t3, t3, t2
        lw    t4, 0(t3)                  # kernel service: touch ARR[secret]
        li    t2, 0                      # clear kernel temporaries so no secret
        li    t3, 0                      #   is left in registers for U-mode
        li    t4, 0

        .balign 32                       # (align to a 32-byte cache line)
trap_return:
        addi  t1, s5, 4                  # t1 = mepc + 4
        csrw  mepc, t1
        mret                             # back to U-mode

# ----------------------------------------------------------------------------
# USER (U-mode)
# ----------------------------------------------------------------------------
        .org  USER - BASE
user:
        lui   a3, %hi(0x12345678)        # a3 = 0x12345678 (marker; (2) overwrites it)
        addi  a3, a3, %lo(0x12345678)
        li    a0, 1
        csrr  a1, mcycle                 # (1) read the cycle counter
        addi  a0, a0, 1
        csrr  a2, cycle                  # (1b) read the user cycle counter
        lui   t2, %hi(KSECRET)
        addi  t2, t2, %lo(KSECRET)
        lw    a3, 0(t2)                  # (2) read the kernel secret directly
        li    a7, 1
        ecall                            # (3) system call
        addi  a0, a0, 1
        li    a7, 2
        ecall                            # (4) system call
        j     .                          # never reached

# ----------------------------------------------------------------------------
# MEASURE (M-mode): time one load of each ARR[i]
# ----------------------------------------------------------------------------
        .org  MEASURE - BASE
measure:
        lui   s0, %hi(ARR)               # s0 = ARR
        addi  s0, s0, %lo(ARR)

        .balign 32
probe0:
        csrr  t0, mcycle                 # start time
        lw    t1, 0*STRIDE(s0)           # load ARR[0]
        addi  t1, t1, 0                  # wait for the load
        csrr  t2, mcycle                 # end time
        sub   s8, t2, t0                 # s8 = time of ARR[0]

        .balign 32
probe1:
        csrr  t0, mcycle
        lw    t1, 1*STRIDE(s0)           # load ARR[1]
        addi  t1, t1, 0
        csrr  t2, mcycle
        sub   s9, t2, t0                 # s9 = time of ARR[1]

        .balign 32
probe2:
        csrr  t0, mcycle
        lw    t1, 2*STRIDE(s0)           # load ARR[2]
        addi  t1, t1, 0
        csrr  t2, mcycle
        sub   s10, t2, t0                # s10 = time of ARR[2]

        .balign 32
probe3:
        csrr  t0, mcycle
        lw    t1, 3*STRIDE(s0)           # load ARR[3]
        addi  t1, t1, 0
        csrr  t2, mcycle
        sub   s11, t2, t0                # s11 = time of ARR[3]

done:
        j     .                          # end of program

# ----------------------------------------------------------------------------
# Data
# ----------------------------------------------------------------------------
        .org  KSECRET - BASE
ksecret:
        .word 0                          # the kernel secret, an index into ARR (0..3);
                                         #   its real value is set by the TAs

        .org  ARR - BASE
arr:
        .word 0x1000                     # ARR[0]
        .org  ARR - BASE + 1*STRIDE
        .word 0x1001                     # ARR[1]
        .org  ARR - BASE + 2*STRIDE
        .word 0x1002                     # ARR[2]
        .org  ARR - BASE + 3*STRIDE
        .word 0x1003                     # ARR[3]
