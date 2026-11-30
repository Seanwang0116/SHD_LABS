# Shared definitions for the Lab 2 standard programs (the attacks, lab2_func.S and the run_perf.sh workloads).
# The hex files next to these sources are pre-built; the scripts read them directly.

        .option norelax         # keep every lui/addi pair: no instruction may move

        .equ BASE,      0x60000000
        .equ CSR_CYCLE, 0xC00   # cycle (readable from S-mode)
        .equ CSR_SATP,  0x180
        .equ PTE_V, 1
        .equ PTE_R, 2
        .equ PTE_X, 8

# LI2 rd, value -- ALWAYS two instructions (lui + addi), even for small values.
# The assembler own "li" would emit one instruction for small values, which moves
# every later PC and therefore every BTB index the measurements depend on.
        .macro LI2 rd, val
        lui     \rd, %hi(\val)
        addi    \rd, \rd, %lo(\val)
        .endm

# SETSATP reg -- switch address space: write satp, then 3 nops (see the handout, Section 2.3). A satp
# write does not flush the pipeline: the nops keep the next jalr from being looked up in the BTB
# with the old context.
        .macro SETSATP reg
        csrrw   x0, CSR_SATP, \reg
        nop
        nop
        nop
        .endm

# M-mode boot: install the trap handler, optionally a first satp, then mret into
# S-mode at s_entry (placed at BASE+0x80 by the program). If anything traps, the
# handler records mepc in x31 and spins, so the program never reaches "done".
        .macro BOOT_TO_S satp_val=none
        .globl  _start
_start:
        LI2     x5, m_handler
        csrrw   x0, 0x305, x5           # mtvec = m_handler
        .ifnc \satp_val, none
        LI2     x5, \satp_val
        SETSATP x5                      # satp = first address space (fetch s_entry)
        .endif
        LI2     x5, 0x800
        csrrw   x0, 0x300, x5           # mstatus.MPP = S
        LI2     x5, s_entry
        csrrw   x0, 0x341, x5           # mepc = s_entry
        mret
m_handler:
        csrr    x31, 0x341              # x31 = mepc
        j       .
        .endm

# PTE word for a page at physical address phys with the given flags (Sv32).
        .macro PTE phys, flags
        .word   (((\phys) >> 12) << 10) | (\flags)
        .endm

# Two address spaces (used by xasid_btb.S and the run_perf.sh workloads). Both identity-map the
# one 4 KiB code page at BASE; they differ only in ASID and page-table root.
        .equ ROOT_A, 0x60100000
        .equ LEAF_A, 0x60101000
        .equ ROOT_B, 0x60108000
        .equ LEAF_B, 0x60109000
        .equ SATP_A, (1 << 31) | (1 << 22) | (ROOT_A >> 12)    # Sv32, ASID 1
        .equ SATP_B, (1 << 31) | (2 << 22) | (ROOT_B >> 12)    # Sv32, ASID 2

        .macro PAGE_TABLES
        .section .pt_root_a, "a"
        PTE     LEAF_A, PTE_V                   # root A -> leaf A
        .section .pt_leaf_a, "a"
        PTE     BASE, PTE_V | PTE_R | PTE_X     # leaf A: code page, R+X
        .section .pt_root_b, "a"
        PTE     LEAF_B, PTE_V
        .section .pt_leaf_b, "a"
        PTE     BASE, PTE_V | PTE_R | PTE_X
        .text
        .endm
