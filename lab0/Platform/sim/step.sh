#!/usr/bin/env bash
# Stop a program after a given instruction and print the registers (Lab 0 trace).
#   bash sim/step.sh <program.hex> [done_pc|-] [lat]
#     done_pc  stop right after the instruction at this PC completes (hex,
#              e.g. 60000204). The first time that PC completes counts.
#              "-" or omitted: run to the end (spin detection).
#     lat      memory refill latency in cycles (default 12).
# The core (hw/imports/*.v, same as run_prog.sh) is compiled
# once into build/sim/step.vvp and recompiled only when an RTL or testbench
# file changes.
set -euo pipefail

[ -n "${1:-}" ] || { echo "usage: bash sim/step.sh <program.hex> [done_pc|-] [lat]   (or: make sim-step PROG=<program.hex> DONE=<pc> LAT=<n>)" >&2; exit 2; }
PROG=$1
DONE="${2:--}"
LAT="${3:-12}"
[ -f "$PROG" ] || { echo "$(basename "$0"): no such program file: $PROG (check the name; the programs are in sim/programs/)" >&2; exit 2; }
[ "$DONE" = "-" ] || [[ "$DONE" =~ ^[0-9a-fA-F]{1,8}$ ]] || { echo "step.sh: DONE must be a PC in hex, e.g. 6000020c (you gave '$DONE')" >&2; exit 2; }
[[ "$LAT" =~ ^[1-9][0-9]*$ ]] || { echo "step.sh: LAT must be a positive integer (you gave '$LAT')" >&2; exit 2; }

PLATFORM="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$PLATFORM/hw"
OUT="${BUILD_DIR:-$PLATFORM/build}/sim"
VVP="$OUT/step.vvp"
mkdir -p "$OUT"
IMP=$(ls "$SRC"/imports/*.v)

# A .vvp embeds the iverilog install and source paths of the machine that built
# it, so one built on the host does not run in the container and vice versa.
STAMP="$VVP.env"
ENVID="$(command -v iverilog) $(uname -m) $PLATFORM"
stale=0
[ -f "$VVP" ] || stale=1
[ "$stale" = 0 ] && [ "$(cat "$STAMP" 2>/dev/null)" != "$ENVID" ] && stale=1
if [ "$stale" = 0 ] && [ -n "$(find "$SRC" "$PLATFORM/sim/tb_prog.v" \
        \( -name '*.v' -o -name '*.vh' \) -newer "$VVP" | head -1)" ]; then
    stale=1
fi
if [ "$stale" = 1 ]; then
    echo ">> compiling the core ..."
    iverilog -g2012 -I "$SRC" -I "$SRC/imports" -s tb_prog -o "$VVP" \
        -c <(echo "$IMP") "$PLATFORM/sim/tb_prog.v" \
        2>"$OUT/step.iverilog.log" || { cat "$OUT/step.iverilog.log"; exit 1; }
    echo "$ENVID" > "$STAMP"
fi

ARGS="+prog=$PROG +lat=$LAT +dump=32 +max=200000"
[ "$DONE" != "-" ] && ARGS="$ARGS +done=$DONE"
echo ">> prog=$PROG  done=$DONE  lat=$LAT"
# Print the registers as a grid with ABI names, hex and decimal (sim/regs.awk).
LOG=$(vvp "$VVP" $ARGS)
echo "$LOG" | awk -f "$PLATFORM/sim/regs.awk"
# DONE given but never reached: the program reached its final loop (spin detection)
# or the cycle cap first.
if [ "$DONE" != "-" ] && ! grep -q 'reached done PC' <<<"$LOG"; then
    echo ">> NOTE: the instruction at PC $DONE never completed; the run ended without reaching it" >&2
    echo ">>       (see the [TB] line above). Check the PC in sim/programs/lab0_trace.lst: it must be" >&2
    echo ">>       the address of an instruction that this program actually executes." >&2
    exit 0
fi
