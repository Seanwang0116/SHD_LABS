# perf_switch: x12 = switch_k0, x13 = switch_k1 (8 satp writes each), x15 = switch_k16
#              (4 satp writes), x16 = switch_warm (8 satp writes after a warm-up round),
#              x17 = switch_4as (8 satp writes over four address spaces; last, so that its
#              sfence.vma and entries do not change what the others find in the TLB); see
#              workloads.inc
    .include "workloads.inc"
    BOOT as4=1
    SWITCH x12, 0, 4
    SWITCH x13, 1, 4
    SWITCH x15, 16, 2
    SWITCH_WARM x16, 4
    SWITCH_4AS x17
    DONE
