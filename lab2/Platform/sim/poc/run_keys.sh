#!/usr/bin/env bash
# Lab 2 (provided by the TAs): run the standard 5B attack once per boot key in keys.txt and
# print a report (same layout as run_poc.sh and run_perf.sh).
#
#   cd Platform && DEFENSE=random bash sim/poc/run_keys.sh
#
# Your core = hw/imports/ with the files of hw/defenses/$DEFENSE/
# in their place (see check_core.sh). DEFENSE must be random: only the randomized BTB reads
# +btb_key (csr / tag / unset stop with exit status 2).
# Each run gets +btb_key=<key>, so your randomized BTB must read its key from that plusarg in
# simulation (see the handout). Program: sim/poc/xasid_btb.hex; x14 = verdict = d_noleak (x13)
# - d_leak (x12), printed as a signed number.
#
# Status per key: MITIGATED when |verdict| <= 4, VULNERABLE otherwise, ERROR when the run gave no
# result (still running after MAX cycles, or stopped before the end, e.g. a trap; x31 = mepc).
# Exit status: 0 whenever the report is printed (PASS or FAIL: read Overall),
# 2 on bad usage or a problem with the files (see check_core.sh).
#
# Environment variables:
#   DEFENSE=random  required: tests defenses/random/
#   JOBS=<n>        simulations run in parallel (default: the number of CPUs available)
#   KEYS=<file>     key list (default sim/poc/keys.txt)
#   (LAT is fixed at 12, as in run_poc.sh; setting LAT to anything else stops with exit status 2)
#   MAX=<n>         cycle limit per run (default 200000)
#   BUILD_DIR       where to put build outputs (default Platform/build); this script
#                   writes only to $BUILD_DIR/sim/keys/ (one log per key in keys/)
#   NO_COLOR=1, COLOR=never / COLOR=always
#                   colours are used only when the output is a terminal, unless forced
set -euo pipefail
# Docker images run on UTC: show local (Taiwan) time unless TZ is set or the machine has its own zone.
if [ -z "${TZ:-}" ]; then
    case "$(readlink -f /etc/localtime 2>/dev/null || true)" in
        ""|*/UTC|*/UCT|*/Universal|*/Zulu) export TZ=Asia/Taipei ;;
    esac
fi
[ $# -eq 0 ] || { echo "usage: DEFENSE=random bash sim/poc/run_keys.sh   (no arguments; env DEFENSE, JOBS, KEYS, MAX, BUILD_DIR, NO_COLOR/COLOR)" >&2; exit 2; }

HERE="$(cd "$(dirname "$0")" && pwd)"
PLATFORM="$(cd "$HERE/../.." && pwd)"
OUT="${BUILD_DIR:-$PLATFORM/build}/sim/keys"
KEYS="${KEYS:-$HERE/keys.txt}"
JOBS="${JOBS:-$(python3 -c 'import os; print(len(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else os.cpu_count() or 1)')}"
# LAT is fixed at 12, as in run_poc.sh (the 5B verdict threshold is judged there)
# Only the randomized BTB reads +btb_key; for csr / tag (or the original core) this report means nothing
[ "${DEFENSE-}" = random ] || { echo "run_keys.sh: this script tests the randomized BTB only; run DEFENSE=random bash sim/poc/run_keys.sh" >&2
    echo "  (you set DEFENSE=${DEFENSE:-<unset>}; csr and tag do not read +btb_key, run_poc.sh judges them)" >&2; exit 2; }
[ "${LAT:-12}" = 12 ] || { echo "run_keys.sh: LAT is fixed at 12 for Lab 2 (you set LAT=$LAT); unset it and run again" >&2; exit 2; }
LAT=12
MAX="${MAX:-200000}"
[ -f "$KEYS" ] || { echo "run_keys.sh: no such key list: $KEYS" >&2; exit 2; }
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || { echo "run_keys.sh: JOBS must be a positive integer" >&2; exit 2; }
[[ "$MAX" =~ ^[1-9][0-9]*$ ]] || { echo "run_keys.sh: MAX must be a positive integer" >&2; exit 2; }
HEX="$HERE/xasid_btb.hex"
[ -f "$HEX" ] && [ -f "$HERE/xasid_btb.done" ] || { echo "run_keys.sh: missing sim/poc/xasid_btb.hex/.done" >&2; exit 2; }
DONE=$(cat "$HERE/xasid_btb.done")
. "$HERE/../check_core.sh"
mkdir -p "$OUT/keys"
rm -f "$OUT"/keys/*.txt "$OUT"/keys/*.log

KEYLIST=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' "$KEYS" | grep -v '^$' || true)
[ -n "$KEYLIST" ] || { echo "run_keys.sh: $KEYS has no keys" >&2; exit 2; }

echo ">> building core ($DEFENSE_DESC)..."
build_core keys "$OUT/yours.files"
echo ">> running simulations..."

python3 - "$OUT" "$HEX" "$DONE" "$LAT" "$MAX" "$JOBS" "${DEFENSE-}" <<'PY' "$KEYLIST"
import os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
out, hexf, done, lat, maxc, jobs, defense = sys.argv[1:8]
keys = sys.argv[8].split('\n')
jobs = int(jobs)
hx = lambda v: '--------' if v is None else '%08x' % v
def s32(v): return v - (1 << 32) if v >> 31 else v

def run(k):
    log = subprocess.run(['vvp', f'{out}/keys.vvp', f'+prog={hexf}', f'+done={done}', f'+max={maxc}', '+dump=32',
                          f'+lat={lat}', f'+btb_key={k}'], capture_output=True, text=True).stdout
    open(f'{out}/keys/{k}.log', 'w').write(log)
    regs = {int(a): int(b, 16) for a, b in re.findall(r'x(\d+) = ([0-9a-f]{8})', log)}
    if 'TIMEOUT' in log:
        return dict(st='ERROR', why='still running after MAX=%s cycles (raise MAX, or the core hangs)' % maxc, regs=regs)
    if 'reached done PC' not in log:
        why = ('trapped at mepc (x31) %s' % hx(regs[31])) if regs.get(31) else 'stopped before the end of the program'
        return dict(st='ERROR', why=why, regs=regs)
    if 14 not in regs:
        return dict(st='ERROR', why='x14 was not printed', regs=regs)
    v = s32(regs[14])
    return dict(st='MITIGATED' if abs(v) <= 4 else 'VULNERABLE', v=v, dl=regs.get(12), dn=regs.get(13), regs=regs)

with ThreadPoolExecutor(max_workers=jobs) as ex:
    R = dict(zip(keys, ex.map(run, keys)))

# ---- report (same layout as run_poc.sh / run_perf.sh)
col = os.environ.get('COLOR', '')
COLOR = col == 'always' or (col != 'never' and sys.stdout.isatty() and 'NO_COLOR' not in os.environ)
def c(code, s): return '\033[%sm%s\033[0m' % (code, s) if COLOR else s
RED, GREEN, YELLOW, BOLD, DIM = '31', '32', '33', '1', '2'
SCOLOR = {'VULNERABLE': RED, 'MITIGATED': GREEN, 'ERROR': YELLOW, 'NOTE': YELLOW}
BARW = 24
TW = (3, 8, 7, BARW, 10)
def sep(W): return ' +' + '+'.join('-' * (w + 2) for w in W) + '+'
WIDTH = len(sep(TW))
def cell(s, w, k=None, right=False):
    s = str(s); pad = s.rjust(w) if right else s.ljust(w)
    if not k: return pad
    i = pad.index(s)
    return pad[:i] + c(k, s) + pad[i + len(s):]
def row(cells, colors=(), right=()):
    colors = list(colors) + [None] * len(TW)
    return ' |' + '|'.join(' ' + cell(x, w, k, i in right) + ' ' for i, (x, w, k) in enumerate(zip(cells, TW, colors))) + '|'
BLOCKS = ' ▏▎▍▌▋▊▉█'
def bar(v):                         # |verdict| on a 0..64 scale, BARW characters wide
    full, part = divmod(int(round(min(abs(v), 64) * BARW * 8 / 64)), 8)
    return ('█' * full + (BLOCKS[part] if part else '')).ljust(BARW)
def keyname(k):
    return '%08x' % int(k, 16) if re.fullmatch(r'[0-9a-fA-F]{1,8}', k) else k
cnt = lambda n, word, k: c(k, '%d %s' % (n, word)) if n else '%d %s' % (n, word)
ids = {k: 'K%d' % (i + 1) for i, k in enumerate(keys)}
nv = sum(R[k]['st'] == 'VULNERABLE' for k in keys)
nm = sum(R[k]['st'] == 'MITIGATED' for k in keys)
ne = sum(R[k]['st'] == 'ERROR' for k in keys)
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

L = []
left, right = ' Lab 2 Random-Key Test Report', 'run_keys.sh 1.6 '
L += [c(BOLD, '=' * WIDTH), c(BOLD, left) + ' ' * (WIDTH - len(left) - len(right)) + c(DIM, right), c(BOLD, '=' * WIDTH),
      ' Date         : %s' % time.strftime('%Y-%m-%d %H:%M:%S')] + \
     defense_lines('%s (imports/ + defenses/%s/%s)' % (defense, defense, ', '.join(mine)), WIDTH) + [
      ' Results      : %s | %s | %s' % (cnt(nv, 'VULNERABLE', RED), cnt(nm, 'MITIGATED', GREEN), cnt(ne, 'ERROR', YELLOW)),
      '-' * WIDTH]
scale = '0'.ljust(BARW // 2) + '32'.ljust(BARW - BARW // 2 - 2) + '64'      # |verdict|, aligned with the bars
L += ['', ' ' + c(BOLD, '5B per boot key') + c(DIM, '  (bar = |verdict| on 0..64; <= 4 = no leak)'),
      sep(TW), row(('ID', 'Key', 'Verdict', scale, 'Status'), right=(2,)), sep(TW)]
for k in keys:
    r = R[k]
    if r['st'] == 'ERROR':
        L.append(row((ids[k], keyname(k), '-', ' ' * BARW, 'ERROR'), (None,) * 4 + (YELLOW,), right=(2,)))
    else:
        L.append(row((ids[k], keyname(k), r['v'], bar(r['v']).rstrip() or ' ', r['st']),
                     (None, None, None, RED, SCOLOR[r['st']]), right=(2,)))
L.append(sep(TW))

items = []
def idlist(ks):                     # K1, K2, K3, K5 -> 'K1-K3, K5' (keys are numbered in keys.txt order)
    nums = [keys.index(k) + 1 for k in ks]
    runs, start = [], nums[0]
    for a, b in zip(nums, nums[1:] + [None]):
        if b != a + 1:
            runs.append('K%d' % start if start == a else 'K%d-K%d' % (start, a)); start = b
    return ', '.join(runs)
vuln = [k for k in keys if R[k]['st'] == 'VULNERABLE']
if vuln:                            # one item for every leaking key; keys with the same result share a line
    groups = {}
    for k in vuln:
        groups.setdefault((R[k]['v'], R[k]['dn'], R[k]['dl']), []).append(k)
    items.append(('VULNERABLE', '5B', 'ASID 1 still steers ASID 2 under %d of %d keys' % (len(vuln), len(keys)),
                  [f for (v, dn, dl), ks in groups.items()
                   for f in (('Observed', 'verdict %d = d_noleak %d - d_leak %d' % (v, dn, dl)), ('Keys', idlist(ks)))] +
                  [('Expected', '|verdict| <= 4 for every key'),
                   ('Meaning', 'with %s the two address spaces still collide in the BTB (one trains or '
                               'evicts an entry the other uses)' % ('this key' if len(vuln) == 1 else 'these keys'))]))
for k in keys:
    r = R[k]
    if r['st'] == 'ERROR':
        items.append(('ERROR', '%s %s' % (ids[k], keyname(k)), 'no result for this key',
                      [('Cause', r['why']), ('Log', os.path.relpath(f'{out}/keys/{k}.log'))]))
vals = [R[k]['v'] for k in keys if 'v' in R[k]]
if len(keys) > 1 and nv == len(keys) and len(set(vals)) == 1:
    items.append(('NOTE', 'all keys', 'every key leaked with the same value',
                  [('Meaning', 'the key changes nothing: if you expected a randomized BTB, check that it reads '
                               '+btb_key and mixes the address space (ASID) into the mask')]))
import textwrap
TAGW = max([len(t) for _, t, _, _ in items] or [0])
L += ['', ' ' + c(BOLD, 'Findings') + (c(DIM, '  (%d)' % len(items)) if items else '')]
for n, (st, tag, title, fields) in enumerate(items, 1):
    L.append('   %d. %s %s  %s' % (n, ('[%s]' % tag).ljust(TAGW + 2), c(SCOLOR[st], st), title))
    for kk, v in fields:
        lines = textwrap.wrap(v, WIDTH - 21) or ['']
        L.append('          %-8s : %s' % (kk, lines[0]))
        L += [' ' * 21 + l for l in lines[1:]]
if not items:
    L.append('   ' + c(GREEN, 'No open findings.'))

ok = nv == 0 and ne == 0
from collections import Counter
dist = ', '.join('%d x%d' % (v, n) for v, n in sorted(Counter(vals).items(), key=lambda t: (abs(t[0]) > 4, -t[1], t[0])))
leak = [keyname(k) for k in keys if R[k]['st'] == 'VULNERABLE']
if ok:
    overall = c(BOLD + ';' + GREEN, 'PASS (0 of %d keys leak)' % len(keys))
else:
    overall = c(BOLD + ';' + RED, 'FAIL (%s)' % ', '.join(filter(None, [
        '%d of %d keys leak' % (nv, len(keys)) if nv else '', '%d key(s) gave no result' % ne if ne else ''])))
L += ['', '-' * WIDTH, ' ' + c(BOLD, 'Summary'),
      '   Leaking keys             : %s' % (c(RED, '%d of %d (%s)' % (nv, len(keys), ', '.join(leak))) if nv
                                           else c(GREEN, '0 of %d' % len(keys))),
      '   Verdict values           : %s' % (dist or '-'),
      '   Keys with no result      : %s' % (c(YELLOW, str(ne)) if ne else c(GREEN, 'none')),
      '   Overall                  : %s' % overall,
      c(BOLD, '=' * WIDTH)]
print('\n'.join(L))
sys.exit(0)
PY
