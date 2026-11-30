#!/usr/bin/env bash
# Assemble the Lab 1 performance programs (provided by the TAs) into hex for tb_prog.v:
# perf_switch, perf_os, perf_misc (the workloads themselves are macros in workloads.inc).
#
#   bash sim/perf/build.sh            rebuild the shipped .hex files here
#   bash sim/perf/build.sh --check    check the shipped .hex files match the .S
#
# Needs a RISC-V toolchain (in the Docker image):
#   docker compose run --rm sim bash sim/perf/build.sh --check
# run_perf.sh only reads the shipped .hex files, so it does not need the toolchain.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
case "${1:-}" in "") CHECK=0 ;; --check) CHECK=1 ;; *) echo "usage: bash sim/perf/build.sh [--check]" >&2; exit 2 ;; esac
[ $# -le 1 ] || { echo "usage: bash sim/perf/build.sh [--check]" >&2; exit 2; }
PREFIX=""
for p in riscv-none-elf- riscv64-unknown-elf-; do command -v "${p}gcc" >/dev/null && { PREFIX=$p; break; }; done
[ -n "$PREFIX" ] || { echo "build.sh: no RISC-V toolchain; run it in Docker:" >&2
                      echo "  docker compose run --rm sim bash sim/perf/build.sh ${*}" >&2; exit 2; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
build () {  # build <name> <source.S> [flags...]
    local name=$1 src=$2; shift 2
    "${PREFIX}gcc" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -Wa,-I"$HERE" -Wl,-Ttext=0x60000000 \
        "$@" -o "$TMP/$name.elf" "$HERE/$src"
    "${PREFIX}objcopy" -O verilog --verilog-data-width=4 --change-addresses=-0x60000000 \
        "$TMP/$name.elf" "$TMP/$name.hex"
}
NAMES="perf_switch perf_os perf_misc"
for n in $NAMES; do build "$n" "$n.S"; done
if [ $CHECK -eq 1 ]; then
    bad=0
    for n in $NAMES; do
        if cmp -s "$TMP/$n.hex" "$HERE/$n.hex"; then echo "$n: OK"; else echo "$n: DIFFERENT from the .S (rebuild with build.sh)"; bad=1; fi
    done
    exit $bad
fi
for n in $NAMES; do cp "$TMP/$n.hex" "$HERE/"; done
echo "built $NAMES -> $HERE"
