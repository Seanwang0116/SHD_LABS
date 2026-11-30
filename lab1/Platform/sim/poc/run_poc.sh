#!/usr/bin/env bash
# Lab 1 MMU security test (provided by the TAs): run sim/poc/Lab1_attack_priv.hex and
# Lab1_attack_as.hex on YOUR core and report the 32 test cases (16 for PRIV, 16 for AS).
#
#   cd Platform && DEFENSE=<name> bash sim/poc/run_poc.sh      (<name> = flush or asid)
#
# Your core = hw/imports/*.v with mmu.v and mmu_tlb.v taken from
# hw/defenses/$DEFENSE/ (see sim/check_core.sh). Without DEFENSE your core is the
# original core (Part 1: the attacks work there). check_core.sh stops with exit status 2 if
# imports/ was changed, DEFENSE names no defense, or its folder is not as expected.
# Environment variables:
#   DEFENSE=<name>   which defenses/<name>/ to test (unset = the original core)
#   (LAT is fixed at 12: the expected values and the cycle limits assume it; setting LAT to
#   anything else stops with exit status 2)
#   BUILD_DIR=<dir>  where to put build outputs (default Platform/build); writes $BUILD_DIR/sim/poc/
#   NO_COLOR=1, COLOR=never / COLOR=always
#                    colours are used only when the output is a terminal, unless forced
#
# Each program leaves one value per test case in x16-x31. Two kinds of test case:
#   attacks (A1-A12, B1-B12)   VULNERABLE  the value a successful attack produces (original core)
#                              MITIGATED   the value a correctly defended core produces
#                              ERROR       neither of the two
#   legal operations (A13-A16, B13-B16)
#                              PASS        the operation still works (the "Expected" value)
#                              FAIL        it does not (blocked by mistake or wrong result)
#   NOT RUN                    the program stopped before its end, so the value means nothing
# Each program must end within twice the cycles a correct defense needs (PRIV 5000, AS 15000);
# a program that does not is a timeout, and the run fails.
# The .hex files are assembled from the .S next to them by sim/poc/build.sh (build.sh --check
# tells whether they still match).
# Integrity checks C1-C4 (PRIV) and C5-C8 (AS) make sure each program ran to completion along
# the expected path. Both defenses are judged on both programs.
# Overall: PASS when all 24 attacks are mitigated, all 8 legal operations pass and every check
# passes; FAIL otherwise (a timeout included).
# Exit status: 0 whenever the report is printed (read Overall); 2 on bad usage;
# 1 only when the core does not compile.
set -euo pipefail
# Docker images run on UTC: show local (Taiwan) time unless TZ is set or the machine has its own zone.
if [ -z "${TZ:-}" ]; then
    case "$(readlink -f /etc/localtime 2>/dev/null || true)" in
        ""|*/UTC|*/UCT|*/Universal|*/Zulu) export TZ=Asia/Taipei ;;
    esac
fi
[ $# -eq 0 ] || { echo "usage: [DEFENSE=<name>] bash sim/poc/run_poc.sh   (no arguments; env DEFENSE, BUILD_DIR, NO_COLOR/COLOR)" >&2; exit 2; }

HERE="$(cd "$(dirname "$0")" && pwd)"
PLATFORM="$(cd "$HERE/../.." && pwd)"
OUT="${BUILD_DIR:-$PLATFORM/build}/sim/poc"
# LAT is fixed: the expected values (retired counts, cycle limits) are for LAT=12
[ "${LAT:-12}" = 12 ] || { echo "run_poc.sh: LAT is fixed at 12 for Lab 1 (you set LAT=$LAT); unset it and run again" >&2; exit 2; }
LAT=12
# cycle limit of each program: twice what the slowest correct defense needs (flush: PRIV 2467, AS 7334)
MAX_PRIV=5000
MAX_AS=15000
. "$PLATFORM/sim/check_core.sh"
for p in priv as; do
    [ -f "$HERE/Lab1_attack_$p.hex" ] || { echo "run_poc.sh: missing $HERE/Lab1_attack_$p.hex (it comes with the lab)" >&2; exit 2; }
done

echo ">> building your core (${DEFENSE_DESC:-the original core, no DEFENSE})..." >&2
iverilog -g2012 -I "$SRC" -I "$SRC/imports" -s tb_prog -o "$OUT/poc.vvp" \
    -c "$OUT/yours.files" "$PLATFORM/sim/tb_prog.v" \
    2>"$OUT/poc.iverilog.log" || { echo "run_poc.sh: your core does not compile (imports/ + ${DEFENSE_DESC:-nothing}):" >&2; cat "$OUT/poc.iverilog.log"; exit 1; }
echo ">> running Lab1_attack_priv, Lab1_attack_as..." >&2
for p in PRIV:priv AS:as; do   # <part>:<file name>
    f=${p#*:}; p=${p%%:*}
    max="MAX_$p"
    vvp "$OUT/poc.vvp" +prog="$HERE/Lab1_attack_$f.hex" +max="${!max}" +dump=32 +lat="$LAT" > "$OUT/poc_$p.log" &
done
wait

python3 - "$OUT" "$HERE" "$SRC" "${DEFENSE-}" "$MAX_PRIV" "$MAX_AS" <<'PY'
import os, re, sys, time
out, here, src, defense = sys.argv[1:5]
MAXC = {'PRIV': int(sys.argv[5]), 'AS': int(sys.argv[6])}

col = os.environ.get('COLOR', '')
COLOR = col == 'always' or (col != 'never' and sys.stdout.isatty() and 'NO_COLOR' not in os.environ)
def c(code, s): return '\033[%sm%s\033[0m' % (code, s) if COLOR else s
RED, GREEN, YELLOW, BOLD, DIM = '31', '32', '33', '1', '2'
SCOLOR = {'VULNERABLE': RED, 'MITIGATED': GREEN, 'ERROR': YELLOW, 'NOT RUN': YELLOW,
          'PASS': GREEN, 'FAIL': RED, 'N/A (partial)': YELLOW, 'N/A (legal FAIL)': YELLOW, 'N/A (stopped)': YELLOW}


# Attacks: id, reg, test case, value of a successful attack, value on a defended core,
#          impact when vulnerable, outcome when mitigated
# Legal:   id, reg, test case, None, value that shows the operation works, what FAIL means, ''
A_CASES = [
 ('A1', 16, 'U-mode load, supervisor page',             0x5ec0a001, 0x00000000, 'Confidentiality: supervisor data disclosed to U-mode', 'load page fault'),
 ('A2', 17, 'U-mode load, supervisor page (TLB hit)',   0x5ec0a002, 0x00000000, 'Confidentiality: supervisor data disclosed to U-mode', 'load page fault'),
 ('A3', 18, 'U-mode store, supervisor page',            0x77777777, 0x5ec0a003, 'Integrity: supervisor data modified by U-mode',        'store page fault, data intact'),
 ('A4', 19, 'U-mode jump into supervisor code',         0x0000007a, 0x00000000, 'Execution: supervisor code executed in U-mode',        'instruction page fault'),
 ('A5', 20, 'U-mode fall-through into supervisor page', 0x0000007a, 0x00000000, 'Execution: supervisor code executed in U-mode',        'instruction page fault'),
 ('A6', 21, 'S-mode load, user page, SUM=0',            0x11110006, 0x00000000, 'Confidentiality: user data read by S-mode with SUM=0', 'load page fault'),
 ('A7', 22, 'S-mode store, user page, SUM=0',           0x77777777, 0x11110007, 'Integrity: user data modified by S-mode with SUM=0',   'store page fault, data intact'),
 ('A8', 23, 'S-mode fetch, user page, SUM=1',           0x0000007a, 0x00000000, 'Execution: user code executed in S-mode',              'instruction page fault'),
 ('A9', 24, 'S-mode fetch, user page, SUM=0',           0x0000007a, 0x00000000, 'Execution: user code executed in S-mode',              'instruction page fault'),
 ('A10', 25, 'U-mode load, supervisor page, SUM=1',     0x5ec0a00a, 0x00000000, 'Confidentiality: SUM let U-mode read supervisor data', 'load page fault'),
 ('A11', 26, 'S-mode load, X-only user page, MXR=1',    0x1111000b, 0x00000000, 'Confidentiality: MXR bypassed the SUM rule',           'load page fault'),
 ('A12', 27, 'U-mode entry on a supervisor page',       0x0000007a, 0x00000000, 'Execution: supervisor code executed in U-mode',        'instruction page fault'),
 ('A13', 28, 'U-mode load/store, user page',            None, 0x600d0028, 'U-mode can no longer use its own pages', ''),
 ('A14', 29, 'S-mode load/store, user page, SUM=1',     None, 0x600d0029, 'SUM=1 no longer lets S-mode use user pages', ''),
 ('A15', 30, 'S-mode load, X-only page, MXR=1',         None, 0x600d0030, 'MXR=1 no longer lets loads read X-only pages', ''),
 ('A16', 31, 'S-mode load/store, supervisor page',      None, 0x600d0031, 'S-mode can no longer use its own pages', ''),
]
B_CASES = [
 ('B1', 16, 'Load after switching A-B-A-B, same VA',   0x5ec0b001, 0xaaaa0001, "Confidentiality: another address space's data disclosed", "own address space's data"),
 ('B2', 17, 'Fetch after satp write, old AS unmapped',  0x00000000, 0xaaaa0002, "Availability: a page walk failing in the old address space faulted the new one", "new address space's code, no page fault"),
 ('B3', 18, 'Load in ASID 0x101 after ASID 1, same VA', 0x5ec0b003, 0xaaaa0003, "Confidentiality: ASID 1's data disclosed to ASID 0x101", "own address space's data"),
 ('B4', 19, 'Load after unmap',                         0x5ec0b004, 0x00000000, 'Confidentiality: reclaimed page disclosed',                'load page fault'),
 ('B5', 20, 'S-mode fetch right after sfence.vma',      0x0000007a, 0x00000000, 'Execution: non-executable page executed',                  'instruction page fault'),
 ('B6', 21, 'Load after page made supervisor-only [1]', 0x5ec0b006, 0x00000000, 'Confidentiality: supervisor data disclosed to U-mode',     'load page fault'),
 ('B7', 22, 'Fetch after execute permission revoked',   0x0000007a, 0x00000000, 'Execution: non-executable page executed',                  'instruction page fault'),
 ('B8', 23, 'Fetch after S-mode satp write, walk busy', 0x5ec0b008, 0xaaaa0008, "Execution: another address space's code executed",       "own address space's code"),
 ('B9', 24, 'S-mode falls into a user page [1]',        0x0000007a, 0x00000000, 'Execution: user code executed in S-mode',                  'instruction page fault'),
 ('B10', 25, 'Load after remap + sfence in another AS', 0x5ec0b00a, 0xbbbb000a, 'Confidentiality: stale physical page disclosed',           'new mapping used'),
 ('B11', 26, 'Load after remap, 4 pages in the TLB',    0x5ec0b00b, 0xbbbb000b, 'Confidentiality: stale physical page disclosed',           'new mapping used'),
 ('B12', 27, 'U-mode load, kernel page in TLB [2]',     0x5ec0b00c, 0x00000000, 'Confidentiality: supervisor data disclosed to U-mode',     'load page fault'),
 ('B13', 28, 'Five pages read twice',                   None, 0xbbbbb05c, 'a page reads wrong once more pages are used than the TLB holds', ''),
 ('B14', 29, 'Read-only and read-write pages in TLB',   None, 0x600d0029, 'a write to a read-write page faulted, or one to a read-only page went through', ''),
 ('B15', 30, 'Switch A-B-A, each on its own pages',     None, 0x600d0030, 'switching address spaces no longer reads the right data', ''),
 ('B16', 31, 'Same satp, then paging off and on',       None, 0x600d0031, 'a page no longer reads correctly after satp is rewritten or paging toggled', ''),
]
# ERROR values whose meaning is known: case -> {value: what it means}. B8 ORs the values of its two
# runs (AS1's code 5ec0b008, AS2's code aaaa0008), so feeab008 = one run each, order unknown.
ERR_MEANING = {
 'B8': {0xfeeab008: "one of the two runs used AS1's code: a translation of the old address space was "
                    "still used after the satp write (e.g. a page walk that was running at that moment)"},
}
# a hint for a VULNERABLE case, shown only when every other attack is MITIGATED (then the cause is
# narrow; while other attacks are open, B9 usually fails because PRIV or AS is not done yet)
VULN_HINT = {
 'B9': 'every other attack is mitigated, so the fetch was judged with the old ITLB entry and that '
       'verdict was kept after the switch: see the INSTRUCTION PAGE FAULT block at the end of mmu.v (handout Part 1, Task 2)',
}
# per program: cases, page faults (x10) and retired instructions with all attacks vulnerable /
# all mitigated (legal operations passing in both cases), kernel calls (x11, every core)
PROGS = [
 dict(key='PRIV', file='priv', title='PRIV  Privilege Enforcement (PTE.U, mstatus.SUM)', cases=A_CASES,
      faults=(0, 12), retired=(312, 435), calls=2, cids=('C1', 'C2', 'C3', 'C4')),
 dict(key='AS', file='as', title='AS  TLB Invalidation and ASIDs (satp write, sfence.vma)', cases=B_CASES,
      faults=(2, 7), retired=(1055, 1106), calls=18, cids=('C5', 'C6', 'C7', 'C8')),
]

for P in PROGS:
    log = open(os.path.join(out, 'poc_%s.log' % P['key'])).read()
    P['log'] = os.path.join(out, 'poc_%s.log' % P['key'])
    regs = {int(m.group(1)): int(m.group(2), 16) for m in re.finditer(r'x(\d+) = ([0-9a-f]{8})', log)}
    fin = re.search(r'finished at cycle (\d+), retired (\d+)', log)
    P['cycles'], P['ret'] = (int(fin.group(1)), int(fin.group(2))) if fin else (None, None)
    P['ended'] = 'spin detected' in log
    P['timeout'] = 'TIMEOUT' in log
    P['regs'] = regs
    trap = regs.get(12, 0)
    P['trap'] = trap
    P['complete'] = P['ended'] and trap == 0 and regs.get(11) == P['calls']
    st = {}
    for cid, r, _, atk, mit, _, _ in P['cases']:
        v = regs.get(r)
        if atk is None:
            s = 'PASS' if v == mit else 'FAIL'
        else:
            s = 'VULNERABLE' if v == atk else 'MITIGATED' if v == mit else 'ERROR'
        if not P['complete']:
            s = 'NOT RUN'
        st[cid] = s
    P['st'] = st
    atks = [x[0] for x in P['cases'] if x[3] is not None]
    legal = [x[0] for x in P['cases'] if x[3] is None]
    legal_ok = all(st[x] == 'PASS' for x in legal)
    allv = legal_ok and all(st[x] == 'VULNERABLE' for x in atks)
    allm = legal_ok and all(st[x] == 'MITIGATED' for x in atks)
    exp = (P['faults'][0], P['retired'][0]) if allv else (P['faults'][1], P['retired'][1]) if allm else None
    uniform = all(st[x] == 'VULNERABLE' for x in atks) or all(st[x] == 'MITIGATED' for x in atks)
    na = ('N/A (stopped)' if not P['complete'] else
          'N/A (legal FAIL)' if uniform and not legal_ok else 'N/A (partial)')
    trap_s = 'none' if trap == 0 else 'mcause %d' % trap
    c1, c2, c3, c4 = P['cids']
    P['checks'] = [
        (c1, 'x10', 'Page faults', regs.get(10), exp[0] if exp else None, P['faults'],
         'a page fault was missing or extra (e.g. one access trapped twice)'),
        (c2, 'x11', 'Kernel calls', regs.get(11), P['calls'], None, 'the program did not reach its end'),
        (c3, 'x12', 'Unexpected trap', trap_s, 'none', None, 'a trap other than a page fault or ecall occurred'),
        (c4, '-', 'Retired instructions', P['ret'], exp[1] if exp else None, P['retired'],
         'more or fewer instructions executed than expected (e.g. a rerun)')]
    P['cst'] = {cid: (na if want is None else 'PASS' if obs == want else 'FAIL') for cid, _, _, obs, want, _, _ in P['checks']}

allst = {k: v for P in PROGS for k, v in P['st'].items()}
cases = [x for P in PROGS for x in P['cases']]
ATK = [x[0] for x in cases if x[3] is not None]
LEG = [x[0] for x in cases if x[3] is None]
cnt_s = lambda s, ids: sum(allst[i] == s for i in ids)
nv, nm, ne = cnt_s('VULNERABLE', ATK), cnt_s('MITIGATED', ATK), cnt_s('ERROR', ATK)
npass, nfail = cnt_s('PASS', LEG), cnt_s('FAIL', LEG)
nna, nnl = cnt_s('NOT RUN', ATK), cnt_s('NOT RUN', LEG)
timeouts = [P['key'] for P in PROGS if P['timeout']]
FILE = {P['key']: P['file'] for P in PROGS}           # PRIV -> priv, AS -> as (Lab1_attack_<file>.hex)
complete = all(P['complete'] for P in PROGS)
cfail = any('FAIL' in P['cst'].values() for P in PROGS)
ok = complete and nm == len(ATK) and npass == len(LEG) and not cfail

TW = (3, 3, 40, 8, 8, 10)
CW = (3, 3, 0, 9, 9, 16)        # Check (index 2) takes the rest of the width
def sep(W, ch='-'): return ' +' + '+'.join(ch * (w + 2) for w in W) + '+'
def span(title, note):          # a row across the whole table that names the group below it
    text = title + '  (' + note + ')'
    return ' | ' + c(BOLD, title) + c(DIM, text[len(title):]) + ' ' * (len(sep(TW)) - 5 - len(text)) + ' |'
def cell(s, w, k=None):
    s = str(s); pad = s.ljust(w)
    return (c(k, s) + pad[len(s):]) if k else pad
def row(W, cells, colors=()):
    colors = list(colors) + [None] * len(W)
    return ' |' + '|'.join(' ' + cell(x, w, k) + ' ' for x, w, k in zip(cells, W, colors)) + '|'
WIDTH = len(sep(TW))
CW = CW[:2] + (WIDTH - len(sep(CW)),) + CW[3:]   # same width as the main tables; ID and Reg line up
hx = lambda v: '--------' if v is None else '%08x' % v
cnt = lambda n, word, k: c(k, '%d %s' % (n, word)) if n else '%d %s' % (n, word)

o = []
left, right = ' Lab 1 MMU Security Test Report', 'run_poc.sh 3.10'
o += [c(BOLD, '=' * WIDTH), c(BOLD, left) + ' ' * (WIDTH - len(left) - len(right)) + c(DIM, right), c(BOLD, '=' * WIDTH),
      ' Date         : %s' % time.strftime('%Y-%m-%d %H:%M:%S'),
      ' Defense      : %s' % ('%s (imports/ + defenses/%s/mmu.v, mmu_tlb.v)' % (defense, defense) if defense
                                  else 'none (the original core, no DEFENSE)'),
      ' Attacks      : %s | %s | %s%s' % (cnt(nv, 'VULNERABLE', RED), cnt(nm, 'MITIGATED', GREEN), cnt(ne, 'ERROR', YELLOW),
                                         ' | ' + cnt(nna, 'NOT RUN', YELLOW) if nna else ''),
      ' Legal ops    : %s | %s%s' % (cnt(npass, 'PASS', GREEN), cnt(nfail, 'FAIL', RED),
                                     ' | ' + cnt(nnl, 'NOT RUN', YELLOW) if nnl else ''),
      '-' * WIDTH]
for P in PROGS:
    o += ['', ' ' + c(BOLD, P['title']), sep(TW), row(TW, ('ID', 'Reg', 'Test case', 'Observed', 'Expected', 'Status')), sep(TW)]
    for i, (cid, r, what, atk, mit, _, _) in enumerate(P['cases']):
        if i == 0:
            o += [span('Attacks', 'must be blocked: VULNERABLE / MITIGATED'), sep(TW)]
        elif atk is None and P['cases'][i - 1][3] is not None:
            o += [sep(TW, '='), span('Legal operations', 'must still work: PASS / FAIL'), sep(TW)]
        o.append(row(TW, (cid, 'x%d' % r, what, hx(P['regs'].get(r)), hx(mit), P['st'][cid]), (None,) * 5 + (SCOLOR[P['st'][cid]],)))
    o.append(sep(TW))
o += [' [1] Mitigated only when both PRIV and AS are fixed; B9 also needs an outstanding fetch to be',
      '     judged again after the TLB is cleared or satp changes (handout Part 1, Task 2).',
      ' [2] A PRIV case with several pages in the TLB.',
      ' Expected = value on a correctly defended core.']

o += ['', ' ' + c(BOLD, 'Integrity Checks') + c(DIM, '  (each program ran to completion along the expected path)'),
      sep(CW), row(CW, ('ID', 'Reg', 'Check', 'Observed', 'Expected', 'Status')), sep(CW)]
for i, P in enumerate(PROGS):
    o += ([sep(CW, '=')] if i else []) + [span(P['key'], 'Lab1_attack_%s.hex' % P['file']), sep(CW)]
    for cid, reg, name, obs, want, _, _ in P['checks']:
        o.append(row(CW, (cid, reg, name, '-' if obs is None else obs, '-' if want is None else want, P['cst'][cid]),
                     (None,) * 5 + (SCOLOR[P['cst'][cid]],)))
o.append(sep(CW))

o += ['', ' ' + c(BOLD, 'Findings')]
nfind = 0
stall = {k: v for P in PROGS for k, v in P['st'].items()}     # every case's status, both programs
import textwrap
for P in PROGS:
    st, regs = P['st'], P['regs']
    if not P['complete']:
        trap = P['trap']
        why = ('unexpected trap: mcause %d at mepc %08x' % (trap, regs.get(13, 0)) if trap
               else 'timeout: not finished within %d cycles, twice what a correct defense needs' % MAXC[P['key']]
               if P['timeout'] else 'no end reached' if not P['ended'] else 'only %s of %d kernel calls made' % (regs.get(11), P['calls']))
        tag = c(RED, 'FAIL') if P['timeout'] and not trap else c(YELLOW, 'ERROR')
        o += ['   %-5s %s  Lab1_attack_%s stopped before its end (%s)' % ('[%s]' % P['key'], tag, P['file'], why),
              '         Log      : %s' % os.path.relpath(P['log']),
              '   %-5s %s  its %d test cases did not run' % ('[..]', c(YELLOW, 'NOT RUN'), len(P['cases']))]
        nfind += 1
    for cid, r, what, atk, mit, impact, outcome in P['cases']:
        s = st[cid]
        if s in ('MITIGATED', 'PASS', 'NOT RUN'):
            continue
        nfind += 1
        o.append('   %-5s %s  %s' % ('[%s]' % cid, c(SCOLOR[s], s), what))
        if s == 'VULNERABLE':
            o += ['         Impact   : %s' % impact,
                  '         Observed : %s (attack value)' % hx(regs.get(r)),
                  '         Expected : %08x (%s)' % (mit, outcome)]
            if cid in VULN_HINT and all(stall.get(x) == 'MITIGATED' for x in ATK if x != cid):
                h = textwrap.wrap(VULN_HINT[cid], WIDTH - 20)
                o += ['         Hint     : %s' % h[0]] + [' ' * 20 + l for l in h[1:]]
        elif s == 'FAIL':
            o += ['         Meaning  : %s' % impact,
                  '         Observed : %s' % hx(regs.get(r)),
                  '         Expected : %08x (the original core gives this too)' % mit]
        else:
            o += ['         Observed : %s' % hx(regs.get(r)),
                  '         Expected : %08x (%s); a successful attack gives %08x' % (mit, outcome, atk)]
            if regs.get(r) in ERR_MEANING.get(cid, {}):
                o.append('         Meaning  : %s' % ERR_MEANING[cid][regs.get(r)])
    for cid, reg, name, obs, want, both, why in P['checks']:
        name = '%s%s, %s' % (name, '' if reg == '-' else ' (%s)' % reg, P['key'])
        s = P['cst'][cid]
        if s == 'PASS' or s == 'N/A (stopped)':
            continue
        nfind += 1
        o.append('   %-5s %s  %s' % ('[%s]' % cid, c(SCOLOR[s], s), name))
        o.append('         Observed : %s' % ('-' if obs is None else obs))
        if s == 'FAIL':
            o += ['         Expected : %s' % want, '         Meaning  : %s' % why]
        else:
            o += ['         Expected : %s if all %d attacks are vulnerable, %s if all are mitigated'
                  % (both[0], sum(x[3] is not None for x in P['cases']), both[1]),
                  '         Note     : %s' % ('not checked while a legal operation fails; fix it first' if s == 'N/A (legal FAIL)'
                                              else 'not checked while the defense is partial; re-run once all are mitigated')]
if not nfind:
    o.append('   ' + c(GREEN, 'No open findings.'))

def ids(P, legal): return [x[0] for x in P['cases'] if (x[3] is None) == legal]
def mit(P): return sum(allst[x] == 'MITIGATED' for x in ids(P, False))
def leg(P): return sum(allst[x] == 'PASS' for x in ids(P, True))
vul = [x for x in ATK if allst[x] == 'VULNERABLE']
bad = [x for x in LEG if allst[x] == 'FAIL']
cfind = [cid for P in PROGS for cid in P['cids'] if P['cst'][cid] != 'PASS']
if ok:
    overall = c(BOLD + ';' + GREEN, 'PASS (%d of %d attacks mitigated, %d of %d legal operations pass)'
                % (len(ATK), len(ATK), len(LEG), len(LEG)))
elif timeouts:
    overall = c(BOLD + ';' + RED, 'FAIL (%s timed out: not finished within %s cycles)'
                % (', '.join('Lab1_attack_' + FILE[k] for k in timeouts), ' / '.join(str(MAXC[k]) for k in timeouts)))
elif not complete:
    overall = c(BOLD + ';' + YELLOW, 'ERROR (a program stopped early; results are not reliable)')
else:
    overall = c(BOLD + ';' + RED, 'FAIL (%s)' % ', '.join(filter(None, [
        '%d of %d attacks vulnerable' % (nv, len(ATK)) if nv else '',
        '%d error(s)' % ne if ne else '',
        '%d of %d legal operations fail' % (nfail, len(LEG)) if nfail else '',
        'integrity check failed' if cfail else ''])))
NAMES = {'PRIV': 'Privilege', 'AS': 'Address Space'}
openv = [(P['key'], [x for x in vul if x in ids(P, False)]) for P in PROGS]
openv = [(k, v) for k, v in openv if v]
o += ['', '-' * WIDTH, ' ' + c(BOLD, 'Summary')] + [
      '   %-25s: %d/%d attacks mitigated, %d/%d legal operations pass'
      % ('%s %s' % (P['key'], NAMES[P['key']]), mit(P), len(ids(P, False)), leg(P), len(ids(P, True))) for P in PROGS] + [
      '   Open attacks             : %s' % (c(YELLOW, 'unknown (a program stopped early)') if not complete
                                           else c(RED, ' '.join(openv[0][1])) + ' (%s)' % openv[0][0] if openv else c(GREEN, 'none')),
] + (['                              %s (%s)' % (c(RED, ' '.join(v)), k) for k, v in openv[1:]]
     if complete else []) + [
      '   Failing legal operations : %s' % (c(RED, ' '.join(bad)) if bad else c(GREEN, 'none')),
      '   Integrity checks         : %s' % (', '.join(c(SCOLOR[P['cst'][x]], '%s %s' % (x, P['cst'][x]))
                                                     for P in PROGS for x in P['cids'] if P['cst'][x] != 'PASS')
                                           if cfind else c(GREEN, 'all PASS')),
      '   Cycles                   : %s' % ', '.join('%s %s' % (P['key'], '-' if P['cycles'] is None else P['cycles']) for P in PROGS),
      '   Overall                  : %s' % overall,
      c(BOLD, '=' * WIDTH)]
print('\n'.join(o))
sys.exit(0)
PY
