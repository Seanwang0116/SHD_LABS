# Lab 2 (provided by the TAs): pick the core to test. Sourced by sim/poc/run_poc.sh,
# sim/poc/run_keys.sh and sim/perf/run_perf.sh; not meant to be run on its own.
#
# In Lab 2 you change only the files in hw/defenses/<name>/:
#   csr/            BTB.v  Fetch.v  PipelineCPU.v  CSRFile.v  CSR.v   (5A defense)
#   tag/, random/   BTB.v  Fetch.v  PipelineCPU.v                     (5B defenses)
# hw/imports/ must stay as handed out: it is the original core, the
# baseline every script compares with. CORE_SHA256 lists its files (line endings ignored).
#
#   DEFENSE=<name>   your core = imports/ with those files taken from defenses/<name>/
#   (unset)          your core = the original core
#
# Needs PLATFORM and OUT. Sets SRC, DEFENSE_DESC, and writes the iverilog file lists
#   $OUT/orig.files   original core (imports/)
#   $OUT/yours.files  your core
# On a problem it prints what is wrong and exits with status 2.

SRC="$PLATFORM/hw"
mkdir -p "$OUT"
DEFENSE_DESC=$(python3 - "$SRC" "$PLATFORM/sim/CORE_SHA256" "${DEFENSE-}" "$OUT" <<'PY'
import hashlib, os, sys
src, sums, defense, out = sys.argv[1:5]
def die(*lines):
    print('\n'.join(lines), file=sys.stderr); sys.exit(2)
if not os.path.isfile(sums):
    die('check_core: missing %s (it comes with the lab; get it again from the handout)' % sums)
want = {}
for line in open(sums):
    if line.strip():
        h, f = line.split(None, 1); want[f.strip()] = h
changed, missing = [], []
for f, h in sorted(want.items()):
    p = os.path.join(src, f)
    if not os.path.isfile(p):
        missing.append(f)
    elif hashlib.sha256(open(p, 'rb').read().replace(b'\r', b'')).hexdigest() != h:
        changed.append(f)
extra = sorted('imports/' + f for f in os.listdir(os.path.join(src, 'imports')) if 'imports/' + f not in want)
if changed or missing or extra:
    die('check_core: hw/imports/ must stay as handed out (it is the original core).',
        *['  changed : ' + f for f in changed], *['  missing : ' + f for f in missing],
        *['  new file: ' + f for f in extra],
        'Put your changes in hw/defenses/<name>/ (csr, tag or random) and run with',
        'DEFENSE=<name>; restore imports/ from the handout (e.g. git checkout -- hw/imports).')
# the defenses and the files each one may change
BASE3 = ('BTB.v', 'Fetch.v', 'PipelineCPU.v')
DEFS = {'csr': BASE3 + ('CSRFile.v', 'CSR.v'), 'tag': BASE3, 'random': BASE3}
core = sorted(os.path.join(src, f) for f in want if f.startswith('imports/') and f.endswith('.v'))
def write(name, files):
    with open(os.path.join(out, name), 'w') as fh: fh.write('\n'.join(files) + '\n')
write('orig.files', core)
if not defense:
    write('yours.files', core); print('none (original core)'); sys.exit(0)
if defense not in DEFS:
    die('check_core: DEFENSE=%s is not a Lab 2 defense' % defense,
        'Valid names: %s (the folders in hw/defenses/)' % ', '.join(DEFS))
OWN = DEFS[defense]
mine = os.path.join(src, 'defenses', defense)
if not os.path.isdir(mine):
    die('check_core: no such folder hw/defenses/%s/ (get it again from the handout)' % defense)
have = sorted(os.listdir(mine))
other = [f for f in have if f not in OWN and not f.startswith('.')]
lack = [f for f in OWN if f not in have]
if other or lack:
    die('check_core: defenses/%s/ must hold exactly %s' % (defense, ', '.join(OWN)),
        *['  extra   : ' + f for f in other], *['  missing : ' + f for f in lack],
        'New modules go inside these files.')
write('yours.files', [f for f in core if os.path.basename(f) not in OWN] + [os.path.join(mine, f) for f in OWN])
print('defenses/%s/' % defense)
PY
) || exit 2

# build_core <name> <file list>: compile one core to $OUT/<name>.vvp
build_core () {
    iverilog -g2012 -I "$SRC" -I "$SRC/imports" -s tb_prog -o "$OUT/$1.vvp" \
        -c "$2" "$PLATFORM/sim/tb_prog.v" 2>"$OUT/$1.iverilog.log" \
        || { echo "build of the $1 core FAILED (log: $OUT/$1.iverilog.log):"; grep -i error "$OUT/$1.iverilog.log" | head -20; exit 1; }
}
