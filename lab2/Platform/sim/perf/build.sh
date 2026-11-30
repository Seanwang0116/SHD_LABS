#!/usr/bin/env bash
# Assemble the Lab 2 performance workloads (provided by the TAs) into hex for tb_prog.v:
# bpd_lib, bpd_switch, fork_cold, shared_big, many_asid, user_kernel, few_asid (the shared
# library is perf_lib.inc). btb_call, bpd_all and bpd_half come from sim/gen_btb.py, which
# run_perf.sh runs itself.
#
#   bash sim/perf/build.sh            rebuild the shipped .hex and .done files here
#   bash sim/perf/build.sh --check    check the shipped .hex and .done files match the .S
#
# Needs a RISC-V toolchain (in the Docker image):
#   docker compose run --rm sim bash sim/perf/build.sh --check
# run_perf.sh only reads the shipped files, so it does not need the toolchain.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
case "${1:-}" in "") CHECK=0 ;; --check) CHECK=1 ;; *) echo "usage: bash sim/perf/build.sh [--check]" >&2; exit 2 ;; esac
[ $# -le 1 ] || { echo "usage: bash sim/perf/build.sh [--check]" >&2; exit 2; }
PREFIX=""
for p in riscv-none-elf- riscv64-unknown-elf-; do command -v "${p}gcc" >/dev/null && { PREFIX=$p; break; }; done
[ -n "$PREFIX" ] || { echo "build.sh: no RISC-V toolchain; run it in Docker:" >&2
                      echo "  docker compose run --rm sim bash sim/perf/build.sh ${*}" >&2; exit 2; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
build () {  # build <name>: <name>.S -> <name>.hex, and the address of its "done" label -> <name>.done
    local name=$1
    "${PREFIX}gcc" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles \
        -Wa,-I"$HERE" -Wa,-I"$HERE/.." -T "$HERE/../prog.ld" -o "$TMP/$name.elf" "$HERE/$name.S"
    "${PREFIX}objcopy" -O verilog --verilog-data-width=4 --change-addresses=-0x60000000 \
        "$TMP/$name.elf" "$TMP/$name.hex"
    "${PREFIX}nm" "$TMP/$name.elf" | awk '$3 == "done" { print $1 }' > "$TMP/$name.done"
}
NAMES="bpd_lib bpd_switch fork_cold shared_big many_asid user_kernel few_asid"
for n in $NAMES; do build "$n"; done
if [ $CHECK -eq 1 ]; then
    bad=0
    for n in $NAMES; do
        if cmp -s "$TMP/$n.hex" "$HERE/$n.hex" && cmp -s "$TMP/$n.done" "$HERE/$n.done"; then echo "$n: OK"
        else echo "$n: DIFFERENT from the .S (rebuild with build.sh)"; bad=1; fi
    done
    exit $bad
fi
for n in $NAMES; do cp "$TMP/$n.hex" "$TMP/$n.done" "$HERE/"; done
echo "built $NAMES -> $HERE"
