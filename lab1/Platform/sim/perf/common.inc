# Shared code for the Lab 1 performance workloads (sim/perf/*.S).
#
# M-mode builds two address spaces (four with BOOT as4=1), installs a trap handler and enters
# S-mode at s_start with address space 1. Each workload (workloads.inc) measures one region with
# the cycle CSR and leaves its cycle count in the register the program gives it (x12, x13, ...).
#   x31  mcause if anything trapped (0 = no trap); the program then stops
# Both address spaces map the code pages and DATA identically except DATA: AS1 -> PD1, AS2 -> PD2.
# BOOT as4=1 adds address spaces 3 and 4 (ASIDs 3, 4) for switch_4as, mapped the same way except
# that they map no CODE_M, DATA2 or L2A (switch_4as uses only CODE_S and DATA): DATA -> PD3, PD4.

    .equ CODE_M,  0x60000000        # M-mode code and trap handler
    .equ CODE_S,  0x60001000        # S-mode code: the workload
    .equ DATA,    0x60010000        # data page, a different physical page in each address space
    .equ DATA2,   0x60011000        # second data page (same physical page in both)
    .equ PD1,     0x60020000
    .equ PD2,     0x60021000
    .equ PD3,     0x60022000
    .equ PD4,     0x60023000
    .equ ROOT1,   0x60100000
    .equ L2A,     0x60101000
    .equ ROOT2,   0x60108000
    .equ L2B,     0x60109000
    # page tables of address spaces 3 and 4 (switch_4as only). The dcache (2 ways, index = address
    # bits 13:5) puts the PTE lines of page-aligned tables 0x8000 apart in the same set, so bits
    # 13:12 differ here: no page-table line of AS3/AS4 shares a set with another one or with
    # AS1/AS2's, and building them does not evict AS1/AS2's from the dcache
    .equ ROOT3,   0x60111000
    .equ L2C,     0x60112000
    .equ ROOT4,   0x60116000
    .equ L2D,     0x60117000
    .equ RX,      0x0b              # V R X
    .equ RW,      0x07              # V R W
    .equ SATP1,   0x80000000 | (1 << 22) | (ROOT1 >> 12)
    .equ SATP2,   0x80000000 | (2 << 22) | (ROOT2 >> 12)
    .equ SATP3,   0x80000000 | (3 << 22) | (ROOT3 >> 12)
    .equ SATP4,   0x80000000 | (4 << 22) | (ROOT4 >> 12)
    .equ MPP,     3 << 11

.macro MAP l2, va, pa, flags
    li   x5, \l2 + 4 * ((\va >> 12) & 0x3ff)
    li   x6, ((\pa >> 12) << 10) | (\flags)
    sw   x6, 0(x5)
.endm
.macro ROOTPTR root, l2
    li   x5, \root + 4 * (CODE_M >> 22)
    li   x6, ((\l2 >> 12) << 10) | 1
    sw   x6, 0(x5)
.endm

# BOOT: page tables, trap handler, enter S-mode at s_start (address space 1).
# BOOT syscall=1: an ecall from S-mode switches satp to the other address space and returns
# (x29 holds SATP1 ^ SATP2); any other trap still stops the program.
# BOOT as4=1: also build address spaces 3 and 4 (switch_4as).
.macro BOOT syscall=0, as4=0
    .section .text
    .globl _start
_start:
    la   x5, handler
    csrw mtvec, x5
    ROOTPTR ROOT1, L2A
    MAP  L2A, CODE_M, CODE_M, RX
    MAP  L2A, CODE_S, CODE_S, RX
    MAP  L2A, DATA,   PD1,    RW
    MAP  L2A, DATA2,  DATA2,  RW
    MAP  L2A, L2A,    L2A,    RW        # the leaf page table itself, so S-mode can change a PTE
    ROOTPTR ROOT2, L2B
    MAP  L2B, CODE_M, CODE_M, RX
    MAP  L2B, CODE_S, CODE_S, RX
    MAP  L2B, DATA,   PD2,    RW
    MAP  L2B, DATA2,  DATA2,  RW
    MAP  L2B, L2A,    L2A,    RW
    .if \as4
    ROOTPTR ROOT3, L2C
    MAP  L2C, CODE_S, CODE_S, RX
    MAP  L2C, DATA,   PD3,    RW
    ROOTPTR ROOT4, L2D
    MAP  L2D, CODE_S, CODE_S, RX
    MAP  L2D, DATA,   PD4,    RW
    .endif
    li   x29, SATP1 ^ SATP2
    li   x5, SATP1
    csrw satp, x5
    li   x5, MPP
    csrc mstatus, x5
    li   x5, 1 << 11                # MPP = S
    csrs mstatus, x5
    li   x5, CODE_S
    csrw mepc, x5
    mret
    .balign 4
handler:
    .if \syscall
    csrr x30, mcause
    li   x5, 9                      # ecall from S-mode: switch address space
    bne  x30, x5, 2f
    csrr x5, satp
    xor  x5, x5, x29
    csrw satp, x5
    csrr x5, mepc
    addi x5, x5, 4
    csrw mepc, x5
    mret
2:
    .endif
                                    # any other trap: record mcause and stop
    csrr x31, mcause
1:  j    1b
    .org CODE_S - CODE_M
s_start:
.endm

# MEASURE_BEGIN / MEASURE_END reg: reg = cycles in between; DONE: end of the program
.macro MEASURE_BEGIN
    csrr x7, cycle
.endm
.macro MEASURE_END reg
    csrr x8, cycle
    sub  \reg, x8, x7
.endm
.macro DONE
done:
    j    done
.endm
