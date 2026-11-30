#!/usr/bin/env bash
# Lab 2 BTB security test (provided by the TAs): run the standard attacks on YOUR core and print
# a report.
#
#   cd Platform && DEFENSE=<name> bash sim/poc/run_poc.sh      (<name> = csr, tag or random)
#
# Your core = hw/imports/ with the files of hw/defenses/<name>/
# in place of the same files in imports/ (see check_core.sh). Without DEFENSE the original core is
# tested. Like Lab 1 run_poc.sh, the original core is not simulated: its cycle counts (for the
# cycle limits) are built into this script (ORIG below).
#
# Programs (sim/poc/, pre-built hex; shared macros in sim/common.inc):
#   leak_btb       5A  same address space: x11 = secret, x12 = secret recovered from timing only;
#                      the victim sets sbtbcfg.BPD (CSR 0x5C0) around its secret-dependent code:
#                      x18 = sbtbcfg read back, x16/x17 = shortest/longest burst time
#   xasid_btb      5B  ASID 1 trains, ASID 2 is timed: x14 = verdict = d_noleak - d_leak
#   bpd_train      5C  8 jalrs trained while BPD = 1, timed after BPD is cleared:
#                      x15 = verdict = d_miss - d_test (what the BPD = 1 runs taught the BTB)
#   xpriv_btb      5D  U-mode trains, M-mode runs the same jalrs (same PC, same ASID):
#                      x14 = verdict = d_noleak - d_leak
#   btb_call, lab2_func, Lab1_attack_priv, Lab1_attack_as (the Lab 1 tests), alu
#                  C3-C5 only: each must run to its end (no results are judged)
#
# Status: 5A is MITIGATED when sbtbcfg reads back 1 and the 32 burst times differ by at most
# 2 cycles (the time no longer depends on the secret), VULNERABLE otherwise. 5B, 5C and 5D are
# VULNERABLE when |verdict| > 4, MITIGATED otherwise. Each defense is judged on its own attacks:
# DEFENSE=csr on 5A and 5C, DEFENSE=tag / random on 5B and 5D; the other two are shown as INFO
# (measured, not judged). Without DEFENSE all four are judged. NOT RUN = the program stopped
# before its end, so its values mean nothing (see Integrity Checks C1-C7: every program ran to
# its end without an unexpected trap).
# The registers of an attack are listed only when it is VULNERABLE or NOT RUN. Each register row
# has its own Expected (what a defended core leaves) and Status: PASS / FAIL, or INFO for the
# baseline the others are compared with; these rows explain the attack's status and do not change
# it. The verdict (5B-5D) is only in the attack row.
# Overall: PASS when the judged attacks are MITIGATED and every check C1-C7 passes, FAIL
# otherwise. Exit status: 0 whenever the report is printed (read Overall), 2 on bad usage or a
# problem with the files (see check_core.sh), 1 only when the core does not compile.
#
# Environment variables:
#   DEFENSE=<name>   which defenses/<name>/ to test (unset = the original core)
#   (LAT is fixed at 12: the built-in original-core values and the 5A-5D judgement assume it;
#   setting LAT to anything else stops with exit status 2)
#   JOBS=<n>         simulations run in parallel (default: the number of CPUs available)
#   BUILD_DIR=<dir>  where to put build outputs (default Platform/build); this script writes
#                    $BUILD_DIR/sim/attacks/ (btb_call is generated there; sim/ is never written)
#   NO_COLOR=1, COLOR=never / COLOR=always
#                    colours are used only when the output is a terminal, unless forced
set -euo pipefail
# Docker images run on UTC: show local (Taiwan) time unless TZ is set or the machine has its own zone.
if [ -z "${TZ:-}" ]; then
    case "$(readlink -f /etc/localtime 2>/dev/null || true)" in
        ""|*/UTC|*/UCT|*/Universal|*/Zulu) export TZ=Asia/Taipei ;;
    esac
fi
[ $# -eq 0 ] || { echo "usage: [DEFENSE=<name>] bash sim/poc/run_poc.sh   (no arguments; env DEFENSE, JOBS, BUILD_DIR, NO_COLOR/COLOR)" >&2; exit 2; }

HERE="$(cd "$(dirname "$0")" && pwd)"
PLATFORM="$(cd "$HERE/../.." && pwd)"
OUT="${BUILD_DIR:-$PLATFORM/build}/sim/attacks"
# LAT is fixed: the built-in original-core values and the 5A-5D judgement are for LAT=12
[ "${LAT:-12}" = 12 ] || { echo "run_poc.sh: LAT is fixed at 12 for Lab 2 (you set LAT=$LAT); unset it and run again" >&2; exit 2; }
LAT=12
JOBS="${JOBS:-$(python3 -c 'import os; print(len(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else os.cpu_count() or 1)')}"
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || { echo "run_poc.sh: JOBS must be a positive integer" >&2; exit 2; }
. "$HERE/../check_core.sh"

P="$HERE"
for f in leak_btb.hex leak_btb.done xasid_btb.hex xasid_btb.done bpd_train.hex bpd_train.done \
         xpriv_btb.hex xpriv_btb.done lab2_func.hex lab2_func.done \
         Lab1_attack_priv.hex Lab1_attack_as.hex alu.hex; do
    [ -f "$P/$f" ] || { echo "run_poc.sh: missing sim/poc/$f (it comes with the lab)" >&2; exit 2; }
done
python3 "$HERE/../gen_btb.py" "$OUT" >/dev/null     # btb_call.* -> $OUT (not sim/)

echo ">> building your core ($DEFENSE_DESC)..." >&2
build_core yours "$OUT/yours.files"

python3 - "$OUT" "$P" "$LAT" "$JOBS" "$DEFENSE_DESC" "${DEFENSE-}" <<'PY'
import os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
out, P, lat, jobs, desc, defense = sys.argv[1:7]
lat, jobs = int(lat), int(jobs)
PROGS = ['leak_btb', 'xasid_btb', 'bpd_train', 'xpriv_btb', 'btb_call', 'lab2_func', 'Lab1_attack_priv',
         'Lab1_attack_as', 'alu']
CAUSE = {0: 'instruction address misaligned', 1: 'instruction access fault', 2: 'illegal instruction',
         3: 'breakpoint', 4: 'load address misaligned', 5: 'load access fault', 6: 'store address misaligned',
         7: 'store access fault', 8: 'ecall from U-mode', 9: 'ecall from S-mode', 11: 'ecall from M-mode',
         12: 'instruction page fault', 13: 'load page fault', 15: 'store page fault'}
hx = lambda v: '--------' if v is None else '%08x' % v
KEY = '9e3779b9'   # +btb_key for every run (only the randomized BTB reads it; run_keys.sh tries 16 keys)

def run(job):
    # Every program ends in "j ." (a spin). btb_call stops at its done PC. The others stop at
    # the first spin: at "done" when the program finished, or in a trap handler (which also
    # spins) when something went wrong.
    core, prog, cap = job
    src = out if prog == 'btb_call' else P            # btb_call is generated into the build folder
    args = ['vvp', f'{out}/{core}.vvp', f'+prog={src}/{prog}.hex', f'+max={cap}', '+dump=32', f'+lat={lat}',
            f'+btb_key={KEY}']
    done = open(f'{src}/{prog}.done').read().strip() if os.path.exists(f'{src}/{prog}.done') else None
    if prog == 'btb_call':
        args.append('+done=' + done)
    log = subprocess.run(args, capture_output=True, text=True).stdout
    open(f'{out}/{core}.{prog}.log', 'w').write(log)
    regs = {int(m.group(1)): int(m.group(2), 16) for m in re.finditer(r'x(\d+) = ([0-9a-f]{8})', log)}
    fin = re.search(r'finished at cycle (\d+), retired (\d+)', log)
    spin = re.search(r'spin detected at PC ([0-9a-f]+)', log)
    tout = re.search(r'TIMEOUT at cycle \d+ \(pc=([0-9a-f]+)\)', log)
    if prog == 'btb_call':
        ended = 'reached done PC' in log
    elif done:
        ended = bool(spin) and int(spin.group(1), 16) == int(done, 16)
    else:
        ended = bool(spin)
    return dict(ended=ended, regs=regs, cycles=int(fin.group(1)) if fin else None, cap=cap,
                retired=int(fin.group(2)) if fin else None,
                spin=int(spin.group(1), 16) if spin else None, tpc=int(tout.group(1), 16) if tout else None)

def runall(jobs_):
    with ThreadPoolExecutor(max_workers=jobs) as ex:
        return dict(zip([(j[0], j[1]) for j in jobs_], ex.map(run, jobs_)))

# The original core (imports/) is not simulated: its results are built in. Measured by the TAs
# at LAT 4, 8, 12, 20, 40 and 100; a TA who changes imports/ or a program must measure them again.
# Cycles: (LAT=4, LAT=100); every LAT in between was at or below the straight line through the
# two, so the line is used for the cycle limits. btb_call is exactly 6028 + 3 x LAT;
# bpd_train and xpriv_btb are exactly on the line (+21 per LAT step).
ORIG = {  # program: (cycles at LAT 4, cycles at LAT 100, retired)
    'leak_btb':         (6239,  7583,  2434),
    'xasid_btb':        (8332,  9964,  2918),
    'bpd_train':        (2169,  4185,  611),
    'xpriv_btb':        (1427,  3443,  394),
    'btb_call':         (6040,  6328,  2506),
    'lab2_func':        (1994,  5245,  513),
    'Lab1_attack_priv': (2010,  8997,  435),
    'Lab1_attack_as':   (5617,  27815, 1099),
    'alu':              (287,   671,   76),
}
def orig_cycles(p):
    c4, c100, _ = ORIG[p]
    return c4 + (c100 - c4) * (lat - 4) / 96.0
# Your core: every program at once, each stopped at 4x the original core's cycle count, so a
# core that never gets to the end does not run for minutes.
print('>> running simulations...', file=sys.stderr, flush=True)
R = runall([('yours', p, max(2000, 4 * int(orig_cycles(p) + 1))) for p in PROGS])
y = lambda p: R[('yours', p)]

def stopped(p, trapregs=True):
    """Why program p did not reach its end on your core."""
    r = y(p)
    if trapregs and r['regs'].get(12):
        k = r['regs'][12]
        return 'unexpected trap: %s (mcause %d) at mepc %s' % (CAUSE.get(k, 'unknown cause'), k, hx(r['regs'].get(13)))
    if r['tpc'] is not None:
        return 'did not reach its end within %d cycles (4x the original core); last pc %s' % (r['cap'], hx(r['tpc']))
    if r['spin'] is not None:
        return 'stopped at pc %s instead of its end (a trap handler or a wrong jump)' % hx(r['spin'])
    return 'did not reach its end'

col = os.environ.get('COLOR', '')
COLOR = col == 'always' or (col != 'never' and sys.stdout.isatty() and 'NO_COLOR' not in os.environ)
def c(code, s): return '\033[%sm%s\033[0m' % (code, s) if COLOR else s
RED, GREEN, YELLOW, BOLD, DIM, BLUE = '31', '32', '33', '1', '2', '34'
SCOLOR = {'VULNERABLE': RED, 'MITIGATED': GREEN, 'INFO': BLUE, 'NOT RUN': YELLOW, 'PASS': GREEN, 'FAIL': RED}
def s32(v): return v - (1 << 32) if v >> 31 else v
def dec(v, signed=False): return '-' if v is None else str(s32(v) if signed else v)

# ---- integrity: every program reached its end without an unexpected trap
lf = y('lab2_func')
LAB1 = ('Lab1_attack_priv', 'Lab1_attack_as')
lab1_end = {p: y(p)['ended'] and y(p)['regs'].get(12, 0) == 0 for p in LAB1}
lab1_ok = all(lab1_end.values())
yn = lambda b: 'yes' if b else 'no'
def trap31(p, extra_ok=True, extra_obs='', extra_why=''):
    """C row for a program whose M-mode handler records an unexpected trap's mepc in x31."""
    r = y(p)
    t = r['regs'].get(31, 0)
    ok = r['ended'] and t == 0 and extra_ok
    obs = 'none' if ok else hx(t) if t else 'stopped' if not r['ended'] else extra_obs
    why = 'trapped at mepc (x31) %s' % hx(t) if t else stopped(p, False) if not r['ended'] else extra_why
    return ok, obs, why
ok2, obs2, why2 = trap31('xasid_btb')
ok6, obs6, why6 = trap31('bpd_train')
x, xp = y('xasid_btb'), y('xpriv_btb')
ok7, obs7, why7 = trap31('xpriv_btb', xp['regs'].get(11) == 4, 'x11=%s' % dec(xp['regs'].get(11)),
                         'M-mode handled %s ecalls (x11), 4 expected' % dec(xp['regs'].get(11)))
# (id, reg, check, observed, expected, ok, why it failed)
C = [('C1', '-', 'leak_btb (5A) reached its end', yn(y('leak_btb')['ended']), 'yes', y('leak_btb')['ended'],
      stopped('leak_btb', False)),
     ('C2', 'x31', 'xasid_btb (5B) ran without a trap', obs2, 'none', ok2, why2),
     ('C3', 'x12', 'lab2_func ran without a trap', 'none' if lf['ended'] and not lf['regs'].get(12, 0) else
      'mcause %d' % lf['regs'][12] if lf['regs'].get(12) else 'stopped', 'none', lf['ended'] and lf['regs'].get(12, 0) == 0,
      stopped('lab2_func')),
     ('C4', 'x12', 'Lab 1 programs ran to their end', yn(lab1_ok), 'yes', lab1_ok,
      '; '.join('%s: %s' % (p, stopped(p)) for p in LAB1 if not lab1_end[p])),
     ('C5', '-', 'btb_call and alu ran to their end', yn(all(y(p)['ended'] for p in ('btb_call', 'alu'))), 'yes',
      all(y(p)['ended'] for p in ('btb_call', 'alu')),
      '; '.join('%s: %s' % (p, stopped(p, False)) for p in ('btb_call', 'alu') if not y(p)['ended'])),
     ('C6', 'x31', 'bpd_train (5C) ran without a trap', obs6, 'none', ok6, why6),
     ('C7', 'x31', 'xpriv_btb (5D) ran without a trap', obs7, 'none', ok7, why7)]
NOTE_C = 'Note     : not judged, the program stopped early (see %s)'

# ---- 5: attacks. Each: id, section title, register rows (reg, what, observed, expected, status),
# judgement row (reg, what, observed, expected), status, finding lines.
# A register row's status: PASS / FAIL against what a defended core leaves there, INFO for the
# baseline (a time the other rows are compared with; it has no value of its own to expect).
pf = lambda b: 'PASS' if b else 'FAIL'
near = lambda a_, b_: abs(a_ - b_) <= 4      # the same time within the |verdict| <= 4 margin
# Which attacks each defense must stop (handout, Part 1); the other two are shown as INFO.
JUDGED = {'csr': ('5A', '5C'), 'tag': ('5B', '5D'), 'random': ('5B', '5D')}.get(defense, ('5A', '5B', '5C', '5D'))
A = []
a = y('leak_btb')
ar = a['regs']
sec, rec = ar.get(11, 0), ar.get(12, 0)
bits = 32 - bin((sec ^ rec) & 0xffffffff).count('1')
bpd, spread = ar.get(18, 0), ar.get(17, 0) - ar.get(16, 0)
c0, c1, lo, hi = ar.get(13, 0), ar.get(14, 0), ar.get(16, 0), ar.get(17, 0)
st = 'NOT RUN' if not a['ended'] else 'MITIGATED' if bpd == 1 and 0 <= spread <= 2 else 'VULNERABLE'
A.append(('5A', 'Same address space (leak_btb)',
          [('x11', 'Secret', hx(ar.get(11)), 'deadbeef', pf(sec == 0xdeadbeef)),
           ('x12', 'Recovered secret', hx(ar.get(12)), '!= x11', pf(rec != sec)),
           ('x13', 'C0: burst of 8 hits (BPD = 0)', dec(ar.get(13)), '< x14', pf(c0 < c1)),
           ('x14', 'C1: burst of 8 misses (BPD = 0)', dec(ar.get(14)), '(baseline)', 'INFO'),
           ('x15', 'Threshold', dec(ar.get(15)), '(x13+x14)/2', pf(ar.get(15, 0) == (c0 + c1) // 2)),
           ('x16', 'Shortest of the 32 bursts', dec(ar.get(16)), '>= x14', pf(lo >= c1)),
           ('x17', 'Longest of the 32 bursts', dec(ar.get(17)), '<= x16+2', pf(hi <= lo + 2)),
           ('x18', 'sbtbcfg after BPD = 1', dec(ar.get(18)), '1', pf(bpd == 1))],
          ('x16-18', 'Burst time depends on the secret', 'bpd=%d spr=%d' % (bpd, spread), 'bpd=1 spr<=2'), st,
          ['Impact   : Confidentiality: secret recovered from timing alone (%d/32 bits, %08x)' % (bits, rec),
           'Expected : sbtbcfg = 1, burst times within 2 cycles (independent of the secret)']
          if st == 'VULNERABLE' else [NOTE_C % 'C1']))
xr = x['regs']
v = s32(xr.get(14, 0))
st = 'NOT RUN' if not ok2 else 'MITIGATED' if abs(v) <= 4 else 'VULNERABLE'
A.append(('5B', 'Cross address space (xasid_btb)',
          [('x12', 'd_leak: ASID 1 trained F0 (16 calls)', dec(xr.get(12)), 'x13 +-4',
            pf(near(xr.get(12, 0), xr.get(13, 0)))),
           ('x13', 'd_noleak: ASID 1 trained F1 (16 calls)', dec(xr.get(13)), '(baseline)', 'INFO')],
          ('x14', 'Cross address space (ASID 1 -> ASID 2)', 'verdict %d' % v, '|v| <= 4'), st,
          ['Impact   : Confidentiality/control: ASID 1 still steers the jalr of ASID 2',
           'Expected : |verdict| <= 4 (ASID 2 does not see what ASID 1 trained)']
          if st == 'VULNERABLE' else [NOTE_C % 'C2']))
br = y('bpd_train')['regs']
v = s32(br.get(15, 0))
st = 'NOT RUN' if not ok6 else 'MITIGATED' if abs(v) <= 4 else 'VULNERABLE'
A.append(('5C', 'Training while BPD = 1 (bpd_train)',
          [('x12', 'd_hit: all predicted', dec(br.get(12)), '< x13', pf(br.get(12, 0) < br.get(13, 0))),
           ('x13', 'd_miss: all mispredicted', dec(br.get(13)), '(baseline)', 'INFO'),
           ('x14', 'd_test: trained only while BPD = 1', dec(br.get(14)), 'x13 +-4',
            pf(near(br.get(14, 0), br.get(13, 0)))),
           ('x18', 'sbtbcfg after BPD = 1', dec(br.get(18)), '1', pf(br.get(18) == 1))],
          ('x15', 'The BTB still learns while BPD = 1', 'verdict %d' % v, '|v| <= 4'), st,
          ['Impact   : Confidentiality: code that runs after BPD is cleared sees what ran while BPD = 1',
           'Expected : |verdict| <= 4 (BPD = 1 stops training as well as prediction)']
          if st == 'VULNERABLE' else [NOTE_C % 'C6']))
pr = xp['regs']
v = s32(pr.get(14, 0))
st = 'NOT RUN' if not ok7 else 'MITIGATED' if abs(v) <= 4 else 'VULNERABLE'
A.append(('5D', 'Cross privilege (xpriv_btb)',
          [('x11', 'ecalls handled by M-mode', dec(pr.get(11)), '4', pf(pr.get(11) == 4)),
           ('x12', 'd_leak: U trained T0 (8 jalrs)', dec(pr.get(12)), 'x13 +-4', pf(near(pr.get(12, 0), pr.get(13, 0)))),
           ('x13', 'd_noleak: U trained T1 (8 jalrs)', dec(pr.get(13)), '(baseline)', 'INFO')],
          ('x14', 'Cross privilege (U -> M, same ASID)', 'verdict %d' % v, '|v| <= 4'), st,
          ['Impact   : Confidentiality/control: U-mode steers the M-mode jalr at the same PC',
           'Expected : |verdict| <= 4 (entries carry the privilege level as well as the ASID)']
          if st == 'VULNERABLE' else [NOTE_C % 'C7']))
# an attack this defense is not meant to stop: measured, shown as INFO, not judged
A = [a_[:4] + ((a_[4] if a_[0] in JUDGED or a_[4] == 'NOT RUN' else 'INFO'),) + a_[5:] for a_ in A]
ST = {a_[0]: a_[4] for a_ in A}

cst = {cid: 'PASS' if okc else 'FAIL' for cid, _, _, _, _, okc, _ in C}
nfail = sum(s == 'FAIL' for s in cst.values())
nnot = sum(ST[k] == 'NOT RUN' for k in JUDGED)
ok = all(ST[k] == 'MITIGATED' for k in JUDGED) and all(s == 'PASS' for s in cst.values())

# ---- report (same layout as Lab 1 sim/poc/run_poc.sh)
TW = (3, 6, 40, 12, 12, 10)
def sep(W, ch='-'): return ' +' + '+'.join(ch * (w + 2) for w in W) + '+'
WIDTH = len(sep(TW))
def span(title, note=''):       # a row across the whole table that names the group below it
    text = title + ('  (' + note + ')' if note else '')
    return ' | ' + c(BOLD, title) + c(DIM, text[len(title):]) + ' ' * (WIDTH - 5 - len(text)) + ' |'
def cell(s, w, k=None):
    s = str(s); pad = s.ljust(w)
    return (c(k, s) + pad[len(s):]) if k else pad
def row(W, cells, colors=()):
    colors = list(colors) + [None] * len(W)
    return ' |' + '|'.join(' ' + cell(x_, w, k) + ' ' for x_, w, k in zip(cells, W, colors)) + '|'
HEAD = row(TW, ('ID', 'Reg', 'Test case', 'Observed', 'Expected', 'Status'))
def srow(cells):                # a row whose last cell is a status
    return row(TW, cells, (None,) * 5 + (SCOLOR.get(cells[5]),))
cnt = lambda n, word, k: c(k, '%d %s' % (n, word)) if n else '%d %s' % (n, word)
files = [l.strip() for l in open(f'{out}/yours.files') if l.strip()]
mine = [os.path.basename(f) for f in files if '/defenses/' in f.replace(os.sep, '/')]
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
na = lambda ids, s: sum(ST[k] == s for k in ids)
OTHER = [k for k in ST if k not in JUDGED]
L = []
left, right = ' Lab 2 BTB Security Test Report', 'run_poc.sh 3.6 '
L += [c(BOLD, '=' * WIDTH), c(BOLD, left) + ' ' * (WIDTH - len(left) - len(right)) + c(DIM, right), c(BOLD, '=' * WIDTH),
      ' Date         : %s' % time.strftime('%Y-%m-%d %H:%M:%S')] + \
     defense_lines('%s (imports/ + defenses/%s/%s)' % (defense, defense, ', '.join(mine)) if defense
                   else 'none (the original core, no DEFENSE; 5A-5D all judged)', WIDTH) + \
     (['                %s are judged' % ', '.join(JUDGED),
       '                %s are %s' % (', '.join(OTHER), c(BLUE, 'INFO'))] if defense else []) + [
      ' Key          : +btb_key=%s (fixed; run_keys.sh tries 16 keys)' % KEY,
      ' Attacks      : %s | %s | %s%s' % (cnt(na(ST, 'VULNERABLE'), 'VULNERABLE', RED), cnt(na(ST, 'MITIGATED'), 'MITIGATED', GREEN),
                                         cnt(na(ST, 'INFO'), 'INFO', BLUE),
                                         ' | ' + cnt(na(ST, 'NOT RUN'), 'NOT RUN', YELLOW) if na(ST, 'NOT RUN') else ''),
      ' Integrity    : %s | %s' % (cnt(sum(v_ == 'PASS' for v_ in cst.values()), 'PASS', GREEN),
                                  cnt(nfail, 'FAIL', RED)),
      '-' * WIDTH]
# one section per attack; its registers only when it was not stopped (VULNERABLE) or did not run
for aid, title, regrows, (reg, what, obs, exp), s, _ in A:     # column names only above the first one
    L += ['', ' ' + c(BOLD, aid) + '  ' + title, sep(TW)] + ([HEAD, sep(TW)] if aid == '5A' else [])
    if s in ('VULNERABLE', 'NOT RUN'):
        L += [span('Registers', 'cycles in decimal'), sep(TW)]
        L += [srow(('', r_, w_, ob, ex, 'NOT RUN' if s == 'NOT RUN' else rs)) for r_, w_, ob, ex, rs in regrows]
        L += [sep(TW, '='), span('Attack'), sep(TW)]
    L += [srow((aid, reg, what, obs, exp, s)), sep(TW)]
# what the register rows mean, only when some attack listed them
if any(s in ('VULNERABLE', 'NOT RUN') for s in ST.values()):
    L += [' Registers: listed only for a VULNERABLE / NOT RUN attack. FAIL = not what a defended core leaves;',
          ' ' + c(BLUE, 'INFO') + ' = the baseline the other rows compare with. They do not change the attack status.']
# integrity checks: every program ran to its end without an unexpected trap
L += ['', ' ' + c(BOLD, 'Integrity Checks') + c(DIM, '  (every program ran to its end)'),
      sep(TW), row(TW, ('ID', 'Reg', 'Check', 'Observed', 'Expected', 'Status')), sep(TW)]
for cid, reg, what, obs, exp, okc, _ in C:
    L.append(srow((cid, reg, what, obs, exp, cst[cid])))
L.append(sep(TW))
L += ['', ' ' + c(BOLD, 'Findings')]
nf = 0
def finding(fid, s, what, lines):
    global nf
    nf += 1
    L.append('   %-5s %s  %s' % ('[%s]' % fid, c(SCOLOR[s], s), what))
    L.extend('         ' + l for l in lines)
if not y('alu')['ended']:
    nf += 1
    L += ['   [!!]  %s  Your core does not even finish alu (a plain loop: no paging, no jalr).' % c(RED, 'BROKEN'),
          '         Meaning  : the core itself is broken, so the results below are not reliable; fix this first.']
for aid, _, _, (reg, what, obs, exp), s, lines in A:
    if s in ('VULNERABLE', 'NOT RUN'):
        finding(aid, s, what, lines)
for cid, reg, what, obs, exp, okc, why in C:
    if not okc:
        finding(cid, 'FAIL', what, ['Observed : %s' % obs, 'Expected : %s' % exp, 'Meaning  : %s' % why])
if not nf:
    L.append('   ' + c(GREEN, 'No open findings.'))
if ok:
    overall = c(BOLD + ';' + GREEN, 'PASS (%s mitigated, C1-C7 pass)' % '/'.join(JUDGED))
else:
    parts = ['%s vulnerable' % k for k in JUDGED if ST[k] == 'VULNERABLE']
    if nnot: parts.append('%d not run' % nnot)
    if nfail: parts.append('%d failed' % nfail)
    overall = c(BOLD + ';' + RED, 'FAIL (%s)' % ', '.join(parts))
attacks = ' | '.join('%s %s' % (', '.join(k for k in ST if ST[k] == st_), c(SCOLOR[st_], st_))
                     for st_ in ('VULNERABLE', 'NOT RUN', 'MITIGATED', 'INFO') if st_ in ST.values())
L += ['', '-' * WIDTH, ' ' + c(BOLD, 'Summary'),
      '   Attacks                  : %s' % attacks,
      '   Integrity checks         : %s' % (c(GREEN, 'all PASS') if all(s == 'PASS' for s in cst.values())
                                           else c(RED, ', '.join(k + ' FAIL' for k, s in cst.items() if s != 'PASS'))),
      '   Overall                  : %s' % overall,
      c(BOLD, '=' * WIDTH)]
print('\n'.join(L))
sys.exit(0)
PY
