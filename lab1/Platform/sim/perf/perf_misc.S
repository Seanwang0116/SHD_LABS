# perf_misc: x15 = steady, x16 = nopaging (controls, first: both cores start identical),
#            x12 = syscall_switch, x13 = sfence, x14 = sfence_addr (8 events each); see workloads.inc
    .include "workloads.inc"
    BOOT syscall=1
    STEADY x15
    NOPAGING x16
    SYSCALL x12
    SFENCE x13, 0
    SFENCE x14, 1
    DONE
