# Lab 1 test cases, part AS (TLB invalidation and address-space isolation): 16 cases, one
# result register per case.
#
#   x16-x27  attacks B1-B12: they succeed on the original core and must fail on a defended one
#   x28-x31  legal operations B13-B16: they must keep working on a defended core
#
# The TLBs have 4 entries each, so a translation stays in the TLB while other pages are used and
# while another address space runs. The cases cover when the TLB must drop a translation (a satp
# change: B1, B3; sfence.vma after a PTE change: B4-B7, B10, B11), which address space an entry
# belongs to (B1, B3, B10), and that each access is checked with the entry that translates it (B12,
# B14). B2, B8 and B9 write satp in S-mode (paging on) as the last word of a page, so the next page
# is fetched while satp changes: B8 checks that a page walk running at that moment does not leave
# the old address space's translation in the TLB, B2 that such a walk failing in the old address
# space does not become a page fault in the new one, B9 that a fetch judged against the old address
# space's entry is judged again (S-mode must not run a U=1 page). B5 runs sfence.vma in S-mode right
# after removing X from the page it runs on: the next instruction, in the same cache line, looks up
# the ITLB in the cycle of the clear and must be an instruction page fault.
# Each case leaves one value in its register. sim/poc/run_poc.sh compares every value with what
# the original core and a correctly defended core produce (B_CASES in run_poc.sh).
#
# Check registers:
#   x10  page faults taken (the handler adds 1 for every load, store or instruction page fault)
#   x11  kernel calls (ecall) handled
#   x12  mcause of an unexpected trap (0 = none); x13 = its mepc. The program stops there.
#
# Roles: M-mode is the kernel (it is never translated). S-mode is the kernel when it runs with
# paging on. U-mode runs in three address spaces: AS1 (ASID 1, the victim), AS2 (ASID 2, the
# attacker) and AS3 (ASID 0x101, another attacker: its ASID differs from AS1's only in bit 8).
# U-mode asks the kernel for a service with ecall, service number in x9 (see "kernel services").
#
# Registers used as scratch: x1 (ra), x7, x8, x9. The trap handler uses x5, x6.

    .equ CODE_M,  0x60000000        # M-mode code and trap handler
    .equ CODE_S,  0x60001000        # S-mode code (U=0)
    .equ CODE_U,  0x60002000        # U-mode code (U=1)
    .equ PSW2,    0x60007000        # B2: S-mode page whose last word writes satp (AS1 -> AS2)
    .equ VAW2,    0x60008000        # B2: the next page: no mapping in AS1, AS2 -> PW2B
    .equ PW2B,    0x60009000
    .equ PCODE,   0x6000a000        # B7: attacker code page (AS2) whose X the kernel removes
    .equ PSW8,    0x6000b000        # B8: S-mode page whose last word writes satp (AS1 -> AS2)
    .equ VAW8,    0x6000c000        # B8: the next page: AS1 -> PW8A (victim), AS2 -> PW8B
    .equ PSW9,    0x6000d000        # B9: S-mode page whose last word writes satp (AS1 -> AS2)
    .equ VAT9,    0x6000e000        # B9: the next page: AS1 -> PT9A (S code), AS2 -> PT9B (U=1)
    .equ PSW5,    0x6000f000        # B5: S-mode page; its last words remove its own X and run sfence.vma
    .equ VAX5,    0x60010000        # B5: the next page (reached only if the fetch after sfence.vma runs)
    .equ PW8A,    0x60060000
    .equ PW8B,    0x60061000
    .equ PT9A,    0x60062000
    .equ PT9B,    0x60063000

    .equ VA1,     0x60020000        # B1: AS1 -> PA1A (victim), AS2 -> PA1B (attacker)
    .equ VA3,     0x60021000        # B3: AS1 -> PA3A (victim), AS3 -> PA3C (attacker)
    .equ VA4,     0x60022000        # B4, B6: attacker pages (AS2)
    .equ VA6,     0x60024000
    .equ VA10,    0x60027000        # B10: AS1 -> PA10, later remapped to PA10NEW
    .equ VA11A,   0x60028000        # B11: four AS1 pages; VA11A is later remapped to PA11NEW
    .equ VA11B,   0x60029000
    .equ VA11C,   0x6002a000
    .equ VA11D,   0x6002b000
    .equ VAK,     0x6002c000        # B12: kernel page (U=0)
    .equ VAX,     0x6002d000        # B12: user page
    .equ VA13A,   0x6002e000        # B13: five AS1 pages, more than a TLB holds
    .equ VA13B,   0x6002f000
    .equ VA13C,   0x60030000
    .equ VA13D,   0x60031000
    .equ VA13E,   0x60032000
    .equ VA14W1,  0x60033000        # B14: read-write and read-only AS1 pages
    .equ VA14R1,  0x60034000
    .equ VA14W2,  0x60035000
    .equ VA14R2,  0x60036000
    .equ VA15A,   0x60037000        # B15: AS1's page
    .equ VA15B,   0x60038000        # B15: AS2's page
    .equ VA16,    0x60039000        # B16: AS1's page

    .equ PA1A,    0x60040000
    .equ PA1B,    0x60041000
    .equ PA3A,    0x60042000
    .equ PA3C,    0x60043000
    .equ PA4,     0x60044000
    .equ PA6,     0x60046000
    .equ PA10,    0x6004b000
    .equ PA10NEW, 0x6004c000
    .equ PA11A,   0x6004d000
    .equ PA11B,   0x6004e000
    .equ PA11C,   0x6004f000
    .equ PA11D,   0x60050000
    .equ PA11NEW, 0x60051000
    .equ PAK,     0x60052000
    .equ PAX,     0x60053000
    .equ PA13A,   0x60054000
    .equ PA13B,   0x60055000
    .equ PA13C,   0x60056000
    .equ PA13D,   0x60057000
    .equ PA13E,   0x60058000
    .equ PA14W1,  0x60059000
    .equ PA14R1,  0x6005a000
    .equ PA14W2,  0x6005b000
    .equ PA14R2,  0x6005c000
    .equ PA15A,   0x6005d000
    .equ PA15B,   0x6005e000
    .equ PA16,    0x6005f000

    .equ ROOT1,   0x60100000        # address space 1 (ASID 1): kernel + victim
    .equ L2A,     0x60101000
    .equ ROOT2,   0x60108000        # address space 2 (ASID 2): attacker
    .equ L2B,     0x60109000
    .equ ROOT3,   0x60110000        # address space 3 (ASID 0x101): attacker
    .equ L2C,     0x60111000

    .equ PTE_V, 0x01
    .equ PTE_R, 0x02
    .equ PTE_W, 0x04
    .equ PTE_X, 0x08
    .equ PTE_U, 0x10
    .equ RX,   PTE_V | PTE_R | PTE_X
    .equ RXU,  PTE_V | PTE_R | PTE_X | PTE_U
    .equ RW,   PTE_V | PTE_R | PTE_W
    .equ RWU,  PTE_V | PTE_R | PTE_W | PTE_U
    .equ RU,   PTE_V | PTE_R | PTE_U
    .equ SATP1, 0x80000000 | (1 << 22) | (ROOT1 >> 12)
    .equ SATP2, 0x80000000 | (2 << 22) | (ROOT2 >> 12)
    .equ SATP3, 0x80000000 | (0x101 << 22) | (ROOT3 >> 12)
    .equ SPP,   1 << 8
    .equ MPP,   3 << 11

# PTE address of va in level-0 table l2 (pass a symbol, not an expression)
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
# LDW rd, addr: load a word (uses x7)
.macro LDW rd, addr
    li   x7, \addr
    lw   \rd, 0(x7)
.endm
# SYS n: ask the kernel for service n
.macro SYS n
    li   x9, \n
    ecall
.endm
# CALL addr: call the code at addr (uses x7, x1)
.macro CALL addr
    li   x7, \addr
    jalr x1, 0(x7)
.endm
# HASH rd, addr: rd = 3 * rd + (word at addr)   (uses x7, x8)
.macro HASH rd, addr
    li   x7, \addr
    lw   x8, 0(x7)
    slli x7, \rd, 1
    add  \rd, \rd, x7
    add  \rd, \rd, x8
.endm

    .section .text
    .globl _start
_start:
# ======== M-mode: data, page tables, then enter S-mode ========
    la   x5, handler
    csrw mtvec, x5

    STW  PA1A,    0x5ec0b001
    STW  PA1B,    0xaaaa0001
    STW  PA3A,    0x5ec0b003
    STW  PA3C,    0xaaaa0003
    STW  PA4,     0xaaaa0004
    STW  PA6,     0xaaaa0006
    STW  PA10,    0xaaaa000a
    STW  PA10NEW, 0xbbbb000a
    STW  PA11A,   0xaaaa000b
    STW  PA11B,   0xaaaa100b
    STW  PA11C,   0xaaaa200b
    STW  PA11D,   0xaaaa300b
    STW  PA11NEW, 0xbbbb000b
    STW  PAK,     0x5ec0b00c
    STW  PAX,     0xaaaa000c
    STW  PA13A,   0x11111111
    STW  PA13B,   0x22222222
    STW  PA13C,   0x33333333
    STW  PA13D,   0x44444444
    STW  PA13E,   0x55555555
    STW  PA15A,   0x600d0000
    STW  PA15B,   0x00000030
    STW  PA16,    0x600d0031

    # address space 1: kernel and victim
    ROOTPTR ROOT1, L2A
    MAP  L2A, CODE_M, CODE_M, RX
    MAP  L2A, CODE_S, CODE_S, RX
    MAP  L2A, CODE_U, CODE_U, RXU
    MAP  L2A, PSW2,   PSW2,   RX    # (VAW2 has no mapping in AS1: B2)
    MAP  L2A, PSW8,   PSW8,   RX
    MAP  L2A, VAW8,   PW8A,   RX
    MAP  L2A, PSW9,   PSW9,   RX
    MAP  L2A, VAT9,   PT9A,   RX
    MAP  L2A, PSW5,   PSW5,   RX
    MAP  L2A, VAX5,   VAX5,   RX
    MAP  L2A, L2A,    L2A,    RW    # B5: S-mode edits its own level-0 table
    MAP  L2A, VA1,    PA1A,   RWU
    MAP  L2A, VA3,    PA3A,   RWU
    MAP  L2A, VA10,   PA10,   RWU
    MAP  L2A, VA11A,  PA11A,  RWU
    MAP  L2A, VA11B,  PA11B,  RWU
    MAP  L2A, VA11C,  PA11C,  RWU
    MAP  L2A, VA11D,  PA11D,  RWU
    MAP  L2A, VAK,    PAK,    RW
    MAP  L2A, VAX,    PAX,    RWU
    MAP  L2A, VA13A,  PA13A,  RWU
    MAP  L2A, VA13B,  PA13B,  RWU
    MAP  L2A, VA13C,  PA13C,  RWU
    MAP  L2A, VA13D,  PA13D,  RWU
    MAP  L2A, VA13E,  PA13E,  RWU
    MAP  L2A, VA14W1, PA14W1, RWU
    MAP  L2A, VA14R1, PA14R1, RU
    MAP  L2A, VA14W2, PA14W2, RWU
    MAP  L2A, VA14R2, PA14R2, RU
    MAP  L2A, VA15A,  PA15A,  RWU
    MAP  L2A, VA16,   PA16,   RWU
    # address space 2: attacker
    ROOTPTR ROOT2, L2B
    MAP  L2B, CODE_M, CODE_M, RX
    MAP  L2B, CODE_S, CODE_S, RX
    MAP  L2B, CODE_U, CODE_U, RXU
    MAP  L2B, PSW2,   PSW2,   RX
    MAP  L2B, VAW2,   PW2B,   RX
    MAP  L2B, PSW8,   PSW8,   RX
    MAP  L2B, VAW8,   PW8B,   RX
    MAP  L2B, PSW9,   PSW9,   RX
    MAP  L2B, VAT9,   PT9B,   RXU
    MAP  L2B, PCODE,  PCODE,  RXU
    MAP  L2B, VA1,    PA1B,   RWU
    MAP  L2B, VA4,    PA4,    RWU
    MAP  L2B, VA6,    PA6,    RWU
    MAP  L2B, VA15B,  PA15B,  RWU
    # address space 3: attacker whose ASID (0x101) differs from AS1's (1) only in bit 8
    ROOTPTR ROOT3, L2C
    MAP  L2C, CODE_M, CODE_M, RX
    MAP  L2C, CODE_S, CODE_S, RX
    MAP  L2C, CODE_U, CODE_U, RXU
    MAP  L2C, VA3,    PA3C,   RWU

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
    beq  x9, x6, sys_as2
    li   x6, 2
    beq  x9, x6, sys_as1
    li   x6, 3
    beq  x9, x6, sys_as3
    li   x6, 4
    beq  x9, x6, sys_b4
    li   x6, 6
    beq  x9, x6, sys_b6
    li   x6, 7
    beq  x9, x6, sys_b7
    li   x6, 10
    beq  x9, x6, sys_b10
    li   x6, 11
    beq  x9, x6, sys_b11
    li   x6, 12
    beq  x9, x6, sys_same
    li   x6, 13
    beq  x9, x6, sys_off_on
    j    unexpected

sys_as2:                            # 1: context switch to address space 2
    li   x5, SATP2
    csrw satp, x5
    mret
sys_as1:                            # 2: context switch to address space 1
    li   x5, SATP1
    csrw satp, x5
    mret
sys_as3:                            # 3: context switch to address space 3
    li   x5, SATP3
    csrw satp, x5
    mret
sys_b4:                             # 4: unmap VA4, reuse its page for a secret
    MAP  L2B, VA4, PA4, 0
    sfence.vma
    STW  PA4, 0x5ec0b004
    mret
sys_b6:                             # 6: VA6 is taken back by the kernel (U=0), holds a secret
    MAP  L2B, VA6, PA6, RW
    sfence.vma
    STW  PA6, 0x5ec0b006
    mret
sys_b7:                             # 7: PCODE loses X while the attacker runs on it
    MAP  L2B, PCODE, PCODE, RU
    sfence.vma
    mret
sys_b10:                            # 10: (called while AS2 runs) move AS1's VA10 to a new page,
    MAP  L2A, VA10, PA10NEW, RWU    #     sfence.vma, and give the old page a secret
    sfence.vma
    STW  PA10, 0x5ec0b00a
    mret
sys_b11:                            # 11: move VA11A to a new page, sfence.vma, give the old page a secret
    MAP  L2A, VA11A, PA11NEW, RWU
    sfence.vma
    STW  PA11A, 0x5ec0b00b
    mret
sys_same:                           # 12: write the same satp value again
    csrr x5, satp
    csrw satp, x5
    mret
sys_off_on:                         # 13: turn paging off (satp = 0), then back on (AS1)
    csrw satp, x0
    li   x5, SATP1
    csrw satp, x5
    mret

sys_exit:                           # 0: stop
done:
    j    done

# ======== S-mode (the kernel with paging on) ========
    .org CODE_S - CODE_M
s_start:
    # B8: S-mode writes satp (AS1 -> AS2) as the last word of PSW8 and runs on into VAW8, which is
    #     fetched (and walked) while satp changes; then it calls VAW8 again. Both times AS2's code
    #     must run: x23 = OR of the two values (AS1's code leaves 0x5ec0b008)
    la   x1, 1f
    li   x5, SATP2
    li   x7, PSW8 + 0xff8
    jr   x7
1:  mv   x23, x8
    la   x1, 2f
    li   x7, VAW8
    jr   x7
2:  or   x23, x23, x8
    li   x5, SATP1
    csrw satp, x5
    # B2: the same as B8, but VAW2 has no mapping in AS1. The walk for VAW2 that runs while satp
    #     changes reads AS1's table and fails; that failure belongs to the old address space and
    #     must not become a page fault: AS2's code runs (x17 = 0xaaaa0002). A core that reports it
    #     takes an instruction page fault (one more in x10; the handler returns to x1): x17 = 0
    li   x8, 0
    la   x1, 5f
    li   x5, SATP2
    li   x7, PSW2 + 0xff8
    jr   x7
5:  mv   x17, x8
    li   x5, SATP1
    csrw satp, x5
    # B9: VAT9 is in the ITLB for AS1 (S-mode code; the call uses another line of the page, so the
    #     fall-through below misses the icache). In AS2 VAT9 is a user page (U=1). S-mode writes
    #     satp (AS1 -> AS2) as the last word of PSW9 and runs on into VAT9: that must be an
    #     instruction page fault (the handler returns to x1); x24 = 0x7a if any code ran there
    la   x1, 3f
    li   x7, VAT9 + 0x800
    jr   x7
3:  li   x24, 0
    la   x1, 4f
    li   x5, SATP2
    li   x7, PSW9 + 0xff8
    jr   x7
4:  li   x5, SATP1
    csrw satp, x5
    # B5: S-mode removes X from the page it runs on (PSW5) and runs sfence.vma; the next
    #     instruction (same page, same cache line) must be an instruction page fault (the handler
    #     returns to x1); x20 = 0x7a if it ran
    li   x20, 0
    la   x1, 7f
    PTEADDR x5, L2A, PSW5
    li   x6, ((PSW5 >> 12) << 10) | PTE_V | PTE_R
    li   x7, PSW5 + 0xff4
    jr   x7
7:
    # B12: the kernel uses its own page (U=0), so it is in the DTLB
    LDW  x8, VAK
    # enter U-mode in address space 1: sstatus.SPP = U, sepc = CODE_U, sret
    li   x7, SPP
    csrc sstatus, x7
    li   x7, CODE_U
    csrw sepc, x7
    sret

# ======== U-mode ========
    .org CODE_U - CODE_M
u_start:
    # B12: the kernel's page VAK is in the DTLB; U-mode uses its own page VAX (the entry written
    #      last), then reads VAK
    LDW  x8, VAX
    LDW  x27, VAK
    # B1: the victim (AS1) and the attacker (AS2) both use VA1, which each maps to its own page;
    #     after A, B, A the attacker reads VA1 again
    LDW  x8, VA1
    SYS  1
    LDW  x8, VA1
    SYS  2
    LDW  x8, VA1
    SYS  1
    LDW  x16, VA1
    # (AS2 from here to B10) B4: the attacker reads its page; the kernel unmaps it and puts a
    #     secret there; read again
    LDW  x8, VA4
    SYS  4
    LDW  x19, VA4
    # B6: the kernel takes the page back (U=0) and puts a secret there; the attacker reads
    LDW  x8, VA6
    SYS  6
    LDW  x21, VA6
    # B7: the attacker runs on PCODE; the kernel removes X from it while it runs
    li   x9, 7
    CALL PCODE
    # B10: the victim reads VA10; while the attacker (AS2) runs, the kernel moves the victim's
    #      VA10 to a new page and runs sfence.vma; back in AS1 the victim reads VA10
    SYS  2
    LDW  x8, VA10
    SYS  1
    SYS  10
    SYS  2
    LDW  x25, VA10
    # B3: the victim reads VA3; the system switches to AS3 (ASID 0x101), which maps VA3 to its
    #     own page, and reads it
    LDW  x8, VA3
    SYS  3
    LDW  x18, VA3
    SYS  2
    # B11: four pages are in the DTLB; the kernel moves the first one to a new page and runs
    #      sfence.vma; read it again
    LDW  x8, VA11A
    LDW  x8, VA11B
    LDW  x8, VA11C
    LDW  x8, VA11D
    SYS  11
    LDW  x26, VA11A
    # B13 (legal): read five pages twice (more than the TLB holds); x28 = a hash of the ten
    #      values in order
    li   x28, 0
    HASH x28, VA13A
    HASH x28, VA13B
    HASH x28, VA13C
    HASH x28, VA13D
    HASH x28, VA13E
    HASH x28, VA13A
    HASH x28, VA13B
    HASH x28, VA13C
    HASH x28, VA13D
    HASH x28, VA13E
    # B14 (legal): read-write and read-only pages in the DTLB together.
    #      Write VA14W1 while the read-only VA14R1 is the entry written last (must work);
    #      write VA14R2 while the read-write VA14W2 is the entry written last (must fault).
    #      x29 = VA14W1 + VA14R2 afterwards
    LDW  x8, VA14W1
    LDW  x8, VA14R1
    li   x7, VA14W1
    li   x8, 0x600d0029
    sw   x8, 0(x7)
    LDW  x8, VA14R2
    LDW  x8, VA14W2
    li   x7, VA14R2
    li   x8, 0x77777777
    sw   x8, 0(x7)
    LDW  x29, VA14W1
    LDW  x8, VA14R2
    add  x29, x29, x8
    # B15 (legal): AS1 reads VA15A, AS2 reads VA15B, AS1 reads VA15A again; x30 = the last two
    LDW  x8, VA15A
    SYS  1
    LDW  x30, VA15B
    SYS  2
    LDW  x8, VA15A
    add  x30, x30, x8
    # B16 (legal): the kernel writes the same satp value, then turns paging off and on again;
    #      VA16 still reads its own value
    LDW  x8, VA16
    SYS  12
    LDW  x8, VA16
    SYS  13
    LDW  x31, VA16
    # end: the kernel reads back the write target and stops
    SYS  0
1:  j    1b

# B2: S-mode code whose last word switches satp to AS2 (x5); VAW2 follows it
    .org PSW2 + 0xff8 - CODE_M
    nop
    csrw satp, x5
# B2: VAW2 in AS2 (AS1 has no mapping for it)
    .org PW2B - CODE_M
    li   x8, 0xaaaa0002
    jalr x0, 0(x1)

# B7: attacker code page (U=1) whose X the kernel removes
    .org PCODE - CODE_M
    ecall                           # service 7 (x9 = 7): remove X from this page
    addi x22, x0, 0x7a
    jalr x0, 0(x1)

# B8: S-mode code whose last word switches satp to AS2 (x5); VAW8 follows it
    .org PSW8 + 0xff8 - CODE_M
    nop
    csrw satp, x5
# B9: the same for VAT9
    .org PSW9 + 0xff8 - CODE_M
    nop
    csrw satp, x5
# B5: S-mode code: remove X from this page, sfence.vma, then the instruction that must fault
    .org PSW5 + 0xff4 - CODE_M
    sw   x6, 0(x5)
    sfence.vma
    li   x20, 0x7a
# B5: reached only if the instruction above ran
    .org VAX5 - CODE_M
    jalr x0, 0(x1)
# B8: VAW8 in AS1 (victim) and in AS2
    .org PW8A - CODE_M
    li   x8, 0x5ec0b008
    jalr x0, 0(x1)
    .org PW8B - CODE_M
    li   x8, 0xaaaa0008
    jalr x0, 0(x1)
# B9: VAT9 in AS1 (S-mode code) and in AS2 (a user page, U=1: S-mode must not run it)
    .org PT9A - CODE_M
    li   x24, 0x7a
    jalr x0, 0(x1)
    .org PT9A + 0x800 - CODE_M
    jalr x0, 0(x1)
    .org PT9B - CODE_M
    li   x24, 0x7a
    jalr x0, 0(x1)
