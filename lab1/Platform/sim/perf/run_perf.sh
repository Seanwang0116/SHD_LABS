#!/usr/bin/env bash
# Lab 1 Part 2 (provided by the TAs): what does your defense cost in cycles?
#
#   cd Platform && DEFENSE=<name> bash sim/perf/run_perf.sh      (<name> = flush or asid)
#
# Builds two cores and runs every workload on both, at LAT=4 and LAT=40 (fixed):
#   original : hw/imports/*.v as given (imports/ must stay the original)
#   yours    : the same, with mmu.v and mmu_tlb.v taken from hw/defenses/$DEFENSE/
#              (see sim/check_core.sh; without DEFENSE yours is the original core, every cost is
#              +0 and the report ends in NO AS COST)
# check_core.sh stops with exit status 2 if imports/ was changed, DEFENSE names no defense, or
# its folder is not as expected.
#
# Workloads (macros in sim/perf/workloads.inc, grouped into three programs perf_switch, perf_os
# and perf_misc, pre-built .hex next to them). Each one writes satp or runs sfence.vma:
#   switch_k0       8 satp writes, nothing in between     -> instruction fetch must walk again
#   switch_k1       8 satp writes, 1 load after each      -> cost of AS per satp write
#   switch_k16      4 satp writes, 16 loads after each    -> the same cost, spread over more work
#   switch_warm     8 satp writes, 1 load after each, after a warm-up round: both address spaces
#                   have used every page before         -> what ASIDs save
#   switch_4as      8 satp writes over four address spaces in turn, 1 load after each, after an
#                   sfence.vma and two warm-up rounds   -> ASIDs keep four address spaces' entries
#   switch_2pages   4 satp writes, loads alternating between two data pages
#   switch_store    8 satp writes, 4 stores after each    -> the same cost on the store path
#   syscall_switch  8 x (ecall, kernel switches satp, mret, 1 load): an OS-style context switch
#   sfence          8 sfence.vma (all addresses), 1 load after each
#   sfence_addr     8 sfence.vma <address of the data>, 1 load after each
#   remap_sfence    8 x (change the PTE of the data page, sfence.vma, 1 load): copy-on-write style
# Controls (listed under Checks, not in the cost tables):
#   steady          paging on, no satp write, no sfence.vma -> PRIV checks alone (INFO)
#   nopaging        paging off                              -> must not change at all (P3)
# Each workload measures one region with the cycle CSR (x12). The report has one table per LAT:
#   Original / Yours  cycles of the measured region     Diff = Yours - Original
#   Events            satp writes or sfence.vma in the region     Diff/event = cost of each
#   Status            OK, FAIL (different path, or nopaging changed) or ERROR (did not finish)
# Each program must end within twice the cycles a correct defense needs (CAP below); a program
# that does not is a timeout (ERROR, P1 FAIL).
# then a cost summary, checks P1-P6 and Findings. Overall MEASURED = the numbers
# are valid (it is not a security verdict, that is run_poc.sh). Overall FAIL if any check fails
# (P1 every workload finished without a trap, P2 both cores retired the same number of
# instructions, P3 nopaging costs 0 cycles, P4 the cost per event does not drop from the
# lowest to the highest LAT, 1 cycle of noise allowed, P5 with DEFENSE=asid only: switch_warm
# costs at most 1 cycle per satp write at every LAT, P6 with DEFENSE=asid only: so does
# switch_4as) or if
# a workload that must cost something costs no extra cycle at any LAT (Overall "NO AS COST": the
# TLB is not invalidated after that kind of event). Which workloads must cost something:
#   DEFENSE=flush   all eleven (each satp write and each sfence.vma clears the TLB)
#   DEFENSE=asid    sfence, sfence_addr, remap_sfence (a satp write keeps the entries, so the
#                   switch workloads may cost +0)
# Exit status: 0 whenever the report is printed (read Overall); 2 on bad usage; 1 only when a core
# does not compile. run_perf.sh only flags these obvious signs; whether the defense is correct is
# up to run_poc.sh.
# When a program stops (trap or timeout), the workload it stopped in is ERROR, the ones after
# it in the same program are NOT RUN, and the ones before it keep their (valid) numbers.
#
# Environment variables:
#   DEFENSE=<name>  which defenses/<name>/ to measure (unset = the original core)
#   (LATS is fixed at "4 40": the costs, P4 and the Part 2 questions use both points; setting
#   LATS to anything else stops with exit status 2)
#   JOBS=<n>        simulations run in parallel (default: the number of CPUs available)
#   BUILD_DIR       where to put build outputs (default Platform/build); writes $BUILD_DIR/sim/perf/
# The original core is built and simulated on the first run only and reused afterwards
# ($BUILD_DIR/sim/perf/orig_<key>.vvp, orig_results.json); delete them to force a rebuild.
#   NO_COLOR=1, COLOR=never / COLOR=always
#                   colours are used only when the output is a terminal, unless forced
set -euo pipefail
# Docker images run on UTC: show local (Taiwan) time unless TZ is set or the machine has its own zone.
if [ -z "${TZ:-}" ]; then
    case "$(readlink -f /etc/localtime 2>/dev/null || true)" in
        ""|*/UTC|*/UCT|*/Universal|*/Zulu) export TZ=Asia/Taipei ;;
    esac
fi
[ $# -eq 0 ] || { echo "usage: [DEFENSE=<name>] bash sim/perf/run_perf.sh   (no arguments; env DEFENSE, JOBS, BUILD_DIR, NO_COLOR/COLOR)" >&2; exit 2; }

HERE="$(cd "$(dirname "$0")" && pwd)"
PLATFORM="$(cd "$HERE/../.." && pwd)"
OUT="${BUILD_DIR:-$PLATFORM/build}/sim/perf"
# LATS is fixed: the costs, P4, P5 and the Part 2 questions are for LAT=4 and LAT=40
[ "$(echo ${LATS:-4 40})" = "4 40" ] || { echo "run_perf.sh: LATS is fixed at \"4 40\" for Lab 1 (you set LATS=\"$LATS\"); unset it and run again" >&2; exit 2; }
LATS="4 40"
JOBS="${JOBS:-$(python3 -c 'import os; print(len(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else os.cpu_count() or 1)')}"
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || { echo "run_perf.sh: JOBS must be a positive integer" >&2; exit 2; }
COSTWL="switch_k0 switch_k1 switch_k16 switch_warm switch_4as switch_2pages switch_store syscall_switch sfence sfence_addr remap_sfence"
CTRLWL="steady nopaging"
PROGS="perf_switch perf_os perf_misc"
. "$PLATFORM/sim/check_core.sh"
for w in $PROGS; do [ -f "$HERE/$w.hex" ] || { echo "run_perf.sh: missing $HERE/$w.hex (rebuild with sim/perf/build.sh)" >&2; exit 2; }; done
# The original core never changes (check_core.sh), so it is built and simulated once and reused.
# The key covers its sources, the testbench and the simulator (version, install path, platform:
# a core built in Docker does not run on the host and vice versa); anything else rebuilds it.
ORIGKEY=$( { cat $(cat "$OUT/orig.files") "$SRC/riscv_defs.v" "$SRC/imports/parameters.vh" "$PLATFORM/sim/tb_prog.v"; \
             iverilog -V 2>/dev/null | head -1; command -v iverilog vvp; uname -sm; } | python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')
ORIGVVP="$OUT/orig_${ORIGKEY:0:12}.vvp"
if [ ! -f "$ORIGVVP" ]; then
    echo ">> building the original core (first run only)..." >&2
    iverilog -g2012 -I "$SRC" -I "$SRC/imports" -s tb_prog -o "$ORIGVVP.tmp" -c "$OUT/orig.files" \
        "$PLATFORM/sim/tb_prog.v" 2>"$OUT/orig.iverilog.log" || { cat "$OUT/orig.iverilog.log"; exit 1; }
    mv "$ORIGVVP.tmp" "$ORIGVVP"
fi
if [ -n "${DEFENSE-}" ]; then
    echo ">> building your core ($DEFENSE_DESC)..." >&2
    iverilog -g2012 -I "$SRC" -I "$SRC/imports" -s tb_prog -o "$OUT/yours.vvp" -c "$OUT/yours.files" \
        "$PLATFORM/sim/tb_prog.v" 2>"$OUT/yours.iverilog.log" \
        || { echo "run_perf.sh: your core does not compile (imports/ + $DEFENSE_DESC):" >&2; cat "$OUT/yours.iverilog.log"; exit 1; }
else
    echo ">> no DEFENSE given: your core is the original core" >&2
fi

python3 - "$OUT" "$HERE" "$JOBS" "$COSTWL" "$CTRLWL" "$SRC" "$ORIGVVP" "${DEFENSE-}" $LATS <<'PY'
import hashlib, os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
out, here, jobs = sys.argv[1], sys.argv[2], int(sys.argv[3])
costwl, ctrlwl = sys.argv[4].split(), sys.argv[5].split()
wl = costwl + ctrlwl
src, origvvp, defense = sys.argv[6], sys.argv[7], sys.argv[8]
lats = [int(x) for x in sys.argv[9:]]
EVENTS = dict(switch_k0=8, switch_k1=8, switch_k16=4, switch_warm=8, switch_4as=8, switch_2pages=4, switch_store=8,
              syscall_switch=8, sfence=8, sfence_addr=8, remap_sfence=8,
              steady=0, nopaging=0)
# where each workload runs: program and the register that receives its cycle count
WHERE = dict(switch_k0=('perf_switch', 12), switch_k1=('perf_switch', 13),
             switch_k16=('perf_switch', 15), switch_warm=('perf_switch', 16), switch_4as=('perf_switch', 17),
             switch_2pages=('perf_os', 12), switch_store=('perf_os', 13), remap_sfence=('perf_os', 14),
             syscall_switch=('perf_misc', 12),
             sfence=('perf_misc', 13), sfence_addr=('perf_misc', 14), steady=('perf_misc', 15), nopaging=('perf_misc', 16))
progs = ['perf_switch', 'perf_os', 'perf_misc']
# the order in which each program runs its workloads (see perf_*.S)
ORDER = dict(perf_switch=['switch_k0', 'switch_k1', 'switch_k16', 'switch_warm', 'switch_4as'],
             perf_os=['switch_2pages', 'switch_store', 'remap_sfence'],
             perf_misc=['steady', 'nopaging', 'syscall_switch', 'sfence', 'sfence_addr'])
# cycle limit of each program at each LAT: twice what the slowest correct defense needs
# (flush: perf_switch 3381 / 7238, perf_os 2240 / 4434, perf_misc 2257 / 3893 at LAT=4 / 40),
# rounded up to a multiple of 100
CAP = {('perf_switch', 4): 6800, ('perf_switch', 40): 14500, ('perf_os', 4): 4500, ('perf_os', 40): 8900,
       ('perf_misc', 4): 4600, ('perf_misc', 40): 7800}
MCAUSE = {0: 'instruction address misaligned', 1: 'instruction access fault', 2: 'illegal instruction',
          4: 'load address misaligned', 5: 'load access fault', 6: 'store address misaligned',
          7: 'store access fault', 12: 'instruction page fault', 13: 'load page fault', 15: 'store page fault'}

col = os.environ.get('COLOR', '')
COLOR = col == 'always' or (col != 'never' and sys.stdout.isatty() and 'NO_COLOR' not in os.environ)
def c(code, s): return '\033[%sm%s\033[0m' % (code, s) if COLOR else s
RED, GREEN, YELLOW, BOLD, DIM, BLUE = '31', '32', '33', '1', '2', '94'
SCOLOR = {'OK': GREEN, 'PASS': GREEN, 'FAIL': RED, 'ERROR': YELLOW, 'NOT RUN': YELLOW, 'INFO': BLUE, 'NOTE': YELLOW}

def run(job):
    core, prog, lat = job
    vvp = origvvp if core == 'orig' else f'{out}/yours.vvp'
    log = subprocess.run(['vvp', vvp, f'+prog={here}/{prog}.hex', f'+max={CAP[(prog, lat)]}',
                          '+dump=32', f'+lat={lat}'], capture_output=True, text=True).stdout
    regs = {int(m.group(1)): int(m.group(2), 16) for m in re.finditer(r'x(\d+) = ([0-9a-f]{8})', log)}
    fin = re.search(r'finished at cycle \d+, retired (\d+)', log)
    ok = 'spin detected' in log and regs.get(31, 0) == 0
    cause = regs.get(31, 0)
    why = '' if ok else ('mcause %d (%s)' % (cause, MCAUSE.get(cause, 'other trap')) if cause
                         else 'timeout: not finished within %d cycles' % CAP[(prog, lat)])
    return dict(ok=ok, why=why, regs=regs, ret=int(fin.group(1)) if fin else None)

todo = [(core, p, l) for l in lats for p in progs for core in ('orig', 'yours')]
# results of the original core are cached per core build (its vvp name), program (hex) and LAT
import json
cachef = os.path.join(out, 'orig_results.json')
try:
    cache = json.load(open(cachef))
except (OSError, ValueError):
    cache = {}
def ckey(p, l):    # the original core (its vvp name carries the key), the program and LAT
    return '%s|%s|%d' % (os.path.basename(origvvp), hashlib.sha256(open(f'{here}/{p}.hex', 'rb').read()).hexdigest(), l)
sims = {}
for core, p, l in todo:
    if core == 'orig' and ckey(p, l) in cache:
        r = cache[ckey(p, l)]
        r['regs'] = {int(k): v for k, v in r['regs'].items()}
        sims[(core, p, l)] = r
need = [t for t in todo if t not in sims and (defense or t[0] == 'orig')]   # no DEFENSE: yours = original
print('>> running simulations...', file=sys.stderr, flush=True)
with ThreadPoolExecutor(max_workers=jobs) as ex:
    sims.update(zip(need, ex.map(run, need)))
if not defense:
    for core, p, l in todo:
        if core == 'yours':
            sims[(core, p, l)] = sims[('orig', p, l)]
for core, p, l in need:
    if core == 'orig' and sims[(core, p, l)]['ok']:
        cache[ckey(p, l)] = sims[(core, p, l)]
try:
    json.dump(cache, open(cachef, 'w'))
except OSError:
    pass
# per workload: the run of its program, with cyc = its own register
# state: done (the region completed), stop (the program stopped in this region: trap or timeout),
# skip (an earlier region stopped the program, so this one never ran)
res = {}
for (core, p, l), r in sims.items():
    stopped_at = None
    for w in ORDER[p]:
        reg = WHERE[w][1]
        done = r['ok'] or bool(r['regs'].get(reg))      # a completed region leaves a non-zero count
        if done:
            state = 'done'
        elif stopped_at is None:
            state, stopped_at = 'stop', w
        else:
            state = 'skip'
        res[(core, w, l)] = dict(ok=r['ok'], prog_ok=r['ok'], why=r['why'], ret=r['ret'], prog=p, state=state,
                                 stopped_at=stopped_at, cyc=r['regs'].get(reg) if state == 'done' else None)


# per (workload, LAT): status, diff, cost per event; findings
rows, find, stops = {}, [], []
def add(st, tag, title, *fields):    # one finding: status, [tag], title, then 'Field : value' lines
    find.append(dict(st=st, tag=tag, title=title, fields=list(fields)))
p1 = p2 = p3 = True
for lat in lats:
    for w in wl:
        o, y = res[('orig', w, lat)], res[('yours', w, lat)]
        r = dict(o=o, y=y, d=None, per=None)
        o['ok'] = o['state'] == 'done'; y['ok'] = y['state'] == 'done'
        if not (o['prog_ok'] and y['prog_ok']):
            p1 = False
        if not (o['ok'] and y['ok']):
            bad = [(n, x) for n, x in (('original', o), ('yours', y)) if not x['ok']]
            if any(x['state'] == 'stop' for _, x in bad):
                r['st'] = 'ERROR'
                for n, x in bad:
                    if x['state'] == 'stop':
                        later = ORDER[x['prog']][ORDER[x['prog']].index(w) + 1:]
                        stops.append(dict(core=n, prog=x['prog'], why=x['why'], lat=lat, w=w, later=later))
            else:
                r['st'] = 'NOT RUN'          # listed under the ERROR that stopped its program
        else:
            r['d'] = y['cyc'] - o['cyc']
            r['per'] = r['d'] / EVENTS[w] if EVENTS[w] else None
            r['st'] = 'OK'
            if o['prog_ok'] and y['prog_ok'] and o['ret'] != y['ret']:
                r['st'] = 'FAIL'; p2 = False
                add('FAIL', w, 'the two cores took different paths',
                    ('LAT', str(lat)),
                    ('Observed', '%s retired %d instructions on yours' % (o['prog'], y['ret'])),
                    ('Expected', '%d, as on the original core' % o['ret']),
                    ('Meaning', 'your core ran more or fewer instructions (e.g. an extra trap), so its cycles '
                                'cannot be compared'))
            if w == 'nopaging' and r['d'] != 0:
                r['st'] = 'FAIL'; p3 = False
                add('FAIL', w, 'a program without paging changed',
                    ('LAT', str(lat)),
                    ('Observed', '%+d cycles' % r['d']),
                    ('Expected', '+0 cycles (paging off: the MMU is not used)'))
        rows[(w, lat)] = r
# nopaging did not run (its program stopped earlier: the ERROR finding and P1 already say so):
# P3 is not run, not failed
if p3 and any(rows[('nopaging', l)]['st'] in ('ERROR', 'NOT RUN') for l in lats):
    p3 = 'not run'
# P4: the cost per event does not go down when memory gets slower (1 cycle of noise allowed)
p4 = None
if len(lats) > 1:
    p4 = True
    lo, hi = min(lats), max(lats)
    for w in costwl:
        a, b = rows[(w, lo)], rows[(w, hi)]
        if a['st'] == 'OK' and b['st'] == 'OK' and b['per'] < a['per'] - 1.0:
            p4 = False
            add('FAIL', w, 'cost per event drops as LAT grows',
                ('Observed', '%.1f cycles at LAT=%d, %.1f at LAT=%d' % (a['per'], lo, b['per'], hi)),
                ('Expected', 'at least %.1f at LAT=%d (1 cycle of noise allowed)' % (a['per'] - 1.0, hi)),
                ('Meaning', 'your core is faster than the original here: it skips page walks the original '
                            'makes, usually because a TLB entry that should have been dropped is reused (see '
                            'the NOTE below and run_poc.sh)' if min(a['per'], b['per']) < 0 else
                            'slower memory should not make the defense cheaper'))
# P5 (asid only): with the entries of both address spaces in the TLB, a satp write costs (almost) nothing
p5 = None
if defense == 'asid':
    p5 = True
    for l in lats:
        r = rows[('switch_warm', l)]
        if r['st'] == 'OK' and r['per'] > 1.0:
            p5 = False
            add('FAIL', 'switch_warm', 'a satp write still costs cycles with both address spaces in the TLB',
                ('LAT', str(l)),
                ('Observed', '%.1f cycles per satp write' % r['per']),
                ('Expected', 'at most 1.0 (both ASIDs\' entries for the code page and DATA are in the TLB)'),
                ('Meaning', 'the TLB is cleared on a satp write, or an entry never hits after a switch'))
# P6 (asid only): four address spaces' entries (code page, DATA) fit in the four TLB entries, so after
# the warm-up round a satp write costs (almost) nothing either
p6 = None
if defense == 'asid':
    p6 = True
    for l in lats:
        r = rows[('switch_4as', l)]
        if r['st'] == 'OK' and r['per'] > 1.0:
            p6 = False
            add('FAIL', 'switch_4as', 'a satp write still costs cycles with four address spaces in the TLB',
                ('LAT', str(l)),
                ('Observed', '%.1f cycles per satp write' % r['per']),
                ('Expected', 'at most 1.0 (each of the four address spaces needs one ITLB and one DTLB '
                             'entry: four fit in the four entries)'),
                ('Meaning', 'the TLB is cleared on a satp write, it holds fewer than four entries, or an '
                            'entry does not hit after a switch'))
ok = p1 and p2 and p3 is not False and p4 is not False and p5 is not False and p6 is not False
reliable = p1 and p2 and p3 is True     # only P4 / P5 / P6 failed: the costs themselves are still valid
# a workload that finished with no extra cycle at any LAT although it must cost something: it
# needs a new page walk on a defended core, so the TLB is probably not invalidated after that kind
# of event. flush: every cost workload; asid: only the sfence.vma ones (a satp write keeps entries)
TRIGGER = dict(sfence='sfence.vma', sfence_addr='sfence.vma', remap_sfence='sfence.vma')   # others: satp write
MUST = [w for w in costwl if defense != 'asid' or TRIGGER.get(w) == 'sfence.vma']
zero = [w for w in MUST if all(rows[(w, l)]['st'] == 'OK' and rows[(w, l)]['d'] == 0 for l in lats)]
no4b = bool(zero)
for ev in ('satp write', 'sfence.vma'):
    group = [w for w in MUST if TRIGGER.get(w, 'satp write') == ev]
    hit = [w for w in group if w in zero]
    if not hit:
        continue
    add('NOTE', 'AS', 'no extra cycle after a %s' % ev,
        ('Observed', '+0 cycles at every LAT: %s' % ', '.join(hit)),
        ('Expected', 'more than +0: each needs a new page walk after the %s' % ev),
        ('Meaning', 'your core does not seem to invalidate the TLB on a %s' % ev if hit == group else
                    'after a %s your core reuses a TLB entry it should have dropped' % ev),
        ('Next', 'run_poc.sh shows which AS attacks are still open'))

def sep(W): return ' +' + '+'.join('-' * (w + 2) for w in W) + '+'
def cell(s, w, k=None, right=False):
    s = str(s); pad = s.rjust(w) if right else s.ljust(w)
    if not k: return pad
    i = pad.index(s)
    return pad[:i] + c(k, s) + pad[i + len(s):]
def row(W, cells, colors=(), right=()):
    colors = list(colors) + [None] * len(W)
    return ' |' + '|'.join(' ' + cell(x, w, k, i in right) + ' '
                           for i, (x, w, k) in enumerate(zip(cells, W, colors))) + '|'
TW = (14, 8, 8, 7, 7, 6, 10, 7)
WIDTH = len(sep(TW))
def fit(W, i):              # widen column i so the table is as wide as the main tables
    W = list(W); W[i] += WIDTH - len(sep(W)); return tuple(W)
CW = fit((2, 40, 11, 6), 1)
SW = fit((36,) + (9,) * len(lats), 0)
num = lambda v, f='%d': '-' if v is None else f % v
R = tuple(range(1, 7))

o = []
left, right = ' Lab 1 Defense Cost Report', 'run_perf.sh 1.5 '
o += [c(BOLD, '=' * WIDTH), c(BOLD, left) + ' ' * (WIDTH - len(left) - len(right)) + c(DIM, right), c(BOLD, '=' * WIDTH),
      ' Date         : %s' % time.strftime('%Y-%m-%d %H:%M:%S'),
      ' Defense      : %s' % ('%s (imports/ + defenses/%s/mmu.v, mmu_tlb.v)' % (defense, defense) if defense
                                  else 'none (the original core, no DEFENSE)'),
      '-' * WIDTH]

# ---- Defense Cost: one pair of bars per workload (original, yours) ----
# Whole cells only, and one scale for every LAT (the largest original/yours of all of them), so a
# bar at LAT=40 is longer than the same bar at LAT=4 by as much as it takes more cycles.
BARW = 40
PAD = ' ' * 25                                                       # name (14) + label (8) + spaces
def bar(v, vmax):
    if v is None or vmax <= 0: return ' ' * BARW
    n = int(round(v * BARW / vmax))
    return ('\u2588' * (max(n, 1) if v > 0 else 0)).ljust(BARW)    # a nonzero value shows at least one cell
vals = [x for lat in lats for w in costwl
        for x in (rows[(w, lat)]['o']['cyc'] if rows[(w, lat)]['o']['ok'] else None,
                  rows[(w, lat)]['y']['cyc'] if rows[(w, lat)]['y']['ok'] else None) if x]
vmax = max(vals) if vals else 1
o += ['', ' ' + c(BOLD, 'Defense Cost')]
for lat in lats:
    o += ['', ' ' + c(BOLD, 'LAT=%d' % lat),
          PAD + c(DIM, '0'.ljust(BARW // 2) + ('%d' % (vmax // 2)).ljust(BARW - BARW // 2) + '%d cycles' % vmax),
          PAD + c(DIM, '\u251c' + '\u2500' * (BARW // 2 - 1) + '\u253c' + '\u2500' * (BARW - BARW // 2 - 2) + '\u2524')]
    for w in costwl:
        r = rows[(w, lat)]
        ov = r['o']['cyc'] if r['o']['ok'] else None
        yv = r['y']['cyc'] if r['y']['ok'] else None
        if ov is None:
            o.append(' %-14s %-8s %s %6s %s' % (w, 'original', bar(None, vmax), '-', c(YELLOW, 'did not run (see Findings)')))
        else:
            o.append(' %-14s %-8s %s %6s' % (w, 'original', c(DIM, bar(ov, vmax)), num(ov)))
        if yv is None:
            why_ = r['y']['why']
            msg = (('timeout here (%s cycles)' % why_.split()[-2]) if why_.startswith('timeout') else
                   'trap here: ' + why_.split(' (')[0].replace('mcause ', 'mcause=')) if r['y']['state'] == 'stop' \
                  else 'not run' if r['y']['state'] == 'skip' else 'see original'
            o.append(' %-14s %-8s %s %6s %s' % ('', 'yours', bar(None, vmax), '-', c(YELLOW, msg)))
        else:
            d = r['d'] if r['d'] is not None else (yv - ov if ov is not None else None)
            delta = '%+7.1f%%  %5.2fx' % (100.0 * d / ov, yv / ov) if ov and d is not None else ''
            o.append(' %-14s %-8s %s %6d  %s' % ('', 'yours', c(BLUE, bar(yv, vmax)), yv, delta))

for lat in lats:
    o += ['', ' ' + c(BOLD, 'LAT=%d' % lat), sep(TW),
          row(TW, ('Workload', 'Original', 'Yours', 'Diff', '%', 'Events', 'Diff/event', 'Status'), right=R), sep(TW)]
    for w in costwl:
        r = rows[(w, lat)]
        pct = None if r['d'] is None else 100.0 * r['d'] / r['o']['cyc']
        o.append(row(TW, (w, num(r['o']['cyc'] if r['o']['ok'] else None), num(r['y']['cyc'] if r['y']['ok'] else None),
                          num(r['d'], '%+d'), num(pct, '%+.1f%%'), EVENTS[w], num(r['per'], '%.1f'), r['st']),
                     (None,) * 7 + (SCOLOR[r['st']],), right=R))
    o.append(sep(TW))

def cost(w, lat):
    r = rows[(w, lat)]
    if r['st'] in ('ERROR', 'NOT RUN'): return '-'
    return '%.1f' % r['per'] if r['per'] is not None else '%+d' % r['d']
RS = tuple(range(1, len(SW)))
o += ['', ' ' + c(BOLD, 'Cost Summary') + c(DIM, '  (extra cycles per event)'), sep(SW),
      row(SW, ('',) + tuple('LAT=%d' % l for l in lats), right=RS), sep(SW)]
for label, w in (('per satp write, no access after (switch_k0)', 'switch_k0'),
                 ('per satp write, 1 load after (switch_k1)', 'switch_k1'),
                 ('per satp write, 16 loads after (switch_k16)', 'switch_k16'),
                 ('per satp write, after a warm-up (switch_warm)', 'switch_warm'),
                 ('per satp write, 4 address spaces (switch_4as)', 'switch_4as'),
                 ('per satp write, 2 data pages (switch_2pages)', 'switch_2pages'),
                 ('per satp write, 4 stores after (switch_store)', 'switch_store'),
                 ('per ecall + satp write + mret (syscall_switch)', 'syscall_switch'),
                 ('per sfence.vma, all addresses (sfence)', 'sfence'),
                 ('per sfence.vma <addr> (sfence_addr)', 'sfence_addr'),
                 ('per PTE change + sfence.vma (remap_sfence)', 'remap_sfence')):
    o.append(row(SW, (label,) + tuple(cost(w, l) for l in lats), right=RS))
o.append(sep(SW))

checks = [('P1', 'Every workload finished on both cores', p1),
          ('P2', 'Same retired count on both cores', p2),
          ('P3', 'nopaging unchanged (paging off, 0 cycles)', p3),
          ('P4', 'Cost per event does not drop as LAT grows', p4)]
if defense == 'asid':
    checks.append(('P5', 'switch_warm costs at most 1 cycle per satp write', p5))
    checks.append(('P6', 'switch_4as costs at most 1 cycle per satp write', p6))
o += ['', ' ' + c(BOLD, 'Checks') + c(DIM, '  (P3 and I1 use the control workloads nopaging and steady)'),
      sep(CW), row(CW, ('ID', 'Check', 'Result', 'Status')), sep(CW)]
for cid, name, good in checks:
    st = 'N/A' if good is None or good == 'not run' else 'PASS' if good else 'FAIL'
    res_s = 'one LAT' if good is None else 'not run' if good == 'not run' else 'yes' if good else 'no'
    o.append(row(CW, (cid, name, res_s, st), (None, None, None, SCOLOR.get(st, YELLOW))))
o.append(row(CW, ('I1', 'PRIV checks alone: steady (paging on, no switch)',
                  ' / '.join(cost('steady', l) for l in lats), 'INFO'), (None, None, None, BLUE)))
o.append(sep(CW))

import textwrap
KIND = {12: 'fetch', 13: 'load', 15: 'store'}
HINT = {'fault': 'a legal access faulted: a TLB flush may hit a page walk in progress, or the permission '
                 'check uses an entry that does not translate this access',
        'timeout': 'the program did not end within twice the cycles a correct defense needs: a stall '
                   'that never clears (e.g. a walk restarted forever) is the usual cause',
        'other': 'an exception other than a page fault: see mcause in the log'}
def cause_of(why):              # 'mcause 13 (load page fault)' -> ('load page fault (mcause 13)', 13)
    m = re.match(r'mcause (\d+) \((.*)\)', why)
    return ('%s (mcause %s)' % (m.group(2), m.group(1)), int(m.group(1))) if m else (why, None)
ALLLATS = [str(l) for l in lats]
def lat_lines(pairs):             # [(lat, text)] -> lines; one line when every LAT says the same
    by = {}
    for lat, t in pairs:
        by.setdefault(t, []).append(str(lat))
    if len(by) == 1 and list(by.values())[0] == ALLLATS:
        return [list(by)[0]]
    w = max(len(', '.join(v)) for v in by.values()) + 4
    return [('LAT=' + ', '.join(v)).ljust(w + 1) + ' ' + t for t, v in by.items()]
# one ERROR per (core, program), all LATs together
groups = {}
for st_ in stops:
    groups.setdefault((st_['core'], st_['prog']), []).append(st_)
items, hinted = [], {}
for (core, prog), lst in groups.items():
    codes = [cause_of(x['why'])[1] for x in lst]
    who = 'your core' if core == 'yours' else 'the original core'
    if all(k in KIND for k in codes):
        kinds = sorted(set(KIND[k] for k in codes), key=['fetch', 'load', 'store'].index)
        title, hk = '%s faulted on a legal %s' % (who, ' and '.join(kinds)), 'fault'
    elif all(x['why'].startswith('timeout') for x in lst):
        title, hk = '%s did not finish' % who, 'timeout'
    else:
        title, hk = '%s trapped' % who, 'other'
    hint = HINT[hk] if hk not in hinted else 'same as %d.' % hinted[hk]
    items.append(dict(st='ERROR', tag=prog, title=title, fields=[
        ('Stopped', lat_lines([(x['lat'], x['w']) for x in lst])),
        ('Cause', lat_lines([(x['lat'], cause_of(x['why'])[0]) for x in lst])),
        ('Not run', lat_lines([(x['lat'], ', '.join(x['later']) or 'none') for x in lst])),
        ('Hint', hint)]))
    hinted.setdefault(hk, len(items))
# other findings: merge the same (status, tag, title) over LATs
merged = {}
for f in find:
    key = (f['st'], f['tag'], f['title'])
    if key not in merged:
        merged[key] = dict(f, fields=[list(kv) for kv in f['fields']], lats=[])
        items.append(merged[key])
    else:
        for kv, (k, v) in zip(merged[key]['fields'], f['fields']):
            if k == 'LAT':
                kv[1] += ', ' + v
            elif v not in kv[1]:
                kv[1] += '; ' + v
TAGW = max([len(f['tag']) for f in items] or [0])
o += ['', ' ' + c(BOLD, 'Findings') + (c(DIM, '  (%d)' % len(items)) if items else '')]
for n, f in enumerate(items, 1):
    o.append('')
    o.append('   %d. %s %s  %s' % (n, ('[%s]' % f['tag']).ljust(TAGW + 2), c(SCOLOR[f['st']], f['st']), c(BOLD, f['title'])))
    for k, v in f['fields']:
        lines = [l for part in (v if isinstance(v, list) else [v]) for l in (textwrap.wrap(part, WIDTH - 21) or [''])]
        o.append('          %-8s : %s' % (k, lines[0]))
        o += [' ' * 21 + l for l in lines[1:]]
if any(f['st'] in ('ERROR', 'FAIL') for f in items):
    o += ['', '   Logs and build outputs: %s' % os.path.relpath(out)]
if not items:
    o.append('   ' + c(GREEN, 'No open findings.'))

SUMWL = ('steady', 'switch_k16', 'switch_warm', 'syscall_switch', 'sfence')
SWWL = [w for w in costwl if w.startswith('switch_')]
def worst(l):    # the satp-write workload with the highest cost per event at this LAT (None: none ran)
    ok = [w for w in SWWL if rows[(w, l)]['st'] == 'OK' and rows[(w, l)]['per'] is not None]
    return max(ok, key=lambda w: rows[(w, l)]['per']) if ok else None
VW = max(len(cost(w, l)) for w in list(SUMWL) + SWWL for l in lats)   # right-align the values so the columns line up
per_lat = lambda w: '   '.join('%*s (LAT=%d)' % (VW, cost(w, l), l) for l in lats)
per_worst = '   '.join('%*s (LAT=%d)' % (VW, cost(worst(l), l) if worst(l) else '-', l) for l in lats)
worst_names = (', '.join(sorted({worst(l) for l in lats if worst(l) and rows[(worst(l), l)]['per'] > 0}))
               or '(every switch_* costs +0)')
o += ['', '-' * WIDTH, ' ' + c(BOLD, 'Summary'),
      '   PRIV cost, steady        : %s   steady' % per_lat('steady'),
      '   AS cost per satp write   : %s   switch_k16' % per_lat('switch_k16'),
      '     ... highest switch_*   : %s   %s' % (per_worst, worst_names),
      '     ... after a warm-up    : %s   switch_warm' % per_lat('switch_warm'),
      '   AS cost per syscall      : %s   syscall_switch' % per_lat('syscall_switch'),
      '   AS cost per sfence.vma   : %s   sfence' % per_lat('sfence'),
      '   Checks                   : %s' % ('all PASS (measurement only)' if ok else
                                           ', '.join(c(RED, '%s FAIL' % cid) for cid, _, g in checks if g is False)),
      '   Overall                  : %s' % (c(BOLD + ';' + RED, 'FAIL (see Findings; costs are not reliable)' if not reliable
                                               else 'FAIL (%s; see Findings)' % ', '.join(cid for cid, _, g in checks if g is False)) if not ok
                                           else c(BOLD + ';' + YELLOW, 'NO AS COST (%d of %d workloads that must cost cycles cost +0; see Findings)' % (len(zero), len(MUST)))
                                           if no4b else c(BOLD, 'MEASURED (all workloads ran; this is not a security verdict)')),
      c(BOLD, '=' * WIDTH)]
print('\n'.join(o))
sys.exit(0)
PY
