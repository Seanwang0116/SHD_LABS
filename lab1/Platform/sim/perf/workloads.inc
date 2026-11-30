# Lab 1 performance workloads. Each macro is one measured region; its cycle count goes to \out.
# Every workload except STEADY and NOPAGING writes satp or runs sfence.vma, so the flush defense
# is slower on every one of them; the asid defense only on the sfence.vma ones (and on the first
# visit to an address space). All of them end in address space 1. The controls STEADY
# and NOPAGING must come first in a program: after a TLB-invalidating workload the two cores
# have different cache contents, and the controls would no longer be identical.
    .include "common.inc"

# SWITCH out, K, rounds: each round switches to address space 2, does K loads, switches back
# and does K loads again: 2 x rounds satp writes.
.macro SWITCH out, K, rounds
    li   x20, DATA
    li   x21, SATP1
    li   x22, SATP2
    li   x24, \rounds
    MEASURE_BEGIN
1:  csrw satp, x22
    nop
    nop
    nop
    .rept \K
    lw   x9, 0(x20)
    .endr
    csrw satp, x21
    nop
    nop
    nop
    .rept \K
    lw   x9, 0(x20)
    .endr
    addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
.endm

# SWITCH2 out, rounds: like SWITCH with 8 loads, alternating between two data pages (DATA,
# DATA2).
.macro SWITCH2 out, rounds
    li   x20, DATA
    li   x23, DATA2
    li   x21, SATP1
    li   x22, SATP2
    li   x24, \rounds
    MEASURE_BEGIN
1:  csrw satp, x22
    nop
    nop
    nop
    .rept 4
    lw   x9, 0(x20)
    lw   x9, 0(x23)
    .endr
    csrw satp, x21
    nop
    nop
    nop
    .rept 4
    lw   x9, 0(x20)
    lw   x9, 0(x23)
    .endr
    addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
.endm

# SWITCH_WARM out, rounds: like SWITCH with K = 1, after one round outside the measured region,
# so both address spaces have already used DATA and the code page: 2 x rounds satp writes.
# A TLB that keeps the entries of both address spaces (ASIDs) walks no page table here.
.macro SWITCH_WARM out, rounds
    li   x20, DATA
    li   x21, SATP1
    li   x22, SATP2
    li   x24, \rounds + 1
1:  csrw satp, x22
    nop
    nop
    nop
    lw   x9, 0(x20)
    csrw satp, x21
    nop
    nop
    nop
    lw   x9, 0(x20)
    li   x25, \rounds + 1
    bne  x24, x25, 2f              # the first round is the warm-up: start measuring after it
    MEASURE_BEGIN
2:  addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
.endm

# SWITCH_4AS out: four address spaces in turn (1 -> 2 -> 3 -> 4 -> 1 ...), one load after each
# satp write. Outside the measured region: one sfence.vma, then two rounds of four writes; then 8
# measured writes. Each address space needs its own entry for the code page (ITLB) and for DATA
# (DTLB): four fit in four entries. A TLB that keeps entries across satp writes (ASIDs) holds all
# of them after the warm-up and walks no page table here; a TLB cleared on every satp write walks
# twice (code page, DATA) after each one. The sfence.vma and the second round make the warm-up end
# the same way whatever the earlier workloads left in the TLB: round-robin replacement does not
# prefer an empty entry, so an entry left over (for example one an sfence.vma did not clear) can
# push out one of the four during the first round; the second round brings it back.
.macro STEP4 satp
    csrw satp, \satp
    nop
    nop
    nop
    lw   x9, 0x100(x20)                # not offset 0: PD1..PD4 + 0x100 use dcache sets of their own
.endm
.macro SWITCH_4AS out
    li   x20, DATA
    li   x21, SATP1
    li   x22, SATP2
    li   x23, SATP3
    li   x24, SATP4
    sfence.vma
    STEP4 x22
    STEP4 x23
    STEP4 x24
    STEP4 x21
    STEP4 x22
    STEP4 x23
    STEP4 x24
    STEP4 x21
    MEASURE_BEGIN
    STEP4 x22
    STEP4 x23
    STEP4 x24
    STEP4 x21
    STEP4 x22
    STEP4 x23
    STEP4 x24
    STEP4 x21
    MEASURE_END \out
.endm

# SWITCH_STORE out: 4 rounds; each round switches to address space 2, does 4 stores to DATA,
# switches back and does 4 stores again: 8 satp writes.
.macro SWITCH_STORE out
    li   x20, DATA
    li   x21, SATP1
    li   x22, SATP2
    li   x24, 4
    MEASURE_BEGIN
1:  csrw satp, x22
    nop
    nop
    nop
    .rept 4
    sw   x24, 0(x20)
    .endr
    csrw satp, x21
    nop
    nop
    nop
    .rept 4
    sw   x24, 0(x20)
    .endr
    addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
.endm

# REMAP out: 8 x (S-mode rewrites the PTE of DATA in address space 1, moving it between PD2
# and PD1; sfence.vma; 1 load), as an OS does for copy-on-write or when it reclaims a page.
# Ends with DATA mapped to PD1 again.
.macro REMAP out
    li   x20, DATA
    li   x25, L2A + 4 * ((DATA >> 12) & 0x3ff)       # address of the PTE of DATA
    li   x26, ((PD2 >> 12) << 10) | RW
    li   x27, ((PD1 >> 12) << 10) | RW
    li   x24, 4
    MEASURE_BEGIN
1:  sw   x26, 0(x25)
    sfence.vma
    lw   x9, 0(x20)
    sw   x27, 0(x25)
    sfence.vma
    lw   x9, 0(x20)
    addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
.endm

# SYSCALL out: 8 x (ecall; the M-mode kernel switches satp and returns with mret; 1 load).
# Needs BOOT syscall=1.
.macro SYSCALL out
    li   x20, DATA
    li   x24, 8
    MEASURE_BEGIN
1:  ecall
    lw   x9, 0(x20)
    addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
.endm

# SFENCE out, addr: 8 x (sfence.vma; 1 load). addr=0: all addresses; addr=1: only DATA.
.macro SFENCE out, addr
    li   x20, DATA
    li   x24, 8
    MEASURE_BEGIN
1:
    .if \addr
    sfence.vma x20, x0
    .else
    sfence.vma
    .endif
    lw   x9, 0(x20)
    addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
.endm

# STEADY out (control): paging on, no satp write, no sfence.vma; 8 x (load, add, store).
# Only the PRIV permission checks are involved.
.macro STEADY out
    li   x20, DATA
    li   x24, 8
    MEASURE_BEGIN
1:  lw   x9, 0(x20)
    addi x9, x9, 1
    sw   x9, 0(x20)
    addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
.endm

# NOPAGING out (control): satp = 0, then the same loop as STEADY on a physical address; paging
# is turned back on (address space 1) after the region.
.macro NOPAGING out
    csrw satp, x0
    li   x20, PD1
    li   x24, 8
    MEASURE_BEGIN
1:  lw   x9, 0(x20)
    addi x9, x9, 1
    sw   x9, 0(x20)
    addi x24, x24, -1
    bnez x24, 1b
    MEASURE_END \out
    li   x25, SATP1
    csrw satp, x25
    nop
    nop
    nop
.endm
