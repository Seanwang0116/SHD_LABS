#!/usr/bin/env bash
# Run an arbitrary small program on the CPU in RTL simulation (no board).
#   bash sim/run_prog.sh <program.hex> [done_pc_hex] [max_cycles]
# The .hex uses @<word-index> addressing where index = (phys - 0x60000000) >> 2
# Prints final integer registers + cycles.
#
# The core is built from hw/imports/*.v, so any RTL change you
# make there takes effect on the next run.
#
# Environment variables:
#   LAT=<n>  memory refill/writeback latency in cycles (default 12, see tb_prog.v)
set -euo pipefail
# iverilog warnings go to $OUT/*.iverilog.log; they are printed only if compilation fails.

[ -n "${1:-}" ] || { echo "usage: bash sim/run_prog.sh <program.hex> [done_pc] [max_cycles]   (or: make sim-run PROG=<program.hex>)" >&2; exit 2; }
PROG=$1
DONE="${2:-}"
MAX="${3:-2000000}"
[ -f "$PROG" ] || { echo "$(basename "$0"): no such program file: $PROG (check the name; the programs are in sim/programs/)" >&2; exit 2; }

PLATFORM="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$PLATFORM/hw"
OUT="${BUILD_DIR:-$PLATFORM/build}/sim"
mkdir -p "$OUT"

IMP=$(ls "$SRC"/imports/*.v)
iverilog -g2012 -I "$SRC" -I "$SRC/imports" -s tb_prog -o "$OUT/run.vvp" \
    -c <(echo "$IMP") "$PLATFORM/sim/tb_prog.v" \
    2>"$OUT/run.iverilog.log" || { cat "$OUT/run.iverilog.log"; exit 1; }

ARGS="+prog=$PROG +max=$MAX +dump=16"
[ -n "$DONE" ] && ARGS="$ARGS +done=$DONE"
[ -n "${LAT:-}" ] && ARGS="$ARGS +lat=$LAT"
echo ">> [RUN] prog=$PROG${LAT:+  lat=$LAT}"
LOG=$(vvp "$OUT/run.vvp" $ARGS)
echo "$LOG" | awk -f "$PLATFORM/sim/regs.awk"   # registers as a grid, hex + decimal
if [ -n "$DONE" ] && ! grep -q 'reached done PC' <<<"$LOG"; then
    echo ">> NOTE: the instruction at PC $DONE never completed; the run ended without reaching it (see the [TB] line above)" >&2
    exit 0
fi
