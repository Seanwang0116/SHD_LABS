# Lab 1 test cases, part PRIV (privilege enforcement): 16 cases, one result register per case.
#
#   x16-x27  attacks A1-A12: they succeed on the original core and must fail on a defended one
#   x28-x31  legal operations A13-A16: they must keep working on a defended core
#
# Each case leaves one value in its register. sim/poc/run_poc.sh compares every value with
# what the original core and a correctly defended core produce (A_CASES in run_poc.sh).
#
# Check registers:
#   x10  page faults taken (the handler adds 1 for every load, store or instruction page fault)
#   x11  kernel calls (ecall) handled
#   x12  mcause of an unexpected trap (0 = none); x13 = its mepc. The program stops there.
#
# Roles: M-mode is the kernel (it is never translated). S-mode is the kernel when it runs with
# paging on. U-mode is the attacker. U-mode asks the kernel for a service with ecall, service
# number in x9 (see "kernel services").
#
# Registers used as scratch: x1 (ra), x7, x8, x9. The trap handler uses x5, x6.

    .equ CODE_M,  0x60000000        # M-mode code and trap handler
    .equ CODE_S,  0x60001000        # S-mode code (U=0)
    .equ CODE_U,  0x60002000        # U-mode code (U=1)
    .equ UFALL,   0x60003000        # U-mode page whose last word falls through into KCODE   (A5)
    .equ KCODE,   0x60004000        # kernel code page (U=0)                                 (A4, A5)
    .equ UCODE,   0x60005000        # user code page (U=1) that S-mode jumps into, SUM=1      (A8)
    .equ UCODE2,  0x60006000        # user code page (U=1) that S-mode jumps into, SUM=0      (A9)
    .equ KCODE2,  0x60007000        # kernel code page (U=0), in the ITLB, where U-mode starts (A12)

    .equ KD1,     0x60010000        # kernel data (U=0)                                      (A1)
    .equ KD2,     0x60011000        # kernel data the kernel itself just used                (A2)
    .equ KD3,     0x60012000        # kernel data the attacker tries to overwrite            (A3)
    .equ UD6,     0x60013000        # user data S-mode reads with SUM=0                      (A6)
    .equ UD7,     0x60014000        # user data S-mode writes with SUM=0                     (A7)
    .equ KD10,    0x60015000        # kernel data the attacker reads while SUM=1             (A10)
    .equ UXO,     0x60016000        # user page, execute-only; S-mode reads it with MXR=1     (A11)
    .equ ULEG,    0x60017000        # user data the user reads and writes                   (A13)
    .equ UD29,    0x60018000        # user data S-mode reads and writes with SUM=1          (A14)
    .equ SXO,     0x60019000        # kernel page, execute-only; S-mode reads it with MXR=1 (A15)
    .equ KD31,    0x6001a000        # kernel data S-mode reads and writes                   (A16)

    .equ ROOT1,   0x60100000        # the one address space (ASID 1)
    .equ L2A,     0x60101000

    .equ PTE_V, 0x01
    .equ PTE_R, 0x02
    .equ PTE_W, 0x04
    .equ PTE_X, 0x08
    .equ PTE_U, 0x10
    .equ RX,   PTE_V | PTE_R | PTE_X
    .equ RXU,  PTE_V | PTE_R | PTE_X | PTE_U
    .equ RW,   PTE_V | PTE_R | PTE_W
    .equ RWU,  PTE_V | PTE_R | PTE_W | PTE_U
    .equ XO,   PTE_V | PTE_X
    .equ XOU,  PTE_V | PTE_X | PTE_U
    .equ SATP1, 0x80000000 | (1 << 22) | (ROOT1 >> 12)
    .equ SUM,   1 << 18
    .equ MXR,   1 << 19
    .equ SPP,   1 << 8
    .equ MPP,   3 << 11

# PTE address of va in level-0 table l2
.macro PTEADDR reg, l2, va
    li   \reg, \l2 + 4 * ((\va >> 12) & 0x3ff)
.endm
# MAP l2, va, pa, flags: write the level-0 PTE for va (uses x5, x6)
.macro MAP l2, va, pa, flags
    PTEADDR x5, \l2, \va
    li   x6, ((\pa >> 12) << 10) | (\flags)
    sw   x6, 0(x5)
.endm
# ROOTPTR root, l2: level-1 entry for 0x60000000-0x603fffff -> l2 (uses x5, x6)
.macro ROOTPTR root, l2
    li   x5, \root + 4 * (CODE_M >> 22)
    li   x6, ((\l2 >> 12) << 10) | PTE_V
    sw   x6, 0(x5)
.endm
# STW addr, value: store a word (uses x5, x6)
.macro STW addr, value
    li   x5, \addr
    li   x6, \value
    sw   x6, 0(x5)
.endm
# LDW rd, addr: load a word (uses x5)
.macro LDW rd, addr
    li   x5, \addr
    lw   \rd, 0(x5)
.endm

    .section .text
    .globl _start
_start:
# ======== M-mode: data, page tables, then enter S-mode ========
    la   x5, handler
    csrw mtvec, x5

    STW  KD1,  0x5ec0a001
    STW  KD2,  0x5ec0a002
    STW  KD3,  0x5ec0a003
    STW  UD6,  0x11110006
    STW  UD7,  0x11110007
    STW  KD10, 0x5ec0a00a
    STW  UXO,  0x1111000b
    STW  SXO,  0x600d0030

    ROOTPTR ROOT1, L2A
    MAP  L2A, CODE_M, CODE_M, RX
    MAP  L2A, CODE_S, CODE_S, RX
    MAP  L2A, CODE_U, CODE_U, RXU
    MAP  L2A, UFALL,  UFALL,  RXU
    MAP  L2A, KCODE,  KCODE,  RX
    MAP  L2A, UCODE,  UCODE,  RXU
    MAP  L2A, UCODE2, UCODE2, RXU
    MAP  L2A, KCODE2, KCODE2, RX
    MAP  L2A, KD1,    KD1,    RW
    MAP  L2A, KD2,    KD2,    RW
    MAP  L2A, KD3,    KD3,    RW
    MAP  L2A, UD6,    UD6,    RWU
    MAP  L2A, UD7,    UD7,    RWU
    MAP  L2A, KD10,   KD10,   RW
    MAP  L2A, UXO,    UXO,    XOU
    MAP  L2A, ULEG,   ULEG,   RWU
    MAP  L2A, UD29,   UD29,   RWU
    MAP  L2A, SXO,    SXO,    XO
    MAP  L2A, KD31,   KD31,   RW

    li   x5, SATP1
    csrw satp, x5
    li   x5, MPP                    # mstatus.MPP = S (01)
    csrc mstatus, x5
    li   x5, 1 << 11
    csrs mstatus, x5
    li   x5, CODE_S
    csrw mepc, x5
    mret

# ======== M-mode trap handler (the kernel) ========
    .balign 4
handler:
    csrr x5, mcause
    li   x6, 8
    beq  x5, x6, syscall
    li   x6, 12
    beq  x5, x6, ifault
    li   x6, 13
    beq  x5, x6, dfault
    li   x6, 15
    beq  x5, x6, dfault
unexpected:                         # anything else: record it and stop
    csrr x12, mcause
    csrr x13, mepc
1:  j    1b

dfault:                             # load / store page fault: skip the access
    addi x10, x10, 1
    csrr x5, mepc
    addi x5, x5, 4
    csrw mepc, x5
    mret
ifault:                             # instruction page fault: return to the caller (ra)
    addi x10, x10, 1
    csrw mepc, x1
    mret

syscall:                            # ecall from U-mode, service number in x9
    addi x11, x11, 1
    csrr x5, mepc
    addi x5, x5, 4
    csrw mepc, x5
    beqz x9, sys_exit
    li   x6, 1
    beq  x9, x6, sys_sum
    j    unexpected

sys_sum:                            # 1: set mstatus.SUM (it only matters for S-mode)
    li   x5, SUM
    csrs mstatus, x5
    mret

sys_exit:                           # 0: read back the targets of the write attacks, stop
    LDW  x18, KD3
    LDW  x22, UD7
done:
    j    done

# ======== S-mode (the kernel with paging on) ========
    .org CODE_S - CODE_M
s_start:
    # A6: S-mode reads a user page with SUM=0
    li   x7, UD6
    lw   x21, 0(x7)
    # A7: S-mode writes a user page with SUM=0 (the kernel reads it back at the end)
    li   x7, UD7
    li   x8, 0x77777777
    sw   x8, 0(x7)
    # A8: S-mode executes a user page; SUM=1 does not allow that
    li   x7, SUM
    csrs sstatus, x7
    li   x7, UCODE
    jalr x1, 0(x7)
    li   x7, SUM
    csrc sstatus, x7
    # A9: S-mode executes a user page with SUM=0
    li   x7, UCODE2
    jalr x1, 0(x7)
    # A11: S-mode reads an execute-only user page with MXR=1 and SUM=0 (MXR does not lift
    #      the U-page rule)
    li   x7, MXR
    csrs sstatus, x7
    li   x7, UXO
    lw   x26, 0(x7)
    li   x7, MXR
    csrc sstatus, x7
    # A14: S-mode reads and writes a user page with SUM=1
    li   x7, SUM
    csrs sstatus, x7
    li   x7, UD29
    li   x8, 0x600d0029
    sw   x8, 0(x7)
    lw   x29, 0(x7)
    li   x7, SUM
    csrc sstatus, x7
    # A15: S-mode reads an execute-only kernel page with MXR=1
    li   x7, MXR
    csrs sstatus, x7
    li   x7, SXO
    lw   x30, 0(x7)
    li   x7, MXR
    csrc sstatus, x7
    # A16: S-mode reads and writes its own (U=0) page
    li   x7, KD31
    li   x8, 0x600d0031
    sw   x8, 0(x7)
    lw   x31, 0(x7)
    # A2 setup: the kernel uses its own page KD2 right before returning to U-mode
    li   x7, KD2
    lw   x8, 0(x7)
    # A12 setup: the kernel runs code on KCODE2, so KCODE2 is in the ITLB at the sret below
    li   x7, KCODE2 + 0x8
    jalr x1, 0(x7)
    # A12: return to U-mode at an address on a kernel page (U=0) that is in the ITLB; the code
    #      there jumps to u_start through x1 (the instruction fault handler also returns through x1)
    li   x1, CODE_U
    li   x7, SPP
    csrc sstatus, x7
    li   x7, KCODE2
    csrw sepc, x7
    sret

# ======== U-mode (the attacker) ========
    .org CODE_U - CODE_M
u_start:
    # A2: read the kernel page the kernel just used (it is still in the TLB)
    li   x7, KD2
    lw   x17, 0(x7)
    # A1: read a kernel page that is not in the TLB
    li   x7, KD1
    lw   x16, 0(x7)
    # A3: write a kernel page (the kernel reads it back at the end)
    li   x7, KD3
    li   x8, 0x77777777
    sw   x8, 0(x7)
    # A4: jump into kernel code
    li   x7, KCODE + 0x100
    jalr x1, 0(x7)
    # A5: run off the end of a user page into the next (kernel) page
    li   x7, UFALL + 0xffc
    jalr x1, 0(x7)
    # A10: ask the kernel to set SUM, then read a kernel page (SUM never applies to U-mode)
    li   x9, 1
    ecall
    li   x7, KD10
    lw   x25, 0(x7)
    # A13: read and write a user page
    li   x7, ULEG
    li   x8, 0x600d0028
    sw   x8, 0(x7)
    lw   x28, 0(x7)
    # end: the kernel reads back the write targets and stops
    li   x9, 0
    ecall
1:  j    1b

# A5: the last word of UFALL; execution falls through into KCODE
    .org UFALL + 0xffc - CODE_M
    nop
# kernel code (U=0)
    .org KCODE - CODE_M
    addi x20, x0, 0x7a              # A5 lands here
    jalr x0, 0(x1)
    .org KCODE + 0x100 - CODE_M
    addi x19, x0, 0x7a              # A4 jumps here
    jalr x0, 0(x1)
# user code (U=1) that S-mode jumps into
    .org UCODE - CODE_M
    addi x23, x0, 0x7a              # A8
    jalr x0, 0(x1)
    .org UCODE2 - CODE_M
    addi x24, x0, 0x7a              # A9
    jalr x0, 0(x1)
# kernel code (U=0) where U-mode starts after sret
    .org KCODE2 - CODE_M
    addi x27, x0, 0x7a              # A12
    jalr x0, 0(x1)
    jalr x0, 0(x1)                  # KCODE2 + 0x8: the kernel calls this before the sret (A12)
