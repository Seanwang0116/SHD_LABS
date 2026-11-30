#!/usr/bin/env bash
# Lab 2 Part 3 (provided by the TAs): what does your defense cost in cycles?
#
#   cd Platform && DEFENSE=<name> bash sim/perf/run_perf.sh
#
# Two cores, every workload at LAT=4 and LAT=40 (fixed):
#   original : the original core (hw/imports/), the insecure BTB
#   yours    : imports/ with the files of defenses/$DEFENSE/ in their place (see
#              check_core.sh; unset = the original core again)
# You cannot change imports/ (check_core.sh stops if you do), so the original core gives the
# same numbers for everyone: they come from the FIXED table below and only your core is
# simulated.
#
# Every workload (except few_asid, below) is built so that a working defense of its kind MUST
# make it slower than the original core (each one is a situation in which the original BTB
# shares or keeps a prediction that the defense takes away). Programs: sim/perf/
# (the .S files, and sim/gen_btb.py; perf_lib.inc is the shared 12-function "library", 25 JALRs).
#
# A JALR the BTB does not predict costs a 2-cycle redirect, whatever the memory latency.
# Some returns in the workloads are the last word of an I-cache line whose next line is
# never executed (cold code, pushed out of the I-cache before each timed run): without a
# prediction the core fetches that line first and waits for memory, so those returns
# cost about LAT more cycles. That is why the cost is larger at LAT=40 than at LAT=4.
#
#   DEFENSE=csr: what turning prediction off costs where the program asks for it
#     bpd_all      gen_btb.py       100 indirect calls, sbtbcfg.BPD = 1 for the whole program
#     bpd_half     gen_btb.py       100 x (a normal call, then a call with BPD = 1 around it)
#     bpd_lib      bpd_lib.S        a 12-call routine run 24 times, BPD = 1 around each run
#     bpd_switch   bpd_switch.S     two processes take turns; the OS sets BPD for one of them
#   DEFENSE=tag and DEFENSE=random (the same five): what keeping contexts apart costs
#     fork_cold    fork_cold.S      24 new processes (new ASIDs) run code their parent ran
#     shared_big   shared_big.S     two processes (ASID 1, 2) take turns using a shared library
#     many_asid    many_asid.S      12 processes take turns, each calling 2 shared functions
#     user_kernel  user_kernel.S    user mode and the kernel (M-mode) call the same functions
#     few_asid     few_asid.S       INFO (not judged): 2 processes take turns, each calling 2
#                                   shared functions. Both fit in 32 entries, so it shows the
#                                   structure: a direct-mapped BTB (tag) still evicts the other
#                                   process's copy on every switch; a 4-way one with a mask per
#                                   context (random) keeps both (cost about 0). About 0 here
#                                   only means "kept apart" when the other four cost something.
#   unset: all nine on the original core (every cost is 0)
# Each workload is one number: x12, the cycles of the timed part only (no eviction run,
# address-space switch or ecall inside the timer; the .S programs have no CSR write in it
# either). btb_call (500 calls, no BPD; cycles of the whole program) always runs too, for
# check P3.
#
# The report has bar charts (one scale for both LATs, whole cells), one table per LAT (Diff = Yours - Original, Diff/event = the
# cost of each call, run or turn), a cost summary, checks and Findings, like Lab 1
# sim/perf/run_perf.sh. Checks: P1 every program finished on your core, P2 nothing trapped
# in the .S programs (x31 = mepc is still 0), P3 btb_call within 1% of the original core at
# every LAT (with BPD = 0 and one address space a defense must keep the prediction gain).
# Overall: MEASURED when P1-P3 pass and every judged workload (all but few_asid) is more than
# 1% slower than on the original core at both LATs (the numbers are valid; it is not a security verdict);
# FAIL when a check fails; DEFENSE=csr: NO BPD EFFECT when bpd_all is not more than 1% slower
# than on the original core (the BTB still predicts with BPD = 1); NO COST when some workload is not more
# than 1% slower than the original core (Findings name it).
# Exit status: 0 whenever the report is printed (read Overall); 2 on bad usage. run_perf.sh
# does not judge whether 5A-5D are blocked: that is run_poc.sh.
#
# Environment variables:
#   DEFENSE=<name>  which defenses/<name>/ to test (unset = the original core)
#   (LATS is fixed at "4 40": the FIXED table and the Part 3 questions use both points;
#   setting LATS to anything else stops with exit status 2)
#   JOBS=<n>        simulations run in parallel (default: the number of CPUs available)
#   BUILD_DIR       where to put build outputs (default Platform/build); this script
#                   writes only to $BUILD_DIR/sim/perf/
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
# LATS is fixed: the FIXED table (original core) has LAT=4 and LAT=40 only
[ "$(echo ${LATS:-4 40})" = "4 40" ] || { echo "run_perf.sh: LATS is fixed at \"4 40\" for Lab 2 (you set LATS=\"$LATS\"); unset it and run again" >&2; exit 2; }
LATS="4 40"
JOBS="${JOBS:-$(python3 -c 'import os; print(len(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else os.cpu_count() or 1)')}"
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || { echo "run_perf.sh: JOBS must be a positive integer" >&2; exit 2; }
. "$HERE/../check_core.sh"

python3 "$HERE/../gen_btb.py" "$OUT" >/dev/null     # btb_call, bpd_all, bpd_half -> $OUT (not sim/)
for p in bpd_lib bpd_switch fork_cold shared_big many_asid user_kernel few_asid; do
    cp "$HERE/$p.hex" "$HERE/$p.done" "$OUT/" \
        || { echo "run_perf.sh: missing sim/perf/$p.* (it comes with the lab)" >&2; exit 2; }
done

echo ">> building your core ($DEFENSE_DESC)..."
build_core yours "$OUT/yours.files"

python3 - "$OUT" "$JOBS" "${DEFENSE-}" $LATS <<'PY'
import os, re, subprocess, sys, textwrap, time
from concurrent.futures import ThreadPoolExecutor
out, jobs, defense = sys.argv[1], int(sys.argv[2]), sys.argv[3]
KEY = '9e3779b9'   # +btb_key for every run (only the randomized BTB reads it; run_keys.sh tries 16 keys)
lats = [int(x) for x in sys.argv[4:]]
# workload -> (program, events, what one event is, description: not printed, for the reader of this file)
CSR_WL = [('bpd_all',     'bpd_all',         100,  'call',           '100 indirect calls, BPD = 1 for the whole program'),
          ('bpd_half',    'bpd_half',        100,  'protected call', '100 x (normal call + call with BPD = 1 around it)'),
          ('bpd_lib',     'bpd_lib',         24,   'routine run',    'a 12-call routine, 24 runs, BPD = 1 around each run'),
          ('bpd_switch',  'bpd_switch',      12,   'turn of A',      'A and B take turns (12 each); BPD = 1 while A runs')]
ISO_WL = [('fork_cold',   'fork_cold',       24,   'new process',    '24 new processes (ASID 2..25) run code their parent ran'),
          ('shared_big',  'shared_big',      24,   'turn',           'ASID 1 and 2 take turns (12 each), 12 shared functions'),
          ('many_asid',   'many_asid',       24,   'turn',           '12 ASIDs take turns (24 turns), 2 shared functions each'),
          ('user_kernel', 'user_kernel',     24,   'library run',    'user mode and M-mode call the same 12 functions (12 + 12)'),
          ('few_asid',    'few_asid',        24,   'turn',           'INFO: ASID 1 and 2 take turns (24 turns), 2 shared functions each')]
INFO_WL = ('few_asid',)        # shown for comparison (tag vs random), never NO COST
WL ={'csr': CSR_WL, 'tag': ISO_WL, 'random': ISO_WL}.get(defense, CSR_WL + ISO_WL)
WHOLE = ('btb_call',)          # value = cycles of the whole program (the others: x12)
PROGS = ['btb_call'] + [w[1] for w in WL]
# Measured on the original core (imports/). A TA who changes imports/ must measure these again:
# run with DEFENSE unset and copy the Yours column (or the cycles / x12 of build/sim/perf/*.log).
FIXED = {
    4:  {'btb_call': 6040, 'bpd_all': 800, 'bpd_half': 1800, 'bpd_lib': 3168, 'bpd_switch': 3216,
         'fork_cold': 3216, 'shared_big': 3216, 'many_asid': 720, 'user_kernel': 3216, 'few_asid': 720},
    40: {'btb_call': 6148, 'bpd_all': 800, 'bpd_half': 1800, 'bpd_lib': 3168, 'bpd_switch': 3216,
         'fork_cold': 3216, 'shared_big': 3216, 'many_asid': 720, 'user_kernel': 3216, 'few_asid': 720},
}

def run(job):   # -> dict(ok, val, why)
    prog, lat = job
    done = open(f'{out}/{prog}.done').read().strip()
    log = subprocess.run(['vvp', f'{out}/yours.vvp', f'+prog={out}/{prog}.hex', f'+done={done}', '+max=400000',
                          '+dump=32', f'+lat={lat}', f'+btb_key={KEY}'], capture_output=True, text=True).stdout
    open(f'{out}/yours.{prog}.lat{lat}.log', 'w').write(log)
    if 'TIMEOUT' in log or 'reached done PC' not in log:
        tpc = re.search(r'TIMEOUT at cycle \d+ \(pc=([0-9a-f]+)\)', log)
        return dict(ok=False, val=None, why='did not finish within 400000 cycles' + (' (last pc %s)' % tpc.group(1) if tpc else ''))
    if prog in WHOLE:
        return dict(ok=True, val=int(re.search(r'finished at cycle (\d+)', log).group(1)), why='')
    regs = {int(m.group(1)): int(m.group(2), 16) for m in re.finditer(r'x(\d+) = ([0-9a-f]{8})', log)}
    return dict(ok=True, val=regs.get(12, 0), why='' if regs.get(31, 0) == 0 else 'trapped at mepc (x31) %08x' % regs[31])

todo = [(prog, lat) for lat in lats for prog in PROGS]
print('>> running simulations...', flush=True)
with ThreadPoolExecutor(max_workers=jobs) as ex:
    RES = dict(zip(todo, ex.map(run, todo)))

def nz(x, nd):                  # x, or 0.0 when it would print as -0.00 / +0.00
    return 0.0 if round(x, nd) == 0 else x
def pct_of(yours, orig):
    return None if yours is None else 100.0 * (yours - orig) / orig
rows = {}
for lat in lats:
    for w, prog, ev, unit, desc in [('btb_call', 'btb_call', 500, 'call', '')] + WL:
        res = RES[(prog, lat)]
        r = dict(orig=FIXED[lat][prog], why=res['why'])
        r['yours'] = res['val'] if res['ok'] and not res['why'] else None
        r['d'] = None if r['yours'] is None else r['yours'] - r['orig']
        r['per'] = None if r['d'] is None else nz(r['d'] / ev, 2)
        r['pct'] = pct_of(r['yours'], r['orig'])
        r['slower'] = r['pct'] is not None and r['pct'] > 1.0
        r['st'] = ('ERROR' if r['yours'] is None else 'INFO' if w in INFO_WL
                   else 'OK' if r['slower'] or not defense else 'NO COST')
        rows[(w, lat)] = r

# ---- checks
p1 = all(RES[(p, l)]['ok'] for p in PROGS for l in lats)
p2 = all(not RES[(p, l)]['why'] for p in PROGS for l in lats if RES[(p, l)]['ok'])
p3 = all(rows[('btb_call', l)]['pct'] is not None and abs(rows[('btb_call', l)]['pct']) <= 1.0 for l in lats)
ok = p1 and p2 and p3
nobpd = defense == 'csr' and ok and not any(rows[('bpd_all', l)]['slower'] for l in lats)
nocost = [w[0] for w in WL if any(rows[(w[0], l)]['st'] == 'NO COST' for l in lats)] if defense and ok else []

# ---- findings
find = []
def add(st, tag, title, *fields):
    find.append(dict(st=st, tag=tag, title=title, fields=list(fields)))
for prog in PROGS:
    bad = [(l, RES[(prog, l)]['why']) for l in lats if RES[(prog, l)]['why']]
    if bad:
        add('ERROR', prog, 'your core %s' % ('trapped' if 'trapped' in bad[0][1] else 'did not finish'),
            ('Where', '; '.join('LAT=%d: %s' % b for b in bad)),
            ('Not run', 'the workload from %s has no numbers at those LATs' % prog),
            ('Next', 'run_poc.sh shows which program breaks and why (Findings, Integrity Checks)'))
if not all(rows[('btb_call', l)]['pct'] is None or abs(rows[('btb_call', l)]['pct']) <= 1.0 for l in lats):
    add('FAIL', 'btb_call', 'prediction gain changed with BPD = 0',
        ('Observed', ', '.join('LAT=%d: %+.1f%%' % (l, rows[('btb_call', l)]['pct']) for l in lats if rows[('btb_call', l)]['pct'] is not None)),
        ('Expected', 'within 1% of the original core: a defense must not cost anything in one address space'),
        ('Meaning', 'your BTB predicts less (or differently) even when nothing asks it to'),
        ('Next', 'check that the BTB predicts and trains as before whenever BPD = 0' if defense == 'csr' else
                 'check that the BTB still predicts within one context (same priv and ASID)' +
                 ('; the key comes from +btb_key' if defense == 'random' else '')))
if nobpd:
    add('NOTE', 'bpd_all', 'BPD = 1 does not slow your core',
        ('Observed', ', '.join('LAT=%d: %+.1f%% vs the original core' % (l, rows[('bpd_all', l)]['pct']) for l in lats)),
        ('Expected', 'much slower (about +150% at LAT=4, +600% at LAT=40): with BPD = 1 the BTB neither predicts nor trains'),
        ('Meaning', 'sbtbcfg.BPD does not seem to reach the BTB (or the CSR write is ignored)'),
        ('Next', 'run_poc.sh 5A shows whether sbtbcfg reads back 1 (bpd=1)'))
WHY = {'bpd_all': 'BPD = 1 should turn the prediction of every call off',
       'bpd_half': 'BPD = 1 around a call should turn its prediction off',
       'bpd_lib': 'BPD = 1 around the routine should turn all its 25 predictions off',
       'bpd_switch': 'BPD = 1 while A runs should turn the predictions of A off',
       'fork_cold': 'a new ASID must not use the entries its parent (another ASID) trained',
       'shared_big': 'ASID 1 and ASID 2 must not share entries, and 50 entries do not fit in 32',
       'many_asid': '12 ASIDs must not share entries, and 60 entries do not fit in 32',
       'user_kernel': 'U-mode and M-mode (same ASID) must not share entries: the context needs priv'}
def next_step(w):
    if w.startswith('bpd_'):
        return 'run_poc.sh 5A / 5C show whether BPD reaches the BTB (no prediction, no training)'
    if w == 'user_kernel':
        return 'run_poc.sh 5D (same ASID, other privilege level) shows whether priv is part of the context'
    return 'run_poc.sh 5B (other ASID) shows whether the ASID is part of the context'
for w in nocost:
    if nobpd and w == 'bpd_all':
        continue
    add('NOTE', w, 'your core is not slower than the original core',
        ('Observed', ', '.join('LAT=%d: %d (original %d, %+.1f%%)' % (l, rows[(w, l)]['yours'], rows[(w, l)]['orig'], rows[(w, l)]['pct'])
                               for l in lats)),
        ('Expected', 'more than 1%% slower: %s' % WHY[w]),
        ('Meaning', 'your BTB still keeps (or shares) the predictions this defense must take away'),
        ('Next', next_step(w)))

# ---- report (same layout as Lab 1 sim/perf/run_perf.sh)
col = os.environ.get('COLOR', '')
COLOR = col == 'always' or (col != 'never' and sys.stdout.isatty() and 'NO_COLOR' not in os.environ)
def c(code, s): return '\033[%sm%s\033[0m' % (code, s) if COLOR else s
RED, GREEN, YELLOW, BLUE, BOLD, DIM = '31', '32', '33', '34', '1', '2'
SCOLOR = {'OK': GREEN, 'PASS': GREEN, 'FAIL': RED, 'ERROR': YELLOW, 'INFO': BLUE, 'NOTE': YELLOW, 'NO COST': YELLOW}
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
TW = (15, 8, 7, 7, 7, 6, 10, 7)
WIDTH = len(sep(TW))
def fit(W, i):              # widen column i so the table is as wide as the main tables
    W = list(W); W[i] += WIDTH - len(sep(W)); return tuple(W)
CW = fit((2, 40, 15, 6), 1)
SW = fit((36,) + (9,) * len(lats), 0)
num = lambda v, f='%d': '-' if v is None else f % v
R = tuple(range(1, 7))
mine = [os.path.basename(l.strip()) for l in open(f'{out}/yours.files') if '/defenses/' in l.replace(os.sep, '/')]
def defense_lines(text, width):  # ' Defense      : ...', wrapped at ', ' (continuation lines indented 16)
    out, cur = [], ''
    for part in text.split(', '):
        cand = cur + ', ' + part if cur else part
        if cur and 16 + len(cand) + 1 > width:
            out.append(cur + ','); cur = part
        else:
            cur = cand
    out.append(cur)
    return [' Defense      : ' + out[0]] + [' ' * 16 + l for l in out[1:]]

o = []
left, right = ' Lab 2 Defense Cost Report', 'run_perf.sh 2.7 '
o += [c(BOLD, '=' * WIDTH), c(BOLD, left) + ' ' * (WIDTH - len(left) - len(right)) + c(DIM, right), c(BOLD, '=' * WIDTH),
      ' Date         : %s' % time.strftime('%Y-%m-%d %H:%M:%S')] + \
     defense_lines('%s (imports/ + defenses/%s/%s)' % (defense, defense, ', '.join(mine)) if defense
                   else 'none (the original core, no DEFENSE)', WIDTH) + [
      ' Key          : +btb_key=%s (fixed; run_keys.sh tries 16 keys)' % KEY,
      '-' * WIDTH]

# ---- Defense Cost: two bars per workload (original, yours), ONE scale for both LATs, so a cost
# that grows with LAT shows as a longer bar at LAT=40; whole cells only (every cell the same) ----
BARW = 40
PAD = ' ' * 26                                                       # name (15) + label (8) + spaces
def bar(v, vmax):
    if v is None or vmax <= 0: return ' ' * BARW
    n = int(round(v * BARW / vmax))
    return ('█' * (max(n, 1) if v > 0 else 0)).ljust(BARW)          # a non-zero value gets at least 1 cell
o += ['', ' ' + c(BOLD, 'Defense Cost')]
vmax = max([v for lat in lats for w in WL for v in (rows[(w[0], lat)]['orig'], rows[(w[0], lat)]['yours']) if v] or [1])
for lat in lats:
    o += ['', ' ' + c(BOLD, 'LAT=%d' % lat),
          PAD + c(DIM, '0'.ljust(BARW // 2) + ('%d' % (vmax // 2)).ljust(BARW - BARW // 2) + '%d cycles' % vmax),
          PAD + c(DIM, '├' + '─' * (BARW // 2 - 1) + '┼' + '─' * (BARW - BARW // 2 - 2) + '┤')]
    for w, prog, ev, unit, desc in WL:
        r = rows[(w, lat)]
        o += [' %-15s %-8s %s %6d' % (w, 'original', c(DIM, bar(r['orig'], vmax)), r['orig'])]
        if r['yours'] is None:
            o.append(' %-15s %-8s %s %6s %s' % ('', 'yours', bar(None, vmax), '-', c(YELLOW, 'did not finish (see Findings)')))
        else:
            delta = '%+7.1f%%  %5.2fx' % (nz(r['pct'], 1), r['yours'] / r['orig'])
            o.append(' %-15s %-8s %s %6d  %s' % ('', 'yours', c(BLUE, bar(r['yours'], vmax)), r['yours'],
                                                 c(YELLOW, delta) if r['st'] == 'NO COST' else delta))

for lat in lats:
    o += ['', ' ' + c(BOLD, 'LAT=%d' % lat), sep(TW),
          row(TW, ('Workload', 'Original', 'Yours', 'Diff', '%', 'Events', 'Diff/event', 'Status'), right=R), sep(TW)]
    for w, prog, ev, unit, desc in WL:
        r = rows[(w, lat)]
        o.append(row(TW, (w, num(r['orig']), num(r['yours']), num(r['d'], '%+d'),
                          num(None if r['pct'] is None else nz(r['pct'], 1), '%+.1f%%'), ev,
                          num(r['per'], '%+.2f'), r['st']),
                     (None,) * 7 + (SCOLOR[r['st']],), right=R))
    o.append(sep(TW))
if defense and ok and any(w[0] in INFO_WL for w in WL):
    if nocost:
        o += [' few_asid is %s (not judged). About 0 here does NOT mean the contexts are kept apart:' % c(BLUE, 'INFO'),
              ' the workloads named in Findings are not slower than the original core.']
    else:
        o += [' few_asid is %s (not judged; compare DEFENSE=tag and DEFENSE=random): about 0 = both' % c(BLUE, 'INFO'),
              ' processes keep their entries in the BTB; a cost = they evict each other (direct-mapped).']

def cost(w, lat):
    r = rows[(w, lat)]
    return '-' if r['per'] is None else '%+.2f' % r['per']
RS = tuple(range(1, len(SW)))
o += ['', ' ' + c(BOLD, 'Cost Summary') + c(DIM, '  (extra cycles per event)'), sep(SW),
      row(SW, ('',) + tuple('LAT=%d' % l for l in lats), right=RS), sep(SW)]
for w, prog, ev, unit, desc in WL:
    o.append(row(SW, ('per %s (%s)%s' % (unit, w, ' [INFO]' if w in INFO_WL else ''),) + tuple(cost(w, l) for l in lats),
                 right=RS))
o.append(sep(SW))

checks = [('P1', 'Every program finished on your core', p1),
          ('P2', 'No trap in the .S workloads (x31)', p2),
          ('P3', 'btb_call within 1% of the original (BPD = 0)', p3)]
o += ['', ' ' + c(BOLD, 'Checks'), sep(CW), row(CW, ('ID', 'Check', 'Result', 'Status')), sep(CW)]
for cid, name, good in checks:
    st = 'PASS' if good else 'FAIL'
    o.append(row(CW, (cid, name, 'yes' if good else 'no', st), (None, None, None, SCOLOR[st])))
o.append(sep(CW))

TAGW = max([len(f['tag']) for f in find] or [0])
o += ['', ' ' + c(BOLD, 'Findings') + (c(DIM, '  (%d)' % len(find)) if find else '')]
for n, f in enumerate(find, 1):
    o.append('')
    o.append('   %d. %s %s  %s' % (n, ('[%s]' % f['tag']).ljust(TAGW + 2), c(SCOLOR[f['st']], f['st']), c(BOLD, f['title'])))
    for k, v in f['fields']:
        lines = textwrap.wrap(v, WIDTH - 21) or ['']
        o.append('          %-8s : %s' % (k, lines[0]))
        o += [' ' * 21 + l for l in lines[1:]]
if any(f['st'] in ('ERROR', 'FAIL') for f in find):
    o += ['', '   Logs and build outputs: %s' % os.path.relpath(out)]
if not find:
    o.append('   ' + c(GREEN, 'No open findings.'))

VW = max(len(cost(w[0], l)) for w in WL for l in lats)
NW = max(len(w[0]) for w in WL) + 6
if not ok:
    overall = c(BOLD + ';' + RED, 'FAIL (see Findings; costs are not reliable)' if not (p1 and p2)
                else 'FAIL (btb_call changed with BPD = 0; see Findings)')
elif nobpd:
    overall = c(BOLD + ';' + YELLOW, 'NO BPD EFFECT (bpd_all is not slower than the original core; see Findings)')
elif nocost:
    overall = c(BOLD + ';' + YELLOW, 'NO COST (%s not slower than the original core; see Findings)' % ', '.join(nocost))
else:
    overall = c(BOLD, 'MEASURED (all workloads ran; this is not a security verdict)')
o += ['', '-' * WIDTH, ' ' + c(BOLD, 'Summary')]
for w, prog, ev, unit, desc in WL:
    o.append('   %-*s: %s%s' % (NW, 'Cost, ' + w, '   '.join('%*s (LAT=%d)' % (VW, cost(w, l), l) for l in lats),
                                '  ' + c(BLUE, 'INFO') if w in INFO_WL else ''))
o += ['   %-*s: %s' % (NW, 'Checks', 'all PASS (measurement only)' if ok else
                     ', '.join(c(RED, '%s FAIL' % cid) for cid, _, g in checks if not g)),
      '   %-*s: %s' % (NW, 'Overall', overall),
      c(BOLD, '=' * WIDTH)]
print('\n'.join(o))
sys.exit(0)
PY
