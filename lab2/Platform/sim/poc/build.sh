#!/usr/bin/env bash
# Assemble the Lab 2 attack programs (provided by the TAs) into hex for tb_prog.v:
# leak_btb (5A), xasid_btb (5B), bpd_train (5C), xpriv_btb (5D), lab2_func.
# Lab1_attack_priv.hex and Lab1_attack_as.hex are copies of lab1/Platform/sim/poc/ (built there);
# alu.hex and btb_call (sim/gen_btb.py, made by run_poc.sh) are not built here.
#
#   bash sim/poc/build.sh            rebuild the shipped .hex and .done files here
#   bash sim/poc/build.sh --check    check the shipped .hex and .done files match the .S
#
# Needs a RISC-V toolchain (in the Docker image):
#   docker compose run --rm sim bash sim/poc/build.sh --check
# run_poc.sh and run_keys.sh only read the shipped files, so they do not need the toolchain.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
case "${1:-}" in "") CHECK=0 ;; --check) CHECK=1 ;; *) echo "usage: bash sim/poc/build.sh [--check]" >&2; exit 2 ;; esac
[ $# -le 1 ] || { echo "usage: bash sim/poc/build.sh [--check]" >&2; exit 2; }
PREFIX=""
for p in riscv-none-elf- riscv64-unknown-elf-; do command -v "${p}gcc" >/dev/null && { PREFIX=$p; break; }; done
[ -n "$PREFIX" ] || { echo "build.sh: no RISC-V toolchain; run it in Docker:" >&2
                      echo "  docker compose run --rm sim bash sim/poc/build.sh ${*}" >&2; exit 2; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
build () {  # build <name>: <name>.S -> <name>.hex, and the address of its "done" label -> <name>.done
    local name=$1
    "${PREFIX}gcc" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles \
        -Wa,-I"$HERE" -Wa,-I"$HERE/.." -T "$HERE/../prog.ld" -o "$TMP/$name.elf" "$HERE/$name.S"
    "${PREFIX}objcopy" -O verilog --verilog-data-width=4 --change-addresses=-0x60000000 \
        "$TMP/$name.elf" "$TMP/$name.hex"
    "${PREFIX}nm" "$TMP/$name.elf" | awk '$3 == "done" { print $1 }' > "$TMP/$name.done"
}
NAMES="leak_btb xasid_btb bpd_train xpriv_btb lab2_func"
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
