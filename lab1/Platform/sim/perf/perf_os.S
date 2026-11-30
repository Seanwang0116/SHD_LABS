# perf_os: x12 = switch_2pages (4 satp writes), x13 = switch_store (8 satp writes),
#          x14 = remap_sfence (8 PTE changes + sfence.vma); see workloads.inc
    .include "workloads.inc"
    BOOT
    SWITCH2 x12, 2
    SWITCH_STORE x13
    REMAP x14
    DONE
